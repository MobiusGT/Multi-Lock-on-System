import Foundation
import MultiLockOnSystemKit
import Observation
import Vision

/// Manages pluggable 5-stage engine configurations, macOS Keychain API keys,
/// Pipeline Presets, and non-blocking `Test Engine` diagnostics.
@Observable
final class EngineManager {
    private static let configDefaultsKey = "engines.configuration"
    private static let customSnapshotKey = "engines.lastCustomConfiguration"

    var configuration: EngineConfiguration {
        didSet {
            persistConfiguration()
            onConfigurationChanged?()
        }
    }

    /// Preserves custom per-stage tweaks when toggling away to a named preset and back.
    private var savedCustomConfiguration: EngineConfiguration?

    private(set) var testingStages: Set<PipelineStage> = []
    private(set) var testOutcomes: [PipelineStage: EngineReadinessStatus] = [:]
    private(set) var testMessages: [PipelineStage: String] = [:]
    private(set) var loadedStages: Set<PipelineStage> = []
    private(set) var keyPresence: [APIKeyAccount: Bool] = [:]

    @ObservationIgnored
    var onConfigurationChanged: (() -> Void)?

    @ObservationIgnored
    let secretStore: any SecretStoring

    var activePreset: PipelinePreset {
        EngineRegistry.matchingPreset(for: configuration)
    }

    init(secretStore: (any SecretStoring)? = nil) {
        if let secretStore {
            self.secretStore = secretStore
        } else {
            self.secretStore = Store.isOverridden ? InMemorySecretStore() : MacOSKeychainStore()
        }

        if !Store.isOverridden,
           let data = UserDefaults.standard.data(forKey: Self.configDefaultsKey),
           let decoded = try? JSONDecoder().decode(EngineConfiguration.self, from: data)
        {
            self.configuration = decoded
        } else {
            self.configuration = EngineRegistry.configuration(for: .maxAccuracy)
        }

        if !Store.isOverridden,
           let data = UserDefaults.standard.data(forKey: Self.customSnapshotKey),
           let decoded = try? JSONDecoder().decode(EngineConfiguration.self, from: data)
        {
            self.savedCustomConfiguration = decoded
        }

        refreshKeyPresence()
    }

    func refreshKeyPresence() {
        var presence: [APIKeyAccount: Bool] = [:]
        for account in APIKeyAccount.allCases {
            let value = (try? secretStore.read(account: account)) ?? nil
            presence[account] = !(value?.isEmpty ?? true)
        }
        keyPresence = presence
    }

    func hasAPIKey(for account: APIKeyAccount) -> Bool {
        keyPresence[account] == true
    }

    func saveAPIKey(_ value: String, for account: APIKeyAccount) -> Bool {
        do {
            try secretStore.save(value, account: account)
            refreshKeyPresence()
            clearTestOutcomesDependingOn(account)
            return true
        } catch {
            return false
        }
    }

    func deleteAPIKey(for account: APIKeyAccount) {
        try? secretStore.delete(account: account)
        refreshKeyPresence()
        clearTestOutcomesDependingOn(account)
    }

    func applyPreset(_ preset: PipelinePreset, undoManager: UndoManager? = nil) {
        let previous = configuration
        if activePreset == .custom {
            savedCustomConfiguration = previous
            persistCustomSnapshot()
        }

        let target: EngineConfiguration
        if preset == .custom {
            target = savedCustomConfiguration ?? previous
        } else {
            target = EngineRegistry.configuration(for: preset)
        }
        guard target != previous else { return }

        configuration = target
        testOutcomes.removeAll()
        testMessages.removeAll()

        undoManager?.registerUndo(withTarget: self) { manager in
            manager.restoreConfiguration(previous, actionName: "Change Pipeline Preset", undoManager: undoManager)
        }
        undoManager?.setActionName("Switch Pipeline Preset")
    }

    func update(
        actionName: String,
        undoManager: UndoManager? = nil,
        _ mutate: (inout EngineConfiguration) -> Void
    ) {
        let previous = configuration
        var next = previous
        mutate(&next)
        guard next != previous else { return }

        configuration = next
        if EngineRegistry.matchingPreset(for: next) == .custom {
            savedCustomConfiguration = next
            persistCustomSnapshot()
        }

        undoManager?.registerUndo(withTarget: self) { manager in
            manager.restoreConfiguration(previous, actionName: actionName, undoManager: undoManager)
        }
        undoManager?.setActionName(actionName)
    }

