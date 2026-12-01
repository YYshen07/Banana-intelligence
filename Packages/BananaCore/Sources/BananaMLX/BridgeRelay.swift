import BananaCore
import Foundation

/// Answers extension messages from a helper process (Chrome native host): forward to the running
/// app when there is one, otherwise translate in-process with the same engines.
public actor BridgeRelay {
    private var fallback: BridgeHandler?
    private let endpoint: @Sendable () -> BridgeEndpoint?
    private let makeFallback: @Sendable () -> BridgeHandler

    public init(
        endpoint: @escaping @Sendable () -> BridgeEndpoint? = { BridgeEndpoint.read() },
        makeFallback: @escaping @Sendable () -> BridgeHandler = BridgeRelay.standaloneHandler
    ) {
        self.endpoint = endpoint
        self.makeFallback = makeFallback
    }

    public func handle(_ message: Data) async -> Data {
        if let endpoint = endpoint(), let response = try? await BridgeClient.send(message, to: endpoint) {
            return response
        }
        if fallback == nil { fallback = makeFallback() }
        return await fallback!.handle(data: message)
    }

    /// Engines owned by this process; the API key comes from the Keychain (same signed binary as the app).
    public static func standaloneHandler() -> BridgeHandler {
        let runtime = BananaRuntime(apiKey: SecretBox(KeychainStore.apiKey.read() ?? ""))
        let store = runtime.store
        return BridgeHandler(engine: runtime.webEngine) {
            store.reload()
            return store.settings
        }
    }
}
