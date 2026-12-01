import Foundation
import Testing

@testable import BananaCore

/// Scripted HTTP responses for `OpenAIEngine`.
final class StubProtocol: URLProtocol, @unchecked Sendable {
    struct Response {
        var status = 200
        var body = ""
        var error: URLError?
    }

    nonisolated(unsafe) static var script: [Response] = []
    nonisolated(unsafe) static var requests: [URLRequest] = []
    nonisolated(unsafe) static var bodies: [Data] = []
    static let lock = NSLock()

    static func reset(_ responses: [Response]) {
        lock.withLock {
            script = responses
            requests = []
            bodies = []
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let response: Response = Self.lock.withLock {
            Self.requests.append(request)
            Self.bodies.append(Self.readBody(request))
            return Self.script.isEmpty ? Response(status: 500, body: "script exhausted") : Self.script.removeFirst()
        }
        if let error = response.error {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }
        let http = HTTPURLResponse(
            url: request.url!, statusCode: response.status, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "text/event-stream"])!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(response.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    static func readBody(_ request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}

func sse(_ deltas: [String]) -> String {
    let events = deltas.map { delta -> String in
        let json = try! JSONSerialization.data(withJSONObject: ["choices": [["delta": ["content": delta]]]])
        return "data: " + String(decoding: json, as: UTF8.self)
    }
    return (events + ["data: [DONE]"]).joined(separator: "\n\n") + "\n\n"
}

@Suite(.serialized) struct OpenAIEngineTests {
    let config = OpenAIConfiguration(baseURL: "https://api.example.com/v1", apiKey: "test-key", model: "test-model")

    func makeEngine(_ configuration: OpenAIConfiguration? = nil) -> OpenAIEngine {
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [StubProtocol.self]
        let config = configuration ?? self.config
        return OpenAIEngine(session: URLSession(configuration: sessionConfig), retryBaseDelay: .milliseconds(1)) { config }
    }

    func collect(_ stream: AsyncThrowingStream<String, Error>) async throws -> [String] {
        var deltas: [String] = []
        for try await delta in stream { deltas.append(delta) }
        return deltas
    }

    @Test func streamsDeltasInOrder() async throws {
        StubProtocol.reset([.init(body: sse(["你", "好", "，世界"]))])
        let deltas = try await collect(makeEngine().translate(.init(text: "Hello, world", target: .simplifiedChinese)))
        #expect(deltas == ["你", "好", "，世界"])
    }

    @Test func requestCarriesOnlyModelMessagesStream() async throws {
        StubProtocol.reset([.init(body: sse(["ok"]))])
        _ = try await collect(makeEngine().translate(.init(text: "Hello", target: .simplifiedChinese)))
        let request = try #require(StubProtocol.requests.first)
        #expect(request.url?.absoluteString == "https://api.example.com/v1/chat/completions")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-key")
        #expect(request.timeoutInterval == 30)
        let body = try #require(try JSONSerialization.jsonObject(with: StubProtocol.bodies[0]) as? [String: Any])
        #expect(Set(body.keys) == ["model", "messages", "stream"])
        #expect(body["model"] as? String == "test-model")
        #expect(body["stream"] as? Bool == true)
        let messages = try #require(body["messages"] as? [[String: String]])
        #expect(messages.map { $0["role"] } == ["system", "user"])
        #expect(messages[1]["content"] == "Hello")
    }

    @Test func retriesOn5xxAnd429ThenSucceeds() async throws {
        StubProtocol.reset([.init(status: 500), .init(status: 429), .init(body: sse(["done"]))])
        let deltas = try await collect(makeEngine().translate(.init(text: "x", target: .english)))
        #expect(deltas == ["done"])
        #expect(StubProtocol.requests.count == 3)
    }

    @Test func retriesOnNetworkError() async throws {
        StubProtocol.reset([.init(error: URLError(.networkConnectionLost)), .init(body: sse(["ok"]))])
        let deltas = try await collect(makeEngine().translate(.init(text: "x", target: .english)))
        #expect(deltas == ["ok"])
        #expect(StubProtocol.requests.count == 2)
    }

    @Test func givesUpAfterTwoRetries() async throws {
        StubProtocol.reset(Array(repeating: .init(status: 503, body: #"{"error":{"message":"overloaded"}}"#), count: 5))
        await #expect(throws: TranslationError.http(status: 503, message: "overloaded")) {
            _ = try await collect(makeEngine().translate(.init(text: "x", target: .english)))
        }
        #expect(StubProtocol.requests.count == 3)
    }

    @Test func doesNotRetryClientErrors() async throws {
        StubProtocol.reset([.init(status: 401, body: #"{"error":{"message":"bad key"}}"#), .init(body: sse(["no"]))])
        await #expect(throws: TranslationError.http(status: 401, message: "bad key")) {
            _ = try await collect(makeEngine().translate(.init(text: "x", target: .english)))
        }
        #expect(StubProtocol.requests.count == 1)
    }

    @Test func incompleteConfigurationFailsWithoutNetwork() async throws {
        StubProtocol.reset([])
        let engine = makeEngine(OpenAIConfiguration(baseURL: "https://api.example.com/v1", apiKey: "", model: "m"))
        #expect(await engine.isAvailable == false)
        await #expect(throws: TranslationError.self) {
            _ = try await collect(engine.translate(.init(text: "x", target: .english)))
        }
        #expect(StubProtocol.requests.isEmpty)
    }

    @Test func emptyStreamIsMalformed() async throws {
        StubProtocol.reset([.init(body: "")])
        await #expect(throws: TranslationError.malformedResponse) {
            _ = try await collect(makeEngine().translate(.init(text: "x", target: .english)))
        }
    }

    @Test func batchUsesOneRequestWhenSegmentCountMatches() async throws {
        StubProtocol.reset([.init(body: sse(["一\n%%\n", "二\n%%\n三"]))])
        let result = try await makeEngine().translateBatch(["one", "two", "three"], source: .english, target: .simplifiedChinese, style: .standard)
        #expect(result == ["一", "二", "三"])
        #expect(StubProtocol.requests.count == 1)
        let body = try #require(try JSONSerialization.jsonObject(with: StubProtocol.bodies[0]) as? [String: Any])
        let messages = try #require(body["messages"] as? [[String: String]])
        #expect(messages[1]["content"] == "one\n%%\ntwo\n%%\nthree")
    }

    @Test func batchFallsBackToPerSegmentOnCountMismatch() async throws {
        StubProtocol.reset([.init(body: sse(["一二三"])), .init(body: sse(["一"])), .init(body: sse(["二"]))])
        let result = try await makeEngine().translateBatch(["one", "two"], source: .english, target: .simplifiedChinese, style: .standard)
        #expect(result == ["一", "二"])
        #expect(StubProtocol.requests.count == 3)
    }

    @Test func endpointValidation() {
        #expect(OpenAIConfiguration(baseURL: "https://api.deepseek.com", apiKey: "k", model: "m").endpoint?.absoluteString == "https://api.deepseek.com/chat/completions")
        #expect(OpenAIConfiguration(baseURL: " https://x.com/v1/ ", apiKey: "k", model: "m").endpoint?.absoluteString == "https://x.com/v1/chat/completions")
        #expect(OpenAIConfiguration(baseURL: "not a url", apiKey: "k", model: "m").isComplete == false)
        #expect(OpenAIConfiguration(baseURL: "ftp://x.com", apiKey: "k", model: "m").isComplete == false)
    }

    @Test func sseParser() {
        #expect(SSEParser.parse(line: #"data: {"choices":[{"delta":{"content":"hi"}}]}"#) == .delta("hi"))
        #expect(SSEParser.parse(line: #"data: {"choices":[{"delta":{"role":"assistant"}}]}"#) == .delta(""))
        #expect(SSEParser.parse(line: "data: [DONE]") == .done)
        #expect(SSEParser.parse(line: ": keep-alive") == .ignore)
        #expect(SSEParser.parse(line: "") == .ignore)
    }
}