    private func restoreConfiguration(_ config: EngineConfiguration, actionName: String, undoManager: UndoManager?) {
        let current = configuration
        configuration = config
        undoManager?.registerUndo(withTarget: self) { manager in
            manager.restoreConfiguration(current, actionName: actionName, undoManager: undoManager)
        }
        undoManager?.setActionName(actionName)
    }

    func status(for stage: PipelineStage, modelCache: ModelCacheManager) -> EngineReadinessStatus {
        if let tested = testOutcomes[stage] {
            return tested
        }
        return EngineRegistry.readiness(
            for: stage,
            config: configuration,
            hasAPIKey: { [weak self] account in self?.hasAPIKey(for: account) == true },
            isLocalModelDownloaded: { repoID in
                modelCache.statuses.first(where: { $0.spec.repoID == repoID })?.presence == .verified
            },
            loadedStages: loadedStages
        )
    }

    /// Runs a fast (~1 second max) non-blocking readiness/connectivity probe off the main actor.
    func testEngine(
        for stage: PipelineStage,
        dependencies: DependencyManager,
        modelCache: ModelCacheManager
    ) async {
        guard !testingStages.contains(stage) else { return }
        testingStages.insert(stage)
        testMessages[stage] = nil

        let config = configuration
        let hasKey: [APIKeyAccount: Bool] = keyPresence
        let uvReady = dependencies.probes[.uv]?.isInstalled == true
        let downloadedModels = Set(
            modelCache.statuses
                .filter { $0.presence == .verified }
                .map(\.spec.repoID)
        )

        let result = await Task.detached(priority: .userInitiated) {
            Self.runStageCheck(
                stage: stage,
                config: config,
                hasKey: hasKey,
                uvReady: uvReady,
                downloadedModels: downloadedModels
            )
        }.value

        testingStages.remove(stage)
        testOutcomes[stage] = result.status
        testMessages[stage] = result.message
    }

