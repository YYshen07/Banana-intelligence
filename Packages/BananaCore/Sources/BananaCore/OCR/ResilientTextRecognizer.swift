import Foundation
import os

/// Screenshot OCR that survives Vision breaking inside this process (see `OCRChildProcess`).
///
/// Recognizes in process first. On the first failure it switches to a fresh child process for this request and
/// every later one: once broken, Vision does not recover until the process restarts.
public actor ResilientTextRecognizer {
    public typealias Recognize = @Sendable (URL, Language?) async throws -> [OCRLine]

    public static let shared = ResilientTextRecognizer()

    private let inProcess: Recognize
    private let childProcess: Recognize
    private let logger = Logger(subsystem: BananaInfo.bundleIdentifier, category: "OCR")
    public private(set) var usesChildProcess = false

    public init(
        inProcess: @escaping Recognize = { try await TextRecognizer(source: $1).lines(imageAt: $0) },
        childProcess: @escaping Recognize = ResilientTextRecognizer.ownExecutable
    ) {
        self.inProcess = inProcess
        self.childProcess = childProcess
    }

    public func recognize(imageAt url: URL, source: Language?) async throws -> String {
        ParagraphMerger.merge(try await lines(imageAt: url, source: source))
    }

    func lines(imageAt url: URL, source: Language?) async throws -> [OCRLine] {
        if !usesChildProcess {
            do {
                return try await inProcess(url, source)
            } catch OCRError.unreadableImage {
                throw OCRError.unreadableImage
            } catch {
                logger.error("In-process OCR failed, switching to a child process: \(String(describing: error), privacy: .public)")
                usesChildProcess = true
            }
        }
        do {
            return try await childProcess(url, source)
        } catch {
            logger.error("Child-process OCR failed: \(String(describing: error), privacy: .public)")
            throw OCRError.recognitionUnavailable
        }
    }

    /// Runs this app's own binary in `--ocr` mode.
    public static let ownExecutable: Recognize = { url, source in
        guard let executable = Bundle.main.executableURL else { throw OCRError.recognitionUnavailable }
        return try await OCRChildProcess.recognize(imageAt: url, source: source, executable: executable)
    }
}
