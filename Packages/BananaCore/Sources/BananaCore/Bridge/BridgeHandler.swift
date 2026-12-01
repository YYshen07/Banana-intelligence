import Foundation

/// Handles extension messages. Shared by the Chrome native host and the app's local bridge server.
public struct BridgeHandler: Sendable {
    public static let maxTexts = 200
    public static let maxCharacters = 60_000

    private let engine: any TranslationEngine
    private let settings: @Sendable () -> AppSettings
    private let cache: TranslationCache
    private let detector = LanguageDetector()

    public init(
        engine: any TranslationEngine, cache: TranslationCache = TranslationCache(),
        settings: @escaping @Sendable () -> AppSettings
    ) {
        self.engine = engine
        self.cache = cache
        self.settings = settings
    }

    public func handle(_ request: BridgeRequest) async -> BridgeResponse {
        switch request.type {
        case "translateBatch": await translateBatch(request)
        case "ping": BridgeResponse(id: request.id, translations: [])
        default: BridgeResponse(id: request.id, code: "unknown_type", message: "Unknown message type: \(request.type)")
        }
    }

    public func handle(data: Data) async -> Data {
        let response: BridgeResponse
        if let request = try? JSONDecoder().decode(BridgeRequest.self, from: data) {
            response = await handle(request)
        } else {
            let id = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["id"] as? Int ?? 0
            response = BridgeResponse(id: id, code: "bad_request", message: "Malformed request")
        }
        return (try? JSONEncoder().encode(response)) ?? Data("{\"id\":0,\"ok\":false}".utf8)
    }

    private func translateBatch(_ request: BridgeRequest) async -> BridgeResponse {
        let texts = request.texts ?? []
        guard !texts.isEmpty else { return BridgeResponse(id: request.id, translations: []) }
        guard texts.count <= Self.maxTexts, texts.reduce(0, { $0 + $1.count }) <= Self.maxCharacters else {
            return BridgeResponse(id: request.id, code: "too_large", message: "Batch too large")
        }
        let config = settings()
        let source = config.sourceLanguage ?? detector.detect(texts.joined(separator: "\n"))
        // A target fixed in Settings overrides the extension's rule-based guess.
        let target =
            if let fixed = config.targetLanguage, fixed != source {
                fixed
            } else {
                request.target.flatMap(Language.init(rawValue:)) ?? LanguageRules.target(for: source)
            }

        var results = [String?](repeating: nil, count: texts.count)
        var missing: [Int] = []
        for (index, text) in texts.enumerated() {
            let key = TranslationCache.key(text: text, target: target, style: config.style)
            if let hit = cache.value(for: key) { results[index] = hit } else { missing.append(index) }
        }
        if !missing.isEmpty {
            do {
                let translated = try await engine.translateBatch(
                    missing.map { texts[$0] }, source: source, target: target, style: config.style)
                guard translated.count == missing.count else { throw TranslationError.malformedResponse }
                for (index, value) in zip(missing, translated) {
                    results[index] = value
                    cache.insert(value, for: TranslationCache.key(text: texts[index], target: target, style: config.style))
                }
            } catch let error as TranslationError {
                return BridgeResponse(id: request.id, code: error.code, message: error.localizedDescription)
            } catch {
                return BridgeResponse(id: request.id, code: "engine_error", message: error.localizedDescription)
            }
        }
        return BridgeResponse(id: request.id, translations: results.map { $0 ?? "" })
    }
}
