import Foundation

/// Translation styles, chosen once in Settings (never in the popup, C16).
public enum TranslationStyle: String, CaseIterable, Codable, Sendable {
    case standard, academic, technical, casual

    public var displayName: String {
        switch self {
        case .standard: "通用"
        case .academic: "学术严谨"
        case .technical: "技术文档"
        case .casual: "口语自然"
        }
    }

    /// Style label inserted into Chinese-language prompts; nil = no style constraint.
    var chineseLabel: String? {
        switch self {
        case .standard: nil
        case .academic: "学术、严谨、书面"
        case .technical: "技术文档、术语准确、简洁"
        case .casual: "口语化、自然、通俗易懂"
        }
    }

    var englishLabel: String? {
        switch self {
        case .standard: nil
        case .academic: "academic, rigorous, formal"
        case .technical: "technical documentation, precise terminology, concise"
        case .casual: "conversational, natural, easy to understand"
        }
    }
}
