import Foundation

public struct TranslationRequest: Equatable, Sendable {
    public var text: String
    /// nil = unknown / auto-detected upstream.
    public var source: Language?
    public var target: Language
    public var style: TranslationStyle

    public init(text: String, source: Language? = nil, target: Language, style: TranslationStyle = .standard) {
        self.text = text
        self.source = source
        self.target = target
        self.style = style
    }
}

public protocol TranslationEngine: Sendable {
    var isAvailable: Bool { get async }
    /// Streams translation deltas.
    func translate(_ request: TranslationRequest) -> AsyncThrowingStream<String, Error>
    /// Translates independent segments; the result has the same count and order as `texts`.
    func translateBatch(_ texts: [String], source: Language?, target: Language, style: TranslationStyle) async throws -> [String]
}

public enum TranslationError: Error, Equatable, LocalizedError {
    case emptyInput
    case engineUnavailable(String)
    case invalidConfiguration(String)
    case http(status: Int, message: String)
    case network(String)
    case malformedResponse

    public var code: String {
        switch self {
        case .emptyInput: "empty_input"
        case .engineUnavailable: "engine_unavailable"
        case .invalidConfiguration: "invalid_configuration"
        case .http: "http_error"
        case .network: "network_error"
        case .malformedResponse: "malformed_response"
        }
    }

    public var errorDescription: String? {
        switch self {
        case .emptyInput: "没有可翻译的文本"
        case .engineUnavailable(let reason): reason
        case .invalidConfiguration(let reason): reason
        case .http(let status, let message): "云端 API 返回 \(status)：\(message)"
        case .network(let message): "网络错误：\(message)"
        case .malformedResponse: "云端 API 返回了无法解析的内容"
        }
    }
}

extension AsyncThrowingStream where Failure == Error, Element: Sendable {
    /// Builds a stream backed by a cancellable task.
    static func task(
        _ body: @escaping @Sendable (AsyncThrowingStream<Element, Error>.Continuation) async throws -> Void
    ) -> AsyncThrowingStream<Element, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await body(continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
