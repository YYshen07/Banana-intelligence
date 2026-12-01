import Foundation
import Testing

@testable import BananaCore
@testable import BananaMLX

/// Real-model tests. Need the Metal shader bundle, so they only run under xcodebuild with
/// `TEST_RUNNER_BANANA_MLX_E2E=1` and a cached `mlx-community/Hy-MT2-1.8B-4bit`.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["BANANA_MLX_E2E"] == "1"))
struct MLXEndToEndTests {
    static let engine = MLXEngine()

    func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
    }

    @Test func reusesTheSharedHuggingFaceCache() async {
        #expect(await Self.engine.isAvailable)
        #expect(Self.engine.diskUsage() > 900_000_000)
    }

    @Test func streamsEnglishToChinese() async throws {
        let request = TranslationRequest(
            text: "Joint genotyping improves the sensitivity of variant calling.", source: .english, target: .simplifiedChinese)
        var deltas: [String] = []
        let start = ContinuousClock.now
        var firstDelta: Duration?
        for try await delta in Self.engine.translate(request) {
            if firstDelta == nil { firstDelta = ContinuousClock.now - start }
            deltas.append(delta)
        }
        let output = deltas.joined()
        print("EN->ZH: \(output) | deltas=\(deltas.count) first=\(firstDelta ?? .zero) total=\(ContinuousClock.now - start)")
        #expect(deltas.count > 1, "expected a streamed response")
        #expect(containsCJK(output))
        #expect(output.contains("基因分型") || output.contains("变异"))
        #expect(await Self.engine.state == .ready)
    }

    @Test func translatesChineseToEnglish() async throws {
        let result = try await Self.engine.translateBatch(
            ["今天天气真好。", "机器学习正在改变世界。"], source: .simplifiedChinese, target: .english, style: .standard)
        print("ZH->EN: \(result)")
        #expect(result.count == 2)
        #expect(result[0].lowercased().contains("weather"))
        #expect(result[1].lowercased().contains("machine learning"))
        #expect(!result.contains(where: containsCJK))
    }

    @Test func routerSendsShortTextToTheLocalModel() async throws {
        let cloud = MockEngine(name: "cloud")
        let router = EngineRouter(local: Self.engine, cloud: cloud) { 200 }
        var output = ""
        for try await delta in router.translate(.init(text: "Good morning.", source: .english, target: .simplifiedChinese)) {
            output += delta
        }
        print("router local: \(output)")
        #expect(containsCJK(output))
        #expect(cloud.requests.isEmpty)
        let long = String(repeating: "This sentence is long enough to cross the threshold. ", count: 6)
        var cloudOutput = ""
        for try await delta in router.translate(.init(text: long, source: .english, target: .simplifiedChinese)) {
            cloudOutput += delta
        }
        #expect(cloudOutput.hasPrefix("[cloud]"))
    }

    @Test func evictReleasesMemoryAndReloadsOnDemand() async throws {
        try await Self.engine.prepare()
        let loaded = Self.engine.memoryInUse()
        await Self.engine.evict()
        let evicted = Self.engine.memoryInUse()
        print("memory loaded=\(loaded / 1_048_576)MB evicted=\(evicted / 1_048_576)MB")
        #expect(await Self.engine.state == .downloaded)
        #expect(loaded > 500_000_000)
        #expect(evicted < loaded / 4)
        let again = try await Self.engine.translateBatch(["Hello."], source: .english, target: .simplifiedChinese, style: .standard)
        #expect(containsCJK(again[0]))
    }

    @Test func residentSwitchOffEvictsWhenIdleAndOnKeepsTheModelLoaded() async throws {
        // Each engine owns its weights; release the shared one so memory readings are about this engine.
        await Self.engine.evict()
        let engine = MLXEngine(keepResident: false, idleEvictionDelay: .milliseconds(400))
        _ = try await engine.translateBatch(["Hello."], source: .english, target: .simplifiedChinese, style: .standard)
        #expect(await engine.state == .ready)
        try await Task.sleep(for: .milliseconds(1500))
        #expect(await engine.state == .downloaded, "idle model should have been evicted")
        #expect(engine.memoryInUse() < 300_000_000)

        await engine.setKeepResident(true)
        #expect(await engine.state == .ready, "resident mode preloads immediately")
        try await Task.sleep(for: .milliseconds(1200))
        #expect(await engine.state == .ready, "resident model stays loaded while idle")
        #expect(engine.memoryInUse() > 500_000_000)
        await engine.evict()
    }
}
