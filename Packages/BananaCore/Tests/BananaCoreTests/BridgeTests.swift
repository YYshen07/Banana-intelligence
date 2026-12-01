import Foundation
import Testing

@testable import BananaCore

@Suite struct BridgeTests {
    func makeHandler(_ engine: MockEngine, settings: AppSettings = AppSettings()) -> BridgeHandler {
        BridgeHandler(engine: engine) { settings }
    }

    @Test func translateBatchKeepsOrderAndCount() async {
        let response = await makeHandler(MockEngine(name: "e")).handle(
            .init(id: 7, type: "translateBatch", texts: ["Hello there", "General Kenobi"], target: "zh-Hans"))
        #expect(response == BridgeResponse(id: 7, translations: ["[e]Hello there", "[e]General Kenobi"]))
    }

    @Test func fixedTargetFromSettingsOverridesTheExtension() async {
        final class Recorder: TranslationEngine, @unchecked Sendable {
            var targets: [Language] = []
            var isAvailable: Bool { get async { true } }
            func translate(_ request: TranslationRequest) -> AsyncThrowingStream<String, Error> { .init { $0.finish() } }
            func translateBatch(_ texts: [String], source: Language?, target: Language, style: TranslationStyle) async throws -> [String] {
                targets.append(target)
                return texts
            }
        }
        let engine = Recorder()
        var settings = AppSettings()
        settings.targetLanguage = .japanese
        let handler = makeFixedHandler(engine, settings)
        _ = await handler.handle(.init(id: 1, type: "translateBatch", texts: ["An English paragraph for the page."], target: "zh-Hans"))
        _ = await handler.handle(.init(id: 2, type: "translateBatch", texts: ["今日はとても良い天気ですね。散歩に行きましょう。"], target: "zh-Hans"))
        #expect(engine.targets == [.japanese, .simplifiedChinese])
    }

    func makeFixedHandler(_ engine: any TranslationEngine, _ settings: AppSettings) -> BridgeHandler {
        BridgeHandler(engine: engine) { settings }
    }

    @Test func cachedSegmentsSkipTheEngine() async {
        let engine = MockEngine(name: "e")
        let handler = makeHandler(engine)
        _ = await handler.handle(.init(id: 1, type: "translateBatch", texts: ["one fish", "two fish"]))
        let response = await handler.handle(.init(id: 2, type: "translateBatch", texts: ["two fish", "red fish", "one fish"]))
        #expect(response.translations == ["[e]two fish", "[e]red fish", "[e]one fish"])
        #expect(engine.requests == ["one fish", "two fish", "red fish"])
    }

    @Test func engineErrorsBecomeErrorResponses() async {
        let router = EngineRouter(local: MockEngine(name: "l", available: false), cloud: MockEngine(name: "c", available: false)) { 10 }
        let response = await BridgeHandler(engine: router) { AppSettings() }
            .handle(.init(id: 3, type: "translateBatch", texts: ["hi"]))
        #expect(response.ok == false)
        #expect(response.error?.code == "engine_unavailable")
    }

    @Test func rejectsOversizedAndUnknownRequests() async {
        let handler = makeHandler(MockEngine(name: "e"))
        let huge = await handler.handle(.init(id: 1, type: "translateBatch", texts: [String(repeating: "x", count: 60_001)]))
        #expect(huge.error?.code == "too_large")
        #expect(await handler.handle(.init(id: 2, type: "nope")).error?.code == "unknown_type")
        let bad = await handler.handle(data: Data("{\"id\": 9, \"oops\": true}".utf8))
        let decoded = try? JSONDecoder().decode(BridgeResponse.self, from: bad)
        #expect(decoded?.id == 9)
        #expect(decoded?.error?.code == "bad_request")
    }

