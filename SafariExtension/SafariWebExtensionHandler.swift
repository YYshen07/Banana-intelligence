import AppKit
import BananaCore
import SafariServices

/// Safari Web Extension native side. Sandboxed, so it only relays messages to the running app.
final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        let message = (context.inputItems.first as? NSExtensionItem)?.userInfo?[SFExtensionMessageKey]
        let request = Request(context: context, message: message)
        Task {
            let forwarder = ExtensionForwarder { await Self.launchContainingApp() }
            let reply = await forwarder.reply(to: request.message)
            let response = NSExtensionItem()
            response.userInfo = [SFExtensionMessageKey: reply]
            request.context.completeRequest(returningItems: [response])
        }
    }

    /// The extension context is handed to exactly one task, which completes it once.
    private struct Request: @unchecked Sendable {
        let context: NSExtensionContext
        let message: Any?
    }

    /// Banana.app/Contents/PlugIns/<this>.appex -> Banana.app
    static func launchContainingApp() async {
        let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard app.pathExtension == "app" else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        _ = try? await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
    }
}
