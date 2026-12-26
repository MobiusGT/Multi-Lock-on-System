import Foundation
import MultiLockOnSystemKit

/// Snapshot of live Stage 2 progress (including rate-limit wait countdowns) streamed from the Python worker.
nonisolated struct Stage2ProgressUpdate: Equatable, Sendable {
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

/// Pure Sendable input bundle passed into off-main Stage 2 Vision OCR execution.
struct Stage2RunRequest: Sendable {
    let jobUID: UUID
    let presetUID: UUID?
    let videoPath: String
    let codedWidth: Int
    let codedHeight: Int
    let sampleAspectRatio: String
    let durationSeconds: Double
    let ffmpegPath: String?
    let stage1Cues: [CachedStage1Cue]
    let sttSegments: [CachedSTTSegment]
    let preset: ShowPresetSnapshot
    let engines: EngineConfiguration
    let resolvedBaseURL: String?
    let fallbackEngine: String?
    let fallbackModel: String?
    let fallbackBaseURL: String?
    let escalationBaseURL: String?
    let launchConfiguration: WorkerLaunchConfiguration
    let cacheRootDirectory: URL
    let stage2Fingerprint: String
    let isBitmapInput: Bool
    /// Optional scripted provider responses used strictly in offline automated verification.
    let mockBatchResponses: [String]?
    /// Optional scripted response for a single-cue Stage 2 clipped-text re-crop safety-net re-check.
    let mockRecropResponses: [String]?
    /// Optional scripted provider responses for Stage 2 low-confidence escalation verification.
    let mockEscalationResponses: [String]?

    nonisolated init(
        jobUID: UUID,
        presetUID: UUID?,
        videoPath: String,
        codedWidth: Int,
        codedHeight: Int,
        sampleAspectRatio: String,
        durationSeconds: Double,
        ffmpegPath: String?,
        stage1Cues: [CachedStage1Cue],
        sttSegments: [CachedSTTSegment],
        preset: ShowPresetSnapshot,
        engines: EngineConfiguration,
        resolvedBaseURL: String?,
        fallbackEngine: String?,
        fallbackModel: String?,
        fallbackBaseURL: String?,
        escalationBaseURL: String? = nil,
        launchConfiguration: WorkerLaunchConfiguration,
        cacheRootDirectory: URL,
        stage2Fingerprint: String,
        isBitmapInput: Bool = false,
        mockBatchResponses: [String]? = nil,
        mockRecropResponses: [String]? = nil,
        mockEscalationResponses: [String]? = nil
    ) {
        self.jobUID = jobUID
        self.presetUID = presetUID
        self.videoPath = videoPath
        self.codedWidth = codedWidth
        self.codedHeight = codedHeight
        self.sampleAspectRatio = sampleAspectRatio
        self.durationSeconds = durationSeconds
        self.ffmpegPath = ffmpegPath
        self.stage1Cues = stage1Cues
        self.sttSegments = sttSegments
        self.preset = preset
        self.engines = engines
        self.resolvedBaseURL = resolvedBaseURL
        self.fallbackEngine = fallbackEngine
        self.fallbackModel = fallbackModel
        self.fallbackBaseURL = fallbackBaseURL
        self.escalationBaseURL = escalationBaseURL
        self.launchConfiguration = launchConfiguration
        self.cacheRootDirectory = cacheRootDirectory
        self.stage2Fingerprint = stage2Fingerprint
        self.isBitmapInput = isBitmapInput
        self.mockBatchResponses = mockBatchResponses
        self.mockRecropResponses = mockRecropResponses
        self.mockEscalationResponses = mockEscalationResponses
    }
}

/// Completed or rate-limit-paused Stage 2 output returned back to the main actor.
struct Stage2RunOutcome: Sendable {
    let cues: [CachedStage2Cue]
    let updatedStage1Cues: [CachedStage1Cue]?
    let sheetPaths: [String]
    let batchesProcessed: Int
    let totalBatches: Int
    let retriesUsed: Int
    let recroppedCueCount: Int
    let confirmedProbeCount: Int
    let discardedProbeCount: Int
    let memoryReleased: Bool
    let pausedRateLimited: Bool
    let retryAfterSeconds: Double?
    let quotaScope: String?
    let usedCache: Bool
    let wasCancelled: Bool
}

enum Stage2RunnerError: Error, LocalizedError, Sendable {
    case missingStage1Cues
    case workerEnvironmentUnavailable
    case missingAPIKey(String)
    case missingRemoteServer
    case missingStage2Result

    var errorDescription: String? {
        switch self {
        case .missingStage1Cues:
            "Stage 1 cues must exist before running Stage 2 Vision OCR."
        case .workerEnvironmentUnavailable:
            "Python worker environment is not synced. Run Install / Update in Settings > Dependencies."
        case .missingAPIKey(let label):
            "Save your \(label) in Settings > Engines & Pipeline before running Stage 2."
        case .missingRemoteServer:
            "Select or add a compatible LAN / Remote Server in Settings > Engines & Pipeline before running Stage 2."
        case .missingStage2Result:
            "Python worker finished without returning a Stage 2 OCR result."
        }
    }
}

/// Executes Stage 2 Vision OCR completely off the main actor via `WorkerProcessClient`,
/// passing secrets strictly through subprocess environment variables, supporting per-batch
/// checkpointing & rate-limit pause/resume, running the `is_text_clipped` `+18% V / +12% H`
/// FFmpeg safety-net re-crop once per clipped cue, and persisting `jobs/<jobID>/stage2/ocr.json`.
enum Stage2Runner {
    nonisolated static func secretEnvironment(
        for engine: Stage2VisionEngine,
        model: String,
        baseURL: String?,
        role: WorkerEndpointRole = .primary,
        remoteServer: RemoteServerProfile? = nil,
        readSecret: (APIKeyAccount) -> String?,
        readRemoteToken: ((RemoteServerProfile) -> String?)? = nil
    ) throws -> [String: String] {
        if engine == .remoteLAN {
            guard let server = remoteServer, server.kind.supportsVisionAndLLM else {
                throw Stage2RunnerError.missingRemoteServer
            }
            return try role.remoteEnvironment(server, token: readRemoteToken?(server))
        }

        guard let account = engine.apiKeyAccount else { return [:] }
        let provider: WorkerEndpointRole.Provider
        if engine == .geminiAPI {
            provider = .gemini
        } else if let baseURL {
            let validated = try RemoteServerDiscovery.validatedBaseURL(baseURL)
            switch URL(string: validated)?.host()?.lowercased() {
            case "api.anthropic.com": provider = .anthropic
            case "api.openai.com": provider = .openai
            default: return [:] // Custom endpoints must use a named profile for authentication.
            }
        } else {
            provider = model.lowercased().contains("claude") ? .anthropic : .openai
        }
        guard let key = readSecret(account)?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            throw Stage2RunnerError.missingAPIKey(account.label)
        }
        return try role.environment(provider: provider, baseURL: baseURL, key: key)
    }

    /// `run`, with one GPU memory limit for its OCR, re-crops and escalation, which are separate workers.
    nonisolated static func keepingWiredLimit(
        request: Stage2RunRequest,
        processBox: WorkerProcessBox,
        onProgress: @escaping @Sendable (Stage2ProgressUpdate) -> Void
    ) async throws -> Stage2RunOutcome {
        try await MetalWiredLimitLeaseManager.keepingLimit {
            try await run(request: request, processBox: processBox, onProgress: onProgress)
        }
    }

    nonisolated static func run(
        request: Stage2RunRequest,
        processBox: WorkerProcessBox,
        onProgress: @escaping @Sendable (Stage2ProgressUpdate) -> Void
    ) async throws -> Stage2RunOutcome {
        guard !request.stage1Cues.isEmpty else {
            throw Stage2RunnerError.missingStage1Cues
        }

        let cacheManager = StageCacheManager(rootDirectory: request.cacheRootDirectory)
        let cropsDir = cacheManager.stage1CropsDirectory(for: request.jobUID)
        let stage2Dir = cacheManager.stage2OCRURL(for: request.jobUID).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: stage2Dir, withIntermediateDirectories: true)

        // S-020: Audio-Driven Missing-Line Gap Detector — cross-check Stage 1.5 STT segments against
        // Stage 1 (+ Typeset Sweep) OCR cues, extracting midpoint full-frame + zone probe snapshots for
        // uncovered spoken windows >= stage15MissingLineThresholdMs.
        var workingStage1Cues = request.stage1Cues
        var addedProbes = false
        if !request.isBitmapInput && !request.sttSegments.isEmpty && request.engines.stage15Engine != .disabled {
            let gaps = MissingLineDetector.detectGaps(
                sttSegments: request.sttSegments,
                ocrCues: workingStage1Cues,
                thresholdMs: request.engines.stage15MissingLineThresholdMs
            )
            if !gaps.isEmpty {
                let masks = request.preset.exclusionMasks.map(\.rect)
                var probeIdx = 1
                for gap in gaps {
                    if Task.isCancelled { return cancelledOutcome() }
                    var probeFilename: String? = nil
                    var probeRect = MultiLockOnSystemKit.NormalizedRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)
                    if let ffmpegPath = request.ffmpegPath,
                       !request.videoPath.isEmpty,
                       FileManager.default.fileExists(atPath: request.videoPath)
                    {
                        onProgress(
                            Stage2ProgressUpdate(
                                fraction: 0.05,
                                message: "Extracting Missing-Line Probe \(probeIdx) / \(gaps.count)…"
                            )
                        )
                        if let extracted = Stage1Runner.extractMissingLineProbePNG(
                            videoPath: request.videoPath,
                            codedWidth: request.codedWidth,
                            codedHeight: request.codedHeight,
                            sampleAspectRatio: request.sampleAspectRatio,
                            durationSeconds: request.durationSeconds,
                            ffmpegPath: ffmpegPath,
                            jobUID: request.jobUID,
                            cueID: gap.id,
                            midpointMs: gap.midpointMs,
                            exclusionMasks: masks,
                            cacheRootDirectory: request.cacheRootDirectory
                        ) {
                            probeFilename = extracted.cropFilename
                            probeRect = extracted.effectiveRect
                        }
                    }

                    if probeFilename != nil || request.mockBatchResponses != nil {
                        workingStage1Cues.append(
                            CachedStage1Cue(
                                id: gap.id,
                                index: workingStage1Cues.count + 1,
                                startMs: gap.startMs,
                                endMs: gap.endMs,
                                zone: .bottom,
                                rawText: "",
                                cropFilename: probeFilename,
                                effectiveCropRect: probeRect,
                                isMissingLineProbe: true,
                                confidence: 0.0
                            )
                        )
                        addedProbes = true
                        probeIdx += 1
                    }
                }
                if addedProbes {
                    workingStage1Cues.sort { lhs, rhs in
                        if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
                        return lhs.index < rhs.index
                    }
                    for i in workingStage1Cues.indices {
                        workingStage1Cues[i].index = i + 1
                    }
                }
            }
        }

        let cueInputs = workingStage1Cues.map { cue -> WorkerCueInput in
            let cropPath = cue.cropFilename.flatMap { CropPathResolver.resolve(cropsDir: cropsDir, filename: $0)?.path } ?? ""
            return WorkerCueInput(
                id: cue.id.uuidString,
                index: cue.index,
                startMs: cue.startMs,
                endMs: cue.endMs,
                zone: cue.zone.rawValue,
                cropPath: cropPath,
                stage1Text: cue.rawText,
                stage1Confidence: cue.confidence,
                wasAutoExpanded: cue.wasAutoExpanded,
                clippedEdges: cue.clippedEdges,
                isMissingLineProbe: cue.isMissingLineProbe,
                isTypesetSweepProbe: cue.isTypesetSweepProbe,
                isBitmapSubtitle: request.isBitmapInput
            )
        }

        var styleSampleInputs: [WorkerStyleSample] = []
        if let presetUID = request.presetUID {
            for filename in request.preset.styleSampleFilenames {
                if let sampleURL = StyleSampleStorage.sampleFileURL(
                    rootDirectory: request.cacheRootDirectory,
                    presetUID: presetUID,
                    filename: filename
                ),
                   FileManager.default.fileExists(atPath: sampleURL.path)
                {
                    styleSampleInputs.append(
                        WorkerStyleSample(
                            label: sampleURL.deletingPathExtension().lastPathComponent,
                            zone: "bottom",
                            imagePath: sampleURL.path
                        )
                    )
                }
            }
        }

        let glossaryInputs = request.preset.glossaryEntries.map { entry in
            WorkerGlossaryTerm(term: entry.term, reading: entry.readingOrAlias, category: entry.category)
        }

        let sttInputs = request.sttSegments.map { seg in
            WorkerSTTSegmentInput(
                id: seg.id.uuidString,
                startMs: seg.startMs,
                endMs: seg.endMs,
                language: seg.language,
                text: seg.text,
                speakerLabel: seg.speakerLabel
            )
        }

        let clampedThinking = GeminiModelCatalog.clampedThinkingLevel(
            request.engines.stage2GeminiThinkingLevel,
            for: request.engines.stage2Model
        )

        let effectiveBaseURL = request.resolvedBaseURL

        let payload = WorkerStage2OCRPayload(
            jobID: request.jobUID.uuidString,
            engine: request.engines.stage2Engine.rawValue,
            model: request.engines.stage2Model,
            mediaResolution: request.engines.stage2MediaResolution.rawValue,
            thinkingLevel: clampedThinking.rawValue,
            batchSize: request.engines.stage2BatchSize,
            temperature: request.engines.stage2Temperature,
            baseURL: effectiveBaseURL,
            sourceLanguage: request.preset.sourceLanguage,
            cues: cueInputs,
            styleSamples: styleSampleInputs,
            glossary: glossaryInputs,
            sttSegments: sttInputs,
            outputDir: stage2Dir.path,
            checkpointFingerprint: request.stage2Fingerprint,
            maxRateLimitWaitSeconds: request.engines.geminiMaxRateLimitWaitSeconds,
            dailyQuotaAction: request.engines.geminiDailyQuotaAction.rawValue,
            fallbackEngine: request.fallbackEngine,
            fallbackModel: request.fallbackModel,
            fallbackBaseURL: request.fallbackBaseURL,
            isBitmapInput: request.isBitmapInput,
            skipVLMOnHighConfidenceBitmap: request.engines.stage2SkipVLMOnHighConfidenceBitmap,
            mockBatchResponses: request.mockBatchResponses
        )

        let workerReq = WorkerRequest.stage2OCR(payload)

        do {
            let response = try await WorkerProcessClient.execute(
                request: workerReq,
                launch: request.launchConfiguration.scoped(to: .primary, including: payload.fallbackEngine == nil ? [] : [.fallback]),
                processBox: processBox
            ) { event in
                switch event.kind {
                case .progress:
                    onProgress(
                        Stage2ProgressUpdate(
                            fraction: event.fraction,
                            message: event.message ?? "Running Stage 2 Vision OCR…",
                            completion: event.cueCompletion,
                            isRateLimited: false
                        )
                    )
                case .rateLimited:
                    onProgress(
                        Stage2ProgressUpdate(
                            fraction: event.fraction,
                            message: event.message ?? "Rate limited — waiting to resume…",
                            isRateLimited: true,
                            retryAfterSeconds: event.retryAfterSeconds,
                            quotaScope: event.quotaScope
                        )
                    )
                case .memory:
                    onProgress(
                        Stage2ProgressUpdate(
                            fraction: nil,
                            message: "Releasing unified memory…",
                            isRateLimited: false
                        )
                    )
                case .log, .result, .error:
                    break
                }
            }

            if Task.isCancelled {
                return cancelledOutcome()
            }

            guard var result = response.terminalEvent.stage2Result else {
                throw Stage2RunnerError.missingStage2Result
            }
            var expectedIDs = Set(cueInputs.map(\.id))
            result.cues = result.cues.filter { expectedIDs.remove($0.id) != nil }

            let isPaused = result.pausedRateLimited == true
            if isPaused {
                return Stage2RunOutcome(
                    cues: result.cues,
                    updatedStage1Cues: nil,
                    sheetPaths: result.sheetPaths,
                    batchesProcessed: result.completedBatches ?? result.batchesProcessed,
                    totalBatches: result.totalBatches ?? max(1, result.batchesProcessed),
                    retriesUsed: result.retriesUsed,
                    recroppedCueCount: 0,
                    confirmedProbeCount: 0,
                    discardedProbeCount: 0,
                    memoryReleased: result.memoryReleased,
                    pausedRateLimited: true,
                    retryAfterSeconds: result.retryAfterSeconds,
                    quotaScope: result.quotaScope ?? "daily",
                    usedCache: false,
                    wasCancelled: false
                )
            }

            // Part A.5: Stage 2 Clipped-Text Safety Net — re-crop (+18% V / +12% H) and run one
            // targeted single-cue Stage 2 re-check for any cue still reporting `is_text_clipped == true`.
            var finalCues = result.cues
            var updatedStage1 = workingStage1Cues
            var recropCount = 0

            var totalStage2Usage = result.usage ?? StageTokenUsage()
            if !request.isBitmapInput,
               let ffmpegPath = request.ffmpegPath,
               !request.videoPath.isEmpty,
               FileManager.default.fileExists(atPath: request.videoPath)
            {
                let masks = request.preset.exclusionMasks.map(\.rect)
                for idx in finalCues.indices where finalCues[idx].isTextClipped {
                    if Task.isCancelled { return cancelledOutcome() }
                    guard let s1Idx = updatedStage1.firstIndex(where: { $0.id.uuidString == finalCues[idx].id }) else {
                        continue
                    }
                    let s1Cue = updatedStage1[s1Idx]
                    let baseZone = (s1Cue.zone == .top && request.preset.hasTopZone)
                        ? request.preset.topZone
                        : request.preset.bottomZone
                    let currentRect = s1Cue.effectiveCropRect ?? baseZone

                    onProgress(
                        Stage2ProgressUpdate(
                            fraction: 0.94,
                            message: "Re-cropping clipped cue #\(s1Cue.index) (+18% V / +12% H)…"
                        )
                    )

                    guard let recrop = Stage1Runner.extractPaddedRecropPNG(
                        videoPath: request.videoPath,
                        codedWidth: request.codedWidth,
                        codedHeight: request.codedHeight,
                        sampleAspectRatio: request.sampleAspectRatio,
                        durationSeconds: request.durationSeconds,
                        ffmpegPath: ffmpegPath,
                        jobUID: request.jobUID,
                        cueID: s1Cue.id,
                        startMs: s1Cue.startMs,
                        endMs: s1Cue.endMs,
                        currentRect: currentRect,
                        exclusionMasks: masks,
                        cacheRootDirectory: request.cacheRootDirectory
                    ) else {
                        continue
                    }

                    let recropDir = stage2Dir.appending(path: "recrop_\(s1Cue.id.uuidString)", directoryHint: .isDirectory)
                    let singlePayload = WorkerStage2OCRPayload(
                        jobID: request.jobUID.uuidString,
                        engine: request.engines.stage2Engine.rawValue,
                        model: request.engines.stage2Model,
                        mediaResolution: request.engines.stage2MediaResolution.rawValue,
                        thinkingLevel: clampedThinking.rawValue,
                        batchSize: 1,
                        temperature: request.engines.stage2Temperature,
                        baseURL: effectiveBaseURL,
                        sourceLanguage: request.preset.sourceLanguage,
                        cues: [
                            WorkerCueInput(
                                id: s1Cue.id.uuidString,
                                index: s1Cue.index,
                                startMs: s1Cue.startMs,
                                endMs: s1Cue.endMs,
                                zone: s1Cue.zone.rawValue,
                                cropPath: CropPathResolver.resolve(cropsDir: cropsDir, filename: recrop.cropFilename)?.path ?? "",
                                stage1Text: s1Cue.rawText,
                                wasAutoExpanded: true,
                                clippedEdges: s1Cue.clippedEdges,
                                isMissingLineProbe: false
                            ),
                        ],
                        styleSamples: styleSampleInputs,
                        glossary: glossaryInputs,
                        sttSegments: sttInputs,
                        outputDir: recropDir.path,
                        checkpointFingerprint: "\(request.stage2Fingerprint)-recrop-\(s1Cue.id.uuidString)",
                        maxRateLimitWaitSeconds: request.engines.geminiMaxRateLimitWaitSeconds,
                        dailyQuotaAction: request.engines.geminiDailyQuotaAction.rawValue,
                        mockBatchResponses: request.mockRecropResponses
                    )

                    if let singleResp = try? await WorkerProcessClient.execute(
                        request: .stage2OCR(singlePayload),
                        launch: request.launchConfiguration.scoped(to: .primary),
                        processBox: processBox
                    ),
                       let refined = singleResp.terminalEvent.stage2Result?.cues.first(where: { $0.id == s1Cue.id.uuidString }),
                       // A second look that sees no subtitle must not erase the clipped line.
                       !SubtitleNoiseFilter.isNoise(refined.text) || SubtitleNoiseFilter.isNoise(finalCues[idx].text)
                    {
                        if let recropUsage = singleResp.terminalEvent.stage2Result?.usage {
                            totalStage2Usage = totalStage2Usage + recropUsage
                        }
                        finalCues[idx] = refined
                        updatedStage1[s1Idx].cropFilename = recrop.cropFilename
                        updatedStage1[s1Idx].effectiveCropRect = recrop.effectiveRect
                        updatedStage1[s1Idx].wasAutoExpanded = true
                        updatedStage1[s1Idx].isTextClipped = refined.isTextClipped
                        recropCount += 1
                    }
                }
            }

            // S-020: Discard empty/noise Missing-Line Probes cleanly while keeping confirmed recovered lines.
            let filteredProbes = MissingLineDetector.filterProbeStage2Results(
                stage1Cues: updatedStage1,
                stage2Outputs: finalCues
            )
            finalCues = filteredProbes.confirmedStage2
            updatedStage1 = filteredProbes.confirmedStage1

            // S-044: Optional Stage 2 low-confidence escalation pass — re-verify ONLY weak,
            // post-retry clipped, or severely disagreeing cues using a stronger fallback model.
            if request.engines.enableStage2Escalation && !Task.isCancelled {
                let stage1ByID = Dictionary(updatedStage1.map { ($0.id.uuidString, $0) }, uniquingKeysWith: { first, _ in first })
                let candidates = finalCues.map { cue in
                    Stage2EscalationCandidate(
                        id: cue.id,
                        confidenceScore: cue.confidence,
                        isTextClipped: cue.isTextClipped,
                        isNoise: cue.isSourceHardsubOrNoise,
                        stage1Text: stage1ByID[cue.id]?.rawText ?? "",
                        stage2Text: cue.text
                    )
                }
                let escConfig = Stage2EscalationConfig(
                    enabled: true,
                    providerID: request.engines.stage2EscalationProvider.rawValue,
                    modelID: request.engines.stage2EscalationModel,
                    maxCuesPerEpisode: request.engines.stage2EscalationMaxCues
                )
                let escalatedIDs = Stage2EscalationHelper.selectEscalationCueIDs(
                    from: candidates,
                    primaryProviderID: request.engines.stage2Engine.rawValue,
                    primaryModelID: request.engines.stage2Model,
                    config: escConfig
                )
                if !escalatedIDs.isEmpty {
                    let escalatedCueInputs: [WorkerCueInput] = escalatedIDs.compactMap { id in
                        guard let s1 = stage1ByID[id] else { return nil }
                        let cropPath = s1.cropFilename.flatMap { CropPathResolver.resolve(cropsDir: cropsDir, filename: $0)?.path } ?? ""
                        return WorkerCueInput(
                            id: s1.id.uuidString,
                            index: s1.index,
                            startMs: s1.startMs,
                            endMs: s1.endMs,
                            zone: s1.zone.rawValue,
                            cropPath: cropPath,
                            stage1Text: s1.rawText,
                            stage1Confidence: s1.confidence,
                            wasAutoExpanded: s1.wasAutoExpanded,
                            clippedEdges: s1.clippedEdges,
                            isMissingLineProbe: s1.isMissingLineProbe,
                            isTypesetSweepProbe: s1.isTypesetSweepProbe,
                            isBitmapSubtitle: request.isBitmapInput
                        )
                    }
                    if !escalatedCueInputs.isEmpty {
                        let escModel = request.engines.stage2EscalationModel
                        onProgress(
                            Stage2ProgressUpdate(
                                fraction: 0.96,
                                message: "Escalating \(escalatedCueInputs.count) low-confidence \(escalatedCueInputs.count == 1 ? "cue" : "cues") to \(escModel)…"
                            )
                        )
                        let escThinking = GeminiModelCatalog.clampedThinkingLevel(
                            request.engines.stage2GeminiThinkingLevel,
                            for: escModel
                        )
                        let escalationDir = stage2Dir.appending(path: "escalation", directoryHint: .isDirectory)
                        let escPayload = WorkerStage2OCRPayload(
                            jobID: request.jobUID.uuidString,
                            engine: request.engines.stage2EscalationProvider.rawValue,
                            model: escModel,
                            mediaResolution: request.engines.stage2MediaResolution.rawValue,
                            thinkingLevel: escThinking.rawValue,
                            batchSize: min(request.engines.stage2BatchSize, max(1, escalatedCueInputs.count)),
                            temperature: request.engines.stage2Temperature,
                            baseURL: request.escalationBaseURL,
                            sourceLanguage: request.preset.sourceLanguage,
                            cues: escalatedCueInputs,
                            styleSamples: styleSampleInputs,
                            glossary: glossaryInputs,
                            sttSegments: sttInputs,
                            outputDir: escalationDir.path,
                            checkpointFingerprint: "\(request.stage2Fingerprint)-escalation",
                            maxRateLimitWaitSeconds: request.engines.geminiMaxRateLimitWaitSeconds,
                            dailyQuotaAction: request.engines.geminiDailyQuotaAction.rawValue,
                            mockBatchResponses: request.mockEscalationResponses
                        )
                        if let escResp = try? await WorkerProcessClient.execute(
                            request: .stage2OCR(escPayload),
                            launch: request.launchConfiguration.scoped(to: .escalation),
                            processBox: processBox
                        ),
                           let escResult = escResp.terminalEvent.stage2Result
                        {
                            if let escUsage = escResult.usage {
                                totalStage2Usage = totalStage2Usage + escUsage
                            }
                            let requested = Set(escalatedCueInputs.map(\.id))
                            let escalatedByID = Dictionary(
                                escResult.cues.filter { requested.contains($0.id) }.map { ($0.id, $0) },
                                uniquingKeysWith: { first, _ in first }
                            )
                            for idx in finalCues.indices {
                                guard var replacement = escalatedByID[finalCues[idx].id] else { continue }
                                let original = finalCues[idx]
                                let trimmedReplacement = replacement.text.trimmingCharacters(in: .whitespacesAndNewlines)
                                let trimmedOriginal = original.text.trimmingCharacters(in: .whitespacesAndNewlines)
                                if trimmedReplacement.isEmpty && !trimmedOriginal.isEmpty && !replacement.isSourceHardsubOrNoise {
                                    continue
                                }
                                replacement.wasEscalated = true
                                replacement.escalatedByModel = escModel
                                finalCues[idx] = replacement
                            }
                        }
                    }
                }
            }

            try cacheManager.saveStage2OCR(
                finalCues,
                fingerprint: request.stage2Fingerprint,
                jobUID: request.jobUID,
                tokenUsage: totalStage2Usage.isEmpty ? nil : totalStage2Usage
            )

            return Stage2RunOutcome(
                cues: finalCues,
                updatedStage1Cues: (recropCount > 0 || filteredProbes.confirmedProbeCount > 0) ? updatedStage1 : nil,
                sheetPaths: result.sheetPaths,
                batchesProcessed: result.completedBatches ?? result.batchesProcessed,
                totalBatches: result.totalBatches ?? max(1, result.batchesProcessed),
                retriesUsed: result.retriesUsed,
                recroppedCueCount: recropCount,
                confirmedProbeCount: filteredProbes.confirmedProbeCount,
                discardedProbeCount: filteredProbes.discardedProbeCount,
                memoryReleased: result.memoryReleased,
                pausedRateLimited: false,
                retryAfterSeconds: nil,
                quotaScope: nil,
                usedCache: false,
                wasCancelled: false
            )
        } catch is CancellationError {
            return cancelledOutcome()
        }
    }

    private nonisolated static func cancelledOutcome() -> Stage2RunOutcome {
        Stage2RunOutcome(
            cues: [],
            updatedStage1Cues: nil,
            sheetPaths: [],
            batchesProcessed: 0,
            totalBatches: 0,
            retriesUsed: 0,
            recroppedCueCount: 0,
            confirmedProbeCount: 0,
            discardedProbeCount: 0,
            memoryReleased: true,
            pausedRateLimited: false,
            retryAfterSeconds: nil,
            quotaScope: nil,
            usedCache: false,
            wasCancelled: true
        )
    }
}
