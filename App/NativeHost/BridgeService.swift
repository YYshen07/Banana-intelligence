import AppKit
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
        let handler = BridgeHandler(engine: runtime.webEngine) { store.settings }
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
        refreshStagedExtensionIfNeeded()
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

    // MARK: - Guided Chrome extension install

    var bundledExtension: URL? { Bundle.main.resourceURL?.appendingPathComponent("ChromeExtension") }

    /// Keeps an already-installed unpacked extension in sync with the app (Chrome reloads it on next start).
    func refreshStagedExtensionIfNeeded() {
        guard let bundledExtension, let staged = ChromeHostManifest.stagedVersion(),
            staged != ChromeHostManifest.version(of: bundledExtension)
        else { return }
        _ = try? ChromeHostManifest.stageExtension(from: bundledExtension)
    }

    /// Stages the extension, copies its path, and opens Chrome's extensions page. Returns the folder.
    func beginChromeExtensionInstall() throws -> URL {
        guard let bundledExtension else { throw CocoaError(.fileNoSuchFile) }
        let folder = try ChromeHostManifest.stageExtension(from: bundledExtension)
        installChromeHost()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(folder.path, forType: .string)
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = ["-a", "Google Chrome", "chrome://extensions/"]
        try open.run()
        return folder
    }
}
