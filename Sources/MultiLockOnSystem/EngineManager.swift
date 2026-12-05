import Foundation
import MultiLockOnSystemKit
import Observation
import Vision

/// Manages pluggable 5-stage engine configurations, macOS Keychain API keys,
/// live Gemini API model discovery, RAM-aware local offline defaults,
/// Pipeline Presets, and non-blocking `Test Engine` diagnostics.
@Observable
final class EngineManager {
    private static let configDefaultsKey = "engines.configuration"
    private static let customSnapshotKey = "engines.lastCustomConfiguration"
    private static let cachedGeminiModelsKey = "engines.cachedGeminiModels"

    var configuration: EngineConfiguration {
        didSet {
            persistConfiguration()
            onConfigurationChanged?()
        }
    }

    private var savedCustomConfiguration: EngineConfiguration?
    private(set) var hasManualStage2ModelOverride: Bool = false

    private(set) var testingStages: Set<PipelineStage> = []
    private(set) var testOutcomes: [PipelineStage: EngineReadinessStatus] = [:]
    private(set) var testMessages: [PipelineStage: String] = [:]
    private(set) var loadedStages: Set<PipelineStage> = []
    private(set) var keyPresence: [APIKeyAccount: Bool] = [:]

    private(set) var cachedGeminiModels: [String] = GeminiModelCatalog.fallbackModels
    private(set) var isRefreshingGeminiModels: Bool = false
    private(set) var geminiRefreshNote: String? = nil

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
           let savedGemini = UserDefaults.standard.stringArray(forKey: Self.cachedGeminiModelsKey),
           !savedGemini.isEmpty
        {
            self.cachedGeminiModels = savedGemini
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

    @discardableResult
    func saveAPIKey(_ value: String, for account: APIKeyAccount) -> Bool {
        do {
            try secretStore.save(value, account: account)
            refreshKeyPresence()
            clearTestOutcomesDependingOn(account)
            if account == .gemini && !Store.isOverridden {
                Task { await refreshGeminiModels() }
            }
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

    /// Queries Google's live `/v1beta/models` endpoint, filters to `generateContent` Gemini models,
    /// and caches them newest-first (automatically surfacing Gemini 3.x and 4.x models on the key).
    func refreshGeminiModels() async {
        guard !isRefreshingGeminiModels else { return }
        guard let apiKey = (try? secretStore.read(account: .gemini)) ?? nil, !apiKey.isEmpty else {
            geminiRefreshNote = "Save a Gemini API key first to load live models."
            return
        }

        isRefreshingGeminiModels = true
        geminiRefreshNote = nil
        let request = GeminiModelCatalog.makeListModelsRequest(apiKey: apiKey)

        let outcome: Result<[GeminiModelDescriptor], Error> = await Task.detached(priority: .userInitiated) {
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    throw NSError(
                        domain: "GeminiModels",
                        code: http.statusCode,
                        userInfo: [NSLocalizedDescriptionKey: "Gemini API returned HTTP \(http.statusCode). Verify your API key."]
                    )
                }
                let parsed = try GeminiModelCatalog.parseAndSortModels(from: data)
                return .success(parsed)
            } catch {
                return .failure(error)
            }
        }.value

        isRefreshingGeminiModels = false
        switch outcome {
        case .success(let models):
            let ids = models.map(\.id)
            if !ids.isEmpty {
                cachedGeminiModels = ids
                if !Store.isOverridden {
                    UserDefaults.standard.set(ids, forKey: Self.cachedGeminiModelsKey)
                }
                geminiRefreshNote = "Loaded \(ids.count) Gemini models from your key."
            } else {
                geminiRefreshNote = "No generateContent Gemini models returned; keeping defaults."
            }
        case .failure(let error):
            geminiRefreshNote = error.localizedDescription
        }
    }

    /// Updates cached Gemini models directly from parsed JSON (used in tests or offline sync).
    func applyParsedGeminiModels(_ descriptors: [GeminiModelDescriptor]) {
        let ids = descriptors.map(\.id)
        guard !ids.isEmpty else { return }
        cachedGeminiModels = ids
        if !Store.isOverridden {
            UserDefaults.standard.set(ids, forKey: Self.cachedGeminiModelsKey)
        }
    }

    func modelsForStage15(modelCache: ModelCacheManager) -> [String] {
        var list = configuration.stage15Engine.recommendedModels
        if configuration.stage15Engine == .mlxWhisper {
            for custom in modelCache.customModelIDs(for: .audioSTT) where !list.contains(custom) {
                list.append(custom)
            }
        }
        return list
    }

    func modelsForStage2(modelCache: ModelCacheManager) -> [String] {
        switch configuration.stage2Engine {
        case .geminiAPI:
            return cachedGeminiModels
        case .mlxVLM:
            var list = LocalModelSpec.visionCatalog.map(\.repoID)
            for custom in modelCache.customModelIDs(for: .visionLLM) where !list.contains(custom) {
                list.append(custom)
            }
            return list
        default:
            return configuration.stage2Engine.recommendedModels
        }
    }

    func modelsForStage25Translator(modelCache: ModelCacheManager) -> [String] {
        switch configuration.translatorEngine {
        case .cloudLLM:
            return cachedGeminiModels
        case .localLLM:
            var list = LocalModelSpec.visionCatalog.map(\.repoID)
            for custom in modelCache.customModelIDs(for: .visionLLM) where !list.contains(custom) {
                list.append(custom)
            }
            return list
        default:
            return configuration.translatorEngine.recommendedModels
        }
    }

    func modelsForStage35QA(modelCache: ModelCacheManager) -> [String] {
        switch configuration.stage35Engine {
        case .geminiAPI:
            return cachedGeminiModels
        case .localLLM:
            var list = LocalModelSpec.visionCatalog.map(\.repoID)
            for custom in modelCache.customModelIDs(for: .visionLLM) where !list.contains(custom) {
                list.append(custom)
            }
            return list
        default:
            return configuration.stage35Engine.recommendedModels
        }
    }

    /// Synchronizes `100% Local Offline` default Stage 2 model with the current RAM budget
    /// unless the user explicitly selected a manual Stage 2 override.
    func syncLocalOfflineDefaultForBudget(_ budgetGB: Double) {
        guard !hasManualStage2ModelOverride,
              activePreset == .localOffline,
              configuration.stage2Engine == .mlxVLM
        else { return }
        let recommended = MemoryBudgetPolicy.recommendedVisionModelID(forBudgetGB: budgetGB)
        if configuration.stage2Model != recommended {
            configuration.stage2Model = recommended
            configuration.translatorModel = recommended
        }
    }

    /// Non-blocking warning text when the selected local Stage 2 model exceeds the configured RAM budget.
    func stage2BudgetWarning(modelCache: ModelCacheManager) -> String? {
        guard configuration.stage2Engine == .mlxVLM,
              let spec = modelCache.spec(forRepoID: configuration.stage2Model)
        else { return nil }
        let rating = modelCache.fitRating(for: spec)
        switch rating {
        case .exceedsBudget:
            return "Estimated peak RAM (\(MemoryBudgetPolicy.formatGB(spec.peakRAMGB))) exceeds your \(MemoryBudgetPolicy.formatGB(modelCache.effectiveBudgetGB)) budget."
        case .tightFit:
            return "Tight fit (\(MemoryBudgetPolicy.formatGB(spec.peakRAMGB)) peak) inside your \(MemoryBudgetPolicy.formatGB(modelCache.effectiveBudgetGB)) budget. Close other heavy apps when extracting."
        case .recommended, .fitsBudget:
            return nil
        }
    }

    func applyPreset(
        _ preset: PipelinePreset,
        visionBudgetGB: Double = 24.0,
        undoManager: UndoManager? = nil
    ) {
        let previous = configuration
        let previousManualOverride = hasManualStage2ModelOverride
        if activePreset == .custom {
            savedCustomConfiguration = previous
            persistCustomSnapshot()
        }

        let target: EngineConfiguration
        if preset == .custom {
            target = savedCustomConfiguration ?? previous
        } else {
            target = EngineRegistry.configuration(for: preset, visionBudgetGB: visionBudgetGB)
            hasManualStage2ModelOverride = false
        }
        guard target != previous else { return }

        configuration = target
        testOutcomes.removeAll()
        testMessages.removeAll()

        undoManager?.registerUndo(withTarget: self) { manager in
            manager.hasManualStage2ModelOverride = previousManualOverride
            manager.restoreConfiguration(previous, actionName: "Change Pipeline Preset", undoManager: undoManager)
        }
        undoManager?.setActionName("Switch Pipeline Preset")
    }

    func update(
        actionName: String,
        marksManualStage2Model: Bool = false,
        undoManager: UndoManager? = nil,
        _ mutate: (inout EngineConfiguration) -> Void
    ) {
        let previous = configuration
        let previousManualOverride = hasManualStage2ModelOverride
        var next = previous
        mutate(&next)
        guard next != previous else { return }

        if marksManualStage2Model {
            hasManualStage2ModelOverride = true
        }
        configuration = next
        if EngineRegistry.matchingPreset(for: next) == .custom {
            savedCustomConfiguration = next
            persistCustomSnapshot()
        }

        undoManager?.registerUndo(withTarget: self) { manager in
            manager.hasManualStage2ModelOverride = previousManualOverride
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

    /// Runs a fast non-blocking readiness/connectivity check off the main actor.
    /// Automatically syncs any modified bundled Python worker `.py` files first.
    func testEngine(
        for stage: PipelineStage,
        dependencies: DependencyManager,
        modelCache: ModelCacheManager,
        workerSync: WorkerSyncService? = nil
    ) async {
        guard !testingStages.contains(stage) else { return }
        testingStages.insert(stage)
        testMessages[stage] = nil

        // S-016: Always sync modified bundled worker .py files before running Test Engine.
        workerSync?.syncSourcesOnLaunch()

        let config = configuration
        let hasKey: [APIKeyAccount: Bool] = keyPresence
        let uvPath = dependencies.probes[.uv]?.executablePath
        let uvReady = dependencies.probes[.uv]?.isInstalled == true
        let workerLaunch = workerSync?.makeLaunchConfiguration(uvPath: uvPath)
        let downloadedModels = Set(
            modelCache.statuses
                .filter { $0.presence == .verified }
                .map(\.spec.repoID)
        )

        // When testing a Gemini stage in real app runs with a key, also refresh live Gemini models.
        let isGeminiStage = (stage == .stage2VisionOCR && config.stage2Engine == .geminiAPI)
            || (stage == .stage25Enrichment && config.translatorEngine == .cloudLLM)
            || (stage == .stage35TranslationQA && config.stage35Engine == .geminiAPI)
        if isGeminiStage && hasKey[.gemini] == true && !Store.isOverridden {
            await refreshGeminiModels()
        }

        // For Python-backed stages with a synced venv, verify live over the NDJSON stdio worker bridge.
        if let workerLaunch, stage != .stage1CueDetection || config.stage1Engine == .paddleOCR {
            let payload = Self.makeTestEnginePayload(stage: stage, config: config, hasKey: hasKey)
            let req = WorkerRequest.testEngine(payload)
            if let response = try? await WorkerProcessClient.execute(request: req, launch: workerLaunch),
               let workerResult = response.terminalEvent.testEngineResult
            {
                testingStages.remove(stage)
                if workerResult.ready {
                    testOutcomes[stage] = .ready("\(workerResult.latencyMs) ms")
                } else if payload.apiKeyPresent == false && Self.stageRequiresAPIKey(stage: stage, config: config) {
                    testOutcomes[stage] = .apiKeyMissing
                } else {
                    testOutcomes[stage] = .failed(workerResult.detail)
                }
                testMessages[stage] = workerResult.detail
                return
            }
        }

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

    private nonisolated static func stageRequiresAPIKey(stage: PipelineStage, config: EngineConfiguration) -> Bool {
        switch stage {
        case .stage1CueDetection: false
        case .stage15AudioSTT: config.stage15Engine.requiresAPIKey
        case .stage2VisionOCR: config.stage2Engine.apiKeyAccount != nil
        case .stage25Enrichment: config.translatorEngine.apiKeyAccount != nil
        case .stage35TranslationQA: config.stage35Engine.apiKeyAccount != nil
        }
    }

    private nonisolated static func makeTestEnginePayload(
        stage: PipelineStage,
        config: EngineConfiguration,
        hasKey: [APIKeyAccount: Bool]
    ) -> WorkerTestEnginePayload {
        switch stage {
        case .stage1CueDetection:
            return WorkerTestEnginePayload(
                stage: stage.rawValue,
                engine: config.stage1Engine.rawValue,
                model: "",
                apiKeyPresent: true
            )
        case .stage15AudioSTT:
            return WorkerTestEnginePayload(
                stage: stage.rawValue,
                engine: config.stage15Engine.rawValue,
                model: config.stage15Model,
                apiKeyPresent: config.stage15Engine.requiresAPIKey ? (hasKey[.cloudSTT] == true) : true
            )
        case .stage2VisionOCR:
            let account = config.stage2Engine.apiKeyAccount
            return WorkerTestEnginePayload(
                stage: stage.rawValue,
                engine: config.stage2Engine.rawValue,
                model: config.stage2Model,
                baseURL: config.stage2CustomBaseURL.isEmpty ? nil : config.stage2CustomBaseURL,
                apiKeyPresent: account.map { hasKey[$0] == true } ?? true
            )
        case .stage25Enrichment:
            let account = config.translatorEngine.apiKeyAccount
            return WorkerTestEnginePayload(
                stage: stage.rawValue,
                engine: config.translatorEngine.rawValue,
                model: config.translatorModel,
                apiKeyPresent: account.map { hasKey[$0] == true } ?? true
            )
        case .stage35TranslationQA:
            let account = config.stage35Engine.apiKeyAccount
            return WorkerTestEnginePayload(
                stage: stage.rawValue,
                engine: config.stage35Engine.rawValue,
                model: config.stage35Model,
                apiKeyPresent: account.map { hasKey[$0] == true } ?? true
            )
        }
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
