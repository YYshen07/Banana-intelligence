import Foundation

/// What a screenshot translation puts on the pasteboard by itself (C26).
public enum ScreenshotAutoCopy: String, CaseIterable, Codable, Sendable {
    case off
    /// The text recognized in the screenshot, as soon as OCR finishes.
    case recognized
    /// The translation, once it is complete.
    case translation

    public var displayName: String {
        switch self {
        case .off: "不自动复制"
        case .recognized: "复制原文"
        case .translation: "复制译文"
        }
    }
}

/// All user-facing configuration. API keys are not here; they live in the Keychain.
public struct AppSettings: Codable, Equatable, Sendable {
    /// nil = auto-detect (C12).
    public var sourceLanguage: Language?
    /// nil = automatic (Chinese -> English, anything else -> Simplified Chinese).
    public var targetLanguage: Language?
    public var style: TranslationStyle
    public var modelID: String
    public var downloadSource: DownloadSource
    /// On: preload at launch and keep in memory. Off: evict after use / when idle (C7).
    public var keepModelResident: Bool
    /// Text longer than this many characters goes to the cloud API when one is configured (C7).
    public var cloudThreshold: Int
    public var openAIBaseURL: String
    public var openAIModel: String
    public var selectionHotkey: Hotkey
    public var screenshotHotkey: Hotkey
    public var appearance: PopupAppearance
    public var screenshotAutoCopy: ScreenshotAutoCopy

    public static let thresholdRange = 100...20_000

    public init() {
        sourceLanguage = nil
        targetLanguage = nil
        style = .standard
        modelID = ModelCatalog.builtIn.defaultModel.id
        downloadSource = .huggingFace
        keepModelResident = true
        cloudThreshold = 1500
        openAIBaseURL = ""
        openAIModel = ""
        selectionHotkey = .defaultSelection
        screenshotHotkey = .defaultScreenshot
        appearance = PopupAppearance()
        screenshotAutoCopy = .off
    }

    /// Tolerant decoding: unknown / missing keys fall back to defaults so old stores keep working.
    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, into value: inout T) {
            if let decoded = try? c.decodeIfPresent(T.self, forKey: key) { value = decoded }
        }
        sourceLanguage = (try? c.decodeIfPresent(Language.self, forKey: .sourceLanguage)) ?? nil
        targetLanguage = (try? c.decodeIfPresent(Language.self, forKey: .targetLanguage)) ?? nil
        read(.style, into: &style)
        read(.modelID, into: &modelID)
        read(.downloadSource, into: &downloadSource)
        read(.keepModelResident, into: &keepModelResident)
        read(.cloudThreshold, into: &cloudThreshold)
        read(.openAIBaseURL, into: &openAIBaseURL)
        read(.openAIModel, into: &openAIModel)
        read(.selectionHotkey, into: &selectionHotkey)
        read(.screenshotHotkey, into: &screenshotHotkey)
        read(.appearance, into: &appearance)
        read(.screenshotAutoCopy, into: &screenshotAutoCopy)
        cloudThreshold = min(max(cloudThreshold, Self.thresholdRange.lowerBound), Self.thresholdRange.upperBound)
        if ModelCatalog.builtIn.model(id: modelID) == nil { modelID = ModelCatalog.builtIn.defaultModel.id }
    }

    public var model: ModelDescriptor {
        ModelCatalog.builtIn.model(id: modelID) ?? ModelCatalog.builtIn.defaultModel
    }
}

/// Persists `AppSettings` as one JSON blob in the App Group defaults (shared with the Safari appex).
public final class SettingsStore: @unchecked Sendable {
    public static let appGroup = "8GSUX2RHW8.com.yanyu.banana-intelligence"
    static let key = "settings.v1"

    private let defaults: UserDefaults
    private let lock = NSLock()
    private var cached: AppSettings

    public init(defaults: UserDefaults? = nil) {
        let store = defaults ?? UserDefaults(suiteName: Self.appGroup) ?? .standard
        self.defaults = store
        self.cached = Self.read(from: store)
    }

    public var settings: AppSettings {
        get { lock.withLock { cached } }
        set {
            lock.withLock { cached = newValue }
            if let data = try? JSONEncoder().encode(newValue) { defaults.set(data, forKey: Self.key) }
        }
    }

    /// Re-reads from disk; used by helper processes (native host) that outlive a settings change.
    public func reload() {
        let fresh = Self.read(from: defaults)
        lock.withLock { cached = fresh }
    }

    static func read(from defaults: UserDefaults) -> AppSettings {
        guard let data = defaults.data(forKey: key),
            let decoded = try? JSONDecoder().decode(AppSettings.self, from: data)
        else { return AppSettings() }
        return decoded
    }
}
