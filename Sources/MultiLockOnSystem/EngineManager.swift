import AppKit
import Foundation
import FoundationModels
import MultiLockOnSystemKit
import Observation

/// Manages pluggable 5-stage engine configurations, app-private API keys,
/// live Gemini API model discovery, RAM-aware local offline defaults,
/// Pipeline Presets, and non-blocking `Test Engine` diagnostics.
@MainActor
@Observable
final class EngineManager {
    @ObservationIgnored weak var activityCenter: ActivityCenter?
    private static let configDefaultsKey = "engines.configuration"
    private static let migrationNoticeKey = "engines.modelMigrationNotice"
    private static let customSnapshotKey = "engines.lastCustomConfiguration"
    private static let cachedGeminiModelsKey = "engines.cachedGeminiModels"
    private static let remoteServersKey = "engines.remoteServers"
    private static let signScanRateHintKey = "engines.signScanRateHintDismissed"
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let usesDefaults: Bool

    var configuration: EngineConfiguration {
        didSet {
            testLatency.removeAll()
            if oldValue.stage2CustomBaseURL != configuration.stage2CustomBaseURL {
                probes = probes.filter { $0.key.profileID != nil }
                probeIDs = probeIDs.filter { $0.key.profileID != nil }
            }
            persistConfiguration()
            onConfigurationChanged?()
        }
    }

    private(set) var lastModelMigrationNotice: String?

    func dismissModelMigrationNotice() {
        lastModelMigrationNotice = nil
        if usesDefaults { defaults.removeObject(forKey: Self.migrationNoticeKey) }
    }

    private var isSignScanRateHintDismissed: Bool

    /// 18f: an install from before `17b` keeps its slower sign scan. Settings says so once and changes nothing by itself.
    var showsSignScanRateHint: Bool { configuration.hasSlowSignScan && !isSignScanRateHintDismissed }

    func dismissSignScanRateHint() {
        isSignScanRateHintDismissed = true
        if usesDefaults { defaults.set(true, forKey: Self.signScanRateHintKey) }
    }

    private var savedCustomConfiguration: EngineConfiguration?
    private(set) var hasManualStage2ModelOverride: Bool = false

    private(set) var remoteServers: [RemoteServerProfile] = []
    private(set) var testingServerIDs: Set<UUID> = []
    private(set) var serverStatusMessages: [UUID: String] = [:]

    private(set) var testingStages: Set<PipelineStage> = []
    @ObservationIgnored weak var workerSync: WorkerSyncService?
    private var speechInventory: SpeechInventory?
    private(set) var downloadingSpeechLocale: String?
    private(set) var speechProgress: Progress?
    private(set) var speechMessage: String?
    @ObservationIgnored private var speechDownload: Task<Void, Never>?
    private var testLatency: [PipelineStage: String] = [:]
    private var probes: [EngineEndpoint: EngineEndpoint.Probe] = [:]
    @ObservationIgnored private var probeIDs: [EngineEndpoint: UUID] = [:]
    private var rejectedKeys: Set<APIKeyAccount> = []
    private(set) var credentialRevision = 0
    private(set) var keyPresence: [APIKeyAccount: Bool] = [:]
    private var tokenPresence: [UUID: Bool] = [:]
    @ObservationIgnored private var presenceTask: Task<Void, Never>?
    @ObservationIgnored private var geminiTask: Task<Void, Never>?
    @ObservationIgnored private var geminiGeneration: UInt64 = 0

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

