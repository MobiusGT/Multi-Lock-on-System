import Foundation
import MultiLockOnSystemKit

/// Snapshot of live Stage 3.5 Translation QA progress (including rate-limit waits).
nonisolated struct Stage35ProgressUpdate: Equatable, Sendable {
    let fraction: Double?
    let completion: CueCompletion?
    let message: String
    let isRateLimited: Bool
    let retryAfterSeconds: Double?
    let quotaScope: String?

    nonisolated init(
        fraction: Double?,
        message: String,
        completion: CueCompletion? = nil,
        isRateLimited: Bool = false,
        retryAfterSeconds: Double? = nil,
        quotaScope: String? = nil
    ) {
        self.fraction = fraction.map { min(max(0.0, $0), 1.0) }
        self.completion = completion
        self.message = message
        self.isRateLimited = isRateLimited
        self.retryAfterSeconds = retryAfterSeconds
        self.quotaScope = quotaScope
    }
}

/// Pure Sendable request for optional off-main Stage 3.5 Translation / Idiom QA.
struct Stage35RunRequest: Sendable {
    let jobUID: UUID
    let cues: [WorkerQACueInput]
    let preset: ShowPresetSnapshot
    let engines: EngineConfiguration
    let resolvedBaseURL: String?
    let fallbackEngine: String?
    let fallbackModel: String?
    let fallbackBaseURL: String?
    let launchConfiguration: WorkerLaunchConfiguration?
    let cacheRootDirectory: URL
    let stage35Fingerprint: String
    let mockBatchResponses: [String]?
}

struct Stage35RunOutcome: Sendable {
    let suggestions: [CachedStage35QASuggestion]
    let batchesProcessed: Int
    let totalBatches: Int
    let memoryReleased: Bool
    let pausedRateLimited: Bool
    let retryAfterSeconds: Double?
    let quotaScope: String?
    let usedCache: Bool
    let wasCancelled: Bool
}

enum Stage35RunnerError: Error, LocalizedError, Sendable {
    case missingCues
    case workerEnvironmentUnavailable
    case missingAPIKey(String)
    case missingRemoteServer
    case missingStage35Result

    var errorDescription: String? {
        switch self {
        case .missingCues:
            "OCR cues must exist before running Stage 3.5 Translation QA."
        case .workerEnvironmentUnavailable:
            "Python worker environment is not synced. Run Install / Update in Settings > Dependencies."
        case .missingAPIKey(let label):
            "Save your \(label) in Settings > Engines & Pipeline before running Stage 3.5 Translation QA."
        case .missingRemoteServer:
            "Select or add a compatible LAN / Remote Server in Settings > Engines & Pipeline for Stage 3.5 QA."
        case .missingStage35Result:
            "Python worker finished without returning a Stage 3.5 QA result."
        }
    }
}

/// Executes optional advisory-only Stage 3.5 Translation / Idiom QA off the main actor via Apple Intelligence or `WorkerProcessClient`,
/// persisting `jobs/<jobID>/stage35/qa.json` and NEVER modifying user subtitle text directly.
enum Stage35Runner {
    nonisolated static func secretEnvironment(
        for engine: Stage35QAEngine,
        remoteServer: RemoteServerProfile? = nil,
        readSecret: (APIKeyAccount) -> String?,
        readRemoteToken: ((RemoteServerProfile) -> String?)? = nil
    ) throws -> [String: String] {
        if engine == .remoteLAN {
            guard let server = remoteServer, server.kind.supportsVisionAndLLM else {
                throw Stage35RunnerError.missingRemoteServer
            }
            return try WorkerEndpointRole.primary.remoteEnvironment(server, token: readRemoteToken?(server))
        }

        if engine == .geminiAPI {
            guard let key = readSecret(.gemini)?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
                throw Stage35RunnerError.missingAPIKey(APIKeyAccount.gemini.label)
            }
            return try WorkerEndpointRole.primary.environment(provider: .gemini, key: key)
        }

        if engine == .openAICustom {
            let account: APIKeyAccount = .translationQA
            let preferred = readSecret(account)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let key = preferred.isEmpty ? readSecret(.openAICustom)?.trimmingCharacters(in: .whitespacesAndNewlines) : preferred
            guard let key, !key.isEmpty else {
                throw Stage35RunnerError.missingAPIKey(account.label)
            }
            return try WorkerEndpointRole.primary.environment(provider: .openai, key: key)
        }

