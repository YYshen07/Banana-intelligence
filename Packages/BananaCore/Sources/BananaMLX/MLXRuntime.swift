import Foundation
import MLX

public enum MLXRuntime {
    /// Name of the SwiftPM resource bundle that carries the Metal shader library.
    public static let metalBundleName = "mlx-swift_Cmlx.bundle"

    public static var isMetalBundlePresent: Bool {
        let candidates = [Bundle.main.resourceURL, Bundle.main.bundleURL]
        return candidates.compactMap { $0?.appendingPathComponent(metalBundleName) }
            .contains { FileManager.default.fileExists(atPath: $0.path) }
    }
}
