import AppKit
import BananaCore
import SwiftUI

@main
enum BananaMain {
    static func main() {
        // Screenshot OCR falls back to this same binary in a fresh process; no UI in that mode.
        if OCRChildProcess.isInvocation(CommandLine.arguments) { OCRChildProcess.runChild(CommandLine.arguments) }
        // Chrome launches this same binary as its Native Messaging host; no UI in that mode.
        if ChromeHostManifest.isNativeHostInvocation(CommandLine.arguments) { NativeHost.run() }
        BananaApp.main()
    }
}

struct BananaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            MenuBarLabel(model: model)
        }
        Window("\(BananaInfo.appName) 设置", id: "settings") {
            SettingsView(model: model)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        // Menu bar app: the settings window only opens on request.
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppModel.shared.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared.bridge.stop()
    }
}

/// The label is the only view alive from launch, so it hands the settings window action to the popup.
struct MenuBarLabel: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image("MenuBarIcon")
            .onAppear {
                model.popup.onOpenSettings = {
                    openWindow(id: "settings")
                    NSApp.activate()
                }
            }
    }
}

struct MenuContent: View {
    @Bindable var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("划词翻译　\(model.settings.selectionHotkey.displayString)") { model.translateSelection() }
        Button("截图翻译　\(model.settings.screenshotHotkey.displayString)") { model.translateScreenshot() }
        Picker("截图后自动复制", selection: $model.settings.screenshotAutoCopy) {
            ForEach(ScreenshotAutoCopy.allCases, id: \.self) { Text($0.displayName).tag($0) }
        }
        Divider()
        Text(model.statusLine)
        Divider()
        Button("设置…") {
            openWindow(id: "settings")
            NSApp.activate()
        }
        .keyboardShortcut(",")
        Button("退出 \(BananaInfo.appName)") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