        return [:]
    }

    nonisolated static func run(
        request: Stage35RunRequest,
        processBox: WorkerProcessBox,
        checkpoint: AppleBatchCheckpoint? = nil,
        onProgress: @escaping @Sendable (Stage35ProgressUpdate) -> Void
    ) async throws -> Stage35RunOutcome {
        guard !request.cues.isEmpty else {
            throw Stage35RunnerError.missingCues
        }

        let cacheManager = StageCacheManager(rootDirectory: request.cacheRootDirectory)
        let stage35Dir = cacheManager.stage35QAURL(for: request.jobUID).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: stage35Dir, withIntermediateDirectories: true)

        if request.engines.stage35Engine == .disabled {
            try cacheManager.saveStage35QA([], fingerprint: request.stage35Fingerprint, jobUID: request.jobUID)
            onProgress(Stage35ProgressUpdate(fraction: 1.0, message: "Stage 3.5 Translation QA disabled."))
            return Stage35RunOutcome(
                suggestions: [],
                batchesProcessed: 0,
                totalBatches: 0,
                memoryReleased: false,
                pausedRateLimited: false,
                retryAfterSeconds: nil,
                quotaScope: nil,
                usedCache: false,
                wasCancelled: false
            )
        }

        if request.engines.stage35Engine == .appleFoundationModels {
            return try await AppleFoundationModelsRunner(checkpoint: checkpoint).audit(request, progress: onProgress)
        }
        guard let launch = request.launchConfiguration else { throw Stage35RunnerError.workerEnvironmentUnavailable }

        let clampedThinking = GeminiModelCatalog.clampedThinkingLevel(
            request.engines.stage35GeminiThinkingLevel,
            for: request.engines.stage35Model
        )
        let glossaryInputs = request.preset.glossaryEntries.map {
            WorkerGlossaryTerm(term: $0.term, reading: $0.readingOrAlias, category: $0.category)
        }

        let characterSheetContext = request.preset.characterSheet.flatMap {
            CharacterSheetPromptFormatter.translationQAContext(for: $0)
        }

        let payload = WorkerStage35QAPayload(
            jobID: request.jobUID.uuidString,
            sourceLanguage: request.preset.sourceLanguage,
            engine: request.engines.stage35Engine.rawValue,
            model: request.engines.stage35Model,
            thinkingLevel: clampedThinking.rawValue,
            temperature: request.engines.stage35Temperature,
            baseURL: request.resolvedBaseURL,
            batchSize: 20,
            glossary: glossaryInputs,
            cues: request.cues,
            outputDir: stage35Dir.path,
            checkpointFingerprint: request.stage35Fingerprint,
            maxRateLimitWaitSeconds: request.engines.geminiMaxRateLimitWaitSeconds,
            dailyQuotaAction: request.engines.geminiDailyQuotaAction == .fallbackLocalOrLAN ? "fallback" : "pause",
            fallbackEngine: request.fallbackEngine,
            fallbackModel: request.fallbackModel,
            fallbackBaseURL: request.fallbackBaseURL,
            characterSheetContext: characterSheetContext,
            mockBatchResponses: request.mockBatchResponses
        )

        let execution = try await WorkerProcessClient.execute(
            request: .stage35QA(payload),
            launch: launch.scoped(to: .primary, including: payload.fallbackEngine == nil ? [] : [.fallback]),
            processBox: processBox
        ) { event in
            switch event.kind {
            case .progress:
                onProgress(
                    Stage35ProgressUpdate(
                        fraction: event.fraction,
                        message: event.message ?? "Auditing translations…",
                        completion: event.cueCompletion
                    )
                )
            case .rateLimited:
                onProgress(
                    Stage35ProgressUpdate(
                        fraction: nil,
                        message: event.message ?? "Rate limited — waiting before retrying Stage 3.5 QA batch…",
                        isRateLimited: true,
                        retryAfterSeconds: event.retryAfterSeconds,
                        quotaScope: event.quotaScope
                    )
                )
            case .memory:
                onProgress(Stage35ProgressUpdate(fraction: nil, message: event.message ?? "Releasing unified memory…"))
            case .log, .result, .error:
                break
            }
        }

        guard let result = execution.terminalEvent.stage35Result else {
            throw Stage35RunnerError.missingStage35Result
        }

        var expected = Set(request.cues.map(\.id))
        let suggestions = result.suggestions.filter { expected.remove($0.cueID) != nil }.map {
            CachedStage35QASuggestion(
                cueID: $0.cueID,
                originalEnglish: $0.originalEnglish,
                alignedSourceSTT: $0.alignedSourceSTT,
                suggestedRevision: $0.suggestedRevision,
                rationale: $0.rationale,
                isAIGenerated: true,
                speakerLabel: $0.speakerLabel
            )
        }

        let paused = result.pausedRateLimited == true
        if !paused {
            try cacheManager.saveStage35QA(
                suggestions,
                fingerprint: request.stage35Fingerprint,
                jobUID: request.jobUID,
                tokenUsage: result.usage
            )
            onProgress(
                Stage35ProgressUpdate(
                    fraction: 1.0,
                    message: "Stage 3.5 QA complete (\(suggestions.count) advisory notes)"
                )
            )
        }

        return Stage35RunOutcome(
            suggestions: suggestions,
            batchesProcessed: result.completedBatches ?? result.batchesProcessed,
            totalBatches: result.totalBatches ?? max(1, result.batchesProcessed),
            memoryReleased: result.memoryReleased,
            pausedRateLimited: paused,
            retryAfterSeconds: result.retryAfterSeconds,
            quotaScope: result.quotaScope,
            usedCache: false,
            wasCancelled: false
        )
    }
}
