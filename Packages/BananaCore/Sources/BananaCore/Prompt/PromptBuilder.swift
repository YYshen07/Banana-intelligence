import Foundation

/// Which prompt convention a model expects. Data-driven via the model manifest.
public enum PromptFamily: String, Codable, Sendable {
    /// Tencent Hy-MT2: a single user turn, no system prompt.
    case hyMT2 = "hy-mt2"
    /// Generic chat model: fixed system prompt + user text.
    case chat
}

public struct ChatMessage: Equatable, Sendable {
    public let role: String
    public let content: String
    public init(role: String, content: String) {
        self.role = role
        self.content = content
    }
}

public enum PromptBuilder {
    public static let batchSeparator = "%%"

    /// Fixed prompt for OpenAI-compatible endpoints (C3).
    public static func chatMessages(
        text: String, target: Language, style: TranslationStyle, batch: Bool = false
    ) -> [ChatMessage] {
        var system = """
            You are a translation engine. Translate the user's text into \(target.englishName).
            Output only the translation: no explanations, no quotes, no notes.
            Preserve line breaks, numbers, code, URLs and proper nouns as they are.
            """
        if let label = style.englishLabel {
            system += "\nThe translation style must be: \(label)."
        }
        if batch {
            system += """

                The input contains multiple segments separated by lines of "\(batchSeparator)". Translate each segment
                independently and keep the same number of segments, separated by the same "\(batchSeparator)" lines.
                """
        }
        return [ChatMessage(role: "system", content: system), ChatMessage(role: "user", content: text)]
    }

    /// Hy-MT2 official templates: Chinese wording when either side is Chinese, English otherwise.
    public static func hyMT2Prompt(
        text: String, source: Language?, target: Language, style: TranslationStyle
    ) -> String {
        let useChinese = target.isChinese || source?.isChinese == true
        if useChinese {
            if let label = style.chineseLabel {
                return "请将以下文本翻译为\(target.chineseName)。\n注意翻译的风格要严格符合【\(label)】\n\n\(text)"
            }
            return "将以下文本翻译为\(target.chineseName)，注意只需要输出翻译后的结果，不要额外解释：\n\n\(text)"
        }
        if let label = style.englishLabel {
            return "Please translate the following text into \(target.englishName). "
                + "Note that the translation style must strictly conform to [\(label)]:\n\n\(text)"
        }
        return "Translate the following text into \(target.englishName). "
            + "Note that you should only output the translated result without any additional explanation:\n\n\(text)"
    }

    public static func joinBatch(_ texts: [String]) -> String {
        texts.joined(separator: "\n\(batchSeparator)\n")
    }

    /// Returns nil when the segment count does not match, so the caller can fall back to per-segment requests.
    public static func splitBatch(_ output: String, expected: Int) -> [String]? {
        var segments: [String] = []
        var current: [Substring] = []
        for line in output.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.trimmingCharacters(in: .whitespaces) == batchSeparator {
                segments.append(current.joined(separator: "\n"))
                current = []
            } else {
                current.append(line)
            }
        }
        segments.append(current.joined(separator: "\n"))
        let cleaned = segments.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        return cleaned.count == expected && !cleaned.contains("") ? cleaned : nil
    }
}
