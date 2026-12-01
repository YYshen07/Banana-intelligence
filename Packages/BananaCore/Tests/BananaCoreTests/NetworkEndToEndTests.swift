import Foundation
import Testing

@testable import BananaCore
@testable import BananaMLX

/// Live network tests, opt-in via `TEST_RUNNER_BANANA_NET_E2E=1`.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["BANANA_NET_E2E"] == "1"))
struct NetworkEndToEndTests {
    @Test(arguments: DownloadSource.allCases)
    func downloadsFromEachSource(source: DownloadSource) async throws {
        let hub = FileManager.default.temporaryDirectory.appendingPathComponent("banana-dl-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: hub) }
        let repo = ModelCatalog.builtIn.defaultModel.repo
        let snapshot = try await MLXEngine.fetchSnapshot(
            repo: repo, source: source, hubDirectory: hub, patterns: ["config.json", "tokenizer_config.json"]
        ) { _ in }
        let config = try Data(contentsOf: snapshot.appendingPathComponent("config.json"))
        let json = try #require(try JSONSerialization.jsonObject(with: config) as? [String: Any])
        #expect(json["model_type"] as? String == "hunyuan_v1_dense")
        // Lands in the Python-compatible layout that HFCacheLocator reads.
        #expect(snapshot.path.contains("models--mlx-community--Hy-MT2-1.8B-4bit/snapshots/"))
        #expect(HFCacheLocator(hubDirectory: hub).isDownloaded(repo: repo) == false, "weights were not requested")
        print("download via \(source.endpoint.host!) ok: \(snapshot.lastPathComponent)")
    }
}

/// Live OpenAI-compatible API tests. Needs BANANA_OPENAI_KEY / _BASE_URL / _MODEL in the environment.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["BANANA_OPENAI_KEY"]?.isEmpty == false))
struct OpenAILiveTests {
    static let env = ProcessInfo.processInfo.environment
    static let config = OpenAIConfiguration(
        baseURL: env["BANANA_OPENAI_BASE_URL"] ?? "", apiKey: env["BANANA_OPENAI_KEY"] ?? "",
        model: env["BANANA_OPENAI_MODEL"] ?? "")

    func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
    }

    @Test func streamsARealTranslation() async throws {
        let engine = OpenAIEngine { Self.config }
        var deltas: [String] = []
        for try await delta in engine.translate(.init(text: "The quick brown fox jumps over the lazy dog.", target: .simplifiedChinese)) {
            deltas.append(delta)
        }
        print("cloud stream: \(deltas.joined()) | deltas=\(deltas.count)")
        #expect(deltas.count > 1)
        #expect(containsCJK(deltas.joined()))
    }

    @Test func batchKeepsSegmentCount() async throws {
        let engine = OpenAIEngine { Self.config }
        let result = try await engine.translateBatch(
            ["Good morning.", "See you tomorrow.", "Thank you very much."], source: .english, target: .simplifiedChinese, style: .standard)
        print("cloud batch: \(result)")
        #expect(result.count == 3)
        #expect(result.allSatisfy(containsCJK))
    }

    @Test func routerSendsLongTextToTheCloud() async throws {
        let local = MockEngine(name: "local")
        let router = EngineRouter(local: local, cloud: OpenAIEngine { Self.config }) { 50 }
        var short = ""
        for try await delta in router.translate(.init(text: "Hello.", target: .simplifiedChinese)) { short += delta }
        #expect(short == "[local]HELLO.")
        let long = "Large language models are trained on vast amounts of text and can translate between many languages."
        var output = ""
        for try await delta in router.translate(.init(text: long, target: .simplifiedChinese)) { output += delta }
        print("router cloud: \(output)")
        #expect(containsCJK(output))
        #expect(local.requests == ["Hello."])
    }

    @Test func wrongKeyFailsFastWithoutRetry() async throws {
        let bad = OpenAIConfiguration(baseURL: Self.config.baseURL, apiKey: "sk-invalid", model: Self.config.model)
        let engine = OpenAIEngine { bad }
        do {
            for try await _ in engine.translate(.init(text: "Hi", target: .simplifiedChinese)) {}
            Issue.record("expected an HTTP error")
        } catch let TranslationError.http(status, _) {
            #expect(status == 401)
        }
    }
}
