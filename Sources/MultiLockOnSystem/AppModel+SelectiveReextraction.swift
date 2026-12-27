import CoreGraphics
import Foundation
import ImageIO
import MultiLockOnSystemKit
import PsychoFrame
import SwiftData
import UniformTypeIdentifiers

// MARK: - 12-22 Selective Re-Extraction & Engine Shootout Requests / Outcomes

struct SelectiveReextractionRequest: Identifiable, Sendable {
    let id = UUID()
    let jobUID: UUID
    let initialCueIDs: [UUID]
    let initialStartMs: Int
    let initialEndMs: Int
    let workspaceTitle: String
}

struct EngineShootoutRequest: Identifiable, Sendable {
    let id = UUID()
    let jobUID: UUID
    let initialCueIDs: [UUID]
    let workspaceTitle: String
}

struct SelectiveReextractionRunResult: Sendable {
    let plan: SelectiveReextractionPlan
    let provider: String
    let model: String
    let elapsedMs: Int
    let vocalIsolationApplied: Bool
    let vocalIsolationBackend: String
    let vocalIsolationWarning: String?
    let sttSliceSegments: [WorkerStage15STTSegmentOutput]
    let memoryReleased: Bool
}

struct EngineShootoutExecutionResult: Sendable {
    let report: EngineShootoutReport
    let runsByID: [String: EngineShootoutEngineRun]
}

enum SelectiveReextractionServiceError: Error, LocalizedError, Sendable {
    case jobNotFound
    case emptySelection
    case workerUnavailable
    case missingAudioMedia
    case missingResult
    case unsupportedModel(String)

    var errorDescription: String? {
        switch self {
        case .jobNotFound: "The selected extraction job is no longer available."
        case .emptySelection: "No cues match the chosen selection or time range."
        case .workerUnavailable: "Python worker environment is not synced. Run Install / Update in Settings > Dependencies."
        case .missingAudioMedia: "No audio media is attached to this job for slice transcription."
        case .missingResult: "Python worker finished without returning a selective re-extraction result."
        case .unsupportedModel(let reason): reason
        }
    }
}

// MARK: - AppModel Selective Re-Extraction & Engine Shootout Orchestration

extension AppModel {
    func mutableCueRecords(forJob jobUID: UUID) -> (
        records: [MutableCueRecord],
        confidences: [UUID: Double],
        cues: [SubtitleCue]
    ) {
        let cues = fetchCues(for: jobUID)
        var confidences: [UUID: Double] = [:]
        let records: [MutableCueRecord] = cues.map { cue in
            confidences[cue.uid] = cue.stage2Confidence
            return MutableCueRecord(
                id: cue.uid,
                startMs: cue.startMs,
                endMs: cue.endMs,
                text: cue.editedText,
                secondaryText: cue.secondaryText.isEmpty ? nil : cue.secondaryText,
                speakerLabel: cue.sttSpeakerLabel,
                zone: ZoneKind(rawValue: cue.zoneRaw) ?? .bottom,
                isTypeset: cue.isSign,
                isNoise: cue.isNoise,
                isVerified: cue.isVerified,
                textApproved: cue.userApprovedText,
                timingApproved: cue.userApprovedTiming,
                locks: cue.cueLocks
            )
        }
        return (records, confidences, cues)
    }