    @Test func wireFormatMatchesTheProtocol() async throws {
        let request = #"{"id":1,"type":"translateBatch","texts":["a b c"],"target":"zh-Hans"}"#
        let data = await makeHandler(MockEngine(name: "e")).handle(data: Data(request.utf8))
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["id"] as? Int == 1)
        #expect(json["ok"] as? Bool == true)
        #expect(json["translations"] as? [String] == ["[e]a b c"])
        #expect(json["error"] == nil)
    }

    @Test func lruEvictsOldestAndRefreshesOnRead() {
        let cache = TranslationCache(capacity: 2)
        cache.insert("1", for: "a")
        cache.insert("2", for: "b")
        _ = cache.value(for: "a")
        cache.insert("3", for: "c")
        #expect(cache.value(for: "a") == "1")
        #expect(cache.value(for: "b") == nil)
        #expect(cache.value(for: "c") == "3")
        #expect(cache.count == 2)
    }

    @Test func nativeMessagingFramingRoundTrip() throws {
        let first = Data(#"{"id":1}"#.utf8), second = Data(#"{"id":2,"text":"你好"}"#.utf8)
        let wire = NativeMessaging.frame(first) + NativeMessaging.frame(second)
        #expect(wire.prefix(4) == Data([UInt8(first.count), 0, 0, 0]))

        var decoder = NativeMessaging.Decoder()
        var messages: [Data] = []
        for byte in wire { messages += try decoder.feed(Data([byte])) }
        #expect(messages == [first, second])
    }

    @Test func nativeMessagingRejectsAbsurdLengths() {
        var decoder = NativeMessaging.Decoder()
        #expect(throws: TranslationError.self) { _ = try decoder.feed(Data([0xFF, 0xFF, 0xFF, 0xFF])) }
    }
}

@Suite struct BridgeTransportTests {
    func makeServer(_ engine: MockEngine = MockEngine(name: "app")) -> BridgeServer {
        let handler = BridgeHandler(engine: engine) { AppSettings() }
        return BridgeServer { await handler.handle(data: $0) }
    }

    @Test func clientReachesServerOverLoopback() async throws {
        let server = makeServer()
        let endpoint = try await server.start()
        defer { server.stop() }
        #expect(endpoint.port > 0)
        #expect(endpoint.token.count == 64)
        let request = try JSONEncoder().encode(BridgeRequest(id: 5, type: "translateBatch", texts: ["hello world", "你好"], target: "zh-Hans"))
        let data = try await BridgeClient.send(request, to: endpoint)
        let response = try JSONDecoder().decode(BridgeResponse.self, from: data)
        #expect(response == BridgeResponse(id: 5, translations: ["[app]hello world", "[app]你好"]))
    }

    @Test func largePayloadsAndConcurrentRequests() async throws {
        let server = makeServer()
        let endpoint = try await server.start()
        defer { server.stop() }
        let big = String(repeating: "lorem ipsum ", count: 4000)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for id in 1...6 {
                group.addTask {
                    let request = try JSONEncoder().encode(BridgeRequest(id: id, type: "translateBatch", texts: [big + "\(id)"]))
                    let response = try JSONDecoder().decode(BridgeResponse.self, from: try await BridgeClient.send(request, to: endpoint))
                    #expect(response.id == id)
                    #expect(response.translations == ["[app]" + big + "\(id)"])
                }
            }
            try await group.waitForAll()
        }
    }

    @Test func wrongTokenIsRejected() async throws {
        let server = makeServer()
        let endpoint = try await server.start()
        defer { server.stop() }
        let forged = BridgeEndpoint(port: endpoint.port, token: String(repeating: "0", count: 64))
        await #expect(throws: BridgeTransportError.badResponse(401)) {
            _ = try await BridgeClient.send(Data("{}".utf8), to: forged)
        }
    }

    @Test func stoppedServerReportsNotRunning() async throws {
        let server = makeServer()
        let endpoint = try await server.start()
        server.stop()
        try await Task.sleep(for: .milliseconds(100))
        await #expect(throws: BridgeTransportError.notRunning) {
            _ = try await BridgeClient.send(Data("{}".utf8), to: endpoint)
        }
    }

    @Test func endpointFileRoundTripIsPrivate() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("banana-\(UUID().uuidString)/bridge.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let endpoint = BridgeEndpoint(port: 51234, token: "abc")
        try endpoint.write(to: url)
        #expect(BridgeEndpoint.read(from: url) == endpoint)
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(permissions == 0o600)
        BridgeEndpoint.remove(at: url)
        #expect(BridgeEndpoint.read(from: url) == nil)
    }

    @Test func httpParser() {
        let raw = "POST /bridge HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer t\r\nContent-Length: 4\r\n\r\nabcd"
        #expect(HTTPRequest.parse(Data(raw.utf8)) == .complete(.init(
            method: "POST", path: "/bridge", headers: ["host": "x", "authorization": "Bearer t", "content-length": "4"], body: Data("abcd".utf8))))
        #expect(HTTPRequest.parse(Data(raw.dropLast(2).utf8)) == .incomplete)
        #expect(HTTPRequest.parse(Data("POST /bridge HTTP/1.1\r\nContent-Le".utf8)) == .incomplete)
        #expect(HTTPRequest.parse(Data("garbage\r\n\r\n".utf8)) == .invalid)
        #expect(HTTPRequest.parse(Data("POST / HTTP/1.1\r\nContent-Length: 99999999\r\n\r\n".utf8)) == .invalid)
    }
}

