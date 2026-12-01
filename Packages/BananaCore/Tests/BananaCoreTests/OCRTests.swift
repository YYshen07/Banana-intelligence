import CoreGraphics
import CoreText
import Foundation
import Testing

@testable import BananaCore

@Suite struct ParagraphMergerTests {
    /// Builds a line box: `row` counts from the top, each row is 0.04 tall with a 0.01 gap.
    func line(_ text: String, row: Double, x: Double = 0.1, width: Double = 0.8, height: Double = 0.04) -> OCRLine {
        OCRLine(text: text, box: CGRect(x: x, y: 0.9 - row * 0.05, width: width, height: height))
    }

    @Test func wrappedLinesBecomeOneParagraph() {
        let text = ParagraphMerger.merge([
            line("Joint genotyping improves the sensitivity", row: 0),
            line("of variant calling across many samples", row: 1),
            line("in large cohorts.", row: 2, width: 0.3),
        ])
        #expect(text == "Joint genotyping improves the sensitivity of variant calling across many samples in large cohorts.")
    }

    @Test func verticalGapStartsANewParagraph() {
        let text = ParagraphMerger.merge([
            line("First paragraph line one", row: 0),
            line("and line two.", row: 1, width: 0.3),
            line("Second paragraph.", row: 3, width: 0.4),
        ])
        #expect(text == "First paragraph line one and line two.\nSecond paragraph.")
    }

    @Test func inputOrderDoesNotMatter() {
        let lines = [line("three.", row: 2, width: 0.2), line("one", row: 0), line("two", row: 1)]
        #expect(ParagraphMerger.merge(lines) == "one two three.")
    }

    @Test func hyphenatedWordsAreRejoined() {
        let text = ParagraphMerger.merge([line("The model is trans-", row: 0), line("lating the document.", row: 1)])
        #expect(text == "The model is translating the document.")
    }

    @Test func chineseLinesJoinWithoutSpaces() {
        let text = ParagraphMerger.merge([line("机器学习正在改变我们", row: 0), line("理解世界的方式。", row: 1, width: 0.5)])
        #expect(text == "机器学习正在改变我们理解世界的方式。")
    }

    @Test func headingsAndListItemsStaySeparate() {
        let text = ParagraphMerger.merge([
            OCRLine(text: "Release Notes", box: CGRect(x: 0.1, y: 0.88, width: 0.5, height: 0.08)),
            line("This release contains the following", row: 1),
            line("changes and fixes:", row: 2, width: 0.4),
            line("• Faster startup", row: 3, width: 0.4),
            line("• Lower memory use", row: 4, width: 0.4),
        ])
        #expect(text == "Release Notes\nThis release contains the following changes and fixes:\n• Faster startup\n• Lower memory use")
    }

    @Test func fragmentsOnTheSameRowAreJoinedLeftToRight() {
        let text = ParagraphMerger.merge([
            line("world", row: 0, x: 0.5, width: 0.2), line("Hello", row: 0, x: 0.1, width: 0.2),
        ])
        #expect(text == "Hello world")
    }

    @Test func emptyInput() {
        #expect(ParagraphMerger.merge([]) == "")
        #expect(ParagraphMerger.merge([line("   ", row: 0)]) == "")
    }
}

@Suite struct TextRecognizerTests {
    /// Renders text lines into a bitmap the way a screenshot would contain them.
    func render(_ lines: [String], fontName: String = "Helvetica", size: CGFloat = 30) throws -> CGImage {
        let width = 1100, lineHeight = Int(size * 1.5), height = lineHeight * lines.count + 80
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName(fontName as CFString, size, nil)
        for (index, text) in lines.enumerated() {
            let attributes: [CFString: Any] = [
                kCTFontAttributeName: font, kCTForegroundColorAttributeName: CGColor(red: 0, green: 0, blue: 0, alpha: 1),
            ]
            let attributed = CFAttributedStringCreate(nil, text as CFString, attributes as CFDictionary)!
            context.textPosition = CGPoint(x: 40, y: height - 40 - lineHeight * (index + 1) + 12)
            CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
        }
        return try #require(context.makeImage())
    }

    @Test func recognizesEnglishAndMergesWrappedLines() async throws {
        let image = try render([
            "Liquid Glass is a translucent material that reflects", "and refracts its surroundings while dynamically",
            "transforming to bring focus to content.",
        ])
        let text = try await TextRecognizer().recognize(image)
        #expect(text == "Liquid Glass is a translucent material that reflects and refracts its surroundings while dynamically transforming to bring focus to content.")
    }

    @Test func warmUpSampleIsReadable() async throws {
        let image = try #require(OCRWarmUp.sampleImage())
        #expect(try await TextRecognizer().lines(in: image).count == 4)
    }

    @Test func languageListsPutTheChosenSourceFirstAndKeepArabicOptIn() {
        #expect(TextRecognizer.languages(first: .japanese).prefix(2) == ["ja-JP", "zh-Hans"])
        #expect(TextRecognizer.languages(first: .german).prefix(2) == ["de-DE", "en-US"])
        #expect(TextRecognizer.languages(first: .arabic) == ["ar-SA", "en-US"])
        #expect(!(TextRecognizer.cjkFirst + TextRecognizer.latinFirst).contains("ar-SA"))
        #expect(Set(TextRecognizer.visionCodes.keys) == Set(Language.allCases))
    }

    @Test func dominantScriptDecidesTheSecondPass() {
        #expect(TextRecognizer.script(of: "The quick brown fox jumps over the lazy dog.") == .other)
        #expect(TextRecognizer.script(of: "使用 MLX 框架在本地运行模型，速度很快。") == .han)
        #expect(TextRecognizer.script(of: "今日はとても良い天気ですね。散歩に行きましょう。") == .kana)
        #expect(TextRecognizer.script(of: "오늘 날씨가 정말 좋네요.") == .hangul)
        #expect(TextRecognizer.script(of: "A long English paragraph that mentions 中文 once.") == .other)
        #expect(TextRecognizer.script(of: "42 → 3.14 %") == .han)
        #expect(TextRecognizer.script(of: "") == .han)
    }

    @Test func recognizesChinese() async throws {
        let image = try render(["今天天气真好，我们一起去公园散步吧。"], fontName: "PingFang SC")
        let text = try await TextRecognizer().recognize(image)
        #expect(text.contains("今天天气真好"))
        #expect(text.contains("公园散步"))
    }

    @Test func blankImageYieldsNoText() async throws {
        #expect(try await TextRecognizer().recognize(try render([])) == "")
    }

    @Test func unreadableFileThrows() async {
        await #expect(throws: OCRError.self) {
            _ = try await TextRecognizer().recognize(imageAt: URL(fileURLWithPath: "/nonexistent/shot.png"))
        }
    }
}
