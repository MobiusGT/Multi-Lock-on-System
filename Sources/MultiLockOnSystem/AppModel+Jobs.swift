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

        probeErrorMessage = nil
        isProbingVideo = true
        defer { isProbingVideo = false }

        let presets = fetchPresets()
        let activePreset = presets.first(where: { $0.uid == selectedPresetUID }) ?? presets.first
        let ffprobePath = dependencies.probes[.ffprobe]?.executablePath
        var nextOrder = (fetchJobs().map(\.queueOrder).max() ?? 0) + 1

        var created: [ExtractionJob] = []
        for url in validURLs {
            let job = ExtractionJob(
                title: url.lastPathComponent,
                sourcePath: url.path,
                status: .queued,
                presetUID: activePreset?.uid,
                presetName: activePreset?.name ?? "Default"
            )
            job.queueOrder = nextOrder
            nextOrder += 1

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
            audioLanguageTag: job.probedAudioTracks.first { $0.audioIndex == job.selectedAudioTrackIndex }?.languageCode,
            preset: presetSnapshot,
            engines: engines.configuration.forEpisode(
                languageOverride: job.sttLanguageOverrideRaw, extraVocabulary: job.sttExtraVocabularyRaw
            )
        )
    }

    func stageCacheStates(for job: ExtractionJob) -> [PipelineStage: StageCacheState] {
        _ = cacheRevision
        let running: PipelineStage? = (isExtracting && selectedJobUID == job.uid) ? activeRunningStage : nil
        var states = stageCache.evaluateStates(
            jobUID: job.uid,
            inputs: stageCacheInputs(for: job),
            runningStage: running,
            explicitlyStale: job.staleStages
        )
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
}
