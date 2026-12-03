import CoreGraphics
import Foundation
import Testing

@testable import BananaCore

@Suite struct ResilientTextRecognizerTests {
    struct VisionBroke: Error {}

    actor Calls {
        var inProcess = 0, child = 0
        func countInProcess() { inProcess += 1 }
        func countChild() { child += 1 }
    }

    static let file = URL(fileURLWithPath: "/tmp/shot.png")
    static let line = OCRLine(text: "Hello from the child", box: CGRect(x: 0.1, y: 0.5, width: 0.8, height: 0.05))

    @Test func usesTheInProcessRecognizerWhileItWorks() async throws {
        let calls = Calls()
        let recognizer = ResilientTextRecognizer(
            inProcess: { _, _ in await calls.countInProcess(); return [Self.line] },
            childProcess: { _, _ in await calls.countChild(); return [] })
        #expect(try await recognizer.recognize(imageAt: Self.file, source: nil) == "Hello from the child")
        #expect(await calls.child == 0)
        #expect(await !recognizer.usesChildProcess)
    }

    @Test func switchesToTheChildProcessForGoodAfterAVisionFailure() async throws {
        let calls = Calls()
        let recognizer = ResilientTextRecognizer(
            inProcess: { _, _ in await calls.countInProcess(); throw VisionBroke() },
            childProcess: { _, source in
                await calls.countChild()
                #expect(source == .japanese)
                return [Self.line]
            })
        #expect(try await recognizer.recognize(imageAt: Self.file, source: .japanese) == "Hello from the child")
        #expect(try await recognizer.recognize(imageAt: Self.file, source: .japanese) == "Hello from the child")
        #expect(await calls.inProcess == 1)
        #expect(await calls.child == 2)
        #expect(await recognizer.usesChildProcess)
    }

    @Test func unreadableImagesAreNotRetried() async {
        let calls = Calls()
        let recognizer = ResilientTextRecognizer(
            inProcess: { _, _ in throw OCRError.unreadableImage },
            childProcess: { _, _ in await calls.countChild(); return [] })
        await #expect(throws: OCRError.unreadableImage) { try await recognizer.recognize(imageAt: Self.file, source: nil) }
        #expect(await calls.child == 0)
        #expect(await !recognizer.usesChildProcess)
    }

    @Test func reportsAFriendlyErrorWhenBothFail() async {
        let recognizer = ResilientTextRecognizer(
            inProcess: { _, _ in throw VisionBroke() }, childProcess: { _, _ in throw VisionBroke() })
        await #expect(throws: OCRError.recognitionUnavailable) { try await recognizer.recognize(imageAt: Self.file, source: nil) }
        #expect(OCRError.recognitionUnavailable.localizedDescription.contains("重新打开"))
    }
}

@Suite struct OCRChildProcessTests {
    @Test func argumentsRoundTrip() throws {
        let request = OCRChildProcess.Request(file: URL(fileURLWithPath: "/tmp/a b.png"), source: .korean)
        let arguments = ["/Applications/Banana.app/Contents/MacOS/Banana"] + OCRChildProcess.arguments(for: request)
        #expect(OCRChildProcess.isInvocation(arguments))
        #expect(try OCRChildProcess.request(from: arguments) == request)
        let auto = OCRChildProcess.Request(file: URL(fileURLWithPath: "/tmp/a.png"), source: nil)
        #expect(try OCRChildProcess.request(from: ["Banana"] + OCRChildProcess.arguments(for: auto)) == auto)
    }

    @Test func otherInvocationsAreNotOCR() {
        #expect(!OCRChildProcess.isInvocation(["Banana"]))
        #expect(!OCRChildProcess.isInvocation(["Banana", "chrome-extension://abc/"]))
        #expect(throws: OCRChildProcess.Failure.badArguments) { try OCRChildProcess.request(from: ["Banana", "--ocr"]) }
        #expect(throws: OCRChildProcess.Failure.badArguments) {
            try OCRChildProcess.request(from: ["Banana", "--ocr", "/tmp/a.png", "--source", "klingon"])
        }
    }

    @Test func linesSurviveTheJSONWireFormat() throws {
        let lines = [OCRLine(text: "今天天气真好", box: CGRect(x: 0.125, y: 0.5, width: 0.75, height: 0.0625))]
        #expect(try JSONDecoder().decode([OCRLine].self, from: JSONEncoder().encode(lines)) == lines)
    }

    static let shell = URL(fileURLWithPath: "/bin/sh")

    @Test func runReturnsStdout() async throws {
        let output = try await OCRChildProcess.run(Self.shell, arguments: ["-c", "printf '[]'"], timeout: .seconds(5))
        #expect(String(decoding: output, as: UTF8.self) == "[]")
    }

    @Test func runReportsFailures() async {
        await #expect(throws: OCRChildProcess.Failure.failed(status: 3, message: "nope")) {
            try await OCRChildProcess.run(Self.shell, arguments: ["-c", "printf nope; exit 3"], timeout: .seconds(5))
        }
    }

    @Test func runKillsAHungChild() async {
        let started = ContinuousClock.now
        await #expect(throws: OCRChildProcess.Failure.timedOut) {
            try await OCRChildProcess.run(Self.shell, arguments: ["-c", "exec sleep 30"], timeout: .milliseconds(300))
        }
        #expect(ContinuousClock.now - started < .seconds(5))
    }
}
