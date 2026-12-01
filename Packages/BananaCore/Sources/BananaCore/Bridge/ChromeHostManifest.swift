import Foundation

/// Chrome Native Messaging host registration for the fixed-ID Banana extension.
public enum ChromeHostManifest {
    /// Chrome only allows lowercase letters, digits, dots and underscores here.
    public static let hostName = "com.yanyu.banana_intelligence"
    /// Derived from the public `key` in `WebExtension/manifest.chrome.json`.
    public static let extensionID = "ijojfbniaiefimkfjpfhboindkangfck"

    public static func manifestData(executablePath: String) throws -> Data {
        let manifest: [String: Any] = [
            "name": hostName,
            "description": "Banana Intelligence translation bridge",
            "path": executablePath,
            "type": "stdio",
            "allowed_origins": ["chrome-extension://\(extensionID)/"],
        ]
        return try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
    }

    public static func manifestURL(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        chromeDirectory(home: home).appendingPathComponent("NativeMessagingHosts/\(hostName).json")
    }

    static func chromeDirectory(home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/Google/Chrome")
    }

    public enum InstallResult: Equatable, Sendable {
        case installed
        case upToDate
        case chromeNotFound
    }

    /// Writes the manifest when Chrome has a profile directory. Rewrites it if the app moved.
    @discardableResult
    public static func install(
        executablePath: String, home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) throws -> InstallResult {
        guard FileManager.default.fileExists(atPath: chromeDirectory(home: home).path) else { return .chromeNotFound }
        let url = manifestURL(home: home)
        let data = try manifestData(executablePath: executablePath)
        if (try? Data(contentsOf: url)) == data { return .upToDate }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return .installed
    }

    public static func isInstalled(
        executablePath: String, home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        guard let data = try? Data(contentsOf: manifestURL(home: home)),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return false }
        return json["path"] as? String == executablePath
    }

    /// Chrome starts the host as `<path> chrome-extension://<id>/`; it cannot pass custom flags.
    public static func isNativeHostInvocation(_ arguments: [String]) -> Bool {
        arguments.dropFirst().contains { $0 == "--native-host" || $0.hasPrefix("chrome-extension://") }
    }

    // MARK: - Guided extension install

    /// Stable folder Chrome loads the unpacked extension from; survives app updates and moves.
    public static func extensionDirectory(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Library/Application Support/BananaIntelligence/ChromeExtension")
    }

    /// Copies the extension bundled with the app to `extensionDirectory`, replacing an older copy.
    @discardableResult
    public static func stageExtension(
        from bundled: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) throws -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: bundled.appendingPathComponent("manifest.json").path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let destination = extensionDirectory(home: home)
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let staging = destination.deletingLastPathComponent().appendingPathComponent("ChromeExtension.new")
        try? fm.removeItem(at: staging)
        try fm.copyItem(at: bundled, to: staging)
        if fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: staging)
        } else {
            try fm.moveItem(at: staging, to: destination)
        }
        return destination
    }

    /// Version of the staged copy, nil when the extension was never staged.
    public static func stagedVersion(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String? {
        version(of: extensionDirectory(home: home))
    }

    public static func version(of directory: URL) -> String? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("manifest.json")),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return json["version"] as? String
    }
}
