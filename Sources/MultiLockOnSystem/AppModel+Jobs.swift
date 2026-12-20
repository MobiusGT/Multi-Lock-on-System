import Foundation
import MultiLockOnSystemKit
import SwiftData

nonisolated struct CacheInspectionRequest: Equatable, Sendable {
    let jobUID: UUID
    let revision: Int
    let inputs: StageCacheInputs
    let stale: Set<PipelineStage>
}

nonisolated struct CacheInspection: Sendable {
    let request: CacheInspectionRequest
    let states: [PipelineStage: StageCacheState]
    let manifest: StageCacheManifest
    let bytes: Int64
}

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
        if job.inputSourceKind.isBitmapSubtitle {
            frameScrubber.cancelAll()
            return
        }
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
        let supportedExts = BatchFolderScanner.videoExtensions
        let validURLs = urls
            .filter { supportedExts.contains($0.pathExtension.lowercased()) }
            .sorted { BatchFolderScanner.naturalCompare($0.lastPathComponent, $1.lastPathComponent) }
        guard !validURLs.isEmpty else { return [] }

        let items = validURLs.map {
            DiscoveredBatchItem(displayName: $0.lastPathComponent, sourceKind: .burnedInVideo, primaryPath: $0.path)
        }
        let addedUIDs = await enqueueBatchItems(items, undoManager: undoManager)
        if let last = addedUIDs.last {
            selectedJobUID = last
            if dependencies.probes[.ffprobe]?.executablePath == nil {
                probeErrorMessage = "Install or locate ffprobe in Settings > Dependencies to inspect video and audio tracks."
            }
            undoManager?.setActionName(addedUIDs.count == 1 ? "Add Video" : "Add \(addedUIDs.count) Videos")
        }
        return addedUIDs
    }

    func deleteJob(uid: UUID) {
        guard let job = fetchJob(uid: uid) else { return }
        if frameScrubber.currentJobUID == uid {
            frameScrubber.cancelAll()
        }
        scrubTimestampByJob.removeValue(forKey: uid)
        guard flushPendingCueEdits() else { return }
        container.mainContext.delete(job)
        do {
            try container.mainContext.save()
        } catch {
            extractionErrorMessage = error.localizedDescription
            return
        }
        enqueueCacheWrite { [weak self] cache in
            do {
                try cache.deleteJob(jobUID: uid)
            } catch {
                let message = "Could not remove job files. \(error.localizedDescription)"
                Task { @MainActor in self?.extractionErrorMessage = message }
            }
        }
        if selectedJobUID == uid {
            selectedJobUID = firstJob()?.uid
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
        guard let job = fetchJob(uid: jobUID) else { return }
        let prevIndex = job.selectedAudioTrackIndex
        let prevPinned = job.isAudioTrackManuallyPinned
        guard prevIndex != audioIndex || prevPinned != manualPin else { return }

        job.selectedAudioTrackIndex = audioIndex
        job.isAudioTrackManuallyPinned = manualPin
        if let track = job.probedAudioTracks.first(where: { $0.audioIndex == audioIndex }) {
            job.selectedAudioTrackLabel = track.displayLabel
        }
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.selectAudioTrack(prevIndex, for: jobUID, manualPin: prevPinned, undoManager: undoManager)
        }
        undoManager?.setActionName(manualPin ? "Select Audio Track" : "Auto-Match Audio Track")
    }

    func assignPreset(_ preset: ShowPreset, to jobUID: UUID, undoManager: UndoManager? = nil) {
        guard let job = fetchJob(uid: jobUID) else { return }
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
            guard let target = model.fetchJob(uid: jobUID) else { return }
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
        var resolvedEngines = engines.configuration.forEpisode(
            languageOverride: job.sttLanguageOverrideRaw, extraVocabulary: job.sttExtraVocabularyRaw
        )
        if let jobVocalMode = job.vocalIsolationModeOverride {
            resolvedEngines.stage15VocalIsolationMode = jobVocalMode
        }
        return StageCacheInputs(
            sourcePath: job.sourcePath,
            videoWidth: job.videoWidth,
            videoHeight: job.videoHeight,
            durationSeconds: job.durationSeconds,
            selectedAudioTrackIndex: job.selectedAudioTrackIndex,
            audioLanguageTag: job.probedAudioTracks.first { $0.audioIndex == job.selectedAudioTrackIndex }?.languageCode,
            preset: presetSnapshot,
            engines: resolvedEngines
        )
    }

    /// Keep manifest changes, queue recovery and revision mirrors ordered. The fixture
    /// reads its temporary cache immediately after each synchronous action.
    func enqueueCacheWrite(_ operation: @escaping @Sendable (StageCacheManager) -> Void) {
        let cache = stageCache
        if Store.isOverridden { operation(cache) }
        else { cacheFiles.async { operation(cache) } }
    }

    /// Order pending checkpoint and frame writes with QC notes and explicit project deletion.
    func writeProjectFile<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            cacheFiles.async { continuation.resume(with: Result { try work() }) }
        }
    }

    func waitForCacheWrites() async {
        await withCheckedContinuation { continuation in
            cacheFiles.async { continuation.resume() }
        }
    }

    func stageCacheStates(for job: ExtractionJob) -> [PipelineStage: StageCacheState] {
        let request = CacheInspectionRequest(
            jobUID: job.uid, revision: cacheRevision, inputs: stageCacheInputs(for: job), stale: job.staleStages
        )
        var states: [PipelineStage: StageCacheState]
        if Store.isOverridden {
            // The synchronous app self-test reads its temporary artifacts immediately after writing.
            states = stageCache.evaluateStates(jobUID: job.uid, inputs: request.inputs, explicitlyStale: request.stale)
        } else {
            if inspectionRequest != request {
                inspectionRequest = request
                inspectionTask?.cancel()
                let cache = StageCacheManager(rootDirectory: presetAssetsRootDirectory)
                inspectionTask = Task { [weak self] in
                    await self?.waitForCacheWrites()
                    guard !Task.isCancelled else { return }
                    let result = await BackgroundIO.run {
                        CacheInspection(
                            request: request,
                            states: cache.evaluateStates(jobUID: request.jobUID, inputs: request.inputs, explicitlyStale: request.stale),
                            manifest: cache.loadManifest(for: request.jobUID),
                            bytes: cache.jobCacheSizeBytes(for: request.jobUID)
                        )
                    }
                    guard let self, !Task.isCancelled, self.inspectionRequest == request else { return }
                    self.cacheInspection = result
                    self.inspectionTask = nil
                }
            }
            states = cacheInspection?.request == request ? cacheInspection?.states ?? [:] : [:]
        }
        if isExtracting, extractionJobUID == job.uid, let activeRunningStage { states[activeRunningStage] = .running }
        let plan = bitmapPipelinePlan(for: job)
        if !plan.runsStage2VLM, states[.stage2VisionOCR] == .pending {
            states[.stage2VisionOCR] = .disabled
        }
        if !plan.runsAudioSTT, states[.stage15AudioSTT] == .pending {
            states[.stage15AudioSTT] = .disabled
        }
        if !plan.runsStage25Enrichment, states[.stage25Enrichment] == .pending {
            states[.stage25Enrichment] = .disabled
        }
        if !plan.runsStage35QA, states[.stage35TranslationQA] == .pending {
            states[.stage35TranslationQA] = .disabled
        }
        return states
    }

    func stageCacheManifest(for job: ExtractionJob) -> StageCacheManifest {
        if Store.isOverridden { return stageCache.loadManifest(for: job.uid) }
        if let cacheInspection, cacheInspection.request.jobUID == job.uid {
            return cacheInspection.manifest
        }
        return StageCacheManifest(jobUID: job.uid)
    }

    func invalidateStageCache(from startStage: PipelineStage, for jobUID: UUID) {
        guard let job = fetchJob(uid: jobUID) else { return }
        let affected = StageCacheManager.dependentStages(startingAt: startStage)
        enqueueCacheWrite { cache in _ = try? cache.invalidateFrom(startStage, jobUID: jobUID) }
        job.markStagesStale(affected)
        try? container.mainContext.save()
        cacheRevision &+= 1
    }

    func clearAllStageCache(for jobUID: UUID) {
        guard let job = fetchJob(uid: jobUID) else { return }
        enqueueCacheWrite { $0.clearJobCache(jobUID: jobUID) }
        job.staleStages = []
        try? container.mainContext.save()
        cacheRevision &+= 1
    }
}
