import AppKit
import BananaCore
import SwiftUI

/// Single-page settings. Everything the popup deliberately does not expose lives here.
struct SettingsView: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            ModelSection(model: model)
            CloudSection(model: model)
            TranslationSection(model: model)
            HotkeySection(model: model)
            AppearanceSection(appearance: $model.settings.appearance)
            BrowserSection(model: model)
            PermissionSection(model: model)
        }
        .formStyle(.grouped)
        .frame(width: 560, height: 720)
        .onAppear {
            model.refreshPermissions()
            model.refreshUsage()
        }
        .alert("出错了", isPresented: .init(get: { model.lastError != nil }, set: { if !$0 { model.lastError = nil } })) {
            Button("好") { model.lastError = nil }
        } message: {
            Text(model.lastError ?? "")
        }
    }
}

private struct ModelSection: View {
    @Bindable var model: AppModel
    @State private var confirmDelete = false

    var body: some View {
        Section {
            LabeledContent {
                stateBadge
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.settings.model.displayName)
                    Text(model.settings.model.repo).font(.caption).foregroundStyle(.secondary)
                }
            }
            if case .downloading(let fraction) = model.modelState {
                ProgressView(value: fraction) {
                    Text("正在下载 \(Int(fraction * 100))%").font(.caption)
                }
            }
            Picker("下载源", selection: $model.settings.downloadSource) {
                ForEach(DownloadSource.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            LabeledContent("占用") {
                Text("磁盘 \(Self.bytes(model.diskUsage)) · 内存 \(Self.bytes(Int64(model.memoryInUse)))")
                    .foregroundStyle(.secondary)
            }
            HStack {
                actionButton
                Spacer()
                if model.modelState == .ready {
                    Button("立即释放内存") { model.releaseMemory() }
                }
                Button("删除模型缓存", role: .destructive) { confirmDelete = true }
                    .disabled(model.diskUsage == 0)
            }
            Toggle(isOn: $model.settings.keepModelResident) {
                Text("模型常驻后台内存")
                Text("开启：启动后预热并常驻（约 1 GB），翻译秒出。关闭：用完后闲置 1 分钟自动释放。")
            }
        } header: {
            Text("本地模型")
        }
        .confirmationDialog("删除本地模型缓存？", isPresented: $confirmDelete) {
            Button("删除（释放 \(Self.bytes(model.diskUsage))）", role: .destructive) { model.deleteModel() }
        } message: {
            Text("会从 Hugging Face 缓存目录中移除该模型，之后需要重新下载才能本地翻译。")
        }
    }

    @ViewBuilder private var stateBadge: some View {
        switch model.modelState {
        case .notDownloaded: Text("未下载（约 \(Self.bytes(model.settings.model.sizeBytes))）").foregroundStyle(.secondary)
        case .downloading: Text("下载中").foregroundStyle(.secondary)
        case .downloaded: Text("已下载").foregroundStyle(.secondary)
        case .loading: Text("加载中…").foregroundStyle(.secondary)
        case .ready: Label("已就绪", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed(let message): Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }

    @ViewBuilder private var actionButton: some View {
        switch model.modelState {
        case .downloading: Button("取消下载") { model.cancelDownload() }
        case .notDownloaded, .failed: Button("下载模型") { model.downloadModel() }.buttonStyle(.glassProminent)
        case .downloaded, .loading, .ready: EmptyView()
        }
    }

    static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }
}

private struct CloudSection: View {
    @Bindable var model: AppModel
    @State private var testResult: String?
    @State private var testing = false

    var body: some View {
        Section {
            LabeledContent {
                HStack(spacing: 6) {
                    TextField("", value: $model.settings.cloudThreshold, format: .number.grouping(.never))
                        .labelsHidden()
                        .frame(width: 70)
                        .multilineTextAlignment(.trailing)
                    Stepper("", value: $model.settings.cloudThreshold, in: AppSettings.thresholdRange, step: 100)
                        .labelsHidden()
                    Text("字")
                }
            } label: {
                Text("超过多少字切换云端")
                Text("超过该字数且已配置云端 API 时自动走云端；未配置则仍由本地模型分段翻译。")
            }
            TextField("Base URL", text: $model.settings.openAIBaseURL, prompt: Text("https://api.openai.com/v1"))
                .autocorrectionDisabled()
            SecureField("API Key", text: $model.apiKey, prompt: Text("保存在钥匙串"))
            TextField("Model", text: $model.settings.openAIModel, prompt: Text("gpt-4o-mini"))
                .autocorrectionDisabled()
            HStack {
                Button(testing ? "测试中…" : "测试连接") { test() }
                    .disabled(testing || !model.runtime.cloudConfiguration.isComplete)
                if let testResult { Text(testResult).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            }
        } header: {
            Text("云端 API（OpenAI 兼容）")
        }
        .onChange(of: model.settings.cloudThreshold) { _, value in
            let range = AppSettings.thresholdRange
            if !range.contains(value) { model.settings.cloudThreshold = min(max(value, range.lowerBound), range.upperBound) }
        }
    }

    private func test() {
        testing = true
        testResult = nil
        let engine = model.runtime.cloud
        Task {
            do {
                var output = ""
                for try await delta in engine.translate(.init(text: "Hello", target: .simplifiedChinese)) { output += delta }
                testResult = "连接正常：Hello → \(output)"
            } catch {
                testResult = error.localizedDescription
            }
            testing = false
        }
    }
}

private struct TranslationSection: View {
    @Bindable var model: AppModel

