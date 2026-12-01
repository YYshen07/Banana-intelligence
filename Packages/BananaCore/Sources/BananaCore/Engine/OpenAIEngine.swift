import Foundation

public struct OpenAIConfiguration: Equatable, Sendable {
    public var baseURL: String
    public var apiKey: String
    public var model: String

    public init(baseURL: String, apiKey: String, model: String) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
    }

    public var isComplete: Bool { endpoint != nil && !apiKey.isEmpty && !model.isEmpty }

    /// `{baseURL}/chat/completions`; nil when the base URL is not a valid http(s) URL.
    public var endpoint: URL? {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
            ["http", "https"].contains(scheme), url.host != nil
        else { return nil }
        return url.appendingPathComponent("chat/completions")
    }
}

/// OpenAI-compatible `/chat/completions` client. Sends only `model` / `messages` / `stream` (C3).
public struct OpenAIEngine: TranslationEngine {
    public static let timeout: TimeInterval = 30
    public static let maxRetries = 2

    private let configuration: @Sendable () -> OpenAIConfiguration
    private let session: URLSession
    private let retryBaseDelay: Duration

    public init(
        session: URLSession = OpenAIEngine.makeSession(),
        retryBaseDelay: Duration = .milliseconds(500),
        configuration: @escaping @Sendable () -> OpenAIConfiguration
    ) {
        self.session = session
        self.retryBaseDelay = retryBaseDelay
        self.configuration = configuration
    }

    public static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }

    public var isAvailable: Bool { get async { configuration().isComplete } }

    public func translate(_ request: TranslationRequest) -> AsyncThrowingStream<String, Error> {
        let messages = PromptBuilder.chatMessages(text: request.text, target: request.target, style: request.style)
        return .task { continuation in
            try await stream(messages: messages) { continuation.yield($0) }
        }
    }

    public func translateBatch(
        _ texts: [String], source: Language?, target: Language, style: TranslationStyle
    ) async throws -> [String] {
        guard !texts.isEmpty else { return [] }
        if texts.count > 1 {
            let messages = PromptBuilder.chatMessages(
                text: PromptBuilder.joinBatch(texts), target: target, style: style, batch: true)
            let output = try await complete(messages: messages)
            if let segments = PromptBuilder.splitBatch(output, expected: texts.count) { return segments }
        }
        // Segment count mismatch (or a single segment): one request per segment.
        var results: [String] = []
        for text in texts {
            let messages = PromptBuilder.chatMessages(text: text, target: target, style: style)
            results.append(try await complete(messages: messages).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return results
    }

    func complete(messages: [ChatMessage]) async throws -> String {
        var output = ""
        try await stream(messages: messages) { output += $0 }
        return output
    }

    // MARK: - Transport

    func makeRequest(messages: [ChatMessage]) throws -> URLRequest {
        let config = configuration()
        guard let endpoint = config.endpoint, config.isComplete else {
            throw TranslationError.invalidConfiguration("云端 API 未配置完整（Base URL / API Key / Model）")
        }
        var request = URLRequest(url: endpoint, timeoutInterval: Self.timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        let body = RequestBody(
            model: config.model, messages: messages.map { .init(role: $0.role, content: $0.content) }, stream: true)
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    /// Streams deltas with retry. A retry only happens before the first delta was delivered.
    func stream(messages: [ChatMessage], onDelta: (String) -> Void) async throws {
        let request = try makeRequest(messages: messages)
        var attempt = 0
        while true {
            var delivered = false
            do {
                try await streamOnce(request) { delta in
                    delivered = true
                    onDelta(delta)
                }
                return
            } catch {
                guard !delivered, attempt < Self.maxRetries, Self.isRetryable(error) else { throw error }
                attempt += 1
                try await Task.sleep(for: retryBaseDelay * (1 << (attempt - 1)))
            }
        }
    }

    static func isRetryable(_ error: Error) -> Bool {
        switch error {
        case TranslationError.http(let status, _): status == 429 || (500...599).contains(status)
        case TranslationError.network: true
        default: false
        }
    }

    private func streamOnce(_ request: URLRequest, onDelta: (String) -> Void) async throws {
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: request)
        } catch let error as URLError where error.code != .cancelled {
            throw TranslationError.network(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw TranslationError.malformedResponse }
        guard (200...299).contains(http.statusCode) else {
            var data = Data()
            for try await byte in bytes.prefix(4096) { data.append(byte) }
            throw TranslationError.http(status: http.statusCode, message: Self.errorMessage(from: data))
        }
        var sawPayload = false
        do {
            for try await line in bytes.lines {
                switch SSEParser.parse(line: line) {
                case .delta(let text):
                    sawPayload = true
                    if !text.isEmpty { onDelta(text) }
                case .done: return
                case .ignore: continue
                }
            }
        } catch let error as URLError where error.code != .cancelled {
            throw TranslationError.network(error.localizedDescription)
        }
        if !sawPayload { throw TranslationError.malformedResponse }
    }

    static func errorMessage(from data: Data) -> String {
        struct Envelope: Decodable {
            struct Detail: Decodable { let message: String? }
            let error: Detail?
        }
        if let message = (try? JSONDecoder().decode(Envelope.self, from: data))?.error?.message { return message }
        return String(decoding: data.prefix(200), as: UTF8.self)
    }

    struct RequestBody: Encodable {
        struct Message: Encodable {
            let role: String
            let content: String
        }
        let model: String
        let messages: [Message]
        let stream: Bool
    }
}

enum SSEParser {
    enum Event: Equatable {
        case delta(String)
        case done
        case ignore
    }

    private struct Chunk: Decodable {
        struct Choice: Decodable {
            struct Delta: Decodable { let content: String? }
            let delta: Delta?
        }
        let choices: [Choice]?
    }

    static func parse(line: String) -> Event {
        guard line.hasPrefix("data:") else { return .ignore }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" { return .done }
        guard let chunk = try? JSONDecoder().decode(Chunk.self, from: Data(payload.utf8)) else { return .ignore }
        return .delta(chunk.choices?.first?.delta?.content ?? "")
    }
}
