import Foundation
import Testing

@testable import BananaCore

@Suite struct LanguageTests {
    let detector = LanguageDetector()

    @Test(arguments: [
        ("Joint genotyping improves the sensitivity of variant calling.", Language.english),
        ("今天天气真好，我们去公园散步吧。", .simplifiedChinese),
        ("你好", .simplifiedChinese),
        ("今日はとても良い天気ですね。", .japanese),
        ("오늘 날씨가 정말 좋네요.", .korean),
        ("Das Wetter ist heute wirklich schön und wir gehen spazieren.", .german),
        ("Le temps est vraiment magnifique aujourd'hui, allons nous promener.", .french),
    ])
    func detects(text: String, expected: Language) {
        #expect(detector.detect(text) == expected)
    }

    @Test func detectsTraditionalChinese() {
        #expect(detector.detect("這個軟體的設計非常優雅，值得學習與參考。") == .traditionalChinese)
    }

    @Test func mixedTextWithMostlyEnglishIsEnglish() {
        #expect(detector.detect("The MLX framework (苹果) runs models on Apple Silicon efficiently.") == .english)
    }

    @Test func symbolsOnlyIsUnknown() {
        #expect(detector.detect("12345 !!! ???") == nil)
    }

    @Test func preferredSourceWinsOverDetection() {
        #expect(detector.resolveSource("hello", preferred: .german) == .german)
        #expect(detector.resolveSource("hello world, how are you today", preferred: nil) == .english)
    }

    @Test func targetRule() {
        #expect(LanguageRules.target(for: .simplifiedChinese) == .english)
        #expect(LanguageRules.target(for: .traditionalChinese) == .english)
        #expect(LanguageRules.target(for: .english) == .simplifiedChinese)
        #expect(LanguageRules.target(for: .japanese) == .simplifiedChinese)
        #expect(LanguageRules.target(for: nil) == .simplifiedChinese)
    }
}

@Suite struct TextChunkerTests {
    @Test func shortTextIsOneChunk() {
        #expect(TextChunker.chunks("Hello world.", limit: 100) == [.init(text: "Hello world.", separator: "")])
    }

    @Test func paragraphsKeepTheirSeparators() {
        let chunks = TextChunker.chunks("First.\n\nSecond.\nThird.", limit: 100)
        #expect(chunks.map(\.text) == ["First.", "Second.", "Third."])
        #expect(chunks.map(\.separator) == ["\n\n", "\n", ""])
    }

    @Test func longParagraphSplitsOnSentences() {
        let sentence = "This is a sentence that is reasonably long. "
        let chunks = TextChunker.chunks(String(repeating: sentence, count: 10), limit: 100)
        #expect(chunks.count >= 4)
        #expect(chunks.allSatisfy { $0.text.count <= 100 })
        #expect(chunks.allSatisfy { $0.text.hasSuffix(".") })
    }

    @Test func overlongSentenceIsHardCut() {
        let chunks = TextChunker.chunks(String(repeating: "a", count: 250), limit: 100)
        #expect(chunks.map(\.text.count) == [100, 100, 50])
    }

    @Test func noContentIsLost() {
        let text = "Alpha beta. Gamma delta! Epsilon?\nNext line here.\n\n\nLast one."
        let rebuilt = TextChunker.chunks(text, limit: 20).map { $0.text + $0.separator }.joined()
        #expect(rebuilt.filter { !$0.isWhitespace } == text.filter { !$0.isWhitespace })
    }
}

@Suite struct PromptTests {
    @Test func chatPromptIsFixed() {
        let messages = PromptBuilder.chatMessages(text: "Hello", target: .simplifiedChinese, style: .standard)
        #expect(messages.count == 2)
        #expect(messages[0].role == "system")
        #expect(messages[0].content.contains("Translate the user's text into Simplified Chinese."))
        #expect(messages[0].content.contains("Output only the translation"))
        #expect(!messages[0].content.contains("%%"))
        #expect(messages[1] == ChatMessage(role: "user", content: "Hello"))
    }

    @Test func batchPromptAddsSeparatorProtocol() {
        let messages = PromptBuilder.chatMessages(text: "a\n%%\nb", target: .english, style: .standard, batch: true)
        #expect(messages[0].content.contains("separated by lines of \"%%\""))
    }

    @Test func stylesChangeThePrompt() {
        let standard = PromptBuilder.chatMessages(text: "x", target: .english, style: .standard)[0].content
        for style in TranslationStyle.allCases where style != .standard {
            let styled = PromptBuilder.chatMessages(text: "x", target: .english, style: style)[0].content
            #expect(styled != standard)
            #expect(styled.hasPrefix(standard))
        }
    }

    @Test func hyMT2UsesChineseTemplateWhenChineseIsInvolved() {
        let toChinese = PromptBuilder.hyMT2Prompt(text: "Hello", source: .english, target: .simplifiedChinese, style: .standard)
        #expect(toChinese == "将以下文本翻译为简体中文，注意只需要输出翻译后的结果，不要额外解释：\n\nHello")
        let toEnglish = PromptBuilder.hyMT2Prompt(text: "你好", source: .simplifiedChinese, target: .english, style: .standard)
        #expect(toEnglish == "将以下文本翻译为英语，注意只需要输出翻译后的结果，不要额外解释：\n\n你好")
    }

    @Test func hyMT2UsesEnglishTemplateOtherwise() {
        let prompt = PromptBuilder.hyMT2Prompt(text: "Bonjour", source: .french, target: .english, style: .standard)
        #expect(prompt.hasPrefix("Translate the following text into English."))
        #expect(prompt.hasSuffix("\n\nBonjour"))
    }

    @Test func hyMT2StyleTemplate() {
        let prompt = PromptBuilder.hyMT2Prompt(text: "Hi", source: .english, target: .simplifiedChinese, style: .academic)
        #expect(prompt.contains("注意翻译的风格要严格符合【学术、严谨、书面】"))
        #expect(prompt.hasSuffix("\n\nHi"))
    }

    @Test func batchRoundTrip() {
        let joined = PromptBuilder.joinBatch(["one", "two\nlines", "three"])
        #expect(PromptBuilder.splitBatch(joined, expected: 3) == ["one", "two\nlines", "three"])
    }

    @Test func splitToleratesWhitespaceAroundSeparators() {
        #expect(PromptBuilder.splitBatch("一\n %% \n二\n%%\n\n三\n", expected: 3) == ["一", "二", "三"])
    }

    @Test func splitRejectsWrongCountOrEmptySegments() {
        #expect(PromptBuilder.splitBatch("一\n%%\n二", expected: 3) == nil)
        #expect(PromptBuilder.splitBatch("一\n%%\n\n%%\n三", expected: 3) == nil)
    }
}
