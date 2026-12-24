import Foundation
import MultiLockOnSystemKit

/// Resolved provider target for on-demand AI line polishing in `Sub Compare`.
nonisolated struct LinePolishProviderTarget: Equatable, Sendable {
    static let apple = Self(engine: TranslatorEngine.appleFoundationModels.rawValue,
                            model: "SystemLanguageModel", baseURL: nil, remoteServer: nil, apiKeyAccount: nil)

    let engine: String
    /// The ID that Settings shows, also for a model on this Mac.
    let model: String
    let baseURL: String?
    let remoteServer: RemoteServerProfile?
    let apiKeyAccount: APIKeyAccount?
    /// 18j: where an installed local model is. The worker loads exactly this folder and never asks Hugging Face.
    var modelFolder: String? = nil

    /// What the worker gets as its model. A local model without its folder never reaches a worker, because the loader would
    /// take the ID for something to download.
    var workerModel: String {
        get throws {
            guard LocalLLMSupport.loadsPerRequest(engine: engine, baseURL: baseURL) else { return model }
            guard let modelFolder else { throw LinePolishRunnerError.localModelNotInstalled(model) }
            return modelFolder
        }
    }
}

struct LinePolishRunRequest: Sendable {
    let target: LinePolishProviderTarget
    let sourceLanguage: String
    let currentMasterText: String
    let candidates: [WorkerPolishCandidate]
    let originalCC: String
    let romaji: String
    let aiTranslation: String
    let prevContext: [WorkerPolishContextLine]
    let nextContext: [WorkerPolishContextLine]
    let glossary: [WorkerGlossaryTerm]
    let toneHint: String?
    let durationMs: Int?
    let speakerLabel: String?
    let speakerDescription: String?
    let honorificsPolicy: String?
    let userNudge: String?
    let maxRateLimitWaitSeconds: Int
    let launchConfiguration: WorkerLaunchConfiguration?
    let mockResponses: [String]?

    init(
        target: LinePolishProviderTarget,
        sourceLanguage: String,
        currentMasterText: String,
        candidates: [WorkerPolishCandidate],
        originalCC: String,
        romaji: String,
        aiTranslation: String,
        prevContext: [WorkerPolishContextLine],
        nextContext: [WorkerPolishContextLine],
        glossary: [WorkerGlossaryTerm],
        toneHint: String?,
        durationMs: Int? = nil,
        speakerLabel: String? = nil,
        speakerDescription: String? = nil,
        honorificsPolicy: String? = nil,
        userNudge: String? = nil,
        maxRateLimitWaitSeconds: Int,
        launchConfiguration: WorkerLaunchConfiguration?,
        mockResponses: [String]? = nil
    ) {
        self.target = target
        self.sourceLanguage = sourceLanguage
        self.currentMasterText = currentMasterText
        self.candidates = candidates
        self.originalCC = originalCC
        self.romaji = romaji
        self.aiTranslation = aiTranslation
        self.prevContext = prevContext
        self.nextContext = nextContext
        self.glossary = glossary
        self.toneHint = toneHint
        self.durationMs = durationMs
        self.speakerLabel = speakerLabel
        self.speakerDescription = speakerDescription
        self.honorificsPolicy = honorificsPolicy
        self.userNudge = userNudge
        self.maxRateLimitWaitSeconds = maxRateLimitWaitSeconds
        self.launchConfiguration = launchConfiguration
        self.mockResponses = mockResponses
    }
}

struct LinePolishRunOutcome: Equatable, Sendable {
    let suggestions: [LinePolishSuggestion]
    let provider: String
    let model: String
    let retriedForScript: Bool
    let memoryReleased: Bool
}

enum LinePolishRunnerError: Error, LocalizedError, Sendable {
    case workerEnvironmentUnavailable
    case missingAPIKey(String)
    case missingRemoteServer
    case missingPolishResult
    case unsupportedProvider
    case emptyLine
    case noLocalModel
    case localModelNotInstalled(String)

