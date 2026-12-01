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

    @Test func configReturnsThePageHotkey() async {
        var settings = AppSettings()
        settings.webPageHotkey = Hotkey(keyCode: 17, modifiers: [.control, .option])
        let response = await makeHandler(MockEngine(name: "e"), settings: settings).handle(.init(id: 1, type: "config"))
        #expect(response.hotkey == .init(code: "KeyT", alt: true, ctrl: true, meta: false, shift: false, label: "⌃⌥T"))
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
