import Foundation

public enum EngineRoute: Equatable, Sendable {
    case local
    case cloud
    case unavailable
}

/// Pure routing rule (C7): length threshold + availability decide between local MLX and cloud API.
public enum RoutingPolicy {
    public static func route(
        characterCount: Int, threshold: Int, localAvailable: Bool, cloudAvailable: Bool
    ) -> EngineRoute {
        switch (localAvailable, cloudAvailable) {
        case (true, true): characterCount > threshold ? .cloud : .local
        case (true, false): .local
        case (false, true): .cloud
        case (false, false): .unavailable
        }
    }
}

/// Routes requests between the local and the cloud engine. Long text that stays local is chunked.
public struct EngineRouter: TranslationEngine {
    public static let localChunkLimit = 800

    private let local: any TranslationEngine
    private let cloud: any TranslationEngine
    private let threshold: @Sendable () -> Int

    public init(local: any TranslationEngine, cloud: any TranslationEngine, threshold: @escaping @Sendable () -> Int) {
        self.local = local
        self.cloud = cloud
        self.threshold = threshold
    }

    public var isAvailable: Bool {
        get async {
            if await local.isAvailable { return true }
            return await cloud.isAvailable
        }
    }

    public func route(characterCount: Int) async -> EngineRoute {
        RoutingPolicy.route(
            characterCount: characterCount, threshold: threshold(),
            localAvailable: await local.isAvailable, cloudAvailable: await cloud.isAvailable)
    }

    public func translate(_ request: TranslationRequest) -> AsyncThrowingStream<String, Error> {
        .task { continuation in
            switch await route(characterCount: request.text.count) {
            case .cloud:
                for try await delta in cloud.translate(request) { continuation.yield(delta) }
            case .local:
                for chunk in TextChunker.chunks(request.text, limit: Self.localChunkLimit) {
                    var piece = request
                    piece.text = chunk.text
                    for try await delta in local.translate(piece) { continuation.yield(delta) }
                    if !chunk.separator.isEmpty { continuation.yield(chunk.separator) }
                }
            case .unavailable:
                throw Self.unavailableError
            }
        }
    }

    public func translateBatch(
        _ texts: [String], source: Language?, target: Language, style: TranslationStyle
    ) async throws -> [String] {
        let total = texts.reduce(0) { $0 + $1.count }
        switch await route(characterCount: total) {
        case .cloud: return try await cloud.translateBatch(texts, source: source, target: target, style: style)
        case .local: return try await local.translateBatch(texts, source: source, target: target, style: style)
        case .unavailable: throw Self.unavailableError
        }
    }

    static let unavailableError = TranslationError.engineUnavailable(
        "本地模型尚未下载，且未配置云端 API。请在设置中下载模型或填写 OpenAI 兼容 API。")
}

/// Web pages always use the cloud API (C22): many paragraphs at once is too slow for the local model.
public struct CloudOnlyEngine: TranslationEngine {
    private let cloud: any TranslationEngine

    public init(cloud: any TranslationEngine) {
        self.cloud = cloud
    }

    public var isAvailable: Bool { get async { await cloud.isAvailable } }

    public func translate(_ request: TranslationRequest) -> AsyncThrowingStream<String, Error> {
        .task { continuation in
            guard await cloud.isAvailable else { throw Self.unavailableError }
            for try await delta in cloud.translate(request) { continuation.yield(delta) }
        }
    }

    public func translateBatch(
        _ texts: [String], source: Language?, target: Language, style: TranslationStyle
    ) async throws -> [String] {
        guard await cloud.isAvailable else { throw Self.unavailableError }
        return try await cloud.translateBatch(texts, source: source, target: target, style: style)
    }

    static let unavailableError = TranslationError.engineUnavailable(
        "网页翻译使用云端 API。请在 Banana Intelligence 设置中填写 OpenAI 兼容 API 的地址、Key 和模型。")
}
