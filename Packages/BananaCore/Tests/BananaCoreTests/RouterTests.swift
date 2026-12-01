import Foundation
import Testing

@testable import BananaCore

/// Engine double that records what it was asked to translate.
final class MockEngine: TranslationEngine, @unchecked Sendable {
    let name: String
    var available: Bool
    private let lock = NSLock()
    private var _requests: [String] = []
    var requests: [String] { lock.withLock { _requests } }

    init(name: String, available: Bool = true) {
        self.name = name
        self.available = available
    }

    var isAvailable: Bool { get async { available } }

    func translate(_ request: TranslationRequest) -> AsyncThrowingStream<String, Error> {
        lock.withLock { _requests.append(request.text) }
        let name = name
        return AsyncThrowingStream { continuation in
            continuation.yield("[\(name)]")
            continuation.yield(request.text.uppercased())
            continuation.finish()
        }
    }

    func translateBatch(_ texts: [String], source: Language?, target: Language, style: TranslationStyle) async throws -> [String] {
        lock.withLock { _requests.append(contentsOf: texts) }
        return texts.map { "[\(name)]\($0)" }
    }
}

@Suite struct RouterTests {
    func collect(_ stream: AsyncThrowingStream<String, Error>) async throws -> String {
        var output = ""
        for try await delta in stream { output += delta }
        return output
    }

    @Test(arguments: [
        (100, 500, true, true, EngineRoute.local),
        (500, 500, true, true, .local),
        (501, 500, true, true, .cloud),
        (9999, 500, true, false, .local),
        (10, 500, false, true, .cloud),
        (10, 500, false, false, .unavailable),
    ])
    func policy(count: Int, threshold: Int, local: Bool, cloud: Bool, expected: EngineRoute) {
        #expect(RoutingPolicy.route(characterCount: count, threshold: threshold, localAvailable: local, cloudAvailable: cloud) == expected)
    }

    @Test func shortTextGoesLocalLongTextGoesCloud() async throws {
        let local = MockEngine(name: "local"), cloud = MockEngine(name: "cloud")
        let router = EngineRouter(local: local, cloud: cloud) { 20 }
        #expect(try await collect(router.translate(.init(text: "short", target: .simplifiedChinese))) == "[local]SHORT")
        let long = String(repeating: "x", count: 21)
        #expect(try await collect(router.translate(.init(text: long, target: .simplifiedChinese))).hasPrefix("[cloud]"))
        #expect(local.requests == ["short"])
        #expect(cloud.requests == [long])
    }

    @Test func thresholdIsReadLive() async throws {
        let local = MockEngine(name: "local"), cloud = MockEngine(name: "cloud")
        nonisolated(unsafe) var threshold = 3
        let router = EngineRouter(local: local, cloud: cloud) { threshold }
        #expect(await router.route(characterCount: 10) == .cloud)
        threshold = 100
        #expect(await router.route(characterCount: 10) == .local)
    }

    @Test func longTextStaysLocalAndIsChunkedWithoutCloud() async throws {
        let local = MockEngine(name: "local"), cloud = MockEngine(name: "cloud", available: false)
        let router = EngineRouter(local: local, cloud: cloud) { 10 }
        let paragraph = String(repeating: "This is a sentence. ", count: 60)
        let output = try await collect(router.translate(.init(text: paragraph + "\n\nTail.", target: .simplifiedChinese)))
        #expect(local.requests.count > 2)
        #expect(local.requests.allSatisfy { $0.count <= EngineRouter.localChunkLimit })
        #expect(local.requests.last == "Tail.")
        #expect(output.contains("\n\n[local]TAIL."))
        #expect(cloud.requests.isEmpty)
    }

    @Test func fallsBackToCloudWhenLocalModelMissing() async throws {
        let local = MockEngine(name: "local", available: false), cloud = MockEngine(name: "cloud")
        let router = EngineRouter(local: local, cloud: cloud) { 1000 }
        #expect(try await collect(router.translate(.init(text: "hi", target: .english))) == "[cloud]HI")
    }

    @Test func failsWhenNothingIsAvailable() async throws {
        let router = EngineRouter(local: MockEngine(name: "l", available: false), cloud: MockEngine(name: "c", available: false)) { 10 }
        #expect(await router.isAvailable == false)
        await #expect(throws: TranslationError.self) {
            _ = try await collect(router.translate(.init(text: "hi", target: .english)))
        }
        await #expect(throws: TranslationError.self) {
            _ = try await router.translateBatch(["hi"], source: nil, target: .english, style: .standard)
        }
    }

    @Test func webEngineNeverTouchesTheLocalModel() async throws {
        let cloud = MockEngine(name: "cloud")
        let web = CloudOnlyEngine(cloud: cloud)
        #expect(try await web.translateBatch(["hi"], source: nil, target: .english, style: .standard) == ["[cloud]hi"])
        #expect(try await collect(web.translate(.init(text: "hi", target: .english))) == "[cloud]HI")
        cloud.available = false
        await #expect(throws: TranslationError.self) {
            _ = try await web.translateBatch(["hi"], source: nil, target: .english, style: .standard)
        }
    }

    @Test func batchRoutesOnTotalCharacters() async throws {
        let local = MockEngine(name: "local"), cloud = MockEngine(name: "cloud")
        let router = EngineRouter(local: local, cloud: cloud) { 10 }
        #expect(try await router.translateBatch(["abc", "def"], source: nil, target: .english, style: .standard) == ["[local]abc", "[local]def"])
        #expect(try await router.translateBatch(["abcdef", "ghijkl"], source: nil, target: .english, style: .standard) == ["[cloud]abcdef", "[cloud]ghijkl"])
    }
}