    var errorDescription: String? {
        switch self {
        case .workerEnvironmentUnavailable:
            "Python worker environment is not synced. Run Install / Update in Settings > Dependencies."
        case .missingAPIKey(let label):
            "Save your \(label) in Settings > Engines & Pipeline to use AI Line Polish."
        case .missingRemoteServer:
            "Select a configured Remote / LAN Server in Settings > Engines & Pipeline."
        case .missingPolishResult:
            "Python worker finished without returning polish suggestions."
        case .unsupportedProvider:
            "Select a text LLM for QA or translation to use AI Line Polish."
        case .emptyLine:
            "Select a row with subtitle text or reference dialogue before asking AI to polish."
        case .noLocalModel:
            "Choose an installed local model in Settings → Engines & Pipelines."
        case .localModelNotInstalled(let name):
            "\(name) is not installed — install it in Settings → Dependencies"
        }
    }
}

/// Off-main runner using Apple Intelligence or invoking `polish_line` in the local Python worker with strict English + Romanization-only guard.
enum LinePolishRunner {
    /// Picks the best configured text LLM from `EngineConfiguration` (preferring Stage 3.5 QA when enabled,
    /// else Stage 2.5 Translator when LLM-backed).
    /// - Parameter installedModel: Returns the folder of an installed local model and throws for any other. Only a caller that
    ///   shows the target and never runs it leaves this out.
    nonisolated static func resolveTarget(
        engines: EngineConfiguration,
        remoteServers: [RemoteServerProfile],
        installedModel: (String) throws -> String? = { _ in nil }
    ) throws -> LinePolishProviderTarget {
        switch engines.stage35Engine {
        case .appleFoundationModels: return .apple
        case .geminiAPI:
            return LinePolishProviderTarget(
                engine: "geminiAPI",
                model: engines.stage35Model.isEmpty ? GeminiModelCatalog.defaultQAModelID : engines.stage35Model,
                baseURL: nil,
                remoteServer: nil,
                apiKeyAccount: .gemini
            )
        case .openAICustom:
            return LinePolishProviderTarget(
                engine: "openAICustom",
                model: engines.stage35Model.isEmpty ? "gpt-6-luna" : engines.stage35Model,
                baseURL: nil,
                remoteServer: nil,
                apiKeyAccount: .translationQA
            )
        case .localLLM:
            return LinePolishProviderTarget(
                engine: "localLLM",
                model: engines.stage35Model,
                baseURL: nil,
                remoteServer: nil,
                apiKeyAccount: nil,
                modelFolder: try installedModel(engines.stage35Model)
            )
        case .remoteLAN:
            guard let server = remoteServers.first(where: {
                $0.id == engines.stage35RemoteServerID && $0.kind.supportsVisionAndLLM
            }) else { throw LinePolishRunnerError.missingRemoteServer }
            return LinePolishProviderTarget(
                engine: "remoteLAN",
                model: engines.stage35Model.isEmpty ? (server.discoveredModels.first ?? "qwen3.8:27b") : engines.stage35Model,
                baseURL: try RemoteServerDiscovery.validatedBaseURL(RemoteServerDiscovery.inferenceBaseURL(for: server)),
                remoteServer: server,
                apiKeyAccount: nil
            )
        case .disabled:
            break
        }

        // Fall back cleanly to Stage 2.5 Translator LLM if configured
        switch engines.translatorEngine {
        case .appleFoundationModels: return .apple
        case .cloudLLM:
            let model = engines.translatorModel.isEmpty ? GeminiModelCatalog.defaultVisionModelID : engines.translatorModel
            let isGemini = model.lowercased().hasPrefix("gemini")
            return LinePolishProviderTarget(
                engine: isGemini ? "geminiAPI" : "cloudLLM",
                model: model,
                baseURL: nil,
                remoteServer: nil,
                apiKeyAccount: isGemini ? .gemini : .openAICustom
            )
        case .localLLM:
            return LinePolishProviderTarget(
                engine: "localLLM",
                model: engines.translatorModel,
                baseURL: nil,
                remoteServer: nil,
                apiKeyAccount: nil,
                modelFolder: try installedModel(engines.translatorModel)
            )
        case .remoteLAN:
            guard let server = remoteServers.first(where: {
                $0.id == engines.stage25RemoteServerID && $0.kind.supportsVisionAndLLM
            }) else { throw LinePolishRunnerError.missingRemoteServer }
            return LinePolishProviderTarget(
                engine: "remoteLAN",
                model: engines.translatorModel.isEmpty ? (server.discoveredModels.first ?? "qwen3.8:27b") : engines.translatorModel,
                baseURL: try RemoteServerDiscovery.validatedBaseURL(RemoteServerDiscovery.inferenceBaseURL(for: server)),
                remoteServer: server,
                apiKeyAccount: nil
            )
        case .deepl, .disabled:
            throw LinePolishRunnerError.unsupportedProvider
        }
    }

