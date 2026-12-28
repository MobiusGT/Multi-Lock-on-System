import Foundation
import MultiLockOnSystemKit

/// Snapshot of live Stage 2.5 progress (including rate-limit waits).
nonisolated struct Stage25ProgressUpdate: Equatable, Sendable {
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

/// Pure Sendable request for off-main Stage 2.5 STT Romanization & JP->EN Translation Enrichment.
struct Stage25RunRequest: Sendable {
    let jobUID: UUID
    let sttSegments: [CachedSTTSegment]
    let preset: ShowPresetSnapshot
    /// 12-9b: the active Show Preset policy. Custom rules travel in `preset.customHonorifics`.
    let honorificsPolicy: HonorificsPolicy
    let engines: EngineConfiguration
    let resolvedBaseURL: String?
    let fallbackEngine: String?
    let fallbackModel: String?
    let fallbackBaseURL: String?
    let launchConfiguration: WorkerLaunchConfiguration?
    let cacheRootDirectory: URL
    let stage25Fingerprint: String
    let mockBatchResponses: [String]?
}

extension Stage25RunRequest {
    /// The lines that lack something this run was asked for. Romaji of the local rules can be empty, and that is its answer.
    nonisolated func unanswered(in segments: [CachedEnrichedSTTSegment]) -> [WorkerStage25MissingLine] {
        func isBlank(_ text: String) -> Bool { text.allSatisfy(\.isWhitespace) }
        return segments.filter { segment in
            !isBlank(segment.text)
                && (engines.translatorEngine != .disabled && isBlank(segment.englishTranslation)
                    || engines.romanizerEngine == .llm && isBlank(segment.romanized))
        }.map { .init(id: $0.id.uuidString, cueID: $0.cueID, startMs: $0.startMs, text: $0.text) }
    }
}

struct Stage25RunOutcome: Sendable {
    let segments: [CachedEnrichedSTTSegment]
    let batchesProcessed: Int
    let totalBatches: Int
    let memoryReleased: Bool
    let pausedRateLimited: Bool
    let retryAfterSeconds: Double?
    let quotaScope: String?
    let usedCache: Bool
    let wasCancelled: Bool
    /// Lines without a valid answer. The stage is complete without them.
    var missingLines: [WorkerStage25MissingLine] = []
}

enum Stage25RunnerError: Error, LocalizedError, Sendable {
    case missingStage15Segments
    case workerEnvironmentUnavailable
    case missingAPIKey(String)
    case missingRemoteServer
    case missingStage25Result

    var errorDescription: String? {
        switch self {
        case .missingStage15Segments:
            "Stage 1.5 Audio STT segments must exist before running Stage 2.5 Enrichment."
        case .workerEnvironmentUnavailable:
            "Python worker environment is not synced. Run Install / Update in Settings > Dependencies."
        case .missingAPIKey(let label):
            "Save your \(label) in Settings > Engines & Pipeline before running Stage 2.5 Enrichment."
        case .missingRemoteServer:
            "Select or add a compatible LAN / Remote Server in Settings > Engines & Pipeline for Stage 2.5."
        case .missingStage25Result:
            "Python worker finished without returning a Stage 2.5 Enrichment result."
        }
    }
}

/// Executes Stage 2.5 STT Romanization & Translation Enrichment off the main actor via Apple Intelligence or `WorkerProcessClient`,
/// passing secrets strictly through subprocess environment variables and persisting `jobs/<jobID>/stage25/enrich.json`.
enum Stage25Runner {
    nonisolated static func secretEnvironment(
        for engine: TranslatorEngine,
        romanizer: RomanizerEngine,
        model: String,
        remoteServer: RemoteServerProfile? = nil,
        readSecret: (APIKeyAccount) -> String?,
        readRemoteToken: ((RemoteServerProfile) -> String?)? = nil
    ) throws -> [String: String] {
        let needsRemote = engine == .remoteLAN
        if needsRemote {
            guard let server = remoteServer, server.kind.supportsVisionAndLLM else {
                throw Stage25RunnerError.missingRemoteServer
            }
            return try WorkerEndpointRole.primary.remoteEnvironment(server, token: readRemoteToken?(server))
        }

        if engine == .deepl {
            guard let key = readSecret(.deepl)?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
                throw Stage25RunnerError.missingAPIKey(APIKeyAccount.deepl.label)
            }
            return try WorkerEndpointRole.primary.environment(provider: .deepl, key: key)
        }

        if engine == .cloudLLM || (engine == .disabled && romanizer == .llm) {
            let isGemini = model.lowercased().hasPrefix("gemini") || model.isEmpty
            let account: APIKeyAccount = isGemini ? .gemini : .openAICustom
            guard let key = readSecret(account)?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
                throw Stage25RunnerError.missingAPIKey(account.label)
            }
            return try WorkerEndpointRole.primary.environment(provider: isGemini ? .gemini : .openai, key: key)
        }

        return [:]
    }

    nonisolated static func run(
        request: Stage25RunRequest,
        processBox: WorkerProcessBox,
        checkpoint: AppleBatchCheckpoint? = nil,
        isCurrent: @escaping @MainActor @Sendable () -> Bool = { true },
        onProgress: @escaping @Sendable (Stage25ProgressUpdate) -> Void
    ) async throws -> Stage25RunOutcome {
        guard !request.sttSegments.isEmpty else {
            throw Stage25RunnerError.missingStage15Segments
        }

        let cacheManager = StageCacheManager(rootDirectory: request.cacheRootDirectory)
        // 21v (S-187): the worker keeps its batches and its own result here, so an unfinished run never touches `enrich.json`,
        // which the app reuses.
        let stage25Dir = cacheManager.stage25EnrichURL(for: request.jobUID).deletingLastPathComponent()
            .appending(path: "run", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: stage25Dir, withIntermediateDirectories: true)

        if request.engines.translatorEngine == .appleFoundationModels {
            return try await AppleFoundationModelsRunner(checkpoint: checkpoint).enrich(request, isCurrent: isCurrent, progress: onProgress)
        }
        guard let launch = request.launchConfiguration else { throw Stage25RunnerError.workerEnvironmentUnavailable }

        let segInputs = request.sttSegments.map {
            WorkerSTTSegmentInput(
                id: $0.id.uuidString,
                startMs: $0.startMs,
                endMs: $0.endMs,
                language: $0.language,
                text: $0.text,
                speakerLabel: $0.speakerLabel,
                primaryDialogueText: $0.primaryDialogueText,
                mossDialogueText: $0.mossDialogueText,
                reconciliationSource: $0.reconciliationSource,
                reconciliationNote: $0.reconciliationNote,
                cueID: $0.cueID
            )
        }
        let glossaryInputs = request.preset.glossaryEntries.map {
            WorkerGlossaryTerm(term: $0.term, reading: $0.readingOrAlias, category: $0.category)
        }

        let payload = WorkerStage25EnrichPayload(
            jobID: request.jobUID.uuidString,
            sourceLanguage: request.preset.sourceLanguage,
            romanizerEngine: request.engines.romanizerEngine.rawValue,
            translatorEngine: request.engines.translatorEngine.rawValue,
            translatorModel: request.engines.translatorModel,
            baseURL: request.resolvedBaseURL,
            batchSize: request.engines.stage25BatchSize,
            temperature: request.engines.stage25Temperature,
            glossary: glossaryInputs,
            segments: segInputs,
            outputDir: stage25Dir.path,
            checkpointFingerprint: request.stage25Fingerprint,
            maxRateLimitWaitSeconds: request.engines.geminiMaxRateLimitWaitSeconds,
            dailyQuotaAction: request.engines.geminiDailyQuotaAction == .fallbackLocalOrLAN ? "fallback" : "pause",
            fallbackEngine: request.fallbackEngine,
            fallbackModel: request.fallbackModel,
            fallbackBaseURL: request.fallbackBaseURL,
            mockBatchResponses: request.mockBatchResponses,
            honorificsPolicy: request.honorificsPolicy,
            customHonorifics: request.preset.customHonorifics
        )

        let execution = try await WorkerProcessClient.execute(
            request: .stage25Enrich(payload),
            launch: launch.scoped(to: .primary, including: payload.fallbackEngine == nil ? [] : [.fallback]),
            processBox: processBox
        ) { event in
            switch event.kind {
            case .progress:
                onProgress(
                    Stage25ProgressUpdate(
                        fraction: event.fraction,
                        message: event.message ?? "Enriching STT segments…",
                        completion: event.cueCompletion
                    )
                )
            case .rateLimited:
                onProgress(
                    Stage25ProgressUpdate(
                        fraction: nil,
                        message: event.message ?? "Rate limited — waiting before retrying Stage 2.5 batch…",
                        isRateLimited: true,
                        retryAfterSeconds: event.retryAfterSeconds,
                        quotaScope: event.quotaScope
                    )
                )
            case .memory:
                onProgress(Stage25ProgressUpdate(fraction: nil, message: event.message ?? "Releasing unified memory…"))
            case .log, .result, .error:
                break
            }
        }

        guard let result = execution.terminalEvent.stage25Result else {
            throw Stage25RunnerError.missingStage25Result
        }

        let sources = Dictionary(request.sttSegments.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var expected = Set(sources.keys)
        let enriched: [CachedEnrichedSTTSegment] = result.segments.compactMap { seg in
            guard let id = UUID(uuidString: seg.id), expected.remove(id) != nil else { return nil }
            return CachedEnrichedSTTSegment(
                id: id,
                startMs: seg.startMs,
                endMs: seg.endMs,
                language: seg.language,
                text: seg.text,
                romanized: seg.romanized,
                englishTranslation: seg.englishTranslation,
                speakerLabel: seg.speakerLabel,
                primaryDialogueText: seg.primaryDialogueText,
                mossDialogueText: seg.mossDialogueText,
                reconciliationSource: seg.reconciliationSource,
                reconciliationNote: seg.reconciliationNote,
                englishWithHonorifics: seg.englishWithHonorifics,
                honorificSpans: seg.honorificSpans,
                windowIndex: sources[id]?.windowIndex,
                cueID: sources[id]?.cueID
            )
        }

        let paused = result.pausedRateLimited == true
        var missing = result.missingLines ?? []
        if !paused {
            guard expected.isEmpty else { throw Stage25RunnerError.missingStage25Result }
            let named = Set(missing.map(\.id))
            missing += request.unanswered(in: enriched).filter { !named.contains($0.id) }
            try await publish(enriched, missing: missing, for: request, tokenUsage: result.usage, isCurrent: isCurrent)
            onProgress(Stage25ProgressUpdate(fraction: 1.0, message: "Stage 2.5 complete (\(enriched.count) segments)"))
        }

        return Stage25RunOutcome(
            segments: enriched,
            batchesProcessed: result.completedBatches ?? result.batchesProcessed,
            totalBatches: result.totalBatches ?? max(1, result.batchesProcessed),
            memoryReleased: result.memoryReleased,
            pausedRateLimited: paused,
            retryAfterSeconds: result.retryAfterSeconds,
            quotaScope: result.quotaScope,
            usedCache: false,
            wasCancelled: false,
            missingLines: missing
        )
    }

    /// 21v (S-187): the cache of an episode only ever holds a result in which every line has its answer, from the run that is
    /// still wanted.
    nonisolated static func publish(
        _ segments: [CachedEnrichedSTTSegment], missing: [WorkerStage25MissingLine], for request: Stage25RunRequest,
        tokenUsage: StageTokenUsage? = nil, isCurrent: @MainActor @Sendable () -> Bool
    ) async throws {
        try Task.checkCancellation()
        guard await isCurrent() else { throw CancellationError() }
        guard missing.isEmpty else { return }
        try StageCacheManager(rootDirectory: request.cacheRootDirectory).saveStage25Enrichment(
            segments, fingerprint: request.stage25Fingerprint, jobUID: request.jobUID, tokenUsage: tokenUsage
        )
    }
}
