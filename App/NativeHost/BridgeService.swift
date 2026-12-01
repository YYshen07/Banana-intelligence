import BananaCore
import BananaMLX
import Foundation
import os

/// Hosts the loopback bridge for the browser extensions and registers the Chrome native host.
final class BridgeService {
    private let logger = Logger(subsystem: BananaInfo.bundleIdentifier, category: "Bridge")
    private var server: BridgeServer?
    private(set) var chromeHostInstalled = false

    var executablePath: String { Bundle.main.executablePath ?? CommandLine.arguments[0] }

    func start(runtime: BananaRuntime) {
        let store = runtime.store
        let handler = BridgeHandler(engine: runtime.router) { store.settings }
        let server = BridgeServer { await handler.handle(data: $0) }
        self.server = server
        Task {
            do {
                try await server.start().write()
            } catch {
                logger.error("Bridge server failed to start: \(error.localizedDescription, privacy: .public)")
            }
        }
        installChromeHost()
    }

    func stop() {
        server?.stop()
        BridgeEndpoint.remove()
    }

    @discardableResult
    func installChromeHost() -> ChromeHostManifest.InstallResult? {
        do {
            let result = try ChromeHostManifest.install(executablePath: executablePath)
            chromeHostInstalled = result != .chromeNotFound
            return result
        } catch {
            logger.error("Chrome host install failed: \(error.localizedDescription, privacy: .public)")
            chromeHostInstalled = false
            return nil
        }
    }
}
