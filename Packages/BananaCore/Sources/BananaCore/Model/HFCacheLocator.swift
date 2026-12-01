import Foundation

/// Finds models in the standard Hugging Face hub cache so weights downloaded by other tools are reused.
public struct HFCacheLocator: Sendable {
    public let hubDirectory: URL

    public init(hubDirectory: URL = HFCacheLocator.defaultHubDirectory()) {
        self.hubDirectory = hubDirectory
    }

    /// Same resolution order as the Python client: HF_HUB_CACHE, HF_HOME/hub, ~/.cache/huggingface/hub.
    public static func defaultHubDirectory(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        if let cache = environment["HF_HUB_CACHE"], !cache.isEmpty {
            return URL(fileURLWithPath: (cache as NSString).expandingTildeInPath)
        }
        if let hfHome = environment["HF_HOME"], !hfHome.isEmpty {
            return URL(fileURLWithPath: (hfHome as NSString).expandingTildeInPath).appendingPathComponent("hub")
        }
        return home.appendingPathComponent(".cache/huggingface/hub")
    }

    public func repoDirectory(repo: String) -> URL {
        hubDirectory.appendingPathComponent("models--" + repo.replacingOccurrences(of: "/", with: "--"))
    }

    /// A complete snapshot directory for the repo, or nil if the model is absent or partially downloaded.
    public func snapshotDirectory(repo: String, revision: String = "main") -> URL? {
        let repoDir = repoDirectory(repo: repo)
        let snapshots = repoDir.appendingPathComponent("snapshots")
        var candidates: [URL] = []
        let ref = repoDir.appendingPathComponent("refs").appendingPathComponent(revision)
        if let commit = try? String(contentsOf: ref, encoding: .utf8) {
            candidates.append(snapshots.appendingPathComponent(commit.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        let others = (try? FileManager.default.contentsOfDirectory(at: snapshots, includingPropertiesForKeys: nil)) ?? []
        candidates += others.sorted { $0.path < $1.path }
        return candidates.first(where: Self.isCompleteSnapshot)
    }

    public func isDownloaded(repo: String) -> Bool { snapshotDirectory(repo: repo) != nil }

    /// Requires config, tokenizer and at least one fully materialized weight file.
    static func isCompleteSnapshot(_ directory: URL) -> Bool {
        let fm = FileManager.default
        func exists(_ name: String) -> Bool {
            // fileExists follows symlinks, so dangling blob links count as missing.
            fm.fileExists(atPath: directory.appendingPathComponent(name).path)
        }
        guard exists("config.json"), exists("tokenizer.json") else { return false }
        let names = (try? fm.contentsOfDirectory(atPath: directory.path)) ?? []
        let weights = names.filter { $0.hasSuffix(".safetensors") }
        return !weights.isEmpty && weights.allSatisfy(exists)
    }

    /// Bytes used by the repo's blobs. Newer hub layouts symlink repo blobs into a shared store.
    public func diskUsage(repo: String) -> Int64 {
        blobFiles(in: repoDirectory(repo: repo)).reduce(0) { total, url in
            total + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
    }

    /// Removes the repo directory and any shared-store blobs that no other cached repo references.
    public func delete(repo: String) throws {
        let fm = FileManager.default
        let repoDir = repoDirectory(repo: repo)
        guard fm.fileExists(atPath: repoDir.path) else { return }
        let sharedRoot = hubDirectory.appendingPathComponent("blobs").resolvingSymlinksInPath().path + "/"
        let mine = Set(blobFiles(in: repoDir).map(\.path).filter { $0.hasPrefix(sharedRoot) })
        var others = Set<String>()
        if !mine.isEmpty {
            let siblings = (try? fm.contentsOfDirectory(at: hubDirectory, includingPropertiesForKeys: nil)) ?? []
            for sibling in siblings where sibling.lastPathComponent.contains("--")
                && sibling.lastPathComponent != repoDir.lastPathComponent
            {
                others.formUnion(blobFiles(in: sibling).map(\.path))
            }
        }
        try fm.removeItem(at: repoDir)
        for path in mine.subtracting(others) { try? fm.removeItem(atPath: path) }
    }

    /// Fully resolved files behind `<repo>/blobs/*`.
    private func blobFiles(in repoDir: URL) -> [URL] {
        let blobs = repoDir.appendingPathComponent("blobs")
        let entries = (try? FileManager.default.contentsOfDirectory(at: blobs, includingPropertiesForKeys: nil)) ?? []
        return entries.map { $0.resolvingSymlinksInPath() }.filter {
            (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
        }
    }
}
