import BananaCore
import Foundation
import HuggingFace
import MLX
import MLXFoundationModels
import MLXHuggingFace
import MLXLLM
import MLXLMCommon
import Tokenizers
import os

/// Local translation engine backed by an MLX model from the Hugging Face hub cache.
public actor MLXEngine: TranslationEngine {
    public static let defaultIdleEvictionDelay: Duration = .seconds(60)

    public nonisolated let descriptor: BananaCore.ModelDescriptor
    private nonisolated let locator: HFCacheLocator
    private let logger = Logger(subsystem: BananaInfo.bundleIdentifier, category: "MLXEngine")

    private var model: MLXLanguageModel?
    private var keepResident: Bool
    private let idleEvictionDelay: Duration
    private var activeRequests = 0
    private var idleTask: Task<Void, Never>?
    private var downloadTask: Task<Void, Error>?
    private var observer: (@Sendable (ModelState) -> Void)?
    public private(set) var state: ModelState {
        didSet { if state != oldValue { observer?(state) } }
    }

    public init(
        descriptor: BananaCore.ModelDescriptor = ModelCatalog.builtIn.defaultModel,
        locator: HFCacheLocator = HFCacheLocator(), keepResident: Bool = true,
        idleEvictionDelay: Duration = MLXEngine.defaultIdleEvictionDelay
    ) {
        self.idleEvictionDelay = idleEvictionDelay
        self.descriptor = descriptor
        self.locator = locator
        self.keepResident = keepResident
        self.state = locator.isDownloaded(repo: descriptor.repo) ? .downloaded : .notDownloaded
    }

    public func observeState(_ observer: @escaping @Sendable (ModelState) -> Void) {
        self.observer = observer
        observer(state)
    }

    // MARK: - TranslationEngine

    public nonisolated var isAvailable: Bool {
        get async { locator.isDownloaded(repo: descriptor.repo) }
    }

    public nonisolated func translate(_ request: TranslationRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await self.generate(request) { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func translateBatch(
        _ texts: [String], source: Language?, target: Language, style: TranslationStyle
    ) async throws -> [String] {
        var results: [String] = []
        for text in texts {
            try Task.checkCancellation()
            var output = ""
            try await generate(TranslationRequest(text: text, source: source, target: target, style: style)) {
                output += $0
            }
            results.append(output.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return results
    }

    // MARK: - Lifecycle

    /// Applies the "keep in memory" switch: on = load now and stay; off = evict once idle.
    public func setKeepResident(_ value: Bool) async {
        keepResident = value
        if value {
            idleTask?.cancel()
            try? await prepare()
        } else {
            scheduleIdleEviction()
        }
    }

    /// Loads weights and runs a one-token warmup so the first real request is fast.
    public func prepare() async throws {
        guard state != .ready else { return }
        let container = try await loadContainer()
        let input = try await container.prepare(input: UserInput(chat: [.user("Hi")]))
        for await _ in try await container.generate(input: input, parameters: GenerateParameters(maxTokens: 1)) {}
        state = .ready
    }

    /// Releases the weights from memory. The files stay on disk.
    public func evict() async {
        idleTask?.cancel()
        await model?.evict()
        model = nil
        MLX.Memory.clearCache()
        if state == .ready || state == .loading { state = .downloaded }
    }

    /// Downloads the model into the shared Hugging Face cache; reports progress through `state`.
    public func download(from source: DownloadSource) async throws {
        if let downloadTask { return try await downloadTask.value }
        guard !locator.isDownloaded(repo: descriptor.repo) else {
            state = state == .ready ? .ready : .downloaded
            return
        }
        state = .downloading(0)
        let repo = descriptor.repo
        let hubDirectory = locator.hubDirectory
        let report: @Sendable (Double) -> Void = { [weak self] fraction in
            Task { await self?.reportDownload(fraction) }
        }
        let task = Task {
            _ = try await Self.fetchSnapshot(
                repo: repo, source: source, hubDirectory: hubDirectory, patterns: Self.downloadPatterns,
                progress: report)
        }
        downloadTask = task
        defer { downloadTask = nil }
        do {
            try await task.value
            guard locator.isDownloaded(repo: descriptor.repo) else {
                throw TranslationError.engineUnavailable("模型下载不完整，请重试")
            }
            state = .downloaded
        } catch {
            state = error is CancellationError ? .notDownloaded : .failed(error.localizedDescription)
            throw error
        }
    }

    public func cancelDownload() {
        downloadTask?.cancel()
    }

    /// Evicts the model and removes it from the Hugging Face cache.
    public func deleteCache() async throws {
        downloadTask?.cancel()
        await evict()
        try locator.delete(repo: descriptor.repo)
        state = .notDownloaded
    }

    public nonisolated func diskUsage() -> Int64 { locator.diskUsage(repo: descriptor.repo) }

    /// Bytes of MLX memory currently in use (weights + cache).
    public nonisolated func memoryInUse() -> Int { MLX.Memory.activeMemory + MLX.Memory.cacheMemory }

    // MARK: - Internals

    static let downloadPatterns = ["*.json", "*.safetensors", "*.jinja", "*.txt", "*.model"]

    /// Downloads matching files of a repo from the chosen endpoint into a Python-compatible hub cache.
    static func fetchSnapshot(
        repo: String, source: DownloadSource, hubDirectory: URL, patterns: [String],
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        guard let repoID = Repo.ID(rawValue: repo) else {
            throw TranslationError.invalidConfiguration("Invalid repo id: \(repo)")
        }
        let hub = HubClient(
            host: source.endpoint, userAgent: "BananaIntelligence/1.0",
            cache: HubCache(cacheDirectory: hubDirectory))
        return try await hub.downloadSnapshot(
            of: repoID, matching: patterns, progressHandler: { progress($0.fractionCompleted) })
    }

    private func reportDownload(_ fraction: Double) {
        if case .downloading(let current) = state, fraction > current { state = .downloading(min(fraction, 1)) }
    }

    private func loadContainer() async throws -> ModelContainer {
        guard let directory = locator.snapshotDirectory(repo: descriptor.repo) else {
            state = .notDownloaded
            throw TranslationError.engineUnavailable("本地模型尚未下载，请在设置中下载")
        }
        if model == nil {
            let configuration = ModelConfiguration(
                directory: directory, extraEOSTokens: Set(descriptor.extraEOSTokens))
            model = MLXLanguageModel(
                configuration: configuration, capabilities: [],
                weightsLocation: { _ in directory },
                load: { configuration, progress in
                    try await loadModelContainer(
                        from: #hubDownloader(), using: #huggingFaceTokenizerLoader(),
                        configuration: configuration, progress: progress)
                })
        }
        if state != .ready { state = .loading }
        do {
            return try await model!.loadContainer()
        } catch {
            model = nil
            state = .failed(error.localizedDescription)
            throw error
        }
    }

    private func generate(_ request: TranslationRequest, onDelta: (String) -> Void) async throws {
        let text = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw TranslationError.emptyInput }
        idleTask?.cancel()
        activeRequests += 1
        defer {
            activeRequests -= 1
            scheduleIdleEviction()
        }
        if state != .ready { try await prepare() }
        let container = try await loadContainer()
        let prompt = Self.prompt(for: request, text: text, family: descriptor.promptFamily)
        let input = try await container.prepare(input: UserInput(chat: prompt))
        let stream = try await container.generate(input: input, parameters: parameters(for: text))
        var started = false
        for await event in stream {
            try Task.checkCancellation()
            guard case .chunk(var chunk) = event else { continue }
            if !started {
                chunk = String(chunk.drop(while: \.isWhitespace))
                if chunk.isEmpty { continue }
                started = true
            }
            onDelta(chunk)
        }
        try Task.checkCancellation()
    }

    static func prompt(for request: TranslationRequest, text: String, family: PromptFamily) -> [Chat.Message] {
        switch family {
        case .hyMT2:
            return [
                .user(PromptBuilder.hyMT2Prompt(
                    text: text, source: request.source, target: request.target, style: request.style))
            ]
        case .chat:
            return PromptBuilder.chatMessages(text: text, target: request.target, style: request.style).map {
                $0.role == "system" ? .system($0.content) : .user($0.content)
            }
        }
    }

    private func parameters(for text: String) -> GenerateParameters {
        let sampling = descriptor.sampling
        return GenerateParameters(
            maxTokens: min(4096, 128 + text.utf8.count * 2),
            temperature: sampling.temperature, topP: sampling.topP, topK: sampling.topK,
            repetitionPenalty: sampling.repetitionPenalty)
    }

    private func scheduleIdleEviction() {
        idleTask?.cancel()
        guard !keepResident, activeRequests == 0, model != nil else { return }
        idleTask = Task { [weak self, idleEvictionDelay] in
            try? await Task.sleep(for: idleEvictionDelay)
            guard !Task.isCancelled else { return }
            await self?.evictIfIdle()
        }
    }

    private func evictIfIdle() async {
        guard !keepResident, activeRequests == 0 else { return }
        logger.info("Evicting idle model")
        await evict()
    }
}
