import Foundation
import MultiLockOnSystemKit
import SwiftData

/// Job import, stream probing, scrubbing, audio track assignment, and cache stale propagation.
extension AppModel {
    func requestAddVideoPanel() {
        sidebar = .captureQueue
        addVideoTriggerCount += 1
    }

    /// Returns the in-memory scrub timestamp for a job without mutating SwiftData during drags.
    func scrubTimestamp(for job: ExtractionJob) -> Double {
        if let stored = scrubTimestampByJob[job.uid] {
            return FFmpegFrameCommand.clampTimestamp(stored, duration: job.durationSeconds)
        }
        let defaultPos = job.durationSeconds > 10 ? min(15.0, job.durationSeconds * 0.1) : 0
        return FFmpegFrameCommand.clampTimestamp(defaultPos, duration: job.durationSeconds)
    }

    /// Scrubs `job` to `seconds`, cancelling any stale in-flight `ffmpeg` frame request immediately.
    func scrubJob(_ job: ExtractionJob, to seconds: Double, isDragging: Bool = false) {
        let clamped = FFmpegFrameCommand.clampTimestamp(seconds, duration: job.durationSeconds)
        scrubTimestampByJob[job.uid] = clamped
        frameScrubber.requestFrame(
            jobUID: job.uid,
            jobTitle: job.title,
            videoPath: job.sourcePath,
            timestamp: clamped,
            duration: job.durationSeconds,
            displayAspectRatio: job.probedMediaInfo.displayAspectRatioValue,
            ffmpegPath: dependencies.probes[.ffmpeg]?.executablePath,
            coalesceNanoseconds: isDragging ? 24_000_000 : 0
        )
    }

    /// Steps the given job forward or backward by `deltaFrames` using exact probed FPS math.
    func stepJob(_ job: ExtractionJob, deltaFrames: Int) {
        let current = scrubTimestamp(for: job)
        let target = FFmpegFrameCommand.stepFrame(
            from: current,
            deltaFrames: deltaFrames,
            fps: job.frameRate,
            duration: job.durationSeconds
        )
        scrubJob(job, to: target, isDragging: false)
    }

    /// Steps the given job forward or backward by `deltaSeconds`.
    func stepJob(_ job: ExtractionJob, deltaSeconds: Double) {
        let current = scrubTimestamp(for: job)
        let target = FFmpegFrameCommand.stepSeconds(
            from: current,
            deltaSeconds: deltaSeconds,
            duration: job.durationSeconds
        )
        scrubJob(job, to: target, isDragging: false)
    }

    /// Ensures the active frame preview is loaded for `job` if not already decoded for it.
    func ensureFrameLoaded(for job: ExtractionJob) {
        let timestamp = scrubTimestamp(for: job)
        if frameScrubber.currentJobUID == job.uid,
           frameScrubber.currentFrame != nil,
           abs(frameScrubber.renderedTimestamp - timestamp) < 0.001
        {
            return
        }
        scrubJob(job, to: timestamp, isDragging: false)
    }

    /// Adds one or more video files to the Queue, probes streams via `ffprobe` off the main actor,
    /// and auto-matches the Audio Track to the active Show Preset's `sourceLanguage`.
    @discardableResult
    func importVideos(urls: [URL], undoManager: UndoManager? = nil) async -> [UUID] {
        let supportedExts: Set<String> = ["mkv", "mp4", "mov", "m4v", "ts", "webm", "avi"]
        let validURLs = urls.filter { supportedExts.contains($0.pathExtension.lowercased()) }
        guard !validURLs.isEmpty else { return [] }

        probeErrorMessage = nil
        isProbingVideo = true
        defer { isProbingVideo = false }

        let presets = fetchPresets()
        let activePreset = presets.first(where: { $0.uid == selectedPresetUID }) ?? presets.first
        let ffprobePath = dependencies.probes[.ffprobe]?.executablePath

        var created: [ExtractionJob] = []
        for url in validURLs {
            let job = ExtractionJob(
                title: url.lastPathComponent,
                sourcePath: url.path,
                status: .queued,
                presetUID: activePreset?.uid,
                presetName: activePreset?.name ?? "Default"
            )

            if let ffprobePath {
                do {
                    let info = try await MediaProbeService.probe(videoURL: url, ffprobePath: ffprobePath)
                    job.applyProbedInfo(info, preferredLanguage: activePreset?.sourceLanguage)
                } catch {
                    probeErrorMessage = "Could not probe \(url.lastPathComponent): \(error.localizedDescription)"
                }
            } else {
                probeErrorMessage = "Install or locate ffprobe in Settings > Dependencies to inspect video and audio tracks."
            }

            container.mainContext.insert(job)
            created.append(job)
        }

        try? container.mainContext.save()
        if let last = created.last {
            selectedJobUID = last.uid
        }
        syncMenuState()

        let addedUIDs = created.map(\.uid)
        if !addedUIDs.isEmpty {
            undoManager?.registerUndo(withTarget: self) { model in
                for uid in addedUIDs {
                    model.deleteJob(uid: uid)
                }
            }
            undoManager?.setActionName(addedUIDs.count == 1 ? "Add Video" : "Add \(addedUIDs.count) Videos")
        }
        return addedUIDs
    }