@Suite struct ChromeHostManifestTests {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("banana-home-\(UUID().uuidString)")

    @Test func manifestContents() throws {
        let data = try ChromeHostManifest.manifestData(executablePath: "/Applications/Banana.app/Contents/MacOS/Banana")
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["name"] as? String == "com.yanyu.banana_intelligence")
        #expect(json["type"] as? String == "stdio")
        #expect(json["path"] as? String == "/Applications/Banana.app/Contents/MacOS/Banana")
        #expect(json["allowed_origins"] as? [String] == ["chrome-extension://ijojfbniaiefimkfjpfhboindkangfck/"])
        #expect(ChromeHostManifest.hostName.range(of: "^[a-z0-9_.]+$", options: .regularExpression) != nil)
    }

    @Test func installsOnlyWhenChromeExistsAndTracksAppMoves() throws {
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(try ChromeHostManifest.install(executablePath: "/A/Banana", home: home) == .chromeNotFound)
        try FileManager.default.createDirectory(
            at: home.appendingPathComponent("Library/Application Support/Google/Chrome"), withIntermediateDirectories: true)
        #expect(try ChromeHostManifest.install(executablePath: "/A/Banana", home: home) == .installed)
        #expect(try ChromeHostManifest.install(executablePath: "/A/Banana", home: home) == .upToDate)
        #expect(ChromeHostManifest.isInstalled(executablePath: "/A/Banana", home: home))
        #expect(try ChromeHostManifest.install(executablePath: "/B/Banana", home: home) == .installed)
        #expect(!ChromeHostManifest.isInstalled(executablePath: "/A/Banana", home: home))
    }

    @Test func stagesTheBundledExtensionAndReplacesOlderCopies() throws {
        let fm = FileManager.default
        defer { try? fm.removeItem(at: home) }
        let bundled = home.appendingPathComponent("bundle/ChromeExtension")
        try fm.createDirectory(at: bundled.appendingPathComponent("icons"), withIntermediateDirectories: true)
        try Data(#"{"version":"1.0.0"}"#.utf8).write(to: bundled.appendingPathComponent("manifest.json"))
        try Data("old".utf8).write(to: bundled.appendingPathComponent("stale.js"))
        #expect(ChromeHostManifest.stagedVersion(home: home) == nil)

        let staged = try ChromeHostManifest.stageExtension(from: bundled, home: home)
        #expect(staged.path.hasSuffix("Library/Application Support/BananaIntelligence/ChromeExtension"))
        #expect(ChromeHostManifest.stagedVersion(home: home) == "1.0.0")
        #expect(fm.fileExists(atPath: staged.appendingPathComponent("icons").path))

        try fm.removeItem(at: bundled.appendingPathComponent("stale.js"))
        try Data(#"{"version":"1.1.0"}"#.utf8).write(to: bundled.appendingPathComponent("manifest.json"))
        try ChromeHostManifest.stageExtension(from: bundled, home: home)
        #expect(ChromeHostManifest.stagedVersion(home: home) == "1.1.0")
        #expect(!fm.fileExists(atPath: staged.appendingPathComponent("stale.js").path))

        #expect(throws: CocoaError.self) {
            try ChromeHostManifest.stageExtension(from: home.appendingPathComponent("missing"), home: home)
        }
    }

    @Test func detectsNativeHostInvocation() {
        #expect(ChromeHostManifest.isNativeHostInvocation(["/x/Banana", "chrome-extension://ijojfbniaiefimkfjpfhboindkangfck/"]))
        #expect(ChromeHostManifest.isNativeHostInvocation(["/x/Banana", "--native-host"]))
        #expect(!ChromeHostManifest.isNativeHostInvocation(["/x/Banana"]))
        #expect(!ChromeHostManifest.isNativeHostInvocation(["--native-host"]))
        #expect(!ChromeHostManifest.isNativeHostInvocation(["/x/Banana", "-NSDocumentRevisionsDebugMode", "YES"]))
    }
}