    init(secretStore: (any SecretStoring)? = nil, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // A scratch app store must leave standard preferences alone. Explicit suites are isolated.
        usesDefaults = !Store.isOverridden || defaults !== UserDefaults.standard
        isSignScanRateHintDismissed = usesDefaults && defaults.bool(forKey: Self.signScanRateHintKey)
        if let secretStore {
            self.secretStore = secretStore
        } else {
            self.secretStore = Store.isOverridden ? InMemorySecretStore() : FileSecretStore()
        }

        if usesDefaults,
           let savedGemini = defaults.stringArray(forKey: Self.cachedGeminiModelsKey),
           !savedGemini.isEmpty
        {
            let active = Self.validGeminiIDs(savedGemini)
            if !active.isEmpty { self.cachedGeminiModels = active }
        }

        if usesDefaults,
           let data = defaults.data(forKey: Self.configDefaultsKey),
           let decoded = try? JSONDecoder().decode(EngineConfiguration.self, from: data)
        {
            self.configuration = decoded
        } else {
            self.configuration = EngineRegistry.configuration(for: .maxAccuracy)
        }

        if usesDefaults,
           let data = defaults.data(forKey: Self.customSnapshotKey),
           let decoded = try? JSONDecoder().decode(EngineConfiguration.self, from: data)
        {
            self.savedCustomConfiguration = decoded
        }

        if usesDefaults,
           let data = defaults.data(forKey: Self.remoteServersKey),
           let decoded = try? JSONDecoder().decode([RemoteServerProfile].self, from: data)
        {
            self.remoteServers = decoded
        }

        if usesDefaults {
            var notices: [String] = []
            var current = configuration
            if let notice = current.takeModelMigrationNotice() {
                notices.append(notice)
                configuration = current
                persistConfiguration()
            }
            if let notice = savedCustomConfiguration?.takeModelMigrationNotice() {
                if !notices.contains(notice) { notices.append(notice) }
                persistCustomSnapshot()
            }
            if !notices.isEmpty {
                DiagnosticLogger.shared.log(.info, "settings_migrated", notices.joined(separator: ", "))
                defaults.set(notices.joined(separator: "\n"), forKey: Self.migrationNoticeKey)
            }
            lastModelMigrationNotice = defaults.string(forKey: Self.migrationNoticeKey)
        }
        refreshKeyPresence()
    }

    isolated deinit {
        presenceTask?.cancel()
        geminiTask?.cancel()
    }

    func cancelBackgroundWork() {
        cancelSpeechDownload()
        presenceTask?.cancel()
        presenceTask = nil
        cancelGeminiRefresh()
    }

    // MARK: - LAN / Remote Server Profiles

    var remoteServersForAudioSTT: [RemoteServerProfile] {
        remoteServers.filter { $0.kind.supportsAudioSTT }
    }

    var remoteServersForVisionLLM: [RemoteServerProfile] {
        remoteServers.filter { $0.kind.supportsVisionAndLLM }
    }

    func remoteServer(id: UUID?) -> RemoteServerProfile? {
        guard let id else { return nil }
        return remoteServers.first { $0.id == id }
    }

    func hasRemoteServerToken(for profile: RemoteServerProfile) -> Bool {
        guard let current = remoteServer(id: profile.id), current.kind == profile.kind,
              current.normalizedBaseURL == profile.normalizedBaseURL else { return false }
        return tokenPresence[profile.id] == true
    }

    func readRemoteServerToken(for profile: RemoteServerProfile) -> String? {
        guard let current = remoteServer(id: profile.id), current.kind == profile.kind,
              current.normalizedBaseURL == profile.normalizedBaseURL,
              let raw = try? secretStore.readSecret(forKey: current.secretAccountKey) else { return nil }
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return token.isEmpty ? nil : token
    }