    func deleteJob(uid: UUID) {
        guard let job = fetchJobs().first(where: { $0.uid == uid }) else { return }
        if frameScrubber.currentJobUID == uid {
            frameScrubber.cancelAll()
        }
        scrubTimestampByJob.removeValue(forKey: uid)
        stageCache.clearJobCache(jobUID: uid)
        container.mainContext.delete(job)
        try? container.mainContext.save()
        if selectedJobUID == uid {
            selectedJobUID = fetchJobs().first?.uid
        }
        cacheRevision &+= 1
        syncMenuState()
    }

    func selectAudioTrack(
        _ audioIndex: Int,
        for jobUID: UUID,
        manualPin: Bool,
        undoManager: UndoManager? = nil
    ) {
        guard let job = fetchJobs().first(where: { $0.uid == jobUID }) else { return }
        let prevIndex = job.selectedAudioTrackIndex
        let prevPinned = job.isAudioTrackManuallyPinned
        guard prevIndex != audioIndex || prevPinned != manualPin else { return }

        job.selectedAudioTrackIndex = audioIndex
        job.isAudioTrackManuallyPinned = manualPin
        if let track = job.probedAudioTracks.first(where: { $0.audioIndex == audioIndex }) {
            job.selectedAudioTrackLabel = track.displayLabel
        }
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { model in
            model.selectAudioTrack(prevIndex, for: jobUID, manualPin: prevPinned, undoManager: undoManager)
        }
        undoManager?.setActionName(manualPin ? "Select Audio Track" : "Auto-Match Audio Track")
    }

    func assignPreset(_ preset: ShowPreset, to jobUID: UUID, undoManager: UndoManager? = nil) {
        guard let job = fetchJobs().first(where: { $0.uid == jobUID }) else { return }
        let prevPresetUID = job.presetUID
        let prevPresetName = job.presetName
        let prevTrackIndex = job.selectedAudioTrackIndex
        let prevTrackLabel = job.selectedAudioTrackLabel

        job.presetUID = preset.uid
        job.presetName = preset.name
        if !job.isAudioTrackManuallyPinned, !job.probedAudioTracks.isEmpty {
            let best = FFprobeParser.recommendedAudioTrackIndex(
                in: job.probedAudioTracks,
                preferredLanguage: preset.sourceLanguage
            )
            job.selectedAudioTrackIndex = best
            if let track = job.probedAudioTracks.first(where: { $0.audioIndex == best }) {
                job.selectedAudioTrackLabel = track.displayLabel
            }
        }
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { model in
            guard let target = model.fetchJobs().first(where: { $0.uid == jobUID }) else { return }
            target.presetUID = prevPresetUID
            target.presetName = prevPresetName
            target.selectedAudioTrackIndex = prevTrackIndex
            target.selectedAudioTrackLabel = prevTrackLabel
            try? model.container.mainContext.save()
        }
        undoManager?.setActionName("Assign Show Preset")
    }

    func markDownstreamCachesStale(for presetUID: UUID, stages: [PipelineStage]) {
        guard !stages.isEmpty else { return }
        let presetName = fetchPresets().first(where: { $0.uid == presetUID })?.name
        let matchingJobs = fetchJobs().filter { job in
            job.presetUID == presetUID || (presetName != nil && job.presetName == presetName)
        }
        guard !matchingJobs.isEmpty else { return }
        for job in matchingJobs {
            job.markStagesStale(stages)
        }
        try? container.mainContext.save()
        cacheRevision &+= 1
    }

