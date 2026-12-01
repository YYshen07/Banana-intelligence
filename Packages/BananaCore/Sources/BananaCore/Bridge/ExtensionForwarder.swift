import Foundation

/// Used by the sandboxed Safari appex: hands an extension message to the running app and returns its reply.
/// The appex holds no engine, no model and no API key.
public struct ExtensionForwarder: Sendable {
    private let endpoint: @Sendable () -> BridgeEndpoint?
    private let launchApp: @Sendable () async -> Void
    private let launchWait: Duration
    private let pollInterval: Duration

    public init(
        endpoint: @escaping @Sendable () -> BridgeEndpoint? = { BridgeEndpoint.read() },
        launchWait: Duration = .seconds(8), pollInterval: Duration = .milliseconds(300),
        launchApp: @escaping @Sendable () async -> Void
    ) {
        self.endpoint = endpoint
        self.launchApp = launchApp
        self.launchWait = launchWait
        self.pollInterval = pollInterval
    }

    /// `message` is the JSON object Safari delivered; the result is the JSON object to send back.
    public func reply(to message: Any?) async -> [String: Any] {
        let id = (message as? [String: Any])?["id"] as? Int ?? 0
        guard let message, JSONSerialization.isValidJSONObject(message),
            let body = try? JSONSerialization.data(withJSONObject: message)
        else { return Self.failure(id: id, code: "bad_request", message: "Malformed request") }

        if let data = await send(body) { return Self.decode(data, id: id) }
        // The app is not running (or its endpoint file is stale): start it and wait for the bridge.
        await launchApp()
        let deadline = ContinuousClock.now + launchWait
        while ContinuousClock.now < deadline {
            try? await Task.sleep(for: pollInterval)
            if let data = await send(body) { return Self.decode(data, id: id) }
        }
        return Self.failure(id: id, code: "host_unavailable", message: "请先启动 \(BananaInfo.appName) App")
    }

    private func send(_ body: Data) async -> Data? {
        guard let endpoint = endpoint() else { return nil }
        do {
            return try await BridgeClient.send(body, to: endpoint)
        } catch BridgeTransportError.notRunning {
            return nil
        } catch {
            return try? JSONSerialization.data(
                withJSONObject: Self.failure(id: 0, code: "host_unavailable", message: "\(error)"))
        }
    }

    static func decode(_ data: Data, id: Int) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            ?? failure(id: id, code: "malformed_response", message: "Malformed response")
    }

    static func failure(id: Int, code: String, message: String) -> [String: Any] {
        ["id": id, "ok": false, "error": ["code": code, "message": message]]
    }
}
