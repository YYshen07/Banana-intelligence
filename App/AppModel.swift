import AppKit
import BananaCore
import BananaMLX
import Observation
import os

/// App-wide state: settings, engines, hotkeys and the popup. Lives on the main actor.
@Observable
final class AppModel {
    static let shared = AppModel()

    @ObservationIgnored let runtime: BananaRuntime
    @ObservationIgnored let hotkeys = HotkeyCenter.shared
    @ObservationIgnored let popup: PopupController
    @ObservationIgnored let bridge = BridgeService()
    @ObservationIgnored private let logger = Logger(subsystem: BananaInfo.bundleIdentifier, category: "App")
    @ObservationIgnored private let planner = TranslationPlanner()

    var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            runtime.store.settings = settings
            apply(changedFrom: oldValue)
        }
    }
    var apiKey: String {
        didSet {
            guard apiKey != oldValue else { return }
            runtime.apiKey.value = apiKey
            do { try KeychainStore.apiKey.write(apiKey) } catch { lastError = error.localizedDescription }
        }
    }
    var modelState: ModelState = .notDownloaded
    var diskUsage: Int64 = 0
    var memoryInUse = 0
    var hotkeyConflicts: Set<HotkeyAction> = []
    var accessibilityGranted = false
    var lastError: String?
    var chromeHostInstalled = false
    /// Folder shown in the guided-install steps once the user starts installing the Chrome extension.
    var chromeExtensionFolder: URL?

    private init() {
        runtime = BananaRuntime()
        settings = runtime.store.settings
        apiKey = ""
        popup = PopupController()
    }

    var statusLine: String {
        switch modelState {
        case .notDownloaded: "本地模型：未下载"
        case .downloading(let fraction): "本地模型：下载中 \(Int(fraction * 100))%"
        case .downloaded: "本地模型：已下载（未加载）"
        case .loading: "本地模型：加载中…"
        case .ready: "本地模型：已就绪"
        case .failed: "本地模型：出错"
        }
    }

    // MARK: - Lifecycle

    func start() {
        popup.appearance = settings.appearance
        registerHotkeys()
        refreshPermissions()
        refreshUsage()
        bridge.start(runtime: runtime)
        chromeHostInstalled = bridge.chromeHostInstalled
        Task {
            await runtime.local.observeState { state in
                Task { @MainActor in AppModel.shared.modelStateChanged(state) }
            }
            if settings.keepModelResident, await runtime.local.isAvailable {
                try? await runtime.local.prepare()
            }
            #if DEBUG
                await DebugHooks.run(model: self)
            #endif
        }
        Task { await OCRWarmUp.shared.run() }
        // Keychain reads can block on a user prompt; keep them off the main thread.
        Task.detached {
            let key = KeychainStore.apiKey.read() ?? ""
            await MainActor.run {
                AppModel.shared.runtime.apiKey.value = key
                AppModel.shared.apiKey = key
            }
        }
    }

    private func modelStateChanged(_ state: ModelState) {
        modelState = state
        refreshUsage()
    }

    func refreshUsage() {
        diskUsage = runtime.local.diskUsage()
        memoryInUse = runtime.local.memoryInUse()
    }

    func refreshPermissions() {
        accessibilityGranted = SelectionReader.isTrusted(prompt: false)
    }

    private func apply(changedFrom old: AppSettings) {
        if settings.selectionHotkey != old.selectionHotkey || settings.screenshotHotkey != old.screenshotHotkey {
            registerHotkeys()
        }
        if settings.keepModelResident != old.keepModelResident {
            let resident = settings.keepModelResident
            Task { await runtime.local.setKeepResident(resident) }
        }
        if settings.appearance != old.appearance {
            popup.appearance = settings.appearance
        }
    }

    func registerHotkeys() {
        hotkeys.unregisterAll()
        var conflicts: Set<HotkeyAction> = []
        if !hotkeys.register(id: HotkeyAction.selection.rawValue, hotkey: settings.selectionHotkey, handler: { AppModel.shared.translateSelection() }) {
            conflicts.insert(.selection)
        }
        if !hotkeys.register(id: HotkeyAction.screenshot.rawValue, hotkey: settings.screenshotHotkey, handler: { AppModel.shared.translateScreenshot() }) {
            conflicts.insert(.screenshot)
        }
        hotkeyConflicts = conflicts
    }

    // MARK: - Actions

    func translateSelection() {
        guard SelectionReader.isTrusted(prompt: true) else {
            popup.showMessage("需要「辅助功能」权限才能读取选中文本。请在 系统设置 → 隐私与安全性 → 辅助功能 中允许 \(BananaInfo.appName)。", near: nil)
            return
        }
        Task {
            guard let selection = await SelectionReader.read() else {
                popup.showMessage("没有读取到选中的文本", near: nil)
                return
            }
            translate(selection.text, near: selection.bounds)
        }
    }

    func translateScreenshot() {
        // The user needs a moment to drag the region: load the OCR models meanwhile.
        Task { await OCRWarmUp.shared.run() }
        Task {
            do {
                guard let capture = try await ScreenCapture.captureInteractively() else { return }
                defer { try? FileManager.default.removeItem(at: capture.file) }
                popup.showProgress("正在识别文字…", near: capture.anchor)
                let text = try await ResilientTextRecognizer.shared.recognize(imageAt: capture.file, source: settings.sourceLanguage)
                guard popup.isVisible else { return }  // dismissed while recognizing
                guard !text.isEmpty else {
                    popup.showMessage("截图中没有识别到文字", near: capture.anchor)
                    return
                }
                translate(text, near: capture.anchor, recognized: text, autoCopy: settings.screenshotAutoCopy)
            } catch {
                popup.showMessage(error.localizedDescription, near: nil)
            }
        }
    }

    func translate(_ text: String, near anchor: CGRect?, recognized: String? = nil, autoCopy: ScreenshotAutoCopy = .off) {
        // Before planning, so the recognized text is copied even when the translation cannot start.
        if autoCopy == .recognized, let recognized { popup.copy(recognized) }
        do {
            let request = try planner.request(for: text, settings: settings)
            popup.present(
                request: request, engine: runtime.router, near: anchor, recognized: recognized, copiesTranslation: autoCopy == .translation)
        } catch {
            popup.showMessage(error.localizedDescription, near: anchor)
        }
    }

    // MARK: - Model management

    func downloadModel() {
        let source = settings.downloadSource
        Task {
            do {
                try await runtime.local.download(from: source)
                if settings.keepModelResident { try await runtime.local.prepare() }
            } catch is CancellationError {
            } catch {
                lastError = "模型下载失败：\(error.localizedDescription)"
            }
        }
    }

    func cancelDownload() {
        Task { await runtime.local.cancelDownload() }
    }

    func deleteModel() {
        Task {
            do { try await runtime.local.deleteCache() } catch { lastError = "删除失败：\(error.localizedDescription)" }
            refreshUsage()
        }
    }

    func installChromeExtension() {
        do {
            chromeExtensionFolder = try bridge.beginChromeExtensionInstall()
            chromeHostInstalled = bridge.chromeHostInstalled
        } catch {
            lastError = "无法准备 Chrome 扩展：\(error.localizedDescription)"
        }
    }

    func reinstallChromeHost() {
        bridge.installChromeHost()
        chromeHostInstalled = bridge.chromeHostInstalled
    }

    func releaseMemory() {
        Task {
            await runtime.local.evict()
            refreshUsage()
        }
    }
}

enum HotkeyAction: UInt32 {
    case selection = 1
    case screenshot = 2
}