    // MARK: - S-013 Resumable Per-Stage Cache

    func resolvedPreset(for job: ExtractionJob) -> ShowPreset? {
        let presets = fetchPresets()
        if let uid = job.presetUID, let match = presets.first(where: { $0.uid == uid }) {
            return match
        }
        return presets.first(where: { $0.name == job.presetName }) ?? presets.first
    }

    func stageCacheInputs(for job: ExtractionJob) -> StageCacheInputs {
        let presetSnapshot = resolvedPreset(for: job)?.snapshot ?? ShowPresetSnapshot(
            sourceLanguage: "jpn",
            bottomZone: .defaultBottomZone,
            hasTopZone: false,
            topZone: .defaultTopZone,
            exclusionMasks: [],
            styleSampleFilenames: [],
            timingRules: .default,
            glossaryEntries: []
        )
        return StageCacheInputs(
            sourcePath: job.sourcePath,
            videoWidth: job.videoWidth,
            videoHeight: job.videoHeight,
            durationSeconds: job.durationSeconds,
            selectedAudioTrackIndex: job.selectedAudioTrackIndex,
            preset: presetSnapshot,
            engines: engines.configuration
        )
    }

    func stageCacheStates(for job: ExtractionJob) -> [PipelineStage: StageCacheState] {
        _ = cacheRevision
        let running: PipelineStage? = (isExtracting && selectedJobUID == job.uid) ? activeRunningStage : nil
        return stageCache.evaluateStates(
            jobUID: job.uid,
            inputs: stageCacheInputs(for: job),
            runningStage: running,
            explicitlyStale: job.staleStages
        )
    }

    func stageCacheManifest(for job: ExtractionJob) -> StageCacheManifest {
        _ = cacheRevision
        return stageCache.loadManifest(for: job.uid)
    }

    func invalidateStageCache(from startStage: PipelineStage, for jobUID: UUID) {
        guard let job = fetchJobs().first(where: { $0.uid == jobUID }) else { return }
        let affected = (try? stageCache.invalidateFrom(startStage, jobUID: jobUID)) ?? []
        job.markStagesStale(affected)
        try? container.mainContext.save()
        cacheRevision &+= 1
    }

    func clearAllStageCache(for jobUID: UUID) {
        guard let job = fetchJobs().first(where: { $0.uid == jobUID }) else { return }
        stageCache.clearJobCache(jobUID: jobUID)
        job.staleStages = []
        try? container.mainContext.save()
        cacheRevision &+= 1
    }

    // MARK: - S-014 / S-015 Stage 1 Extraction Lifecycle

    func startExtractionForSelectedJob(forceStage1: Bool = false) {
        guard let uid = selectedJobUID ?? fetchJobs().first?.uid else { return }
        startStage1Extraction(for: uid, forceRerun: forceStage1)
    }

