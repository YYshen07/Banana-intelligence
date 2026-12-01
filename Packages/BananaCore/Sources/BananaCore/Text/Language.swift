import Foundation

/// Languages offered in the source-language picker. Targets follow a fixed rule (see `LanguageRules`).
public enum Language: String, CaseIterable, Codable, Sendable {
    case simplifiedChinese = "zh-Hans"
    case traditionalChinese = "zh-Hant"
    case english = "en"
    case japanese = "ja"
    case korean = "ko"
    case german = "de"
    case french = "fr"
    case spanish = "es"
    case italian = "it"
    case portuguese = "pt"
    case dutch = "nl"
    case russian = "ru"
    case turkish = "tr"
    case vietnamese = "vi"
    case thai = "th"
    case arabic = "ar"

    public var isChinese: Bool { self == .simplifiedChinese || self == .traditionalChinese }

    /// English full name, used in English prompts.
    public var englishName: String {
        switch self {
        case .simplifiedChinese: "Simplified Chinese"
        case .traditionalChinese: "Traditional Chinese"
        case .english: "English"
        case .japanese: "Japanese"
        case .korean: "Korean"
        case .german: "German"
        case .french: "French"
        case .spanish: "Spanish"
        case .italian: "Italian"
        case .portuguese: "Portuguese"
        case .dutch: "Dutch"
        case .russian: "Russian"
        case .turkish: "Turkish"
        case .vietnamese: "Vietnamese"
        case .thai: "Thai"
        case .arabic: "Arabic"
        }
    }

    /// Chinese full name, used in Chinese prompts and the settings UI.
    public var chineseName: String {
        switch self {
        case .simplifiedChinese: "简体中文"
        case .traditionalChinese: "繁体中文"
        case .english: "英语"
        case .japanese: "日语"
        case .korean: "韩语"
        case .german: "德语"
        case .french: "法语"
        case .spanish: "西班牙语"
        case .italian: "意大利语"
        case .portuguese: "葡萄牙语"
        case .dutch: "荷兰语"
        case .russian: "俄语"
        case .turkish: "土耳其语"
        case .vietnamese: "越南语"
        case .thai: "泰语"
        case .arabic: "阿拉伯语"
        }
    }
}

public enum LanguageRules {
    /// Fixed target rule (C12): Chinese source -> English, anything else -> Simplified Chinese.
    public static func target(for source: Language?) -> Language {
        source?.isChinese == true ? .english : .simplifiedChinese
    }

    /// A target fixed in Settings wins, unless the text is already in that language: then the rule applies.
    public static func target(for source: Language?, preferred: Language?) -> Language {
        guard let preferred, preferred != source else { return target(for: source) }
        return preferred
    }
}
