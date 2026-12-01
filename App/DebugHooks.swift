#if DEBUG
    import AppKit
    import BananaCore
    import SwiftUI

    /// Development-only self check, driven by environment variables. Not compiled into Release builds.
    ///
    ///   BANANA_DEMO_TEXT="..."     translate this text and show the popup at the pointer
    ///   BANANA_DEBUG_REPORT=<dir>  after the demo finishes, write report.json + popup.png + settings.png there
    ///   BANANA_DEMO_RECOGNIZED=<off|recognized|translation>
    ///                              treat the demo text as a screenshot's OCR result with that auto-copy mode,
    ///                              then switch to the original-text view
    enum DebugHooks {
        static func run(model: AppModel) async {
            let environment = ProcessInfo.processInfo.environment
            guard let text = environment["BANANA_DEMO_TEXT"] else { return }
            let autoCopy = environment["BANANA_DEMO_RECOGNIZED"].map { ScreenshotAutoCopy(rawValue: $0) ?? .off }
            let asScreenshot = autoCopy != nil
            model.translate(text, near: nil, recognized: asScreenshot ? text : nil, autoCopy: autoCopy ?? .off)
            guard let directory = environment["BANANA_DEBUG_REPORT"].map(URL.init(fileURLWithPath:)) else { return }
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

            var sizes: [Double] = []
            let deadline = ContinuousClock.now + .seconds(60)
            while model.popup.model.isBusy, ContinuousClock.now < deadline {
                if let height = model.popup.debugPanel?.frame.height { sizes.append(Double(height)) }
                try? await Task.sleep(for: .milliseconds(30))
            }
            try? await Task.sleep(for: .milliseconds(400))
            if asScreenshot {
                model.popup.toggleRecognized()
                try? await Task.sleep(for: .milliseconds(400))
            }

            let panel = model.popup.debugPanel
            var report: [String: Any] = [
                "phase": String(describing: model.popup.model.phase),
                "translation": model.popup.model.translation,
                "showsRecognized": model.popup.model.showsRecognized,
                "screenshotAutoCopy": (autoCopy ?? .off).rawValue,
                "pasteboard": NSPasteboard.general.string(forType: .string) ?? "",
                "panelVisible": panel?.isVisible ?? false,
                "panelIsKey": panel?.isKeyWindow ?? false,
                "panelFrame": panel.map { NSStringFromRect($0.frame) } ?? "",
                "panelLevel": panel?.level.rawValue ?? 0,
                "heightsWhileStreaming": Array(Set(sizes)).sorted(),
                "modelState": String(describing: model.modelState),
                "hotkeyConflicts": model.hotkeyConflicts.map { String(describing: $0) },
                "selectionHotkey": model.settings.selectionHotkey.displayString,
                "screenshotHotkey": model.settings.screenshotHotkey.displayString,
                "accessibilityGranted": model.accessibilityGranted,
                "chromeHostInstalled": model.chromeHostInstalled,
                "cloudConfigured": model.runtime.cloudConfiguration.isComplete,
                "cloudBaseURL": model.settings.openAIBaseURL,
                "cloudModel": model.settings.openAIModel,
                "appearancePreset": model.settings.appearance.presetID,
                "textureSeed": String(model.popup.model.textureSeed),
                "windowsOpenAtLaunch": NSApp.windows.filter { $0.isVisible && !($0 is NSPanel) && $0.styleMask.contains(.titled) }.map(\.title),
            ]
            if let view = panel?.contentView { snapshot(view, to: directory.appendingPathComponent("popup.png")) }
            // Real on-screen pixels of the popup region only (shows the glass over whatever is behind it).
            if let frame = panel?.frame, panel?.isVisible == true, let primary = NSScreen.screens.first {
                let region = "\(Int(frame.minX)),\(Int(primary.frame.height - frame.maxY)),\(Int(frame.width)),\(Int(frame.height))"
                let capture = Process()
                capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                capture.arguments = ["-x", "-R", region, directory.appendingPathComponent("popup-screen.png").path]
                try? capture.run()
                capture.waitUntilExit()
            }

            let settings = NSHostingView(rootView: SettingsView(model: model))
            settings.frame = NSRect(x: 0, y: 0, width: 560, height: 720)
            let window = NSWindow(contentRect: settings.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = settings
            window.layoutIfNeeded()
            try? await Task.sleep(for: .milliseconds(300))
            snapshot(settings, to: directory.appendingPathComponent("settings.png"))

            // Appearance section as really composited on screen (glass needs the window server).
            for preset in (environment["BANANA_DEBUG_PRESETS"] ?? "").split(separator: ",").map(String.init) {
                var appearance = PopupAppearance(presetID: preset)
                let form = Form { AppearanceSection(appearance: .constant(appearance)) }.formStyle(.grouped)
                let host = NSHostingView(rootView: form)
                let shown = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 560, height: 560), styleMask: [.titled], backing: .buffered, defer: false)
                shown.isReleasedWhenClosed = false
                shown.contentView = host
                shown.orderFrontRegardless()
                try? await Task.sleep(for: .milliseconds(700))
                let capture = Process()
                capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                capture.arguments = ["-x", "-o", "-l", String(shown.windowNumber), directory.appendingPathComponent("appearance-\(preset).png").path]
                try? capture.run()
                capture.waitUntilExit()
                shown.close()
            }

            // Esc must dismiss the popup.
            panel?.cancelOperation(nil)
            report["panelVisibleAfterEsc"] = panel?.isVisible ?? false
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: directory.appendingPathComponent("report.json"))
            }
        }

        private static func snapshot(_ view: NSView, to url: URL) {
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
    }

    extension PopupController {
        var debugPanel: NSPanel? { panelForDebugging }
    }
#endif