    var body: some View {
        Section {
            Picker("源语言", selection: $model.settings.sourceLanguage) {
                Text("自动检测").tag(Language?.none)
                Divider()
                ForEach(Language.allCases, id: \.self) { Text($0.chineseName).tag(Language?.some($0)) }
            }
            Picker(selection: $model.settings.targetLanguage) {
                Text("自动").tag(Language?.none)
                Divider()
                ForEach(Language.allCases, id: \.self) { Text($0.chineseName).tag(Language?.some($0)) }
            } label: {
                Text("目标语言")
                Text(model.settings.targetLanguage == nil
                    ? "自动：中文 → 英语，其他语言 → 简体中文"
                    : "原文已是该语言时按自动规则处理")
            }
            Picker("翻译风格", selection: $model.settings.style) {
                ForEach(TranslationStyle.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            Picker(selection: $model.settings.screenshotAutoCopy) {
                ForEach(ScreenshotAutoCopy.allCases, id: \.self) { Text($0.displayName).tag($0) }
            } label: {
                Text("截图后自动复制")
                Text("原文在识别完成时复制，译文在翻译完成后复制；划词翻译不自动复制")
            }
        } header: {
            Text("翻译")
        }
    }
}

private struct HotkeySection: View {
    @Bindable var model: AppModel

    var body: some View {
        Section {
            row("划词翻译", $model.settings.selectionHotkey, .defaultSelection, conflict: model.hotkeyConflicts.contains(.selection))
            row("截图翻译", $model.settings.screenshotHotkey, .defaultScreenshot, conflict: model.hotkeyConflicts.contains(.screenshot))
        } header: {
            Text("快捷键")
        }
    }

    private func row(_ title: String, _ binding: Binding<Hotkey>, _ fallback: Hotkey, conflict: Bool, note: String? = nil) -> some View {
        LabeledContent {
            HotkeyRecorder(hotkey: binding, defaultValue: fallback)
        } label: {
            Text(title)
            if conflict {
                Text("该组合键已被其他应用占用").foregroundStyle(.orange)
            } else if let note {
                Text(note)
            }
        }
    }
}

private struct PermissionSection: View {
    @Bindable var model: AppModel

    var body: some View {
        Section {
            LabeledContent {
                if model.accessibilityGranted {
                    Label("已允许", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Button("去授权") {
                        _ = SelectionReader.isTrusted(prompt: true)
                        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
                    }
                }
            } label: {
                Text("辅助功能")
                Text("划词翻译读取选中文本需要")
            }
            LabeledContent {
                if CGPreflightScreenCaptureAccess() {
                    Label("已允许", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Button("去授权") {
                        CGRequestScreenCaptureAccess()
                        open("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
                    }
                }
            } label: {
                Text("屏幕录制")
                Text("截图翻译需要")
            }
        } header: {
            Text("权限")
        }
    }

    private func open(_ url: String) {
        if let url = URL(string: url) { NSWorkspace.shared.open(url) }
    }
}

private struct BrowserSection: View {
    @Bindable var model: AppModel

    var body: some View {
        Section {
            LabeledContent {
                Button("安装到 Chrome…") { model.installChromeExtension() }
                    .buttonStyle(.glassProminent)
            } label: {
                Text("Chrome 扩展")
                Text(model.chromeHostInstalled ? "App 已与 Chrome 建立连接通道" : "未检测到 Google Chrome")
            }
            if let folder = model.chromeExtensionFolder {
                VStack(alignment: .leading, spacing: 6) {
                    Text("已打开 Chrome 的扩展程序页面，按下面三步完成：").font(.callout.weight(.medium))
                    Text("1. 打开右上角的「开发者模式」")
                    Text("2. 点击「加载已解压的扩展程序」")
                    Text("3. 在文件选择框里按 ⇧⌘G，粘贴（路径已复制）后回车，再点「选择」")
                    HStack {
                        Text(folder.path).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }.controlSize(.small)
                    }
                    Text("以后更新 App 会自动更新这个文件夹，重启 Chrome 即生效。").font(.caption).foregroundStyle(.secondary)
                }
                .font(.callout)
            }
            LabeledContent {
                Button("打开 Safari 扩展设置") { SafariExtensionSupport.openPreferences() }
            } label: {
                Text("Safari 扩展")
                Text("在 Safari 设置 → 扩展 中启用 \(BananaInfo.appName)，并允许访问网站。")
            }
        } header: {
            Text("浏览器扩展")
        }
    }
}