    func startStage1Extraction(for jobUID: UUID, forceRerun: Bool = false) {
        guard !isExtracting else { return }
        guard let job = fetchJobs().first(where: { $0.uid == jobUID }) else { return }

        extractionErrorMessage = nil
        let inputs = stageCacheInputs(for: job)
        let fingerprints = StageCacheManager.computeFingerprints(inputs: inputs)
        let currentStates = stageCacheStates(for: job)

        // Reuse valid cached Stage 1 cues immediately without spawning ffmpeg unless forced.
        if !forceRerun,
           currentStates[.stage1CueDetection] == .cached,
           let cachedCues = stageCache.loadStage1Cues(jobUID: jobUID)
        {
            syncSubtitleCues(from: cachedCues, for: job)
            job.status = .completed
            job.activeStageSummary = "Reused Stage 1 cache (\(cachedCues.count) cues)"
            try? container.mainContext.save()
            cacheRevision &+= 1
            return
        }

        guard let ffmpegPath = dependencies.probes[.ffmpeg]?.executablePath else {
            extractionErrorMessage = "Install or locate ffmpeg in Settings > Dependencies to run Stage 1 extraction."
            return
        }

        let request = Stage1RunRequest(
            jobUID: job.uid,
            videoPath: job.sourcePath,
            codedWidth: max(2, job.videoWidth),
            codedHeight: max(2, job.videoHeight),
            sampleAspectRatio: job.sampleAspectRatio,
            frameRate: job.frameRate,
            durationSeconds: job.durationSeconds,
            preset: inputs.preset,
            engines: inputs.engines,
            ffmpegPath: ffmpegPath,
            cacheRootDirectory: presetAssetsRootDirectory,
            stage1Fingerprint: fingerprints.stage1
        )

        isExtracting = true
        activeRunningStage = .stage1CueDetection
        extractionProgressFraction = 0
        extractionProgressText = "Preparing Stage 1 scan…"
        job.status = .extracting
        job.activeStageSummary = "Scanning Stage 1…"
        try? container.mainContext.save()
        cacheRevision &+= 1

        let processBox = extractionProcessBox
        let progressHandler: @Sendable (Stage1ProgressUpdate) -> Void = { [weak self] update in
            Task { @MainActor in
                guard let self, self.isExtracting else { return }
                self.extractionProgressFraction = update.fraction
                self.extractionProgressText = update.message
            }
        }
        extractionTask = Task { [weak self] in
            do {
                let detached = Task.detached(priority: .userInitiated) {
                    try await Stage1Runner.run(
                        request: request,
                        processBox: processBox,
                        onProgress: progressHandler
                    )
                }
                let outcome = try await withTaskCancellationHandler {
                    try await detached.value
                } onCancel: {
                    detached.cancel()
                    processBox.terminateAndClear()
                }

                guard let self else { return }
                self.finishStage1Extraction(jobUID: jobUID, outcome: outcome, error: nil)
            } catch is CancellationError {
                guard let self else { return }
                self.finishStage1Extraction(
                    jobUID: jobUID,
                    outcome: Stage1RunOutcome(cues: [], scannedFrames: 0, usedCache: false, wasCancelled: true),
                    error: nil
                )
            } catch {
                guard let self else { return }
                self.finishStage1Extraction(jobUID: jobUID, outcome: nil, error: error)
            }
        }
    }

    func stopExtraction() {
        extractionTask?.cancel()
        extractionProcessBox.terminateAndClear()
        workerProcessBox.terminateTreeAndClear()
        if isExtracting {
            isExtracting = false
            activeRunningStage = nil
            extractionProgressText = ""
            extractionProgressFraction = 0
            if let uid = selectedJobUID, let job = fetchJobs().first(where: { $0.uid == uid }), job.status == .extracting {
                job.status = .queued
                job.activeStageSummary = "Stopped"
                try? container.mainContext.save()
            }
            cacheRevision &+= 1
        }
    }

    func waitForExtraction() async {
        await extractionTask?.value
    }

    private func finishStage1Extraction(
        jobUID: UUID,
        outcome: Stage1RunOutcome?,
        error: Error?
    ) {
        extractionTask = nil
        isExtracting = false
        activeRunningStage = nil
        extractionProgressText = ""
        extractionProgressFraction = 0

        guard let job = fetchJobs().first(where: { $0.uid == jobUID }) else {
            cacheRevision &+= 1
            return
        }

        if let error {
            extractionErrorMessage = error.localizedDescription
            job.status = .failed
            job.activeStageSummary = "Stage 1 failed"
        } else if let outcome {
            if outcome.wasCancelled {
                job.status = .queued
                job.activeStageSummary = "Stopped"
            } else {
                syncSubtitleCues(from: outcome.cues, for: job)
                var remainingStale = job.staleStages
                remainingStale.remove(.stage1CueDetection)
                job.staleStages = remainingStale
                job.status = .completed
                let expandedCount = outcome.cues.filter(\.wasAutoExpanded).count
                job.activeStageSummary = expandedCount > 0
                    ? "Stage 1 complete (\(outcome.cues.count) cues, \(expandedCount) auto-expanded)"
                    : "Stage 1 complete (\(outcome.cues.count) cues)"
            }
        }
        try? container.mainContext.save()
        cacheRevision &+= 1
        syncMenuState()
    }

