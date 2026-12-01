import Foundation
import NaturalLanguage

public struct LanguageDetector: Sendable {
    public init() {}

    /// Detects the dominant language; returns nil when the text is not in a supported language.
    public func detect(_ text: String) -> Language? {
        let sample = String(text.prefix(2000))
        if let quick = Self.scriptHeuristic(sample) { return quick }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample)
        guard let dominant = recognizer.dominantLanguage else { return nil }
        return Self.map(dominant)
    }

    /// Resolves the effective source: the user's explicit choice wins over detection.
    public func resolveSource(_ text: String, preferred: Language?) -> Language? {
        preferred ?? detect(text)
    }

    static func map(_ language: NLLanguage) -> Language? {
        switch language {
        case .simplifiedChinese: .simplifiedChinese
        case .traditionalChinese: .traditionalChinese
        case .english: .english
        case .japanese: .japanese
        case .korean: .korean
        case .german: .german
        case .french: .french
        case .spanish: .spanish
        case .italian: .italian
        case .portuguese: .portuguese
        case .dutch: .dutch
        case .russian: .russian
        case .turkish: .turkish
        case .vietnamese: .vietnamese
        case .thai: .thai
        case .arabic: .arabic
        default: nil
        }
    }

    /// NLLanguageRecognizer is unreliable on short CJK strings; decide those by script ratio.
    static func scriptHeuristic(_ text: String) -> Language? {
        var han = 0, kana = 0, hangul = 0, letters = 0
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x4E00...0x9FFF, 0x3400...0x4DBF: han += 1; letters += 1
            case 0x3040...0x30FF: kana += 1; letters += 1
            case 0xAC00...0xD7AF: hangul += 1; letters += 1
            default: if scalar.properties.isAlphabetic { letters += 1 }
            }
        }
        guard letters > 0 else { return nil }
        if kana * 10 >= letters { return .japanese }
        if hangul * 3 >= letters { return .korean }
        guard han * 2 >= letters else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.simplifiedChinese, .traditionalChinese]
        recognizer.processString(text)
        // Characters shared by both scripts lean Traditional in the recognizer; require strong evidence.
        let traditional = recognizer.languageHypotheses(withMaximum: 2)[.traditionalChinese] ?? 0
        return traditional >= 0.9 ? .traditionalChinese : .simplifiedChinese
    }
}
