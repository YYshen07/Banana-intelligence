import AppKit
import BananaCore
import BananaMLX
import SwiftUI

@main
struct BananaApp: App {
    var body: some Scene {
        MenuBarExtra(BananaInfo.appName, systemImage: "character.bubble") {
            Text(MLXRuntime.isMetalBundlePresent ? "MLX ready" : "MLX Metal bundle missing")
            Divider()
            Button("Quit \(BananaInfo.appName)") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
    }
}