    func syncSubtitleCues(from cached: [CachedStage1Cue], for job: ExtractionJob) {
        let existing = fetchCues().filter { $0.jobUID == job.uid }
        for cue in existing {
            container.mainContext.delete(cue)
        }
        for item in cached {
            let edges = item.clippedEdges.compactMap { CropEdge(rawValue: $0) }
            let cue = SubtitleCue(
                uid: item.id,
                jobUID: job.uid,
                index: item.index,
                startMs: item.startMs,
                endMs: item.endMs,
                zoneRaw: item.zone.rawValue,
                engineAText: item.rawText,
                engineBText: "",
                editedText: item.rawText,
                cropFilename: item.cropFilename ?? "",
                effectiveCropRect: item.effectiveCropRect,
                wasAutoExpanded: item.wasAutoExpanded,
                clippedEdges: edges,
                isTextClipped: item.isTextClipped
            )
            container.mainContext.insert(cue)
        }
        job.cueCount = cached.count
        job.flaggedCount = cached.filter { $0.isTextClipped }.count
        try? container.mainContext.save()
    }

    // MARK: - S-018 Stage 2 Vision OCR Lifecycle

    func startStage2Extraction(
        for jobUID: UUID,
        forceRerun: Bool = false,
        launchOverride: WorkerLaunchConfiguration? = nil,
        mockBatchResponses: [String]? = nil
    ) {
        guard !isExtracting else { return }
        guard let job = fetchJobs().first(where: { $0.uid == jobUID }) else { return }

        extractionErrorMessage = nil
        workerSync.syncSourcesOnLaunch()

        let inputs = stageCacheInputs(for: job)
        let fingerprints = StageCacheManager.computeFingerprints(inputs: inputs)
        let currentStates = stageCacheStates(for: job)

        if !forceRerun,
           currentStates[.stage2VisionOCR] == .cached,
           let cachedOCR = stageCache.loadStage2OCR(jobUID: jobUID)
        {
            applyStage2Outputs(cachedOCR, to: job)
            job.status = .completed
            job.activeStageSummary = "Reused Stage 2 cache (\(cachedOCR.count) cues)"
            try? container.mainContext.save()
            cacheRevision &+= 1
            return
        }

        guard let stage1Cues = stageCache.loadStage1Cues(jobUID: jobUID), !stage1Cues.isEmpty else {
            extractionErrorMessage = Stage2RunnerError.missingStage1Cues.localizedDescription
            return
        }

        let uvPath = dependencies.probes[.uv]?.executablePath
        guard var launch = launchOverride ?? workerSync.makeLaunchConfiguration(uvPath: uvPath) else {
            extractionErrorMessage = Stage2RunnerError.workerEnvironmentUnavailable.localizedDescription
            return
        }

        if mockBatchResponses == nil {
            do {
                let secrets = try Stage2Runner.secretEnvironment(
                    for: inputs.engines.stage2Engine,
                    readSecret: { [weak self] account in
                        (try? self?.engines.secretStore.read(account: account)) ?? nil
                    }
                )
                for (k, v) in secrets {
                    launch.environmentOverrides[k] = v
                }
            } catch {
                extractionErrorMessage = error.localizedDescription
                return
            }
        }

        let sttSegments = stageCache.loadStage15STT(jobUID: jobUID) ?? []
        let request = Stage2RunRequest(
            jobUID: job.uid,
            presetUID: resolvedPreset(for: job)?.uid,
            stage1Cues: stage1Cues,
            sttSegments: sttSegments,
            preset: inputs.preset,
            engines: inputs.engines,
            launchConfiguration: launch,
            cacheRootDirectory: presetAssetsRootDirectory,
            stage2Fingerprint: fingerprints.stage2,
            mockBatchResponses: mockBatchResponses
        )

        isExtracting = true
        activeRunningStage = .stage2VisionOCR
        extractionProgressFraction = 0
        extractionProgressText = "Preparing Stage 2 Vision OCR…"
        job.status = .extracting
        job.activeStageSummary = "Running Stage 2 Vision OCR…"
        try? container.mainContext.save()
        cacheRevision &+= 1

        let processBox = workerProcessBox
        let progressHandler: @Sendable (Stage2ProgressUpdate) -> Void = { [weak self] update in
            Task { @MainActor in
                guard let self, self.isExtracting else { return }
                self.extractionProgressFraction = update.fraction
                self.extractionProgressText = update.message
            }
        }

        extractionTask = Task { [weak self] in
            do {
                let detached = Task.detached(priority: .userInitiated) {
                    try await Stage2Runner.run(
                        request: request,
                        processBox: processBox,
                        onProgress: progressHandler
                    )
                }
                let outcome = try await withTaskCancellationHandler {
                    try await detached.value
                } onCancel: {
                    detached.cancel()
                    processBox.terminateTreeAndClear()
                }
                guard let self else { return }
                self.finishStage2Extraction(jobUID: jobUID, outcome: outcome, error: nil)
            } catch is CancellationError {
                guard let self else { return }
                self.finishStage2Extraction(
                    jobUID: jobUID,
                    outcome: Stage2RunOutcome(
                        cues: [],
                        sheetPaths: [],
                        batchesProcessed: 0,
                        retriesUsed: 0,
                        memoryReleased: true,
                        usedCache: false,
                        wasCancelled: true
                    ),
                    error: nil
                )
            } catch {
                guard let self else { return }
                self.finishStage2Extraction(jobUID: jobUID, outcome: nil, error: error)
            }
        }
    }