    nonisolated static func secretEnvironment(
        for target: LinePolishProviderTarget,
        readSecret: (APIKeyAccount) -> String?,
        readRemoteToken: ((RemoteServerProfile) -> String?)? = nil
    ) throws -> [String: String] {
        if target.engine == "remoteLAN" {
            guard let server = target.remoteServer, server.kind.supportsVisionAndLLM else {
                throw LinePolishRunnerError.missingRemoteServer
            }
            return try WorkerEndpointRole.primary.remoteEnvironment(server, token: readRemoteToken?(server))
        }

        if target.engine == "geminiAPI" {
            guard let key = readSecret(.gemini)?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
                throw LinePolishRunnerError.missingAPIKey(APIKeyAccount.gemini.label)
            }
            return try WorkerEndpointRole.primary.environment(provider: .gemini, key: key)
        }

        if target.engine == "openAICustom" || target.engine == "cloudLLM" || target.engine == "anthropic" {
            let account: APIKeyAccount = target.apiKeyAccount ?? .translationQA
            let preferred = readSecret(account)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let key = preferred.isEmpty ? readSecret(.openAICustom)?.trimmingCharacters(in: .whitespacesAndNewlines) : preferred
            guard let key, !key.isEmpty else {
                throw LinePolishRunnerError.missingAPIKey(account.label)
            }
            let isAnthropic = target.engine == "anthropic" || target.model.lowercased().contains("claude")
            return try WorkerEndpointRole.primary.environment(
                provider: isAnthropic ? .anthropic : .openai,
                baseURL: target.baseURL,
                key: key
            )
        }