    private nonisolated static func runStageCheck(
        stage: PipelineStage,
        config: EngineConfiguration,
        hasKey: [APIKeyAccount: Bool],
        uvReady: Bool,
        downloadedModels: Set<String>
    ) -> (status: EngineReadinessStatus, message: String?) {
        let clock = ContinuousClock()
        let start = clock.now

        switch stage {
        case .stage1CueDetection:
            switch config.stage1Engine {
            case .appleVision:
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                let langs = (try? request.supportedRecognitionLanguages()) ?? []
                let elapsedMs = elapsedMilliseconds(since: start, clock: clock)
                if !langs.isEmpty {
                    return (.ready("\(elapsedMs) ms"), "Apple Vision ready (\(langs.count) languages supported).")
                }
                return (.failed("Unavailable"), "Apple Vision could not report supported recognition languages.")
            case .paddleOCR:
                let elapsedMs = elapsedMilliseconds(since: start, clock: clock)
                return uvReady
                    ? (.ready("\(elapsedMs) ms"), "PaddleOCR configured through the Python worker.")
                    : (.failed("uv Missing"), "Install uv and the PaddleOCR extra in Settings > Dependencies.")
            case .frameDelta:
                let elapsedMs = elapsedMilliseconds(since: start, clock: clock)
                return (.ready("\(elapsedMs) ms"), "Frame-Delta detector ready.")
            }

        case .stage15AudioSTT:
            switch config.stage15Engine {
            case .disabled:
                return (.disabled, "Audio speech-to-text is disabled.")
            case .mlxWhisper:
                let elapsedMs = elapsedMilliseconds(since: start, clock: clock)
                if !downloadedModels.contains(config.stage15Model) {
                    return (.notDownloaded, "Download \(config.stage15Model) in Settings > Dependencies.")
                }
                return uvReady
                    ? (.ready("\(elapsedMs) ms"), "Local MLX Whisper checkpoint verified.")
                    : (.failed("uv Missing"), "Install uv and the Audio STT extra in Settings > Dependencies.")
            case .cloudSTT:
                let elapsedMs = elapsedMilliseconds(since: start, clock: clock)
                return hasKey[.cloudSTT] == true
                    ? (.ready("\(elapsedMs) ms"), "Cloud STT API key present in Keychain.")
                    : (.apiKeyMissing, "Save a Cloud STT API key in Keychain to enable this engine.")
            case .whisperCpp, .fasterWhisper:
                let elapsedMs = elapsedMilliseconds(since: start, clock: clock)
                return (.ready("\(elapsedMs) ms"), "\(config.stage15Engine.title) ready.")
            }

        case .stage2VisionOCR:
            let elapsedMs = elapsedMilliseconds(since: start, clock: clock)
            if let account = config.stage2Engine.apiKeyAccount {
                guard hasKey[account] == true else {
                    return (.apiKeyMissing, "Save a \(account.label) in Keychain before testing.")
                }
                return (.ready("\(elapsedMs) ms"), "\(config.stage2Engine.title) key verified in Keychain (\(config.stage2Model)).")
            }
            if config.stage2Engine == .mlxVLM {
                if !downloadedModels.contains(config.stage2Model) {
                    return (.notDownloaded, "Download \(config.stage2Model) in Settings > Dependencies.")
                }
                return (.ready("\(elapsedMs) ms"), "Local MLX Vision model verified.")
            }
            return (.ready("\(elapsedMs) ms"), "\(config.stage2Engine.title) configured.")

        case .stage25Enrichment:
            let elapsedMs = elapsedMilliseconds(since: start, clock: clock)
            if config.romanizerEngine == .disabled && config.translatorEngine == .disabled {
                return (.disabled, "Stage 2.5 enrichment is disabled.")
            }
            if let account = config.translatorEngine.apiKeyAccount, hasKey[account] != true {
                return (.apiKeyMissing, "Save a \(account.label) in Keychain to translate STT tracks.")
            }
            return (.ready("\(elapsedMs) ms"), "Romanizer (\(config.romanizerEngine.title)) and Translator (\(config.translatorEngine.title)) ready.")

        case .stage35TranslationQA:
            let elapsedMs = elapsedMilliseconds(since: start, clock: clock)
            if config.stage35Engine == .disabled {
                return (.disabled, "Translation QA is disabled.")
            }
            if let account = config.stage35Engine.apiKeyAccount, hasKey[account] != true {
                return (.apiKeyMissing, "Save a \(account.label) in Keychain to enable QA.")
            }
            return (.ready("\(elapsedMs) ms"), "QA engine (\(config.stage35Model)) ready.")
        }
    }

    private nonisolated static func elapsedMilliseconds(
        since start: ContinuousClock.Instant,
        clock: ContinuousClock
    ) -> Int {
        let d = start.duration(to: clock.now)
        let ms = Int((Double(d.components.seconds) * 1000.0) + (Double(d.components.attoseconds) / 1e15))
        return max(1, ms)
    }

    private func clearTestOutcomesDependingOn(_ account: APIKeyAccount) {
        if configuration.stage15Engine.requiresAPIKey && account == .cloudSTT {
            testOutcomes.removeValue(forKey: .stage15AudioSTT)
            testMessages.removeValue(forKey: .stage15AudioSTT)
        }
        if configuration.stage2Engine.apiKeyAccount == account {
            testOutcomes.removeValue(forKey: .stage2VisionOCR)
            testMessages.removeValue(forKey: .stage2VisionOCR)
        }
        if configuration.translatorEngine.apiKeyAccount == account {
            testOutcomes.removeValue(forKey: .stage25Enrichment)
            testMessages.removeValue(forKey: .stage25Enrichment)
        }
        if configuration.stage35Engine.apiKeyAccount == account {
            testOutcomes.removeValue(forKey: .stage35TranslationQA)
            testMessages.removeValue(forKey: .stage35TranslationQA)
        }
    }

    private func persistConfiguration() {
        guard !Store.isOverridden else { return }
        if let data = try? JSONEncoder().encode(configuration) {
            UserDefaults.standard.set(data, forKey: Self.configDefaultsKey)
        }
    }

    private func persistCustomSnapshot() {
        guard !Store.isOverridden, let savedCustomConfiguration else { return }
        if let data = try? JSONEncoder().encode(savedCustomConfiguration) {
            UserDefaults.standard.set(data, forKey: Self.customSnapshotKey)
        }
    }
}
