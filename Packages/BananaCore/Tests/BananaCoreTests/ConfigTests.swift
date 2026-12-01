import Foundation
import Testing

@testable import BananaCore

@Suite struct ConfigTests {
    /// Runs `body` with a throwaway defaults domain and removes it afterwards.
    func withDefaults(_ body: (UserDefaults) throws -> Void) rethrows {
        let name = "banana-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer {
            defaults.removePersistentDomain(forName: name)
            defaults.synchronize()
            try? FileManager.default.removeItem(atPath: NSHomeDirectory() + "/Library/Preferences/\(name).plist")
        }
        try body(defaults)
    }

    @Test func defaultsMatchDecisions() {
        let settings = AppSettings()
        #expect(settings.sourceLanguage == nil)
        #expect(settings.style == .standard)
        #expect(settings.model.repo == "mlx-community/Hy-MT2-1.8B-4bit")
        #expect(settings.downloadSource == .huggingFace)
        #expect(settings.keepModelResident)
        #expect(settings.selectionHotkey.displayString == "⌥D")
        #expect(settings.screenshotHotkey.displayString == "⌥S")
        #expect(settings.screenshotAutoCopy == .off)
    }

    @Test func screenshotAutoCopyDecodesTolerantly() throws {
        var settings = AppSettings()
        settings.screenshotAutoCopy = .recognized
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(AppSettings.self, from: data).screenshotAutoCopy == .recognized)
        let unknown = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"screenshotAutoCopy":"everything"}"#.utf8))
        #expect(unknown.screenshotAutoCopy == .off)
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).screenshotAutoCopy == .off)
    }

    @Test func storeRoundTripsAndReloads() {
        withDefaults(storeRoundTrip)
    }

    func storeRoundTrip(_ defaults: UserDefaults) {
        let store = SettingsStore(defaults: defaults)
        var settings = store.settings
        settings.sourceLanguage = .japanese
        settings.style = .academic
        settings.cloudThreshold = 3000
        settings.keepModelResident = false
        settings.downloadSource = .mirror
        settings.openAIBaseURL = "https://api.deepseek.com"
        settings.selectionHotkey = Hotkey(keyCode: 14, modifiers: [.command, .shift])
        store.settings = settings

        #expect(SettingsStore(defaults: defaults).settings == settings)
        let other = SettingsStore(defaults: defaults)
        settings.cloudThreshold = 800
        store.settings = settings
        #expect(other.settings.cloudThreshold == 3000)
        other.reload()
        #expect(other.settings.cloudThreshold == 800)
    }

    @Test func decodingIsTolerant() throws {
        let json = #"{"cloudThreshold": 5, "modelID": "gone", "style": "nonsense", "futureKey": 1}"#
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(settings.cloudThreshold == AppSettings.thresholdRange.lowerBound)
        #expect(settings.modelID == ModelCatalog.builtIn.defaultModel.id)
        #expect(settings.style == .standard)
    }

    @Test func settingsNeverContainTheAPIKey() throws {
        let data = try JSONEncoder().encode(AppSettings())
        let keys = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any]).keys
        #expect(!keys.contains { $0.lowercased().contains("key") && !$0.lowercased().contains("hotkey") })
    }

    @Test func hotkeyDisplayAndValidation() {
        #expect(Hotkey(keyCode: 14, modifiers: [.command, .shift, .control, .option]).displayString == "⌃⌥⇧⌘E")
        #expect(Hotkey(keyCode: 2, modifiers: .option).isValid)
        #expect(!Hotkey(keyCode: 2, modifiers: []).isValid)
        #expect(!Hotkey(keyCode: 2, modifiers: .shift).isValid)
        #expect(!Hotkey(keyCode: 999, modifiers: .command).isValid)
    }

    @Test func catalogShipsOnlyHyMT2() {
        let catalog = ModelCatalog.builtIn
        #expect(catalog.models.map(\.repo) == ["mlx-community/Hy-MT2-1.8B-4bit"])
        #expect(catalog.defaultModel.promptFamily == .hyMT2)
        #expect(catalog.defaultModel.sampling == SamplingParameters(temperature: 0.7, topP: 0.6, topK: 20, repetitionPenalty: 1.05))
    }

    @Test func catalogIsDataDriven() throws {
        let json = """
            {"schema_version": 1, "models": [
              {"id": "a", "display_name": "A", "repo": "org/a", "size_bytes": 1, "prompt_family": "chat",
               "sampling": {"temperature": 0, "top_p": 1, "top_k": 0, "repetition_penalty": 1},
               "extra_eos_tokens": ["<end_of_turn>"]}]}
            """
        let catalog = try JSONDecoder().decode(ModelCatalog.self, from: Data(json.utf8))
        #expect(catalog.model(id: "a")?.extraEOSTokens == ["<end_of_turn>"])
        #expect(catalog.model(id: "missing") == nil)
    }

    @Test func downloadSourcesAreExactlyTwo() {
        #expect(DownloadSource.allCases.map(\.endpoint.absoluteString) == ["https://huggingface.co", "https://hf-mirror.com"])
    }

    @Test func keychainRoundTrip() throws {
        let store = KeychainStore(service: "com.yanyu.banana-intelligence.tests", account: UUID().uuidString)
        #expect(store.read() == nil)
        do {
            try store.write("secret-1")
        } catch let error as KeychainError where [-60008, -25308].contains(error.status) {
            // Login keychain is locked (e.g. screen locked on a headless run): nothing to verify.
            print("keychain locked, skipping round trip (\(error.status))")
            return
        }
        #expect(store.read() == "secret-1")
        try store.write("secret-2")
        #expect(store.read() == "secret-2")
        try store.write(nil)
        #expect(store.read() == nil)
    }
}