        return [:]
    }

    nonisolated static func run(
        request: LinePolishRunRequest,
        processBox: WorkerProcessBox,
        wiredLimit: MetalWiredLimitLeaseManager = .shared,
        onProgress: @escaping @Sendable (String) -> Void
    ) async throws -> LinePolishRunOutcome {
        let hasText = !request.currentMasterText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !request.candidates.isEmpty
            || !request.originalCC.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard hasText else {
            throw LinePolishRunnerError.emptyLine
        }

        let effectiveEngine: String = {
            if (request.target.engine == "openAICustom" || request.target.engine == "cloudLLM"),
               request.target.model.lowercased().contains("claude")
            {
                return "anthropic"
            }
            return request.target.engine
        }()

        if request.target == .apple {
            return try await AppleFoundationModelsRunner().polish(request)
        }
        guard let launch = request.launchConfiguration else { throw LinePolishRunnerError.workerEnvironmentUnavailable }
        let payload = WorkerPolishLinePayload(
            engine: effectiveEngine,
            model: try request.target.workerModel,
            baseURL: request.target.baseURL,
            temperature: 0.35,
            sourceLanguage: request.sourceLanguage,
            currentMasterText: request.currentMasterText,
            candidateLines: request.candidates,
            originalCC: request.originalCC,
            romaji: request.romaji,
            aiTranslation: request.aiTranslation,
            prevContext: request.prevContext,
            nextContext: request.nextContext,
            glossary: request.glossary,
            toneHint: request.toneHint,
            durationMs: request.durationMs,
            speakerLabel: request.speakerLabel,
            speakerDescription: request.speakerDescription,
            honorificsPolicy: request.honorificsPolicy,
            userNudge: request.userNudge,
            maxRateLimitWaitSeconds: request.maxRateLimitWaitSeconds,
            mockResponses: request.mockResponses
        )

        let execution = try await WorkerProcessClient.execute(
            request: .polishLine(payload),
            launch: launch.scoped(to: .primary),
            processBox: processBox,
            wiredLimit: wiredLimit
        ) { event in
            if let message = event.message, !message.isEmpty {
                onProgress(message)
            }
        }

        guard let result = execution.terminalEvent.polishLineResult else {
            throw LinePolishRunnerError.missingPolishResult
        }

        return LinePolishRunOutcome(
            suggestions: result.suggestions,
            provider: result.provider,
            model: result.model,
            retriedForScript: result.retriedForScript,
            memoryReleased: result.memoryReleased
        )
    }

    // MARK: - S-056 Hybrid Spoiler-Free Chapters (`generate_chapters`)

    nonisolated static func runGenerateChapters(
        request: ChapterGenerationRunRequest,
        processBox: WorkerProcessBox,
        onProgress: @escaping @Sendable (String) -> Void
    ) async throws -> ChapterGenerationRunOutcome {
        let effectiveEngine: String = {
            if (request.target.engine == "openAICustom" || request.target.engine == "cloudLLM"),
               request.target.model.lowercased().contains("claude")
            {
                return "anthropic"
            }
            return request.target.engine
        }()

        if request.target == .apple {
            return try await AppleFoundationModelsRunner().chapters(request)
        }
        guard let launch = request.launchConfiguration else { throw LinePolishRunnerError.workerEnvironmentUnavailable }
        let payload = WorkerGenerateChaptersPayload(
            engine: effectiveEngine,
            model: try request.target.workerModel,
            baseURL: request.target.baseURL,
            temperature: 0.25,
            mode: request.mode.rawValue,
            sourceLanguage: request.sourceLanguage,
            honorificsPolicy: request.honorificsPolicy,
            episodeTitle: request.episodeTitle,
            durationMs: request.durationMs,
            existingChapters: request.existingChapters,
            candidateChapters: request.candidateChapters,
            sceneCutMs: request.sceneCutMs,
            cues: request.cues,
            glossary: request.glossary,
            maxRateLimitWaitSeconds: request.maxRateLimitWaitSeconds,
            mockResponses: request.mockResponses
        )

        let execution = try await WorkerProcessClient.execute(
            request: .generateChapters(payload),
            launch: launch.scoped(to: .primary),
            processBox: processBox,
            deadline: LocalLLMSupport.deadline(engine: payload.engine, baseURL: payload.baseURL, seconds: 240)
        ) { event in
            if let message = event.message, !message.isEmpty {
                onProgress(message)
            }
        }

        guard let result = execution.terminalEvent.chaptersResult else {
            throw ChapterGenerationRunnerError.missingChaptersResult
        }

        let drafts: [ChapterDraft] = result.chapters.enumerated().map { idx, out in
            let existingOriginal = request.mode == .renameExisting && idx < request.existingChapters.count
                ? request.existingChapters[idx].title
                : nil
            return ChapterDraft(
                title: out.title,
                startMs: out.startMs,
                endMs: out.endMs,
                kind: MediaChapterKind(rawValue: out.kind) ?? ChapterHelper.classify(title: out.title, durationMs: max(0, out.endMs - out.startMs)),
                isConfirmed: !out.unsure,
                isUnsure: out.unsure,
                unsureReason: out.unsureReason.isEmpty ? nil : out.unsureReason,
                originalTitle: existingOriginal,
                sourceNote: request.mode == .renameExisting ? "AI Renamed" : "AI Spoiler-Free"
            )
        }

        let normalized = ChapterMetadataEngine.normalizeChapters(
            drafts,
            durationMs: request.durationMs > 0 ? request.durationMs : nil
        )

        return ChapterGenerationRunOutcome(
            chapters: normalized,
            mode: request.mode,
            provider: result.provider,
            model: result.model,
            memoryReleased: result.memoryReleased
        )
    }
}

