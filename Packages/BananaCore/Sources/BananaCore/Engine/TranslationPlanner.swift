import Foundation

/// Turns raw text + settings into a request: resolves source (explicit or detected) and the rule-based target.
public struct TranslationPlanner: Sendable {
    private let detector = LanguageDetector()
    public init() {}

    public func request(for text: String, settings: AppSettings) throws -> TranslationRequest {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TranslationError.emptyInput }
        let source = detector.resolveSource(trimmed, preferred: settings.sourceLanguage)
        return TranslationRequest(
            text: trimmed, source: source, target: LanguageRules.target(for: source, preferred: settings.targetLanguage),
            style: settings.style)
    }
}

/// Thread-safe in-memory copy of a secret, so engines never touch the Keychain on the hot path.
public final class SecretBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: String

    public init(_ value: String = "") { stored = value }

    public var value: String {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