@Suite struct HFCacheLocatorTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("banana-hf-\(UUID().uuidString)")
    let repo = "mlx-community/Fake-Model"

    func makeSnapshot(commit: String = "abc123", files: [String], danglingWeights: Bool = false) throws -> HFCacheLocator {
        let fm = FileManager.default
        let repoDir = root.appendingPathComponent("models--mlx-community--Fake-Model")
        let snapshot = repoDir.appendingPathComponent("snapshots/\(commit)")
        let blobs = repoDir.appendingPathComponent("blobs")
        try fm.createDirectory(at: snapshot, withIntermediateDirectories: true)
        try fm.createDirectory(at: blobs, withIntermediateDirectories: true)
        try fm.createDirectory(at: repoDir.appendingPathComponent("refs"), withIntermediateDirectories: true)
        try commit.write(to: repoDir.appendingPathComponent("refs/main"), atomically: true, encoding: .utf8)
        for file in files {
            let blob = blobs.appendingPathComponent("blob-\(file)")
            if !(danglingWeights && file.hasSuffix(".safetensors")) {
                try Data(repeating: 1, count: 100).write(to: blob)
            }
            try fm.createSymbolicLink(at: snapshot.appendingPathComponent(file), withDestinationURL: blob)
        }
        return HFCacheLocator(hubDirectory: root)
    }

    @Test func findsCompleteSnapshotThroughSymlinks() throws {
        let locator = try makeSnapshot(files: ["config.json", "tokenizer.json", "model.safetensors"])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(locator.isDownloaded(repo: repo))
        #expect(locator.snapshotDirectory(repo: repo)?.lastPathComponent == "abc123")
        #expect(locator.diskUsage(repo: repo) >= 300)
    }

    @Test func partialDownloadsAreNotReused() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(try makeSnapshot(files: ["config.json", "tokenizer.json"]).isDownloaded(repo: repo) == false)
        try FileManager.default.removeItem(at: root)
        let dangling = try makeSnapshot(files: ["config.json", "tokenizer.json", "model.safetensors"], danglingWeights: true)
        #expect(dangling.isDownloaded(repo: repo) == false)
    }

    @Test func deleteRemovesTheRepo() throws {
        let locator = try makeSnapshot(files: ["config.json", "tokenizer.json", "model.safetensors"])
        defer { try? FileManager.default.removeItem(at: root) }
        try locator.delete(repo: repo)
        #expect(locator.isDownloaded(repo: repo) == false)
        #expect(!FileManager.default.fileExists(atPath: locator.repoDirectory(repo: repo).path))
        try locator.delete(repo: repo)
    }

    @Test func sharedBlobStoreIsCountedAndCleanedUnlessStillReferenced() throws {
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let locator = try makeSnapshot(files: ["config.json", "tokenizer.json"])
        let shared = root.appendingPathComponent("blobs/ab")
        try fm.createDirectory(at: shared, withIntermediateDirectories: true)
        let own = shared.appendingPathComponent("own-weights"), common = shared.appendingPathComponent("common-weights")
        try Data(repeating: 2, count: 5000).write(to: own)
        try Data(repeating: 3, count: 7000).write(to: common)
        let repoDir = locator.repoDirectory(repo: repo)
        try fm.createSymbolicLink(at: repoDir.appendingPathComponent("blobs/w1"), withDestinationURL: own)
        try fm.createSymbolicLink(at: repoDir.appendingPathComponent("blobs/w2"), withDestinationURL: common)
        try fm.createSymbolicLink(
            at: repoDir.appendingPathComponent("snapshots/abc123/model.safetensors"),
            withDestinationURL: repoDir.appendingPathComponent("blobs/w1"))
        let otherBlobs = root.appendingPathComponent("models--org--other/blobs")
        try fm.createDirectory(at: otherBlobs, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: otherBlobs.appendingPathComponent("w"), withDestinationURL: common)

        #expect(locator.isDownloaded(repo: repo))
        #expect(locator.diskUsage(repo: repo) == 200 + 5000 + 7000)
        try locator.delete(repo: repo)
        #expect(!fm.fileExists(atPath: own.path))
        #expect(fm.fileExists(atPath: common.path))
        #expect(fm.fileExists(atPath: otherBlobs.path))
    }

    @Test func cacheDirectoryResolutionOrder() {
        let home = URL(fileURLWithPath: "/Users/tester")
        #expect(HFCacheLocator.defaultHubDirectory(environment: [:], home: home).path == "/Users/tester/.cache/huggingface/hub")
        #expect(HFCacheLocator.defaultHubDirectory(environment: ["HF_HOME": "/data/hf"], home: home).path == "/data/hf/hub")
        #expect(HFCacheLocator.defaultHubDirectory(environment: ["HF_HOME": "/data/hf", "HF_HUB_CACHE": "/data/cache"], home: home).path == "/data/cache")
    }
}