    @discardableResult
    func addRemoteServer(
        name: String,
        baseURL: String,
        kind: RemoteServerKind,
        bearerToken: String = "",
        undoManager: UndoManager? = nil
    ) -> RemoteServerProfile {
        var profile = RemoteServerProfile(
            name: name.isEmpty ? kind.shortBadge : name,
            baseURL: baseURL,
            kind: kind
        )
        profile.requiresBearerToken = !bearerToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        remoteServers.append(profile)
        if profile.requiresBearerToken == true {
            do {
                try secretStore.saveSecret(bearerToken, forKey: profile.secretAccountKey)
                tokenPresence[profile.id] = true
            } catch {
                serverStatusMessages[profile.id] = "Could not update the server token locally."
            }
        }
        persistRemoteServers()

        let addedID = profile.id
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] manager in
            manager.removeRemoteServer(id: addedID, undoManager: undoManager)
        }
        undoManager?.setActionName("Add LAN Server")
        return profile
    }

    func updateRemoteServer(
        _ updated: RemoteServerProfile,
        bearerToken: String? = nil,
        clearToken: Bool = false,
        undoManager: UndoManager? = nil
    ) {
        guard let idx = remoteServers.firstIndex(where: { $0.id == updated.id }) else { return }
        let previous = remoteServers[idx]
        guard (try? RemoteServerDiscovery.validatedBaseURL(updated.baseURL)) != nil else { return }
        let changedEndpoint = previous.normalizedBaseURL != updated.normalizedBaseURL || previous.kind != updated.kind
        do {
            if !clearToken, let token = bearerToken?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
                try secretStore.saveSecret(token, forKey: updated.secretAccountKey)
                tokenPresence[updated.id] = true
            } else if clearToken || changedEndpoint {
                try secretStore.deleteSecret(forKey: updated.secretAccountKey)
                tokenPresence[updated.id] = false
            }
        } catch {
            serverStatusMessages[updated.id] = "Could not update the server token locally."
            return
        }
        invalidateServer(updated.id)
        var updated = updated
        updated.requiresBearerToken = tokenPresence[updated.id] ?? previous.requiresBearerToken
        if changedEndpoint {
            updated.discoveredModels = []
            updated.lastCheckedSummary = nil
        }
        remoteServers[idx] = updated
        persistRemoteServers()

        undoManager?.registerUndo(withTarget: self) { [weak undoManager] manager in
            manager.updateRemoteServer(previous, undoManager: undoManager)
        }
        undoManager?.setActionName("Edit LAN Server")
    }

    func removeRemoteServer(id: UUID, undoManager: UndoManager? = nil) {
        guard let idx = remoteServers.firstIndex(where: { $0.id == id }) else { return }
        let savedToken = readRemoteServerToken(for: remoteServers[idx])
        let removed = remoteServers.remove(at: idx)
        try? secretStore.deleteSecret(forKey: removed.secretAccountKey)
        tokenPresence[id] = nil
        invalidateServer(id)
        persistRemoteServers()

        if configuration.stage15RemoteServerID == id { configuration.stage15RemoteServerID = nil }
        if configuration.geminiFallbackRemoteServerID == id { configuration.geminiFallbackRemoteServerID = nil }
        if configuration.stage15MossRemoteServerID == id { configuration.stage15MossRemoteServerID = nil }
        if configuration.stage2RemoteServerID == id { configuration.stage2RemoteServerID = nil }
        if configuration.stage2EscalationRemoteServerID == id { configuration.stage2EscalationRemoteServerID = nil }
        if configuration.stage25RemoteServerID == id { configuration.stage25RemoteServerID = nil }
        if configuration.stage35RemoteServerID == id { configuration.stage35RemoteServerID = nil }

        undoManager?.registerUndo(withTarget: self) { manager in
            manager.remoteServers.append(removed)
            if let savedToken, !savedToken.isEmpty {
                do {
                    try manager.secretStore.saveSecret(savedToken, forKey: removed.secretAccountKey)
                    manager.tokenPresence[removed.id] = true
                } catch {
                    manager.serverStatusMessages[removed.id] = "Could not update the server token locally."
                }
            }
            manager.persistRemoteServers()
        }
        undoManager?.setActionName("Remove LAN Server")
    }

    func applyDiscoveredModels(_ models: [String], summary: String, for serverID: UUID) {
        guard let idx = remoteServers.firstIndex(where: { $0.id == serverID }) else { return }
        remoteServers[idx].discoveredModels = models
        remoteServers[idx].lastCheckedSummary = summary
        serverStatusMessages[serverID] = summary
        persistRemoteServers()
    }

    private func invalidateServer(_ id: UUID) {
        probes = probes.filter { $0.key.profileID != id }
        probeIDs = probeIDs.filter { $0.key.profileID != id }
        serverStatusMessages[id] = nil
        testingServerIDs.remove(id)
        testLatency.removeAll()
        credentialRevision &+= 1
    }

    func discoverModels(for serverID: UUID) async {
        guard let profile = remoteServer(id: serverID),
              let endpoint = EngineEndpoint(baseURL: profile.baseURL, kind: profile.kind, profileID: serverID)
        else { return }
        await probe([endpoint], discover: true)
    }

    /// Probe distinct endpoints concurrently. Ignore completions after edits, token changes or newer tests.
    private func probe(_ endpoints: Set<EngineEndpoint>, discover: Bool) async {
        await withTaskGroup(of: (EngineEndpoint, UUID, EngineEndpoint.Probe).self) { group in
            for endpoint in endpoints {
                let profile = remoteServer(id: endpoint.profileID)
                if endpoint.profileID != nil {
                    guard let profile, profile.normalizedBaseURL == endpoint.baseURL, profile.kind == endpoint.kind else { continue }
                }
                let id = UUID()
                probeIDs[endpoint] = id
                probes[endpoint] = nil
                if let profile {
                    testingServerIDs.insert(profile.id)
                    serverStatusMessages[profile.id] = nil
                }
                group.addTask { [secretStore] in
                    var token: String?
                    if let profile {
                        do {
                            token = try secretStore.readSecret(forKey: profile.secretAccountKey)?
                                .trimmingCharacters(in: .whitespacesAndNewlines)
                            if profile.requiresBearerToken == true && token?.isEmpty != false {
                                return (endpoint, id, .authFailed)
                            }
                        } catch {
                            return (endpoint, id, .authFailed)
                        }
                    }
                    guard !Task.isCancelled else { return (endpoint, id, .offline) }
                    return (endpoint, id, await endpoint.probe(token: token))
                }
            }
            for await (endpoint, id, result) in group {
                guard probeIDs[endpoint] == id else { continue }
                probeIDs[endpoint] = nil
                if let server = endpoint.profileID { testingServerIDs.remove(server) }
                guard !Task.isCancelled else { continue }
                probes[endpoint] = result
                guard let server = endpoint.profileID else { continue }
                switch result {
                case .connected(let models):
                    let summary = "Connected · \(models.count) models"
                    if discover { applyDiscoveredModels(models, summary: summary, for: server) }
                    else { serverStatusMessages[server] = summary }
                case .authFailed: serverStatusMessages[server] = EngineReadinessStatus.authFailed.badgeTitle
                case .offline: serverStatusMessages[server] = endpoint.isLocalLLM ? "Server Offline" : "Unreachable"
                }
            }
        }
    }

    private func persistRemoteServers() {
        guard usesDefaults else { return }
        if let data = try? JSONEncoder().encode(remoteServers) {
            defaults.set(data, forKey: Self.remoteServersKey)
        }
    }

    /// Settings observe booleans only. A successful write during a scan wins over its stale result.
    func refreshKeyPresence() {
        presenceTask?.cancel()
        keyPresence = [:]
        tokenPresence = [:]
        let profiles = remoteServers
        presenceTask = Task { [weak self, secretStore] in
            let (keys, tokens) = await BackgroundIO.run {
                var keys: [APIKeyAccount: Bool] = [:]
                var tokens: [UUID: Bool] = [:]
                for account in APIKeyAccount.allCases where !Task.isCancelled {
                    let value = try? secretStore.read(account: account)
                    keys[account] = value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                }
                for profile in profiles where !Task.isCancelled {
                    let value = try? secretStore.readSecret(forKey: profile.secretAccountKey)
                    tokens[profile.id] = value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                }
                return (keys, tokens)
            }
            guard let self, !Task.isCancelled else { return }
            self.keyPresence.merge(keys) { current, _ in current }
            for profile in profiles where self.tokenPresence[profile.id] == nil {
                guard let current = self.remoteServer(id: profile.id), current.kind == profile.kind,
                      current.normalizedBaseURL == profile.normalizedBaseURL else { continue }
                self.tokenPresence[profile.id] = tokens[profile.id]
            }
            self.presenceTask = nil
        }
    }

    func hasAPIKey(for account: APIKeyAccount) -> Bool {
        keyPresence[account] == true
    }

    @discardableResult
    func saveAPIKey(_ value: String, for account: APIKeyAccount) -> Bool {
        do {
            try secretStore.save(value, account: account)
            keyPresence[account] = !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            credentialChanged(account)
            if account == .gemini {
                cancelGeminiRefresh()
                if !Store.isOverridden, hasAPIKey(for: account) {
                    geminiTask = Task { [weak self] in
                        guard !Task.isCancelled else { return }
                        await self?.refreshGeminiModels()
                        if !Task.isCancelled { self?.geminiTask = nil }
                    }
                }
            }
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    func deleteAPIKey(for account: APIKeyAccount) -> Bool {
        do { try secretStore.delete(account: account) } catch { return false }
        keyPresence[account] = false
        if account == .gemini { cancelGeminiRefresh() }
        credentialChanged(account)
        return true
    }

    private func cancelGeminiRefresh() {
        geminiGeneration &+= 1
        geminiTask?.cancel()
        geminiTask = nil
        isRefreshingGeminiModels = false
    }

    /// Queries Google's live `/v1beta/models` endpoint, filters to `generateContent` Gemini models,
    /// and caches them newest-first (automatically surfacing Gemini 3.x and 4.x models on the key).
    func refreshGeminiModels() async {
        guard !isRefreshingGeminiModels, !Task.isCancelled else { return }
        let generation = geminiGeneration
        isRefreshingGeminiModels = true
        geminiRefreshNote = nil
        defer { if generation == geminiGeneration { isRefreshingGeminiModels = false } }
        let key = await BackgroundIO.run { [secretStore] in
            try? secretStore.read(account: .gemini)?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !Task.isCancelled, generation == geminiGeneration else { return }
        guard let apiKey = key, !apiKey.isEmpty else {
            geminiRefreshNote = "Save a Gemini API key first to load live models."
            return
        }
        let outcome: Result<[GeminiModelDescriptor], Error>
        do {
            outcome = .success(try await GeminiModelCatalog.fetchModels(apiKey: apiKey))
        } catch {
            outcome = .failure(error)
        }
        guard generation == geminiGeneration, !Task.isCancelled else { return }
        switch outcome {
        case .success(let models):
            rejectedKeys.remove(.gemini)
            let ids = models.map(\.id)
            if !ids.isEmpty {
                cachedGeminiModels = ids
                if usesDefaults {
                    defaults.set(ids, forKey: Self.cachedGeminiModelsKey)
                }
                geminiRefreshNote = "Loaded \(ids.count) Gemini models from your key."
            } else {
                geminiRefreshNote = "No generateContent Gemini models returned; keeping defaults."
            }
        case .failure(let error):
            if case RemoteServerDiscoveryError.httpError(let code) = error, [401, 403].contains(code) {
                rejectedKeys.insert(.gemini)
            }
            geminiRefreshNote = error.localizedDescription
        }
    }

    private static func validGeminiIDs(_ values: [String]) -> [String] {
        var seen = Set<String>()
        var ids: [String] = []
        for id in values.map(GeminiModelCatalog.canonicalModelID) where GeminiModelCatalog.isValidSlug(id) &&
            !GeminiModelCatalog.isRetiring(id) && seen.insert(id).inserted {
            ids.append(id)
            if ids.count == 500 { break }
        }
        return ids
    }

    /// Updates cached Gemini models directly from parsed JSON (used in tests or offline sync).
    func applyParsedGeminiModels(_ descriptors: [GeminiModelDescriptor]) {
        let ids = Self.validGeminiIDs(descriptors.map(\.id))
        guard !ids.isEmpty else { return }
        cachedGeminiModels = ids
        if usesDefaults {
            defaults.set(ids, forKey: Self.cachedGeminiModelsKey)
        }
    }

    var preferredGeminiModel: String {
        let free = GeminiModelCatalog.fallbackModels.first {
            HostedModelDescriptor(id: $0).pricingTier == .optionalFreeAPI && cachedGeminiModels.contains($0)
        }
        return free ?? GeminiModelCatalog.defaultVisionModelID
    }

    func modelsForStage15(modelCache: ModelCacheManager) -> [String] {
        if configuration.stage15Engine == .remoteLAN {
            if let server = remoteServer(id: configuration.stage15RemoteServerID), !server.discoveredModels.isEmpty {
                return server.discoveredModels
            }
            return Stage15STTEngine.remoteLAN.recommendedModels
        }
        // whisper.cpp takes the path of a file, so the names of its models are no choice.
        if configuration.stage15Engine == .whisperCpp { return [] }
        return stage15Choices(modelCache: modelCache)?.installedIDs ?? configuration.stage15Engine.recommendedModels
    }

    // MARK: 18g installed models

    /// The local models that Stage 1.5 can run now. Nil for an engine that does not take its models from the models folder.
    func stage15Choices(modelCache: ModelCacheManager) -> LocalModelChoices? {
        guard [.mlxWhisper, .fasterWhisper].contains(configuration.stage15Engine) else { return nil }
        let saved = configuration.stage15Model.trimmingCharacters(in: .whitespacesAndNewlines)
        // Without a choice the runner picks a model by language.
        let isAutomatic = saved.isEmpty || saved.lowercased() == "auto"
        return modelCache.choices(
            for: .speechToText, saved: isAutomatic ? AudioTrackExtractor.recommendedMLXWhisperModel(for: "jpn") : saved,
            needsCTranslate: configuration.stage15Engine == .fasterWhisper
        )
    }

    func stage2Choices(modelCache: ModelCacheManager) -> LocalModelChoices? {
        configuration.stage2Engine == .mlxVLM ? modelCache.choices(for: .visionOCR, saved: configuration.stage2Model) : nil
    }

    func escalationChoices(modelCache: ModelCacheManager) -> LocalModelChoices? {
        configuration.stage2EscalationProvider == .mlxVLM
            ? modelCache.choices(for: .visionOCR, saved: configuration.stage2EscalationModel) : nil
    }

    func selectSoleLocalLLM(_ installedIDs: [String]) {
        guard installedIDs.count == 1, let only = installedIDs.first, !only.isEmpty else { return }
        var next = configuration
        if next.translatorEngine == .localLLM { next.translatorModel = only }
        if next.stage35Engine == .localLLM { next.stage35Model = only }
        if next != configuration { configuration = next }
    }

    func translatorChoices(modelCache: ModelCacheManager) -> LocalModelChoices? {
        configuration.translatorEngine == .localLLM
            ? modelCache.choices(for: .textAndTranslation, saved: configuration.translatorModel) : nil
    }

    func qaChoices(modelCache: ModelCacheManager) -> LocalModelChoices? {
        configuration.stage35Engine == .localLLM
            ? modelCache.choices(for: .textAndTranslation, saved: configuration.stage35Model) : nil
    }

    func modelsForStage2(modelCache: ModelCacheManager) -> [String] {
        modelsForStage2Engine(
            configuration.stage2Engine,
            remoteServerID: configuration.stage2RemoteServerID,
            modelCache: modelCache
        )
    }

    func modelsForStage2Engine(
        _ engine: Stage2VisionEngine,
        remoteServerID: UUID?,
        modelCache: ModelCacheManager
    ) -> [String] {
        switch engine {
        case .geminiAPI:
            return cachedGeminiModels
        case .mlxVLM:
            return modelCache.choices(for: .visionOCR, saved: "").installedIDs
        case .remoteLAN:
            if let server = remoteServer(id: remoteServerID), !server.discoveredModels.isEmpty {
                return server.discoveredModels
            }
            return Stage2VisionEngine.remoteLAN.recommendedModels
        default:
            return engine.recommendedModels
        }
    }

    /// Installed built-in and user-added models that the locked `mlx-lm` can load.
    private func localLLMModels(modelCache: ModelCacheManager) -> [String] {
        modelCache.choices(for: .textAndTranslation, saved: "").installedIDs
    }

    func modelsForStage25Translator(modelCache: ModelCacheManager) -> [String] {
        switch configuration.translatorEngine {
        case .cloudLLM:
            return cachedGeminiModels
        case .localLLM:
            return localLLMModels(modelCache: modelCache)
        case .remoteLAN:
            if let server = remoteServer(id: configuration.stage25RemoteServerID), !server.discoveredModels.isEmpty {
                return server.discoveredModels
            }
            return TranslatorEngine.remoteLAN.recommendedModels
        default:
            return configuration.translatorEngine.recommendedModels
        }
    }

    func modelsForStage35QA(modelCache: ModelCacheManager) -> [String] {
        switch configuration.stage35Engine {
        case .geminiAPI:
            return cachedGeminiModels
        case .localLLM:
            return localLLMModels(modelCache: modelCache)
        case .remoteLAN:
            if let server = remoteServer(id: configuration.stage35RemoteServerID), !server.discoveredModels.isEmpty {
                return server.discoveredModels
            }
            return Stage35QAEngine.remoteLAN.recommendedModels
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
            configuration.translatorModel = MemoryBudgetPolicy.recommendedLocalLLMModelID(forBudgetGB: budgetGB)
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

        undoManager?.registerUndo(withTarget: self) { [weak undoManager] manager in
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

        undoManager?.registerUndo(withTarget: self) { [weak undoManager] manager in
            manager.hasManualStage2ModelOverride = previousManualOverride
            manager.restoreConfiguration(previous, actionName: actionName, undoManager: undoManager)
        }
        undoManager?.setActionName(actionName)
    }

    private func restoreConfiguration(_ config: EngineConfiguration, actionName: String, undoManager: UndoManager?) {
        let current = configuration
        configuration = config
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] manager in
            manager.restoreConfiguration(current, actionName: actionName, undoManager: undoManager)
        }
        undoManager?.setActionName(actionName)
    }

    func readinessContext(_ modelCache: ModelCacheManager, language: String = "jpn") -> EngineReadinessContext {
        var context = EngineReadinessContext()
        context.worker = workerSync?.installation ?? WorkerInstallation()
        context.requireWavLM = workerSync?.selectedExtras.contains(.diarization) == true
        for model in modelCache.statuses where model.presence == .verified && model.id != modelCache.downloadingModelID {
            context.verifiedModels.insert(model.spec.repoID)
            if model.hasCTranslateWeights { context.cTranslateModels.insert(model.spec.repoID) }
        }
        context.sourceLanguage = language
        context.speechInventory = speechInventory
        // Availability is observable metadata. Read it live so Settings updates as macOS prepares the model.
        if configuration.translatorEngine == .appleFoundationModels || configuration.stage35Engine == .appleFoundationModels {
            context.foundationAvailability = SystemLanguageModel.default.availability
        }
        context.visionFallback = modelCache.recommendedVisionModelID
        context.llmFallback = modelCache.recommendedLocalLLMModelID
        context.keys = Set(keyPresence.compactMap { $0.value ? $0.key : nil })
        context.failedKeys = rejectedKeys
        context.profiles = remoteServers
        context.probes = probes
        return context
    }

    func check(for stage: PipelineStage, modelCache: ModelCacheManager, speechLocale: String? = nil) -> EngineCheck {
        let config = stage == .stage15AudioSTT && configuration.stage15Engine == .appleSpeechAnalyzer
            ? configuration.forEpisode(languageOverride: speechLocale) : configuration
        let check = EngineRegistry.readiness(for: stage, config: config, context: readinessContext(modelCache))
        return check.status.isReady ? EngineCheck(.ready(testLatency[stage])) : check
    }

    func status(for stage: PipelineStage, modelCache: ModelCacheManager) -> EngineReadinessStatus {
        check(for: stage, modelCache: modelCache).status
    }

    func refreshSpeechInventory() async {
        guard configuration.stage15Engine == .appleSpeechAnalyzer else {
            speechInventory = nil
            return
        }
        let inventory = await AppleSpeechAnalyzerRunner.inventory()
        guard !Task.isCancelled, configuration.stage15Engine == .appleSpeechAnalyzer else { return }
        speechInventory = inventory
    }

    @ObservationIgnored private var speechObservation: NSKeyValueObservation?

    func downloadSpeechModel(_ locale: String) {
        guard speechDownload == nil, speechInventory?.check(locale).status == .weightsNotDownloaded else { return }
        downloadingSpeechLocale = locale
        speechMessage = nil
        let run = activityCenter?.start("Download Speech Model", page: nil, settings: .engines, step: locale) { [weak self] in self?.cancelSpeechDownload() }
        speechDownload = Task { [weak self] in
            defer { run?.finish() }
            guard let self else { return }
            defer {
                speechObservation = nil
                speechProgress = nil
                downloadingSpeechLocale = nil
                speechDownload = nil
            }
            do {
                try await AppleSpeechAnalyzerRunner.download(locale) { progress in
                    await MainActor.run {
                        self.speechProgress = progress
                        self.speechObservation = progress.observe(\.fractionCompleted, options: [.initial, .new]) { value, _ in
                            let fraction = value.fractionCompleted
                            Task { @MainActor in run?.report(fraction: fraction) }
                        }
                    }
                }
                try Task.checkCancellation()
                speechInventory = await AppleSpeechAnalyzerRunner.inventory()
                if speechInventory?.check(locale).status.isReady != true {
                    speechMessage = "macOS has not confirmed installation for \(locale). Test Engine again."
                    run?.finish(error: speechMessage)
                }
            } catch {
                run?.fail(error)
                speechMessage = Task.isCancelled ? "Download cancelled." : error.localizedDescription
            }
        }
    }

    func openAppleIntelligenceSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    func cancelSpeechDownload() {
        speechDownload?.cancel()
        speechProgress?.cancel()
    }

    func refreshReadiness(for stages: [PipelineStage], modelCache: ModelCacheManager) async {
        let config = configuration
        let endpoints = readinessContext(modelCache).endpoints(for: stages, config: config)
        for stage in stages { testLatency[stage] = nil }
        if stages.contains(.stage15AudioSTT) { await refreshSpeechInventory() }
        guard !Task.isCancelled else { return }
        if stages.contains(where: { config.usesAppleEngine(for: $0) }),
           !EngineRegistry.requiresWorker(for: stages, config: config) { return }
        refreshKeyPresence()
        async let servers: Void = probe(endpoints, discover: false)
        async let disk: Void = modelCache.refreshAsync()
        await workerSync?.verifyInstallation(whisperModel: config.stage15Engine == .whisperCpp ? config.stage15Model : "")
        await presenceTask?.value
        _ = await (servers, disk)
    }

    func testEngine(
        for stage: PipelineStage, dependencies _: DependencyManager, modelCache: ModelCacheManager,
        workerSync: WorkerSyncService, speechLocale: String? = nil
    ) async {
        guard testingStages.insert(stage).inserted else { return }
        defer { testingStages.remove(stage) }
        let config = configuration
        let start = ContinuousClock.now
        if !config.usesAppleEngine(for: stage) { workerSync.syncSourcesOnLaunch() }
        await refreshReadiness(for: [stage], modelCache: modelCache)
        guard !Task.isCancelled, config == configuration else { return }
        let requirements = readinessContext(modelCache)
        if requirements.keys.contains(.gemini), !Store.isOverridden,
           requirements.primaryAccount(for: stage, config: config) == .gemini {
            await refreshGeminiModels()
        }
        guard !Task.isCancelled, config == configuration else { return }
        let elapsed = (ContinuousClock.now - start).components
        guard check(for: stage, modelCache: modelCache, speechLocale: speechLocale).status.isReady else { return }
        testLatency[stage] = "\(max(1, elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000)) ms"
    }

    private func credentialChanged(_ account: APIKeyAccount) {
        credentialRevision &+= 1
        rejectedKeys.remove(account)
        testLatency.removeAll()
    }

    func recordAuthenticationFailure(_ error: Error, stage: PipelineStage, config: EngineConfiguration, revision: Int) {
        guard revision == credentialRevision else { return }
        // The short form for banners can leave out the provider's error code.
        let message = [error.localizedDescription, (error as? WorkerProtocolError)?.diagnosticText ?? ""].joined(separator: " ").lowercased()
        guard message.contains(/\b(401|403|unauthorized|unauthenticated|invalid_api_key|api_key_invalid)\b/)
            || message.contains("invalid api key") else { return }
        var context = EngineReadinessContext()
        context.profiles = remoteServers
        if let account = context.primaryAccount(for: stage, config: config) {
            rejectedKeys.insert(account)
        } else if let endpoint = context.primaryEndpoint(for: stage, config: config) {
            probes[endpoint] = .authFailed
        }
    }

    private func persistConfiguration() {
        guard usesDefaults else { return }
        if let data = try? JSONEncoder().encode(configuration) {
            defaults.set(data, forKey: Self.configDefaultsKey)
        }
    }

    private func persistCustomSnapshot() {
        guard usesDefaults, let savedCustomConfiguration else { return }
        if let data = try? JSONEncoder().encode(savedCustomConfiguration) {
            defaults.set(data, forKey: Self.customSnapshotKey)
        }
    }
}
