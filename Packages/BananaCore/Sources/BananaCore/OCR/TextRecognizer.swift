import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Vision

public enum OCRError: Error, LocalizedError {
    case unreadableImage
    /// Vision failed both in this process and in a fresh child process.
    case recognitionUnavailable

    public var errorDescription: String? {
        switch self {
        case .unreadableImage: "无法读取截图"
        case .recognitionUnavailable: "文字识别暂时不可用，请退出并重新打开 \(BananaInfo.appName) 后重试"
        }
    }
}

/// On-device OCR with Vision (`VNRecognizeTextRequest`, accurate, explicit language lists).
///
/// Automatic language detection is off on purpose: it loads an extra language-ID model, and whenever it guesses
/// Arabic or Devanagari for stray glyphs Vision compiles one more recognizer for the Neural Engine, which stalls
/// that screenshot for 15-50 s. Instead the image is read with the CJK list first; if the text turns out to be
/// Latin, Japanese or Korean it is read once more with that language first (the first language picks the model).
public struct TextRecognizer: Sendable {
    public enum Script: Equatable, Sendable {
        case han, kana, hangul, other
    }

    static let cjkFirst = ["zh-Hans", "zh-Hant", "ja-JP", "ko-KR", "en-US"]
    static let latinFirst = ["en-US", "fr-FR", "de-DE", "es-ES", "it-IT", "pt-BR", "ru-RU", "nl-NL", "tr-TR", "vi-VT", "th-TH"]
    static let visionCodes: [Language: String] = [
        .simplifiedChinese: "zh-Hans", .traditionalChinese: "zh-Hant", .english: "en-US", .japanese: "ja-JP", .korean: "ko-KR",
        .german: "de-DE", .french: "fr-FR", .spanish: "es-ES", .italian: "it-IT", .portuguese: "pt-BR", .dutch: "nl-NL",
        .russian: "ru-RU", .turkish: "tr-TR", .vietnamese: "vi-VT", .thai: "th-TH", .arabic: "ar-SA",
    ]

    /// The source language fixed in Settings, if any: one pass with that language first.
    let source: Language?

    public init(source: Language? = nil) {
        self.source = source
    }

    public func recognize(imageAt url: URL) async throws -> String {
        ParagraphMerger.merge(try await lines(imageAt: url))
    }

    public func lines(imageAt url: URL) async throws -> [OCRLine] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw OCRError.unreadableImage }
        return try await lines(in: image)
    }

    public func recognize(_ image: CGImage) async throws -> String {
        ParagraphMerger.merge(try await lines(in: image))
    }

    public func lines(in image: CGImage) async throws -> [OCRLine] {
        if let source { return try await pass(image, languages: Self.languages(first: source)) }
        let first = try await pass(image, languages: Self.cjkFirst)
        switch Self.script(of: first.map(\.text).joined()) {
        case .han: return first
        case .kana: return try await pass(image, languages: Self.languages(first: .japanese))
        case .hangul: return try await pass(image, languages: Self.languages(first: .korean))
        case .other: return try await pass(image, languages: Self.latinFirst)
        }
    }

    static func languages(first language: Language) -> [String] {
        guard let code = visionCodes[language] else { return cjkFirst }
        if language == .arabic { return [code, "en-US"] }
        let rest = cjkFirst.contains(code) ? cjkFirst : latinFirst
        return [code] + rest.filter { $0 != code }
    }

    /// Dominant script of recognized text. Empty or letterless text counts as `.han` (nothing to re-read).
    static func script(of text: String) -> Script {
        var han = 0, kana = 0, hangul = 0, letters = 0
        for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
            letters += 1
            switch scalar.value {
            case 0x3400...0x4DBF, 0x4E00...0x9FFF: han += 1
            case 0x3040...0x30FF: kana += 1
            case 0xAC00...0xD7AF: hangul += 1
            default: break
            }
        }
        let cjk = han + kana + hangul
        if letters == 0 { return .han }
        if cjk * 10 < letters { return .other }
        if hangul * 2 > cjk { return .hangul }
        if kana * 5 > cjk { return .kana }
        return .han
    }

    private func pass(_ image: CGImage, languages: [String]) async throws -> [OCRLine] {
        try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = languages
            request.automaticallyDetectsLanguage = false
            request.usesLanguageCorrection = true
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
            return (request.results ?? []).compactMap { observation in
                observation.topCandidates(1).first.map { OCRLine(text: $0.string, box: observation.boundingBox) }
            }
        }.value
    }
}

/// Loads Vision's text models (CJK and Latin) ahead of the first screenshot: the first request in a process takes
/// about 3 s per model, later ones a fraction of a second.
public actor OCRWarmUp {
    public static let shared = OCRWarmUp()
    /// Vision may unload idle models; warming again after this long is cheap when they are still loaded.
    static let freshness: TimeInterval = 120

    private var running: Task<Void, Never>?
    private var finishedAt = Date.distantPast

    public func run() async {
        if let running { return await running.value }
        guard Date().timeIntervalSince(finishedAt) > Self.freshness else { return }
        let task = Task.detached(priority: .utility) {
            guard let image = Self.sampleImage() else { return }
            _ = try? await TextRecognizer(source: .simplifiedChinese).lines(in: image)
            _ = try? await TextRecognizer(source: .english).lines(in: image)
        }
        running = task
        await task.value
        running = nil
        finishedAt = Date()
    }

    /// A few lines of English and Chinese, like a small screenshot.
    static func sampleImage(width: Int = 1200, height: Int = 400) -> CGImage? {
        guard
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let samples = ["The quick brown fox jumps over the lazy dog.", "今天天气真好，我们一起去公园散步吧。"]
        let fontSize = CGFloat(height) / 8
        let font = CTFontCreateWithName("PingFang SC" as CFString, fontSize, nil)
        let attributes: [CFString: Any] = [
            kCTFontAttributeName: font, kCTForegroundColorAttributeName: CGColor(red: 0, green: 0, blue: 0, alpha: 1),
        ]
        for row in 0..<4 {
            guard let text = CFAttributedStringCreate(nil, samples[row % 2] as CFString, attributes as CFDictionary) else { continue }
            context.textPosition = CGPoint(x: fontSize, y: CGFloat(height) - fontSize * 1.7 * CGFloat(row + 1))
            CTLineDraw(CTLineCreateWithAttributedString(text), context)
        }
        return context.makeImage()
    }
}