@Suite struct AppearanceAndPlannerTests {
    @Test func defaultAppearanceIsPlainSystemGlass() {
        let style = AppSettings().appearance.style
        #expect(style == PopupStyle(material: .regular, scheme: .system, tintHex: nil))
        #expect(PopupPreset.all.first?.id == PopupPreset.defaultID)
    }

    @Test func presetsAreUniqueAndWellFormed() {
        #expect(Set(PopupPreset.all.map(\.id)).count == PopupPreset.all.count)
        #expect(PopupPreset.all.count >= 5)
        for preset in PopupPreset.all where preset.style.tintHex != nil {
            #expect(preset.style.tintRGB != nil, "bad hex in \(preset.id)")
            #expect((0...1).contains(preset.style.tintOpacity))
            if let end = preset.style.gradientHex { #expect(PopupStyle.rgb(fromHex: end) != nil, "bad gradient in \(preset.id)") }
        }
        // Most tinted presets are gradients; a few stay uniform.
        let tinted = PopupPreset.all.filter { $0.style.tintHex != nil }
        let gradients = tinted.filter { $0.style.gradientHex != nil }
        #expect(gradients.count > tinted.count / 2)
        #expect(gradients.count < tinted.count)
        #expect(PopupPreset.all.filter { $0.style.tintHex == nil }.allSatisfy { $0.style.gradientHex == nil })
        #expect(PopupAppearance.palette.allSatisfy { PopupStyle.rgb(fromHex: $0) != nil })
    }

    @Test func customAndUnknownPresets() {
        var appearance = PopupAppearance(presetID: PopupPreset.customID)
        appearance.custom = PopupStyle(material: .clear, scheme: .dark, tintHex: "#FF0000", tintOpacity: 0.4)
        #expect(appearance.style == appearance.custom)
        #expect(PopupAppearance(presetID: "removed-preset").style == PopupPreset.all[0].style)
    }

    @Test func stylesSavedBeforeGradientsStillDecode() throws {
        let old = ##"{"material":"regular","scheme":"dark","tintHex":"#0A84FF","tintOpacity":0.35}"##
        let style = try JSONDecoder().decode(PopupStyle.self, from: Data(old.utf8))
        #expect(style.gradientHex == nil)
        #expect(style.tintHex == "#0A84FF")
    }

    @Test func textureIsDeterministicPerSeedAndVariesAcrossSeeds() {
        #expect(PopupTexture(seed: 42) == PopupTexture(seed: 42))
        let distinct = Set((0..<50).map { PopupTexture(seed: $0).mixes.map { Int($0 * 1000) } })
        #expect(distinct.count == 50)
    }

    @Test func textureStaysGentle() {
        for seed in 0..<200 as Range<UInt64> {
            let texture = PopupTexture(seed: seed)
            #expect(texture.points.count == 9 && texture.mixes.count == 9)
            #expect(texture.mixes.allSatisfy { (0...1).contains($0) })
            // Corners pinned, edges stay on their edge, the center only drifts a little.
            #expect(texture.points[0] == .init(x: 0, y: 0) && texture.points[8] == .init(x: 1, y: 1))
            #expect(texture.points[2] == .init(x: 1, y: 0) && texture.points[6] == .init(x: 0, y: 1))
            #expect(texture.points[1].y == 0 && texture.points[7].y == 1)
            #expect(texture.points[3].x == 0 && texture.points[5].x == 1)
            #expect(abs(texture.points[4].x - 0.5) <= 0.16 && abs(texture.points[4].y - 0.5) <= 0.16)
            // A flow, not noise: both tints are clearly present somewhere.
            #expect(texture.mixes.max()! - texture.mixes.min()! > 0.35)
        }
    }

    @Test func hexRoundTrip() {
        let rgb = PopupStyle.rgb(fromHex: "#0A84FF")
        #expect(rgb?.red == 10.0 / 255 && rgb?.green == 132.0 / 255 && rgb?.blue == 1)
        #expect(PopupStyle.hex(red: 10.0 / 255, green: 132.0 / 255, blue: 1) == "#0A84FF")
        #expect(PopupStyle.rgb(fromHex: "nope") == nil)
        #expect(PopupStyle.rgb(fromHex: "#12345") == nil)
    }

    @Test func plannerAppliesTheLanguageRules() throws {
        let planner = TranslationPlanner()
        var settings = AppSettings()
        settings.style = .technical
        let english = try planner.request(for: "  Hello world, this is a test.\n", settings: settings)
        #expect(english == TranslationRequest(text: "Hello world, this is a test.", source: .english, target: .simplifiedChinese, style: .technical))
        #expect(try planner.request(for: "机器学习很有趣", settings: settings).target == .english)
        settings.sourceLanguage = .simplifiedChinese
        #expect(try planner.request(for: "OK", settings: settings).target == .english)
        #expect(throws: TranslationError.emptyInput) { _ = try planner.request(for: " \n ", settings: settings) }
    }

    @Test func fixedTargetLanguage() throws {
        let planner = TranslationPlanner()
        var settings = AppSettings()
        #expect(settings.targetLanguage == nil)
        settings.targetLanguage = .japanese
        #expect(try planner.request(for: "Hello world, this is a test.", settings: settings).target == .japanese)
        #expect(try planner.request(for: "机器学习很有趣", settings: settings).target == .japanese)
        // Already Japanese: fall back to the automatic rule instead of translating into itself.
        #expect(try planner.request(for: "今日はとても良い天気ですね。", settings: settings).target == .simplifiedChinese)
        settings.targetLanguage = .english
        #expect(try planner.request(for: "Hello world, this is a test.", settings: settings).target == .simplifiedChinese)
        #expect(LanguageRules.target(for: .english, preferred: nil) == .simplifiedChinese)

        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(AppSettings.self, from: data).targetLanguage == .english)
    }
}
