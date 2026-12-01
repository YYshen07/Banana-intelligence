import Foundation
import ImageIO
import Vision

public enum OCRError: Error, LocalizedError {
    case unreadableImage

    public var errorDescription: String? { "无法读取截图" }
}

/// On-device OCR with Vision (`VNRecognizeTextRequest`, accurate, automatic language detection).
public struct TextRecognizer: Sendable {
    public init() {}

    public func recognize(imageAt url: URL) async throws -> String {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw OCRError.unreadableImage }
        return try await recognize(image)
    }

    public func recognize(_ image: CGImage) async throws -> String {
        ParagraphMerger.merge(try await lines(in: image))
    }

    public func lines(in image: CGImage) async throws -> [OCRLine] {
        try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.automaticallyDetectsLanguage = true
            request.usesLanguageCorrection = true
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
            return (request.results ?? []).compactMap { observation in
                observation.topCandidates(1).first.map { OCRLine(text: $0.string, box: observation.boundingBox) }
            }
        }.value
    }
}
