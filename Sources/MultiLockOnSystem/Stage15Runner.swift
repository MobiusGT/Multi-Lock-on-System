import Foundation
import MultiLockOnSystemKit

/// Snapshot of live Stage 1.5 progress (including audio extraction and cloud rate-limit waits).
nonisolated struct Stage15ProgressUpdate: Equatable, Sendable {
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

/// Pure Sendable input bundle for off-main Stage 1.5 Audio Extraction + Speech-to-Text execution.
struct Stage15RunRequest: Sendable {
    let jobUID: UUID
    let videoPath: String
    let selectedAudioTrackIndex: Int
    let audioLanguageTag: String?
    let ffmpegPath: String?
    let preset: ShowPresetSnapshot
    let engines: EngineConfiguration
    let resolvedBaseURL: String?
    let fallbackEngine: String?
    let fallbackModel: String?
    let fallbackBaseURL: String?
    /// The folder of MOSS on this Mac, or its name on a server.
    let mossModel: String?
    let mossBaseURL: String?
    let tieBreakerEngine: String?
    let tieBreakerModel: String?
    let tieBreakerBaseURL: String?
    let launchConfiguration: WorkerLaunchConfiguration?
    let cacheRootDirectory: URL
    let stage15Fingerprint: String
    /// 20n-QA3: Subtitle cue spans used to build buffered `<= 26 s` transcription windows (empty falls back to full-audio STT).
    let subtitleCues: [WorkerSubtitleCueSpan]
    /// Lets a per-cue engine keep the speech of cues that did not move since the stored transcript. False for a forced re-run.
    let keepsUnchangedCues: Bool
    /// Optional scripted chunk responses used strictly in offline automated tests.
    let mockChunkResponses: [String]?
    let mockMossChunkResponses: [String]?
    let mockTieBreakerResponse: String?

    nonisolated init(
        jobUID: UUID,
        videoPath: String,
        selectedAudioTrackIndex: Int,
        audioLanguageTag: String? = nil,
        ffmpegPath: String?,
        preset: ShowPresetSnapshot,
        engines: EngineConfiguration,
        resolvedBaseURL: String?,
        fallbackEngine: String?,
        fallbackModel: String?,
        fallbackBaseURL: String?,
        mossModel: String? = nil,
        mossBaseURL: String? = nil,
        tieBreakerEngine: String? = nil,
        tieBreakerModel: String? = nil,
        tieBreakerBaseURL: String? = nil,
        launchConfiguration: WorkerLaunchConfiguration?,
        cacheRootDirectory: URL,
        stage15Fingerprint: String,
        subtitleCues: [WorkerSubtitleCueSpan] = [],
        keepsUnchangedCues: Bool = false,
        mockChunkResponses: [String]? = nil,
        mockMossChunkResponses: [String]? = nil,
        mockTieBreakerResponse: String? = nil
    ) {
        self.jobUID = jobUID
        self.videoPath = videoPath
        self.selectedAudioTrackIndex = selectedAudioTrackIndex
        self.audioLanguageTag = audioLanguageTag
        self.ffmpegPath = ffmpegPath
        self.preset = preset
        self.engines = engines
        self.resolvedBaseURL = resolvedBaseURL
        self.fallbackEngine = fallbackEngine
        self.fallbackModel = fallbackModel
        self.fallbackBaseURL = fallbackBaseURL
        self.mossModel = mossModel
        self.mossBaseURL = mossBaseURL
        self.tieBreakerEngine = tieBreakerEngine
        self.tieBreakerModel = tieBreakerModel
        self.tieBreakerBaseURL = tieBreakerBaseURL
        self.launchConfiguration = launchConfiguration
        self.cacheRootDirectory = cacheRootDirectory
        self.stage15Fingerprint = stage15Fingerprint
        self.subtitleCues = subtitleCues
        self.keepsUnchangedCues = keepsUnchangedCues
        self.mockChunkResponses = mockChunkResponses
        self.mockMossChunkResponses = mockMossChunkResponses
        self.mockTieBreakerResponse = mockTieBreakerResponse
    }
}

/// Completed or rate-limit-paused Stage 1.5 STT output returned back to the main actor.
struct Stage15RunOutcome: Sendable {
    let segments: [CachedSTTSegment]
    let audioWavURL: URL?
    let chunksProcessed: Int
    let totalBatches: Int
    let memoryReleased: Bool
    let pausedRateLimited: Bool
    let retryAfterSeconds: Double?
    let quotaScope: String?
    let usedCache: Bool
    let wasCancelled: Bool
    /// Level 3 cross-chunk speaker stitching report (11C-3b), present only for multi-chunk diarized runs.
    var speakerStitching: WorkerSpeakerStitchingReport? = nil
    /// 12-14b optional per-episode speaker centroids & representative audition clips.
    var speakerCentroids: [EpisodeSpeakerCentroid] = []
    /// 12-22 opt-in local vocal isolation provenance.
    var vocalIsolationApplied: Bool = false
    var vocalIsolationBackend: String = "none"
    var vocalIsolationWarning: String? = nil
    /// The cues the segments belong to. Nil when the whole audio was transcribed.
    var transcriptCues: [WorkerSubtitleCueSpan]? = nil
}

enum Stage15RunnerError: Error, LocalizedError, Sendable {
    case workerEnvironmentUnavailable
    case missingAPIKey(String)
    case missingRemoteServer
    case unsupportedLocalModel(String)
    case missingStage15Result

    var errorDescription: String? {
        switch self {
        case .workerEnvironmentUnavailable:
            "Python worker environment is not synced. Run Install / Update in Settings > Dependencies."
        case .missingAPIKey(let label):
            "Save your \(label) in Settings > Engines & Pipeline before running Stage 1.5 STT."
        case .missingRemoteServer:
            "Select or add a LAN / Remote Server supporting Audio STT in Settings > Engines & Pipeline."
        case .unsupportedLocalModel(let reason):
            reason
        case .missingStage15Result:
            "Python worker finished without returning a Stage 1.5 STT result."
        }
    }
}

/// Executes Stage 1.5 off the main actor:
/// 1. Extracts `selectedAudioTrackIndex` via `ffmpeg -map 0:a:<idx>` into 16 kHz mono WAV under
///    `jobs/<jobID>/stage15/audio.wav` (reusing an existing valid WAV when present).
/// 2. Transcribes on-device using SpeechAnalyzer or streams the WAV into `multi_lock_on_system_worker` (`stage15_stt`), keeping API keys strictly in
///    subprocess environment variables, persisting canonical `jobs/<jobID>/stage15/stt.json`, and
///    enforcing explicit MLX Metal cache release on local STT exit.
enum Stage15Runner {
    nonisolated static func secretEnvironment(
        for engine: Stage15STTEngine,
        model: String,
        remoteServer: RemoteServerProfile? = nil,
        readSecret: (APIKeyAccount) -> String?,
        readRemoteToken: ((RemoteServerProfile) -> String?)? = nil
    ) throws -> [String: String] {
        if engine == .remoteLAN {
            guard let server = remoteServer, server.kind.supportsAudioSTT else {
                throw Stage15RunnerError.missingRemoteServer
            }
            return try WorkerEndpointRole.primary.remoteEnvironment(server, token: readRemoteToken?(server))
        }

        if engine == .cloudSTT {
            let name = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let isGemini = name.isEmpty || name.hasPrefix("gemini")
            let account: APIKeyAccount = isGemini ? .gemini : .openAICustom
            guard let key = readSecret(account)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !key.isEmpty
            else {
                throw Stage15RunnerError.missingAPIKey(account.label)
            }
            return try WorkerEndpointRole.primary.environment(provider: isGemini ? .gemini : .openai, key: key)
        }

        return [:]
    }

    nonisolated static func run(
        request: Stage15RunRequest,
        processBox: WorkerProcessBox,
        ffmpegProcessBox: ActiveProcessBox? = nil,
        onProgress: @escaping @Sendable (Stage15ProgressUpdate) -> Void
    ) async throws -> Stage15RunOutcome {
        let cacheManager = StageCacheManager(rootDirectory: request.cacheRootDirectory)
        let audioWavURL = cacheManager.stage15AudioURL(for: request.jobUID)
        let stage15Dir = audioWavURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: stage15Dir, withIntermediateDirectories: true)

        if request.engines.stage15Engine == .disabled {
            try cacheManager.saveStage15STT(
                [],
                fingerprint: request.stage15Fingerprint,
                jobUID: request.jobUID
            )
            onProgress(Stage15ProgressUpdate(fraction: 1.0, message: "Stage 1.5 Audio STT disabled."))
            return Stage15RunOutcome(
                segments: [],
                audioWavURL: nil,
                chunksProcessed: 0,
                totalBatches: 0,
                memoryReleased: false,
                pausedRateLimited: false,
                retryAfterSeconds: nil,
                quotaScope: nil,
                usedCache: false,
                wasCancelled: false
            )
        }

        // Resolve model (Japanese defaults to kotoba-tech/kotoba-whisper-v2.2 for local Apple Silicon ASR;
        // retired non-MLX Qwen3 HF ID maps automatically to its MLX equivalent).
        let rawModel = ASRModelCapabilities.canonicalModelID(request.engines.stage15Model, engine: request.engines.stage15Engine)
        let resolvedModel: String
        if request.engines.stage15Engine == .mlxWhisper && (rawModel.isEmpty || rawModel.lowercased() == "auto") {
            resolvedModel = AudioTrackExtractor.recommendedMLXWhisperModel(for: request.preset.sourceLanguage)
        } else if rawModel.isEmpty {
            resolvedModel = request.engines.stage15Engine.recommendedModels.first ?? ""
        } else {
            resolvedModel = rawModel
        }

        if let platformBlock = ASRModelCapabilities.localPlatformBlockReason(
            modelID: resolvedModel,
            engine: request.engines.stage15Engine
        ) {
            throw Stage15RunnerError.unsupportedLocalModel(platformBlock)
        }

        let capabilities = ASRModelCapabilities.resolve(
            forModelID: resolvedModel,
            engine: request.engines.stage15Engine
        )
        // Extract 16 kHz mono WAV from selectedAudioTrackIndex unless already extracted or offline mock.
        var wavPath = audioWavURL.path
        if request.mockChunkResponses == nil || FileManager.default.fileExists(atPath: request.videoPath) {
            let sourceMarker = stage15Dir.appending(path: "audio.source")
            let sourceID = AudioTrackExtractor.sourceID(videoPath: request.videoPath, track: request.selectedAudioTrackIndex)
            if !AudioTrackExtractor.matchesSource(audioWavURL, videoPath: request.videoPath, track: request.selectedAudioTrackIndex) {
                guard let ffmpegPath = request.ffmpegPath else { throw AudioTrackExtractionError.missingFFmpeg }
                onProgress(
                    Stage15ProgressUpdate(
                        fraction: 0.12,
                        message: "Extracting Audio Track #\(request.selectedAudioTrackIndex + 1) to 16 kHz WAV…"
                    )
                )
                try? FileManager.default.removeItem(at: sourceMarker)
                try? FileManager.default.removeItem(at: audioWavURL)
                cacheManager.invalidateVocalIsolatedCache(for: request.jobUID)
                let extracted = try AudioTrackExtractor.extractWav(
                    ffmpegPath: ffmpegPath,
                    videoPath: request.videoPath,
                    audioTrackIndex: request.selectedAudioTrackIndex,
                    outputWavURL: audioWavURL,
                    onProcessStarted: { proc in
                        ffmpegProcessBox?.register(proc)
                        if Task.isCancelled { ActiveProcessBox.terminateSafely(proc) }
                    },
                    onProcessFinished: { proc in
                        ffmpegProcessBox?.clearIfMatching(proc)
                    }
                )
                try sourceID.write(to: sourceMarker, atomically: true, encoding: .utf8)
                wavPath = extracted.path
            }
        }

        if Task.isCancelled {
            return Stage15RunOutcome(
                segments: [],
                audioWavURL: audioWavURL,
                chunksProcessed: 0,
                totalBatches: 0,
                memoryReleased: false,
                pausedRateLimited: false,
                retryAfterSeconds: nil,
                quotaScope: nil,
                usedCache: false,
                wasCancelled: true
            )
        }

        if request.engines.stage15Engine == .appleSpeechAnalyzer {
            let locale = request.engines.speechLocale(sourceLanguage: request.preset.sourceLanguage,
                                                     audioLanguageTag: request.audioLanguageTag)
            let durationMs = AudioTrackExtractor.waveDurationSeconds(at: audioWavURL).map { Int(($0 * 1_000.0).rounded()) }
            let windows = Stage15SubtitleWindowPlanner.buildWindows(from: request.subtitleCues, mediaDurationMs: durationMs)
            let segments: [CachedSTTSegment]
            if !windows.isEmpty {
                segments = try await AppleSpeechAnalyzerRunner.transcribeWindows(
                    audioWavURL,
                    windows: windows,
                    locale: locale,
                    progress: onProgress
                )
            } else {
                segments = try await AppleSpeechAnalyzerRunner.transcribe(audioWavURL, locale: locale, progress: onProgress)
            }
            try Task.checkCancellation()
            let transcriptCues = request.subtitleCues.isEmpty ? nil : request.subtitleCues
            try save(segments, request: request, cueSpans: transcriptCues, cache: cacheManager)
            let batchCount = max(1, windows.count)
            return Stage15RunOutcome(segments: segments, audioWavURL: audioWavURL, chunksProcessed: batchCount, totalBatches: batchCount,
                                     memoryReleased: true, pausedRateLimited: false, retryAfterSeconds: nil,
                                     quotaScope: nil, usedCache: false, wasCancelled: false, transcriptCues: transcriptCues)
        }
        guard let launch = request.launchConfiguration else { throw Stage15RunnerError.workerEnvironmentUnavailable }

        let chunkDurationSeconds = capabilities.recommendedChunkSeconds ?? 300
        let silencePaddingSeconds: Double? =
            capabilities.defaultSilencePaddingSeconds > 0 && request.engines.stage15KotobaSilencePadding
            ? capabilities.defaultSilencePaddingSeconds
            : (capabilities.defaultSilencePaddingSeconds > 0 ? 0 : nil)

        let glossaryTerms = request.preset.glossaryEntries.map {
            WorkerGlossaryTerm(term: $0.term, reading: $0.readingOrAlias, category: $0.category)
        }

        let enableMossSecondPass = request.engines.stage15EnableMossSecondPass && !request.engines.usesNativeDiarization

        let retimed = capabilities.requiresPerCueSlicing && !enableMossSecondPass ? retimedCues(of: request, cache: cacheManager) : nil

        var payload = WorkerStage15STTPayload(
            jobID: request.jobUID.uuidString,
            audioWavPath: wavPath,
            sourceLanguage: request.preset.sourceLanguage,
            engine: request.engines.stage15Engine.rawValue,
            model: resolvedModel,
            asrFamily: capabilities.modelFamilyID,
            allowCustomRemoteCode: UserDefaults.standard.bool(forKey: "allowCustomRemoteCode"),
            sttLanguageHintMode: request.engines.sttLanguageHintMode,
            sttExplicitLanguageCodes: request.engines.sttExplicitLanguageCodes,
            sttEnableCustomVocabulary: request.engines.sttEnableCustomVocabulary,
            sttIncludeGlossaryInVocabulary: request.engines.sttIncludeGlossaryInVocabulary,
            sttExtraVocabularyTerms: request.engines.sttExtraVocabularyTerms,
            geminiTranscribeEnableDiarization: request.engines.geminiTranscribeEnableDiarization,
            geminiTranscribeEnableWordTimestamps: request.engines.geminiTranscribeEnableWordTimestamps,
            geminiTranscribeMode: request.engines.geminiTranscribeMode,
            sttLanguageHints: request.engines.sttHints(audioLanguageTag: request.audioLanguageTag),
            sttCustomVocabulary: request.engines.sttVocabulary(preset: request.preset, model: resolvedModel),
            baseURL: request.resolvedBaseURL,
            glossary: glossaryTerms,
            chunkDurationSeconds: chunkDurationSeconds,
            chunkOverlapSeconds: 5,
            outputDir: stage15Dir.path,
            checkpointFingerprint: request.stage15Fingerprint,
            maxRateLimitWaitSeconds: request.engines.geminiMaxRateLimitWaitSeconds,
            dailyQuotaAction: request.engines.geminiDailyQuotaAction == .fallbackLocalOrLAN ? "fallback" : "pause",
            fallbackEngine: request.fallbackEngine,
            fallbackModel: request.fallbackModel,
            fallbackBaseURL: request.fallbackBaseURL,
            silencePaddingSeconds: silencePaddingSeconds,
            enableMossSecondPass: enableMossSecondPass ? true : nil,
            mossExecutionMode: enableMossSecondPass ? request.engines.stage15MossExecutionMode.rawValue : nil,
            mossModel: enableMossSecondPass ? request.mossModel ?? ASRModelCapabilities.mossDiarizeRepoID : nil,
            mossBaseURL: enableMossSecondPass ? request.mossBaseURL : nil,
            mossReconciliationMode: enableMossSecondPass ? request.engines.stage15MossReconciliationMode.rawValue : nil,
            tieBreakerEngine: enableMossSecondPass ? request.tieBreakerEngine : nil,
            tieBreakerModel: enableMossSecondPass ? request.tieBreakerModel : nil,
            tieBreakerBaseURL: enableMossSecondPass ? request.tieBreakerBaseURL : nil,
            vocalIsolationMode: request.engines.stage15VocalIsolationMode == .off ? nil : request.engines.stage15VocalIsolationMode.rawValue,
            subtitleCues: request.subtitleCues.isEmpty ? nil : request.subtitleCues,
            transcribeCueIDs: retimed?.changes.changedCueIDs.sorted(),
            mockChunkResponses: request.mockChunkResponses,
            mockMossChunkResponses: request.mockMossChunkResponses,
            mockTieBreakerResponse: request.mockTieBreakerResponse
        )

        onProgress(
            Stage15ProgressUpdate(
                fraction: 0.20,
                message: "Starting Stage 1.5 STT (\(request.engines.stage15Engine.title))…"
            )
        )

        payload.includeRomaji = request.engines.romanizerEngine == .deterministic
        let workerRequest = WorkerRequest.stage15STT(payload)
        var roles = Set<WorkerEndpointRole>()
        if payload.fallbackEngine != nil { roles.insert(.fallback) }
        if payload.mossBaseURL != nil { roles.insert(.moss) }
        if payload.tieBreakerEngine != nil { roles.insert(.tieBreaker) }
        let execution = try await WorkerProcessClient.execute(
            request: workerRequest,
            launch: launch.scoped(to: .primary, including: roles),
            processBox: processBox
        ) { event in
            switch event.kind {
            case .progress:
                let mapped = event.fraction.map { 0.20 + $0 * 0.78 }
                onProgress(
                    Stage15ProgressUpdate(
                        fraction: mapped,
                        message: event.message ?? "Running Stage 1.5 Audio STT…"
                    )
                )
            case .rateLimited:
                onProgress(
                    Stage15ProgressUpdate(
                        fraction: nil,
                        message: event.message ?? "Rate limited — waiting before retrying audio chunk…",
                        isRateLimited: true,
                        retryAfterSeconds: event.retryAfterSeconds,
                        quotaScope: event.quotaScope
                    )
                )
            case .memory:
                onProgress(
                    Stage15ProgressUpdate(
                        fraction: nil,
                        message: event.message ?? "Releasing unified memory…"
                    )
                )
            case .log, .result, .error:
                break
            }
        }

        guard let s15 = execution.terminalEvent.stage15Result else {
            throw Stage15RunnerError.missingStage15Result
        }

        var seen = Set<UUID>()
        let newSegments: [CachedSTTSegment] = s15.segments.compactMap { seg in
            guard let id = UUID(uuidString: seg.id), seen.insert(id).inserted else { return nil }
            return CachedSTTSegment(
                id: id,
                startMs: seg.startMs,
                endMs: seg.endMs,
                language: seg.language,
                text: seg.text,
                romanized: seg.romanized,
                words: seg.words,
                speakerLabel: seg.speakerLabel,
                primaryDialogueText: seg.primaryDialogueText,
                mossDialogueText: seg.mossDialogueText,
                reconciliationSource: seg.reconciliationSource,
                reconciliationNote: seg.reconciliationNote,
                windowIndex: seg.windowIndex,
                cueID: seg.cueID
            )
        }

        // The cues that did not move keep the speech, and the IDs, they had.
        let cachedSegments = retimed.map { $0.merging(newSegments) } ?? newSegments
        let transcriptCues = retimed?.changes.updatedCues ?? (request.subtitleCues.isEmpty ? nil : request.subtitleCues)
        let centroids = s15.resolvedSpeakerCentroids
        let paused = s15.pausedRateLimited == true
        if !paused {
            try save(cachedSegments, request: request, speakerCentroids: centroids, cueSpans: transcriptCues, cache: cacheManager)
            let stitchingNote = s15.speakerStitching.map { " · \($0.summaryText)" } ?? ""
            onProgress(
                Stage15ProgressUpdate(
                    fraction: 1.0,
                    message: "Stage 1.5 complete (\(cachedSegments.count) segments)\(stitchingNote)"
                )
            )
        } else {
            onProgress(
                Stage15ProgressUpdate(
                    fraction: Double(s15.completedBatches ?? s15.chunksProcessed) / Double(max(1, s15.totalBatches ?? 1)),
                    message: "Paused (Rate Limited) — \(s15.completedBatches ?? s15.chunksProcessed) / \(s15.totalBatches ?? 1) chunks saved.",
                    isRateLimited: true,
                    retryAfterSeconds: s15.retryAfterSeconds,
                    quotaScope: s15.quotaScope ?? "daily"
                )
            )
        }

        return Stage15RunOutcome(
            segments: cachedSegments,
            audioWavURL: FileManager.default.fileExists(atPath: wavPath) ? URL(fileURLWithPath: wavPath) : nil,
            chunksProcessed: s15.completedBatches ?? s15.chunksProcessed,
            totalBatches: s15.totalBatches ?? max(1, s15.chunksProcessed),
            memoryReleased: s15.memoryReleased,
            pausedRateLimited: paused,
            retryAfterSeconds: s15.retryAfterSeconds,
            quotaScope: s15.quotaScope,
            usedCache: false,
            wasCancelled: false,
            speakerStitching: s15.speakerStitching,
            speakerCentroids: centroids,
            vocalIsolationApplied: s15.vocalIsolationApplied ?? false,
            vocalIsolationBackend: s15.vocalIsolationBackend ?? "none",
            vocalIsolationWarning: s15.vocalIsolationWarning,
            transcriptCues: transcriptCues
        )
    }

    /// A stored transcript with the settings of now, whose cues are partly still where they were.
    private nonisolated struct RetimedTranscript {
        let changes: Stage15CueChanges
        let segments: [CachedSTTSegment]

        func merging(_ new: [CachedSTTSegment]) -> [CachedSTTSegment] {
            let kept = Set(changes.updatedCues.compactMap(\.cueID)).subtracting(changes.changedCueIDs)
            return (changes.renaming(segments).filter { kept.contains($0.cueID ?? "") }
                + new.filter { changes.changedCueIDs.contains($0.cueID ?? "") })
                .sorted { ($0.startMs, $0.endMs) < ($1.startMs, $1.endMs) }
        }
    }

    private nonisolated static func retimedCues(of request: Stage15RunRequest, cache: StageCacheManager) -> RetimedTranscript? {
        guard request.keepsUnchangedCues, let changes = cache.stage15TranscriptStatus(
            jobUID: request.jobUID, fingerprint: request.stage15Fingerprint, cueSpans: request.subtitleCues
        ).flatMap({ $0.hasOtherSettings ? nil : $0.changes }), !changes.isEmpty,
            changes.changedCueIDs.count < changes.updatedCues.count, let segments = cache.loadStage15STT(jobUID: request.jobUID)
        else { return nil }
        return RetimedTranscript(changes: changes, segments: segments)
    }

    /// New times leave the fingerprints as they are, so what Stage 2.5 made of the old transcript is dropped here. Stage 2 stays.
    private nonisolated static func save(
        _ segments: [CachedSTTSegment], request: Stage15RunRequest, speakerCentroids: [EpisodeSpeakerCentroid] = [],
        cueSpans: [WorkerSubtitleCueSpan]?, cache: StageCacheManager
    ) throws {
        try cache.saveStage15STT(
            segments, fingerprint: request.stage15Fingerprint, jobUID: request.jobUID, speakerCentroids: speakerCentroids, cueSpans: cueSpans
        )
        try cache.invalidateFrom(.stage25Enrichment, jobUID: request.jobUID)
    }
}
