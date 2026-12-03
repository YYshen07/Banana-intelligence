import Foundation

/// OCR in a fresh process: `Banana --ocr <image> [--source <language>]` prints the recognized lines as JSON.
///
/// On macOS 27 Vision's accurate model can break for the rest of a long-running process: every request then
/// fails within milliseconds with `CRImageReaderError` (E5RT "create_precompiled_compute_operation", code 13).
/// A new process of the same binary is unaffected and reuses the on-disk Neural Engine cache, so it answers in
/// a fraction of a second.
public enum OCRChildProcess {
    public static let flag = "--ocr"
    static let sourceFlag = "--source"
    public static let defaultTimeout: Duration = .seconds(20)

    public enum Failure: Error, Equatable {
        case badArguments
        case timedOut
        case failed(status: Int32, message: String)
    }

    struct Request: Equatable {
        let file: URL
        let source: Language?
    }

    public static func isInvocation(_ arguments: [String]) -> Bool {
        arguments.dropFirst().first == flag
    }

    static func arguments(for request: Request) -> [String] {
        [flag, request.file.path] + (request.source.map { [sourceFlag, $0.rawValue] } ?? [])
    }

    static func request(from arguments: [String]) throws -> Request {
        let rest = Array(arguments.dropFirst())
        guard rest.count >= 2, rest[0] == flag else { throw Failure.badArguments }
        var source: Language?
        if rest.count == 4, rest[2] == sourceFlag {
            guard let language = Language(rawValue: rest[3]) else { throw Failure.badArguments }
            source = language
        } else if rest.count != 2 {
            throw Failure.badArguments
        }
        return Request(file: URL(fileURLWithPath: rest[1]), source: source)
    }

    /// Child side: recognize, print JSON lines (exit 0) or an error message (exit 1).
    public static func runChild(_ arguments: [String]) -> Never {
        Task.detached {
            do {
                let request = try request(from: arguments)
                let lines = try await TextRecognizer(source: request.source).lines(imageAt: request.file)
                FileHandle.standardOutput.write(try JSONEncoder().encode(lines))
                exit(0)
            } catch {
                FileHandle.standardOutput.write(Data(String(describing: error).utf8))
                exit(1)
            }
        }
        dispatchMain()
    }

    /// Parent side: runs `executable --ocr …` and decodes its lines.
    public static func recognize(
        imageAt file: URL, source: Language?, executable: URL, timeout: Duration = defaultTimeout
    ) async throws -> [OCRLine] {
        let output = try await run(executable, arguments: arguments(for: Request(file: file, source: source)), timeout: timeout)
        return try JSONDecoder().decode([OCRLine].self, from: output)
    }

    /// Runs a process to completion and returns its stdout; kills it after `timeout`.
    static func run(_ executable: URL, arguments: [String], timeout: Duration) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = executable
            process.arguments = arguments
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            try process.run()
            let watchdog = Watchdog(process)
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout.seconds, execute: watchdog.item)
            let output = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            watchdog.item.cancel()
            if watchdog.fired { throw Failure.timedOut }
            guard process.terminationReason == .exit, process.terminationStatus == 0 else {
                throw Failure.failed(status: process.terminationStatus, message: String(decoding: output.prefix(500), as: UTF8.self))
            }
            return output
        }.value
    }

    /// Terminates the child when the deadline passes and remembers that it did.
    private final class Watchdog: @unchecked Sendable {
        private let lock = NSLock()
        private var didFire = false
        private(set) var item: DispatchWorkItem!

        init(_ process: Process) {
            nonisolated(unsafe) let process = process
            item = DispatchWorkItem { [unowned self] in
                lock.withLock { didFire = true }
                process.terminate()
            }
        }

        var fired: Bool { lock.withLock { didFire } }
    }
}

extension Duration {
    fileprivate var seconds: Double {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