    private func finishStage2Extraction(
        jobUID: UUID,
        outcome: Stage2RunOutcome?,
        error: Error?
    ) {
        extractionTask = nil
        isExtracting = false
        activeRunningStage = nil
        extractionProgressText = ""
        extractionProgressFraction = 0

        guard let job = fetchJobs().first(where: { $0.uid == jobUID }) else {
            cacheRevision &+= 1
            return
        }

        if let error {
            extractionErrorMessage = error.localizedDescription
            job.status = .failed
            job.activeStageSummary = "Stage 2 failed"
        } else if let outcome {
            if outcome.wasCancelled {
                job.status = .queued
                job.activeStageSummary = "Stopped"
            } else {
                applyStage2Outputs(outcome.cues, to: job)
                var remainingStale = job.staleStages
                remainingStale.remove(.stage2VisionOCR)
                job.staleStages = remainingStale
                job.status = .completed
                let noiseCount = outcome.cues.filter(\.isSourceHardsubOrNoise).count
                job.activeStageSummary = noiseCount > 0
                    ? "Stage 2 complete (\(outcome.cues.count) cues, \(noiseCount) noise flagged)"
                    : "Stage 2 complete (\(outcome.cues.count) cues)"
            }
        }
        try? container.mainContext.save()
        cacheRevision &+= 1
        syncMenuState()
    }

    func applyStage2Outputs(_ outputs: [CachedStage2Cue], to job: ExtractionJob) {
        let cues = fetchCues().filter { $0.jobUID == job.uid }
        let byID = Dictionary(uniqueKeysWithValues: cues.map { ($0.uid.uuidString, $0) })

        for output in outputs {
            guard let cue = byID[output.id] else { continue }
            cue.engineBText = output.text
            cue.editedText = output.text
            cue.isItalic = output.italic
            cue.isDualSpeaker = output.isDualSpeaker
            cue.secondaryText = output.secondaryText ?? ""
            cue.isNoise = output.isSourceHardsubOrNoise
            cue.noiseReason = output.noiseReason ?? ""
            cue.isTextClipped = output.isTextClipped
            cue.stage2Confidence = output.confidence

            var reasons: [String] = []
            if output.isDualSpeaker {
                reasons.append("Dual Speaker")
            }
            if output.isSourceHardsubOrNoise {
                reasons.append("Source Hardsub / Noise")
            }
            if output.isTextClipped {
                reasons.append("Clipped Text")
            }
            let sim = CueClusterer.textSimilarity(cue.engineAText, output.text)
            if !cue.engineAText.isEmpty && !output.text.isEmpty && sim < 0.85 && !output.isSourceHardsubOrNoise {
                reasons.append("OCR Mismatch")
            }
            cue.flagReasonsRaw = reasons.joined(separator: "|")
            cue.isVerified = reasons.isEmpty && output.confidence >= 0.90 && !output.isSourceHardsubOrNoise
        }

        job.flaggedCount = cues.filter(\.isFlagged).count
        try? container.mainContext.save()
    }
}
