import Foundation

/// Lifecycle of the local model as shown in Settings.
public enum ModelState: Equatable, Sendable {
    case notDownloaded
    /// Fraction 0...1.
    case downloading(Double)
    /// On disk, not in memory.
    case downloaded
    case loading
    /// Loaded and warmed up.
    case ready
    case failed(String)

    public var isOnDisk: Bool {
        switch self {
        case .downloaded, .loading, .ready: true
        case .notDownloaded, .downloading, .failed: false
        }
    }
}