    /// Runs one targeted Selective Re-Extraction operation strictly off `@MainActor` without mutating any cue
    /// and without wiping Stage 1–3.5 full-episode caches.
    func runSelectiveReextraction(
        jobUID: UUID,
        operation: SelectiveReextractionOperation,
        target: SelectiveReextractionTarget,
        ocrEngine: Stage2VisionEngine,
        ocrModel: String,
        sttEngine: Stage15STTEngine,
        sttModel: String,
        qaEngine: Stage35QAEngine,
        qaModel: String,
        vocalIsolationMode: VocalIsolationMode,
        launchOverride: WorkerLaunchConfiguration? = nil,
        mockBatchResponses: [String]? = nil,
        mockChunkResponses: [String]? = nil,
        activity: ActivityCenter.Run? = nil,
        onProgress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> SelectiveReextractionRunResult {
        flushPendingCueEdits()
        guard let job = fetchJob(uid: jobUID) else {
            throw SelectiveReextractionServiceError.jobNotFound
        }
        let snapshot = mutableCueRecords(forJob: jobUID)
        let targetIDs = target.matchingCueIDs(in: snapshot.records)
        let targetCues = snapshot.cues.filter { targetIDs.contains($0.uid) }
        if operation != .reTranscribeSlice && targetCues.isEmpty {
            throw SelectiveReextractionServiceError.emptySelection
        }

        let preset = resolvedPreset(for: job)?.snapshot ?? ShowPresetSnapshot(
            sourceLanguage: "jpn",
            bottomZone: .defaultBottomZone,
            hasTopZone: false,
            topZone: .defaultTopZone,
            exclusionMasks: [],
            styleSampleFilenames: [],
            timingRules: .default,
            glossaryEntries: []
        )
        var glossaryTerms = preset.glossaryEntries.map {
            WorkerGlossaryTerm(term: $0.term, reading: $0.readingOrAlias, category: $0.category)
        }
        let storage = ProjectStorageLayout(baseURL: presetAssetsRootDirectory)
        let cropsDir = stageCache.stage1CropsDirectory(for: jobUID)
        let mediaSource = theaterQCMediaSource(for: .job(jobUID))
        let ffmpegPath = dependencies.probes[.ffmpeg]?.executablePath
        let effectiveAudioPath = job.effectiveMediaPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let selectedAudioTrackIndex = job.selectedAudioTrackIndex
        let audioWavURL = stageCache.stage15AudioURL(for: jobUID)

        // Prepare scoped worker launch configuration + credentials on MainActor before hopping off-main.
        let useMock = mockBatchResponses != nil || mockChunkResponses != nil
        var launch = stageWorkerLaunch(native: false, override: launchOverride)
        guard launch != nil else {
            throw SelectiveReextractionServiceError.workerUnavailable
        }

        var resolvedBaseURL: String? = nil
        var resolvedEngineSlug = ""
        var resolvedModel = ""
        var resolvedASRFamily: String? = nil

        switch operation {
        case .reOCR, .recaptureFrames, .rebuildTemporalMedian:
            resolvedEngineSlug = ocrEngine.rawValue
            resolvedModel = ocrModel.trimmingCharacters(in: .whitespacesAndNewlines)
            if resolvedModel.isEmpty { resolvedModel = ocrEngine.recommendedModels.first ?? "" }
            let server = ocrEngine == .remoteLAN ? engines.remoteServer(id: engines.configuration.stage2RemoteServerID) : nil
            if ocrEngine == .remoteLAN {
                resolvedBaseURL = server.map { RemoteServerDiscovery.inferenceBaseURL(for: $0) }
            } else if ocrEngine == .openAICustomVision || ocrEngine == .ollamaLlamaCpp {
                let custom = engines.configuration.stage2CustomBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
                resolvedBaseURL = custom.isEmpty ? nil : custom
            }
            if !useMock {
                let secrets = try Stage2Runner.secretEnvironment(
                    for: ocrEngine,
                    model: resolvedModel,
                    baseURL: resolvedBaseURL,
                    remoteServer: server,
                    readSecret: { [weak self] account in (try? self?.engines.secretStore.read(account: account)) ?? nil },
                    readRemoteToken: { [weak self] srv in self?.engines.readRemoteServerToken(for: srv) }
                )
                try launch?.setEndpointEnvironment(secrets, for: .primary)
            }
            if ocrEngine == .mlxVLM, !useMock {
                resolvedModel = try modelCache.installedModelFolder(resolvedModel)
            }

        case .reTranscribeSlice:
            let effectiveSTTEngine = sttEngine == .disabled || sttEngine == .appleSpeechAnalyzer ? .mlxWhisper : sttEngine
            resolvedEngineSlug = effectiveSTTEngine.rawValue
            resolvedModel = sttModel.trimmingCharacters(in: .whitespacesAndNewlines)
            if resolvedModel.isEmpty || resolvedModel.lowercased() == "auto" {
                resolvedModel = effectiveSTTEngine == .mlxWhisper
                    ? AudioTrackExtractor.recommendedMLXWhisperModel(for: preset.sourceLanguage)
                    : (effectiveSTTEngine.recommendedModels.first ?? "")
            }
            if let block = ASRModelCapabilities.localPlatformBlockReason(modelID: resolvedModel, engine: effectiveSTTEngine) {
                throw SelectiveReextractionServiceError.unsupportedModel(block)
            }
            let capabilities = ASRModelCapabilities.resolve(forModelID: resolvedModel, engine: effectiveSTTEngine)
            resolvedASRFamily = capabilities.modelFamilyID
            if capabilities.preferredBackend == .qwen3ASRMLX {
                var speech = engines.configuration
                speech.stage15Engine = effectiveSTTEngine
                glossaryTerms = speech.sttVocabulary(preset: preset, model: resolvedModel).map { WorkerGlossaryTerm(term: $0) }
            }
            let server = effectiveSTTEngine == .remoteLAN ? engines.remoteServer(id: engines.configuration.stage15RemoteServerID) : nil
            resolvedBaseURL = server.map { RemoteServerDiscovery.inferenceBaseURL(for: $0) }
            if !useMock {
                let secrets = try Stage15Runner.secretEnvironment(
                    for: effectiveSTTEngine,
                    model: resolvedModel,
                    remoteServer: server,
                    readSecret: { [weak self] account in (try? self?.engines.secretStore.read(account: account)) ?? nil },
                    readRemoteToken: { [weak self] srv in self?.engines.readRemoteServerToken(for: srv) }
                )
                try launch?.setEndpointEnvironment(secrets, for: .primary)
            }
            if effectiveSTTEngine == .mlxWhisper {
                resolvedModel = modelCache.localReference(resolvedModel)
            }

        case .reRunQASlice:
            let effectiveQAEngine = qaEngine == .disabled || qaEngine == .appleFoundationModels ? .geminiAPI : qaEngine
            resolvedEngineSlug = effectiveQAEngine.rawValue
            resolvedModel = qaModel.trimmingCharacters(in: .whitespacesAndNewlines)
            if resolvedModel.isEmpty { resolvedModel = effectiveQAEngine.recommendedModels.first ?? GeminiModelCatalog.defaultQAModelID }
            let server = effectiveQAEngine == .remoteLAN ? engines.remoteServer(id: engines.configuration.stage35RemoteServerID) : nil
            resolvedBaseURL = server.map { RemoteServerDiscovery.inferenceBaseURL(for: $0) }
            if !useMock {
                let secrets = try Stage35Runner.secretEnvironment(
                    for: effectiveQAEngine,
                    remoteServer: server,
                    readSecret: { [weak self] account in (try? self?.engines.secretStore.read(account: account)) ?? nil },
                    readRemoteToken: { [weak self] srv in self?.engines.readRemoteServerToken(for: srv) }
                )
                try launch?.setEndpointEnvironment(secrets, for: .primary)
            }
            if effectiveQAEngine == .localLLM, !useMock {
                resolvedModel = try modelCache.installedModelFolder(resolvedModel)
            }
        }

        // Snapshot Sendable cue data before leaving MainActor.
        struct CueSnapshotInput: Sendable {
            let id: UUID
            let index: Int
            let startMs: Int
            let endMs: Int
            let zoneRaw: String
            let cropPath: String
            let cropRect: NormalizedRect
            let editedText: String
            let stage1Text: String
            let sttOriginal: String
            let sttRomanized: String
            let sttEnglish: String
            let speakerLabel: String?
        }

        let cueInputs: [CueSnapshotInput] = targetCues.map { cue in
            let resolvedCrop = CropPathResolver.resolve(cropsDir: cropsDir, filename: cue.cropFilename)?.path ?? ""
            let zoneRect = cue.effectiveCropRect ?? (cue.zoneRaw == "top" ? preset.topZone : preset.bottomZone)
            return CueSnapshotInput(
                id: cue.uid,
                index: cue.index,
                startMs: cue.startMs,
                endMs: cue.endMs,
                zoneRaw: cue.zoneRaw,
                cropPath: resolvedCrop,
                cropRect: zoneRect,
                editedText: cue.editedText,
                stage1Text: cue.engineAText,
                sttOriginal: cue.sttOriginal,
                sttRomanized: cue.sttRomanized,
                sttEnglish: cue.sttEnglish,
                speakerLabel: cue.sttSpeakerLabel
            )
        }

        let snapshotRecords = snapshot.records
        let snapshotConfidences = snapshot.confidences
        let finalBaseURL = resolvedBaseURL
        let finalEngineSlug = resolvedEngineSlug
        let finalGlossary = glossaryTerms
        let finalModel = resolvedModel
        let finalASRFamily = resolvedASRFamily
        let resolvedRange = target.resolvedTimeRangeMs(in: snapshotRecords, paddingMs: 400)
        let characterSheetContext = preset.characterSheet.flatMap { CharacterSheetPromptFormatter.translationQAContext(for: $0) }
        let finalLaunch = launch!
        let processBox = activity?.workerBox() ?? WorkerProcessBox()
        selectiveReextractProcessBox = processBox
        let engineLabel = "\(finalEngineSlug) · \(finalModel)"
        let mediaResolution = engines.configuration.stage2MediaResolution.rawValue
        // The sheet can choose another model than the one this level was set for.
        let thinkingLevel = GeminiModelCatalog.clampedThinkingLevel(
            operation == .reRunQASlice
                ? engines.configuration.stage35GeminiThinkingLevel
                : engines.configuration.stage2GeminiThinkingLevel,
            for: finalModel
        ).rawValue
        let temperature = operation == .reRunQASlice
            ? engines.configuration.stage35Temperature
            : engines.configuration.stage2Temperature

        let reextractRoot = try storage.reextractCacheDirectory(for: jobUID, create: true)
        return try await Self.withSelectiveRun(root: reextractRoot, worker: processBox) { runDir, ffmpeg in
            try Task.checkCancellation()
            var workerPayload = WorkerSelectiveReextractPayload(
                jobID: jobUID.uuidString,
                operation: operation.workerOperation,
                engine: finalEngineSlug,
                model: finalModel,
                asrFamily: finalASRFamily,
                mediaResolution: mediaResolution,
                thinkingLevel: thinkingLevel,
                temperature: temperature,
                baseURL: finalBaseURL,
                sourceLanguage: preset.sourceLanguage,
                batchSize: min(12, max(1, cueInputs.count)),
                outputDir: runDir.path,
                glossary: finalGlossary,
                characterSheetContext: characterSheetContext,
                vocalIsolationMode: vocalIsolationMode == .off ? nil : vocalIsolationMode.rawValue,
                mockBatchResponses: mockBatchResponses,
                mockChunkResponses: mockChunkResponses
            )

            switch operation {
            case .reOCR:
                onProgress(0.15, "Staging \(cueInputs.count) cue crops for re-OCR…")
                workerPayload.cues = cueInputs.map { cue in
                    WorkerCueInput(
                        id: cue.id.uuidString,
                        index: cue.index,
                        startMs: cue.startMs,
                        endMs: cue.endMs,
                        zone: cue.zoneRaw,
                        cropPath: cue.cropPath,
                        stage1Text: cue.stage1Text
                    )
                }

            case .recaptureFrames:
                let recapDir = runDir.appending(component: "recaptured", directoryHint: .isDirectory)
                try FileManager.default.createDirectory(at: recapDir, withIntermediateDirectories: true)
                var recapturedCues: [WorkerCueInput] = []
                for (offset, cue) in cueInputs.enumerated() {
                    try Task.checkCancellation()
                    onProgress(
                        0.05 + 0.40 * (Double(offset) / Double(max(1, cueInputs.count))),
                        "Recapturing frame \(offset + 1) / \(cueInputs.count)…"
                    )
                    let midMs = cue.startMs + max(0, (cue.endMs - cue.startMs) / 2)
                    let outPNG = recapDir.appending(component: "recap_\(cue.id.uuidString).png", directoryHint: .notDirectory)
                    var cropPath = cue.cropPath
                    if let source = mediaSource,
                       let captured = try await Self.captureCroppedFramePNG(
                           from: source,
                           atMs: midMs,
                           zoneRect: cue.cropRect,
                           destination: outPNG
                       ) {
                        cropPath = captured.path
                    }
                    recapturedCues.append(
                        WorkerCueInput(
                            id: cue.id.uuidString,
                            index: cue.index,
                            startMs: cue.startMs,
                            endMs: cue.endMs,
                            zone: cue.zoneRaw,
                            cropPath: cropPath,
                            stage1Text: cue.stage1Text
                        )
                    )
                }
                workerPayload.cues = recapturedCues

            case .rebuildTemporalMedian:
                let framesDir = runDir.appending(component: "frames", directoryHint: .isDirectory)
                try FileManager.default.createDirectory(at: framesDir, withIntermediateDirectories: true)
                var targets: [WorkerSelectiveReextractMedianTarget] = []
                let sampleOffsets = [0.20, 0.35, 0.50, 0.65, 0.80]
                for (offset, cue) in cueInputs.enumerated() {
                    try Task.checkCancellation()
                    onProgress(
                        0.05 + 0.40 * (Double(offset) / Double(max(1, cueInputs.count))),
                        "Sampling frames for temporal median \(offset + 1) / \(cueInputs.count)…"
                    )
                    var framePaths: [String] = []
                    if let source = mediaSource {
                        let span = max(100, cue.endMs - cue.startMs)
                        for (sampleIdx, ratio) in sampleOffsets.enumerated() {
                            try Task.checkCancellation()
                            let tsMs = cue.startMs + Int((Double(span) * ratio).rounded())
                            let outPNG = framesDir.appending(
                                component: "m_\(cue.id.uuidString)_\(sampleIdx).png",
                                directoryHint: .notDirectory
                            )
                            if let written = try await Self.captureCroppedFramePNG(
                                from: source,
                                atMs: tsMs,
                                zoneRect: cue.cropRect,
                                destination: outPNG
                            ) {
                                framePaths.append(written.path)
                            }
                        }
                    }
                    if framePaths.isEmpty && !cue.cropPath.isEmpty {
                        framePaths = [cue.cropPath]
                    }
                    guard !framePaths.isEmpty else { continue }
                    targets.append(
                        WorkerSelectiveReextractMedianTarget(
                            cueID: cue.id.uuidString,
                            index: cue.index,
                            startMs: cue.startMs,
                            endMs: cue.endMs,
                            zone: cue.zoneRaw,
                            framePaths: framePaths,
                            stage1Text: cue.stage1Text
                        )
                    )
                }
                workerPayload.medianTargets = targets

            case .reTranscribeSlice:
                guard let range = resolvedRange else {
                    throw SelectiveReextractionServiceError.emptySelection
                }
                try Self.prepareSelectiveSlice(&workerPayload, range: range, cachedWAV: audioWavURL,
                                               media: effectiveAudioPath, track: selectedAudioTrackIndex,
                                               ffmpegPath: ffmpegPath, directory: runDir, processes: ffmpeg)

            case .reRunQASlice:
                onProgress(0.15, "Preparing \(cueInputs.count) cues for targeted Stage 3.5 QA…")
                workerPayload.qaCues = cueInputs.map { cue in
                    WorkerQACueInput(
                        id: cue.id.uuidString,
                        index: cue.index,
                        startMs: cue.startMs,
                        endMs: cue.endMs,
                        ocrText: cue.editedText,
                        sttOriginal: cue.sttOriginal,
                        sttRomanized: cue.sttRomanized,
                        sttEnglish: cue.sttEnglish,
                        speakerLabel: cue.speakerLabel
                    )
                }
            }

            try Task.checkCancellation()
            let execution = try await WorkerProcessClient.execute(
                request: .selectiveReextract(workerPayload),
                launch: finalLaunch.scoped(to: .primary),
                processBox: processBox
            ) { event in
                if event.kind == .progress {
                    let frac = 0.45 + (event.fraction ?? 0.0) * 0.50
                    onProgress(frac, event.message ?? "Running \(operation.shortTitle)…")
                }
            }

            guard let result = execution.terminalEvent.selectiveReextractResult else {
                throw SelectiveReextractionServiceError.missingResult
            }

            let medianPathByID = Dictionary(
                uniqueKeysWithValues: result.rebuiltCrops.compactMap { row -> (UUID, String)? in
                    guard let uid = UUID(uuidString: row.cueID) else { return nil }
                    return (uid, row.medianCropPath)
                }
            )

            var candidates: [SelectiveReextractionCandidate] = []
            switch operation {
            case .reOCR, .recaptureFrames, .rebuildTemporalMedian:
                for out in result.ocrCues {
                    guard let uid = UUID(uuidString: out.id) else { continue }
                    candidates.append(
                        SelectiveReextractionCandidate(
                            cueID: uid,
                            proposedText: out.text,
                            proposedConfidence: out.confidence,
                            engineLabel: engineLabel,
                            rebuiltCropPath: medianPathByID[uid]
                        )
                    )
                }
            case .reTranscribeSlice:
                for cue in cueInputs {
                    let overlapping = result.sttSegments.filter { seg in
                        seg.endMs >= cue.startMs - 250 && seg.startMs <= cue.endMs + 250
                    }
                    let combined = overlapping.map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !combined.isEmpty {
                        candidates.append(
                            SelectiveReextractionCandidate(
                                cueID: cue.id,
                                proposedText: combined,
                                proposedConfidence: nil,
                                engineLabel: engineLabel,
                                rationale: result.vocalIsolationApplied == true
                                    ? "Slice STT (\(result.vocalIsolationBackend ?? "isolated"))"
                                    : "Slice STT"
                            )
                        )
                    }
                }
            case .reRunQASlice:
                for sug in result.qaSuggestions {
                    guard let uid = UUID(uuidString: sug.cueID) else { continue }
                    candidates.append(
                        SelectiveReextractionCandidate(
                            cueID: uid,
                            proposedText: sug.suggestedRevision,
                            proposedConfidence: nil,
                            engineLabel: engineLabel,
                            rationale: sug.rationale
                        )
                    )
                }
            }

            let plan = SelectiveReextractionPlanner.buildPlan(
                operation: operation,
                target: target,
                currentCues: snapshotRecords,
                currentConfidences: snapshotConfidences,
                candidates: candidates
            )

            try Task.checkCancellation()
            onProgress(1.0, "\(operation.shortTitle) complete (\(plan.changedItems.count) proposed changes).")
            return SelectiveReextractionRunResult(
                plan: plan,
                provider: result.provider,
                model: result.model,
                elapsedMs: result.elapsedMs,
                vocalIsolationApplied: result.vocalIsolationApplied ?? false,
                vocalIsolationBackend: result.vocalIsolationBackend ?? "none",
                vocalIsolationWarning: result.vocalIsolationWarning,
                sttSliceSegments: result.sttSegments,
                memoryReleased: result.memoryReleased
            )
        }

    }

    nonisolated static func prepareSelectiveSlice(
        _ payload: inout WorkerSelectiveReextractPayload, range: (startMs: Int, endMs: Int),
        cachedWAV: URL, media: String, track: Int, ffmpegPath: String?, directory: URL, processes: ActiveProcessBox
    ) throws {
        let audio = try selectiveAudio(cachedWAV: cachedWAV, media: media, track: track,
                                       ffmpegPath: ffmpegPath, directory: directory, processes: processes)
        payload.audioWavPath = audio.path
        payload.startMs = range.startMs
        payload.endMs = range.endMs
    }

    nonisolated static func selectiveAudio(
        cachedWAV: URL, media: String, track: Int, ffmpegPath: String?, directory: URL, processes: ActiveProcessBox
    ) throws -> URL {
        try Task.checkCancellation()
        let privateWAV = directory.appending(path: "audio.wav")
        if AudioTrackExtractor.matchesSource(cachedWAV, videoPath: media, track: track) {
            // Pin the checked bytes while Stage 1.5 remains free to switch tracks.
            try FileManager.default.copyItem(at: cachedWAV, to: privateWAV)
            if AudioTrackExtractor.matchesSource(cachedWAV, videoPath: media, track: track),
               AudioTrackExtractor.isValidWaveFile(at: privateWAV) { return privateWAV }
            try FileManager.default.removeItem(at: privateWAV)
        }
        guard !media.isEmpty, let ffmpegPath else { throw SelectiveReextractionServiceError.missingAudioMedia }
        let extracted = try AudioTrackExtractor.extractWav(
            ffmpegPath: ffmpegPath, videoPath: media, audioTrackIndex: track, outputWavURL: privateWAV,
            onProcessStarted: { process in
                processes.register(process)
                if Task.isCancelled { ActiveProcessBox.terminateSafely(process) }
            },
            onProcessFinished: { processes.clearIfMatching($0) }
        )
        try Task.checkCancellation()
        return extracted
    }

    nonisolated static func withSelectiveRun<Result: Sendable>(
        root: URL, worker: WorkerProcessBox,
        work: @escaping @Sendable (URL, ActiveProcessBox) async throws -> Result
    ) async throws -> Result {
        let ffmpeg = ActiveProcessBox()
        let runDir = root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let detached = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            try FileManager.default.createDirectory(at: runDir, withIntermediateDirectories: false)
            do {
                let result = try await work(runDir, ffmpeg)
                try Task.checkCancellation()
                try? FileManager.default.removeItem(at: runDir.appending(path: "audio.wav"))
                return result
            } catch {
                // Both synchronous FFmpeg and WorkerProcessClient have reaped their children here.
                try? FileManager.default.removeItem(at: runDir)
                try Task.checkCancellation()
                throw error
            }
        }
        return try await withTaskCancellationHandler {
            let result = try await detached.value
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: runDir)
                throw CancellationError()
            }
            return result
        } onCancel: {
            detached.cancel()
            ffmpeg.terminateAndClear()
            worker.terminateTreeAndClear()
        }
    }

    /// Commits accepted Selective Re-Extraction or Engine Shootout diffs in ONE single atomic `⌘Z` undo step
    /// with full `⇧⌘Z` redo support, respecting `CueLockFlags` and leaving unrelated cues byte-identical.
    /// Does NOT wipe full-episode Stage 1–3.5 caches.
    @discardableResult
    func applySelectiveReextraction(
        items: [SelectiveReextractionDiffItem],
        jobUID: UUID,
        actionName: String = "Apply Selective Re-Extraction",
        undoManager: UndoManager? = nil
    ) -> SelectiveReextractionApplyOutcome? {
        guard flushPendingCueEdits() else { return nil }
        let snapshot = mutableCueRecords(forJob: jobUID)
        guard let outcome = try? SelectiveReextractionPlanner.applySelected(items: items, to: snapshot.records) else {
            return nil
        }
        lastBatchSkippedLockedCount = outcome.skippedLockedCount
        lastBatchSkippedStaleCount = outcome.skippedStaleCount
        guard !outcome.appliedCueIDs.isEmpty else {
            return outcome
        }

        let itemByID = Dictionary(uniqueKeysWithValues: items.map { ($0.cueID, $0) })
        struct CueRevertState {
            let uid: UUID
            let text: String
            let userModifiedText: Bool
            let stage2Confidence: Double
        }

        var revertSnapshots: [CueRevertState] = []
        revertSnapshots.reserveCapacity(outcome.appliedCueIDs.count)

        let afterByID = Dictionary(uniqueKeysWithValues: outcome.transaction.afterSnapshot.map { ($0.id, $0) })
        for cue in snapshot.cues where outcome.appliedCueIDs.contains(cue.uid) {
            guard let updated = afterByID[cue.uid], !cue.cueLocks.isTextLocked else { continue }
            revertSnapshots.append(
                CueRevertState(
                    uid: cue.uid,
                    text: cue.editedText,
                    userModifiedText: cue.userModifiedText,
                    stage2Confidence: cue.stage2Confidence
                )
            )
            cue.editedText = updated.text
            cue.userModifiedText = true
            if let conf = itemByID[cue.uid]?.afterConfidence {
                cue.stage2Confidence = conf
            }
        }

        guard !revertSnapshots.isEmpty else { return outcome }
        do {
            try saveEditedModels()
        } catch {
            for snap in revertSnapshots {
                if let cue = fetchCue(uid: snap.uid) {
                    cue.editedText = snap.text
                    cue.userModifiedText = snap.userModifiedText
                    cue.stage2Confidence = snap.stage2Confidence
                }
            }
            extractionErrorMessage = error.localizedDescription
            return nil
        }

        invalidateExportContext()
        syncMenuState()

        func registerUndoStep(_ states: [CueRevertState], undoManager: UndoManager?) {
            undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
                guard model.flushPendingCueEdits() else { return }
                var redoStates: [CueRevertState] = []
                redoStates.reserveCapacity(states.count)
                for snap in states {
                    guard let cue = model.fetchCue(uid: snap.uid) else { continue }
                    redoStates.append(
                        CueRevertState(
                            uid: cue.uid,
                            text: cue.editedText,
                            userModifiedText: cue.userModifiedText,
                            stage2Confidence: cue.stage2Confidence
                        )
                    )
                    cue.editedText = snap.text
                    cue.userModifiedText = snap.userModifiedText
                    cue.stage2Confidence = snap.stage2Confidence
                }
                do { try model.saveEditedModels() }
                catch {
                    model.container.mainContext.rollback()
                    model.extractionErrorMessage = error.localizedDescription
                    return
                }
                model.invalidateExportContext()
                model.syncMenuState()
                if !redoStates.isEmpty {
                    registerUndoStep(redoStates, undoManager: undoManager)
                }
            }
            undoManager?.setActionName(actionName)
        }

        registerUndoStep(revertSnapshots, undoManager: undoManager)
        return outcome
    }

    // MARK: - 12-22 Engine Shootout Sequential Runner

    /// Executes 2+ OCR or STT candidate engines sequentially on the selected cue slice using the shared
    /// Selective Re-Extraction hooks, computing exact WER/CER/normalized CER/latency scorecards.
    func runEngineShootout(
        jobUID: UUID,
        mode: EngineShootoutMode,
        candidates: [EngineShootoutCandidateSpec],
        cues: [EngineShootoutCueInput],
        activity: ActivityCenter.Run? = nil,
        onProgress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> EngineShootoutExecutionResult {
        guard !cues.isEmpty else { throw SelectiveReextractionServiceError.emptySelection }
        let targetIDs = cues.map(\.id)
        let target: SelectiveReextractionTarget = .cueIDs(targetIDs)

        var runs: [EngineShootoutEngineRun] = []
        var runsByID: [String: EngineShootoutEngineRun] = [:]

        for (idx, spec) in candidates.enumerated() {
            try Task.checkCancellation()
            let baseFrac = Double(idx) / Double(max(1, candidates.count))
            let spanFrac = 1.0 / Double(max(1, candidates.count))
            onProgress(baseFrac, "Running engine \(idx + 1) / \(candidates.count): \(spec.label)…")

            let startTick = DispatchTime.now()
            do {
                let runResult: SelectiveReextractionRunResult
                switch mode {
                case .ocr:
                    let ocrEng = Stage2VisionEngine(rawValue: spec.engineSlug) ?? .geminiAPI
                    runResult = try await runSelectiveReextraction(
                        jobUID: jobUID,
                        operation: .reOCR,
                        target: target,
                        ocrEngine: ocrEng,
                        ocrModel: spec.model,
                        sttEngine: .disabled,
                        sttModel: "",
                        qaEngine: .disabled,
                        qaModel: "",
                        vocalIsolationMode: .off,
                        activity: activity,
                        onProgress: { frac, msg in
                            onProgress(baseFrac + frac * spanFrac, "[\(spec.label)] \(msg)")
                        }
                    )
                case .stt:
                    let sttEng = Stage15STTEngine(rawValue: spec.engineSlug) ?? .mlxWhisper
                    runResult = try await runSelectiveReextraction(
                        jobUID: jobUID,
                        operation: .reTranscribeSlice,
                        target: target,
                        ocrEngine: .geminiAPI,
                        ocrModel: "",
                        sttEngine: sttEng,
                        sttModel: spec.model,
                        qaEngine: .disabled,
                        qaModel: "",
                        vocalIsolationMode: spec.vocalIsolationMode ?? .off,
                        activity: activity,
                        onProgress: { frac, msg in
                            onProgress(baseFrac + frac * spanFrac, "[\(spec.label)] \(msg)")
                        }
                    )
                }

                let outputs = Dictionary(uniqueKeysWithValues: runResult.plan.diffItems.map { ($0.cueID, $0.afterText) })
                let confs = Dictionary(
                    uniqueKeysWithValues: runResult.plan.diffItems.compactMap { item -> (UUID, Double)? in
                        guard let conf = item.afterConfidence else { return nil }
                        return (item.cueID, conf)
                    }
                )
                let missing = Set(targetIDs.filter { outputs[$0] == nil })
                let elapsed = max(1, runResult.elapsedMs)
                let engineRun = EngineShootoutEngineRun(
                    spec: spec,
                    outputsByCueID: outputs,
                    confidencesByCueID: confs,
                    elapsedMs: elapsed,
                    failedCueIDs: missing
                )
                runs.append(engineRun)
                runsByID[spec.id] = engineRun
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                let elapsedMs = Int((DispatchTime.now().uptimeNanoseconds - startTick.uptimeNanoseconds) / 1_000_000)
                let failedRun = EngineShootoutEngineRun(
                    spec: spec,
                    outputsByCueID: [:],
                    confidencesByCueID: [:],
                    elapsedMs: max(1, elapsedMs),
                    failedCueIDs: Set(targetIDs),
                    errorMessage: error.localizedDescription
                )
                runs.append(failedRun)
                runsByID[spec.id] = failedRun
            }
        }

        let report = EngineShootoutEngine.evaluate(mode: mode, cues: cues, runs: runs)
        onProgress(1.0, "Shootout complete across \(runs.count) engines.")
        return EngineShootoutExecutionResult(report: report, runsByID: runsByID)
    }

    @discardableResult
    func applyEngineShootoutWinner(
        run: EngineShootoutEngineRun,
        targetCueIDs: [UUID],
        jobUID: UUID,
        undoManager: UndoManager? = nil
    ) -> SelectiveReextractionApplyOutcome? {
        let snapshot = mutableCueRecords(forJob: jobUID)
        let plan = EngineShootoutEngine.buildApplyPlan(
            winningRun: run,
            targetCueIDs: targetCueIDs,
            currentCues: snapshot.records,
            currentConfidences: snapshot.confidences
        )
        return applySelectiveReextraction(
            items: plan.diffItems,
            jobUID: jobUID,
            actionName: "Apply Shootout Winner (\(run.spec.label))",
            undoManager: undoManager
        )
    }

    // MARK: - Private Confined Frame Capture Helper

    private nonisolated static func captureCroppedFramePNG(
        from source: MediaSource,
        atMs tsMs: Int,
        zoneRect: NormalizedRect,
        destination: URL
    ) async throws -> URL? {
        let time = RationalTime(rawPTS: Int64(max(0, tsMs)), timebase: Rational(1, 1_000))
        guard let fullFrame = try? await PsychoFrameTools.captureFrame(from: source, at: time) else {
            return nil
        }
        let clamped = zoneRect.clamped()
        let pxRect = CGRect(
            x: clamped.x * Double(fullFrame.width),
            y: clamped.y * Double(fullFrame.height),
            width: max(32, clamped.width * Double(fullFrame.width)),
            height: max(24, clamped.height * Double(fullFrame.height))
        ).integral
        let cropped = fullFrame.cropping(to: pxRect) ?? fullFrame
        guard let dest = CGImageDestinationCreateWithURL(destination as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cropped, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return destination
    }
}
