import Foundation

public struct SamplingParameters: Codable, Equatable, Sendable {
    public var temperature: Float
    public var topP: Float
    public var topK: Int
    public var repetitionPenalty: Float

    enum CodingKeys: String, CodingKey {
        case temperature
        case topP = "top_p"
        case topK = "top_k"
        case repetitionPenalty = "repetition_penalty"
    }
}

/// One downloadable local model. Everything model-specific lives here, not in code.
public struct ModelDescriptor: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let displayName: String
    /// Hugging Face repo id, e.g. `mlx-community/Hy-MT2-1.8B-4bit`.
    public let repo: String
    public let sizeBytes: Int64
    public let promptFamily: PromptFamily
    public let sampling: SamplingParameters
    public let extraEOSTokens: [String]

    enum CodingKeys: String, CodingKey {
        case id, repo, sampling
        case displayName = "display_name"
        case sizeBytes = "size_bytes"
        case promptFamily = "prompt_family"
        case extraEOSTokens = "extra_eos_tokens"
    }
}

public struct ModelCatalog: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let models: [ModelDescriptor]

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case models
    }

    public func model(id: String) -> ModelDescriptor? { models.first { $0.id == id } }
    public var defaultModel: ModelDescriptor { models[0] }

    /// Built-in catalog. v1 ships exactly one model (C6); add entries here to offer more.
    public static let builtIn: ModelCatalog = {
        do {
            return try JSONDecoder().decode(ModelCatalog.self, from: Data(builtInJSON.utf8))
        } catch {
            preconditionFailure("Invalid built-in model catalog: \(error)")
        }
    }()

    static let builtInJSON = """
        {
          "schema_version": 1,
          "models": [
            {
              "id": "hy-mt2-1.8b-4bit",
              "display_name": "极速翻译 · Hy-MT2 1.8B",
              "repo": "mlx-community/Hy-MT2-1.8B-4bit",
              "size_bytes": 1020000000,
              "prompt_family": "hy-mt2",
              "sampling": { "temperature": 0.7, "top_p": 0.6, "top_k": 20, "repetition_penalty": 1.05 },
              "extra_eos_tokens": []
            }
          ]
        }
        """
}

/// Download endpoints (C17): Hugging Face or the hf-mirror.com mirror. Nothing else.
public enum DownloadSource: String, CaseIterable, Codable, Sendable {
    case huggingFace
    case mirror

    public var endpoint: URL {
        switch self {
        case .huggingFace: URL(string: "https://huggingface.co")!
        case .mirror: URL(string: "https://hf-mirror.com")!
        }
    }

    public var displayName: String {
        switch self {
        case .huggingFace: "Hugging Face（huggingface.co）"
        case .mirror: "国内镜像（hf-mirror.com）"
        }
    }
}