@Suite struct ExtensionForwarderTests {
    let message: [String: Any] = ["id": 4, "type": "translateBatch", "texts": ["good morning"]]

    @Test func forwardsToTheRunningAppWithoutLaunching() async throws {
        let handler = BridgeHandler(engine: MockEngine(name: "app")) { AppSettings() }
        let server = BridgeServer { await handler.handle(data: $0) }
        let endpoint = try await server.start()
        defer { server.stop() }
        let launches = SecretBox()
        let forwarder = ExtensionForwarder(endpoint: { endpoint }) { launches.value += "x" }
        let reply = await forwarder.reply(to: message)
        #expect(reply["ok"] as? Bool == true)
        #expect(reply["id"] as? Int == 4)
        #expect(reply["translations"] as? [String] == ["[app]good morning"])
        #expect(launches.value.isEmpty)
    }

    @Test func launchesTheAppAndRetriesUntilTheBridgeIsUp() async throws {
        let handler = BridgeHandler(engine: MockEngine(name: "app")) { AppSettings() }
        let server = BridgeServer { await handler.handle(data: $0) }
        defer { server.stop() }
        let published = SecretBox()
        let forwarder = ExtensionForwarder(
            endpoint: { published.value.isEmpty ? nil : try? JSONDecoder().decode(BridgeEndpoint.self, from: Data(published.value.utf8)) },
            launchWait: .seconds(5), pollInterval: .milliseconds(20)
        ) {
            // "Launching" the app brings the bridge up a moment later.
            if let endpoint = try? await server.start(), let data = try? JSONEncoder().encode(endpoint) {
                published.value = String(decoding: data, as: UTF8.self)
            }
        }
        let reply = await forwarder.reply(to: message)
        #expect(reply["translations"] as? [String] == ["[app]good morning"])
    }

    @Test func reportsWhenTheAppNeverComesUp() async {
        let forwarder = ExtensionForwarder(endpoint: { nil }, launchWait: .milliseconds(100), pollInterval: .milliseconds(20)) {}
        let reply = await forwarder.reply(to: message)
        #expect(reply["ok"] as? Bool == false)
        #expect(reply["id"] as? Int == 4)
        #expect((reply["error"] as? [String: String])?["code"] == "host_unavailable")
    }

    @Test func rejectsNonJSONMessages() async {
        let forwarder = ExtensionForwarder(endpoint: { nil }, launchWait: .zero) {}
        #expect(((await forwarder.reply(to: nil))["error"] as? [String: String])?["code"] == "bad_request")
        #expect(((await forwarder.reply(to: "text"))["error"] as? [String: String])?["code"] == "bad_request")
    }
}
