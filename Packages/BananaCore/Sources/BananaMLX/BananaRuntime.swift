import BananaCore
import Foundation

/// Wires settings, secrets and both engines into the router. Shared by the app and the Chrome native host.
public struct BananaRuntime: Sendable {
    public let store: SettingsStore
    public let apiKey: SecretBox
    public let local: MLXEngine
    public let cloud: OpenAIEngine
    public let router: EngineRouter
    /// Engine for web page batches: cloud only.
    public var webEngine: CloudOnlyEngine { CloudOnlyEngine(cloud: cloud) }

    public init(store: SettingsStore = SettingsStore(), apiKey: SecretBox = SecretBox()) {
        let settings = store.settings
        self.store = store
        self.apiKey = apiKey
        local = MLXEngine(descriptor: settings.model, keepResident: settings.keepModelResident)
        cloud = OpenAIEngine {
            let current = store.settings
            return OpenAIConfiguration(baseURL: current.openAIBaseURL, apiKey: apiKey.value, model: current.openAIModel)
        }
        router = EngineRouter(local: local, cloud: cloud) { store.settings.cloudThreshold }
    }

    public var cloudConfiguration: OpenAIConfiguration {
        let current = store.settings
        return OpenAIConfiguration(baseURL: current.openAIBaseURL, apiKey: apiKey.value, model: current.openAIModel)
    }
}