struct ChapterGenerationRunRequest: Sendable {
    let target: LinePolishProviderTarget
    let mode: ChapterWorkflowMode
    let sourceLanguage: String
    let honorificsPolicy: String
    let episodeTitle: String
    let durationMs: Int
    let existingChapters: [WorkerChapterInput]
    let candidateChapters: [WorkerChapterInput]
    let sceneCutMs: [Int]
    let cues: [WorkerChapterCueInput]
    let glossary: [WorkerGlossaryTerm]
    let maxRateLimitWaitSeconds: Int
    let launchConfiguration: WorkerLaunchConfiguration?
    let mockResponses: [String]?

    init(
        target: LinePolishProviderTarget,
        mode: ChapterWorkflowMode,
        sourceLanguage: String,
        honorificsPolicy: String,
        episodeTitle: String,
        durationMs: Int,
        existingChapters: [WorkerChapterInput] = [],
        candidateChapters: [WorkerChapterInput] = [],
        sceneCutMs: [Int] = [],
        cues: [WorkerChapterCueInput] = [],
        glossary: [WorkerGlossaryTerm] = [],
        maxRateLimitWaitSeconds: Int = 60,
        launchConfiguration: WorkerLaunchConfiguration?,
        mockResponses: [String]? = nil
    ) {
        self.target = target
        self.mode = mode
        self.sourceLanguage = sourceLanguage
        self.honorificsPolicy = honorificsPolicy
        self.episodeTitle = episodeTitle
        self.durationMs = max(0, durationMs)
        self.existingChapters = existingChapters
        self.candidateChapters = candidateChapters
        self.sceneCutMs = sceneCutMs
        self.cues = cues
        self.glossary = glossary
        self.maxRateLimitWaitSeconds = maxRateLimitWaitSeconds
        self.launchConfiguration = launchConfiguration
        self.mockResponses = mockResponses
    }
}

struct ChapterGenerationRunOutcome: Equatable, Sendable {
    let chapters: [ChapterDraft]
    let mode: ChapterWorkflowMode
    let provider: String
    let model: String
    let memoryReleased: Bool
}

enum ChapterGenerationRunnerError: Error, LocalizedError, Sendable {
    case missingChaptersResult

    var errorDescription: String? {
        switch self {
        case .missingChaptersResult:
            "Python worker finished without returning generated chapters."
        }
    }
}

extension AppModel {
    /// Resolve the text role before any worker setup or access to credentials.
    func textEngineLaunch(override: WorkerLaunchConfiguration?, mocked: Bool) throws
        -> (LinePolishProviderTarget, WorkerLaunchConfiguration?) {
        let target = try LinePolishRunner.resolveTarget(
            engines: engines.configuration, remoteServers: engines.remoteServers,
            installedModel: { mocked ? $0 : try modelCache.installedModelFolder($0) }
        )
        if target == .apple { return (target, nil) }
        guard var launch = stageWorkerLaunch(native: false, override: override) else {
            throw LinePolishRunnerError.workerEnvironmentUnavailable
        }
        if !mocked {
            let secrets = try LinePolishRunner.secretEnvironment(
                for: target, readSecret: { try? engines.secretStore.read(account: $0) },
                readRemoteToken: { [weak self] in self?.engines.readRemoteServerToken(for: $0) }
            )
            try launch.setEndpointEnvironment(secrets, for: .primary)
        }
        return (target, launch.scoped(to: .primary))
    }
}
