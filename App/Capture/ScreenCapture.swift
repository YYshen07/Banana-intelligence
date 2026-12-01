import AppKit

struct ScreenCaptureResult {
    let file: URL
    /// Where the popup should appear: the pointer position when the drag ended.
    let anchor: CGRect
}

enum ScreenCaptureError: Error, LocalizedError {
    case permissionDenied
    case failed(Int32)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            "需要「屏幕录制」权限才能截图翻译。请在 系统设置 → 隐私与安全性 → 录屏与系统录音 中允许后重试。"
        case .failed(let status): "截图失败（screencapture 退出码 \(status)）"
        }
    }
}

/// Region capture with the system tool: native crosshair UI, no custom overlay.
enum ScreenCapture {
    /// Returns nil when the user cancels with Esc.
    static func captureInteractively() async throws -> ScreenCaptureResult? {
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            throw ScreenCaptureError.permissionDenied
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("banana-\(UUID().uuidString).png")
        let status = try await run("/usr/sbin/screencapture", arguments: ["-i", "-x", file.path])
        guard FileManager.default.fileExists(atPath: file.path) else {
            // No file: the selection was cancelled (status is 1 in that case).
            if status == 0 || status == 1 { return nil }
            throw ScreenCaptureError.failed(status)
        }
        let mouse = NSEvent.mouseLocation
        return ScreenCaptureResult(file: file, anchor: CGRect(x: mouse.x, y: mouse.y - 4, width: 0, height: 4))
    }

    private static func run(_ path: String, arguments: [String]) async throws -> Int32 {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }
    }
}
