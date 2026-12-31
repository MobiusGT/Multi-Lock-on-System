@preconcurrency import CoreSpotlight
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

    /// Deletes an episode with its lines, notes and caches. The source video and exported files stay. Returns false when
    /// another copy of the app holds its files, or when it can't be saved.
    @discardableResult
    func deleteJob(uid: UUID) -> Bool {
        guard let job = fetchJob(uid: uid) else { return false }
        let layout = projectStorage
        let lock: ProjectLockGuard
        do {
            lock = try layout.project(uid).acquireLock()
        } catch {
            extractionErrorMessage = error.localizedDescription
            return false
        }
        if frameScrubber.currentJobUID == uid {
            frameScrubber.cancelAll()
        }
        scrubTimestampByJob.removeValue(forKey: uid)
        guard flushPendingCueEdits() else { return false }
        // Its opening and ending stay with the season, with the last corrections.
        if let preset = seriesPreset(for: job) { refreshSeasonThemes(of: preset) }
        seasonThemeNotices[uid] = nil
        themeLyricsNotices[uid] = nil
        ignoredNoiseCounts[uid] = nil
        subReviewTools.showSongs.clearJob(uid)
        // STT Compare and Flagged Review list every line while no episode is selected, so none may stay behind.
        for cue in fetchCues(for: uid) { container.mainContext.delete(cue) }
        container.mainContext.delete(job)
        do {
            try container.mainContext.save()
        } catch {
            container.mainContext.rollback()
            extractionErrorMessage = error.localizedDescription
            return false
        }
        nativeBitmapProbeByJobUID[uid] = nil
        honorificsSourceMatches[uid] = nil
        removeProjectFiles(of: uid, holding: lock)
        removeSpotlightIndex(for: uid)
        if selectedJobUID == uid {
            selectedJobUID = firstJob()?.uid
        }
        cacheRevision &+= 1
        syncMenuState()
        return true
    }

    private func removeProjectFiles(of uid: UUID, holding lock: ProjectLockGuard) {
        let layout = projectStorage
        enqueueCacheWrite { [weak self] _ in
            defer { lock.release() }
            do {
                try layout.deleteProject(uid, holding: lock)
            } catch {
                let message = "Could not remove job files. \(error.localizedDescription)"
                Task { @MainActor in self?.extractionErrorMessage = message }
            }
        }
    }

    /// The files and Spotlight entries of episodes that New Project or Open Project already took out of the store.
    /// Waits for the locks to be free again, because the next project can have the same episodes.
    func removeReplacedEpisodes(_ uids: Set<UUID>) async {
        for uid in uids {
            removeSpotlightIndex(for: uid)
            do {
                removeProjectFiles(of: uid, holding: try projectStorage.project(uid).acquireLock())
            } catch {
                extractionErrorMessage = "Could not remove job files. \(error.localizedDescription)"
            }
        }
        await waitForCacheWrites()
    }

    // MARK: - 12-16b CoreSpotlight Per-Project Opt-In & Deep-Link Activation

    func setSpotlightIndexingEnabled(
        _ enabled: Bool,
        for jobUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        guard let job = fetchJob(uid: jobUID) else { return }
        let previous = job.isSpotlightIndexingEnabled
        guard previous != enabled else {
            if !enabled, pendingSpotlightDeletions.contains(jobUID) { removeSpotlightIndex(for: jobUID) }
            return
        }
        job.isSpotlightIndexingEnabled = enabled
        do {
            try saveEditedModels()
        } catch {
            job.isSpotlightIndexingEnabled = previous
            extractionErrorMessage = "Could not save the Spotlight preference. \(error.localizedDescription)"
            if !enabled { removeSpotlightIndex(for: jobUID) }
            return
        }
        syncSpotlightIndex(for: jobUID)

        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.setSpotlightIndexingEnabled(previous, for: jobUID, undoManager: undoManager)
        }
        undoManager?.setActionName(enabled ? "Enable Spotlight Indexing" : "Disable Spotlight Indexing")
    }

    func spotlightProjectInput(for jobUID: UUID) -> SpotlightProjectInput? {
        guard let job = fetchJob(uid: jobUID) else { return nil }
        let cues = fetchCues(for: jobUID).map { cue in
            SpotlightCueInput(
                id: cue.uid,
                index: cue.index,
                startMs: cue.startMs,
                endMs: cue.endMs,
                text: cue.editedText,
                originalText: cue.sttOriginal,
                speakerLabel: cue.sttSpeakerLabel,
                isTypeset: cue.isSign,
                isNoise: cue.isNoise
            )
        }
        return SpotlightProjectInput(
            projectID: job.uid,
            title: job.title,
            presetName: job.presetName,
            isSpotlightIndexingEnabled: job.isSpotlightIndexingEnabled,
            cues: cues
        )
    }

    func syncSpotlightIndex(for jobUID: UUID) {
        guard let input = spotlightProjectInput(for: jobUID), input.isSpotlightIndexingEnabled else {
            removeSpotlightIndex(for: jobUID)
            return
        }
        scheduleSpotlight(jobUID, input: input)
    }

    func removeSpotlightIndex(for id: UUID) {
        pendingSpotlightDeletions.insert(id)
        // Store outside the project so deleting the job cannot erase a retry.
        if let directory = spotlightRetryDirectory {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try Data().write(to: directory.appending(path: id.uuidString), options: .atomic)
            } catch {
                extractionErrorMessage = "Could not save the pending Spotlight removal. \(error.localizedDescription)"
            }
        }
        scheduleSpotlight(id, input: nil)
    }

    func retryPendingSpotlightDeletions() {
        if let directory = spotlightRetryDirectory, FileManager.default.fileExists(atPath: directory.path) {
            do {
                let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
                pendingSpotlightDeletions.formUnion(files.compactMap(UUID.init(uuidString:)))
            } catch {
                extractionErrorMessage = "Could not read pending Spotlight removals. \(error.localizedDescription)"
            }
        }
        for id in pendingSpotlightDeletions where spotlightTasks[id] == nil {
            syncSpotlightIndex(for: id)
        }
    }

    private func scheduleSpotlight(_ id: UUID, input: SpotlightProjectInput?) {
        let previous = spotlightTasks[id]
        previous?.cancel()
        let token = UUID()
        spotlightGenerations[id] = token
        let service = spotlightIndexService
        spotlightTasks[id] = Task { [weak self] in
            // Cancellation cannot recall an index request already handed to CoreSpotlight.
            await previous?.value
            guard self?.spotlightGenerations[id] == token else { return }
            defer {
                if self?.spotlightGenerations[id] == token {
                    self?.spotlightTasks[id] = nil
                    self?.spotlightGenerations[id] = nil
                }
            }
            do {
                if let input {
                    try await service.syncProject(input)
                } else {
                    do { try await service.removeProject(projectID: id) }
                    catch {
                        try Task.checkCancellation()
                        try await service.removeProject(projectID: id)
                    }
                }
                guard let self, self.spotlightGenerations[id] == token,
                      self.pendingSpotlightDeletions.contains(id) else { return }
                if let marker = self.spotlightRetryDirectory?.appending(path: id.uuidString),
                   FileManager.default.fileExists(atPath: marker.path) {
                    try FileManager.default.removeItem(at: marker)
                }
                self.pendingSpotlightDeletions.remove(id)
            } catch {
                guard let self, self.spotlightGenerations[id] == token else { return }
                let operation = input == nil ? "remove the project from" : "update"
                self.extractionErrorMessage = "Could not \(operation) Spotlight. \(error.localizedDescription)"
            }
        }
    }

    func waitForSpotlightTasks() async {
        while let task = spotlightTasks.values.first { await task.value }
    }

    @discardableResult
    func handleSpotlightActivity(_ userActivity: NSUserActivity) -> Bool {
        guard userActivity.activityType == CSSearchableItemActionType,
              let identifier = userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
              let deepLink = SpotlightDeepLink.parse(uniqueIdentifier: identifier)
        else { return false }
        return openSpotlightDeepLink(deepLink)
    }

    @discardableResult
    func openSpotlightDeepLink(_ deepLink: SpotlightDeepLink) -> Bool {
        guard let job = fetchJob(uid: deepLink.projectID) else { return false }
        selectedJobUID = job.uid
        if let cueID = deepLink.cueID,
           let cue = fetchCue(uid: cueID),
           cue.jobUID == job.uid
        {
            selectedCueUID = cue.uid
            if !cue.isFlagged {
                reviewFilter = .allCues
            }
            sidebar = .flaggedReview
        } else {
            sidebar = .captureQueue
        }
        syncMenuState()
        return true
    }

    // MARK: - 12-16b Bundled CC0 Sample Project (1-Click Offline Launcher)

    /// Materializes the 100% original CC0 sample project into SwiftData and `Projects/<id>/` offline
    /// without touching any existing user projects.
    @discardableResult
    func openBundledCC0SampleProject() -> ExtractionJob {
        let sample = BundledSampleProjectEngine.makeSampleProject()

        let preset: ShowPreset
        if let existing = fetchPresets().first(where: { $0.name == sample.preset.name }) {
            preset = existing
        } else {
            let created = ShowPreset(
                name: sample.preset.name,
                sourceLanguage: sample.preset.sourceLanguage,
                hasTopZone: sample.preset.hasTopZone,
                assStyleOptions: sample.preset.assStyleOptions,
                glossaryEntries: sample.preset.glossaryEntries
            )
            created.honorificsPolicy = sample.preset.honorificsPolicy
            created.characterSheet = sample.preset.characterSheet
            created.assStyleProfile = sample.preset.assStyleProfile
            created.staffCredits = sample.preset.staffCredits
            container.mainContext.insert(created)
            preset = created
        }

        let nextOrder = (fetchJobs().map(\.queueOrder).max() ?? -1) + 1
        let flaggedCount = sample.cues.count { !$0.isVerified }
        let job = ExtractionJob(
            uid: sample.projectID,
            title: sample.title,
            sourcePath: "",
            status: .completed,
            selectedAudioTrackIndex: 0,
            selectedAudioTrackLabel: "Offline CC0 Sample (No Video Required)",
            presetUID: preset.uid,
            presetName: preset.name,
            cueCount: sample.cues.count,
            flaggedCount: flaggedCount,
            durationSeconds: sample.durationSeconds,
            videoCodec: "offline",
            videoWidth: sample.videoWidth,
            videoHeight: sample.videoHeight,
            frameRate: sample.frameRate
        )
        job.queueOrder = nextOrder
        job.activeStageSummary = "CC0 Sample Ready (Offline)"
        job.isSpotlightIndexingEnabled = false
        container.mainContext.insert(job)

        for spec in sample.cues {
            let cue = SubtitleCue(
                uid: spec.id,
                jobUID: sample.projectID,
                index: spec.index,
                startMs: spec.startMs,
                endMs: spec.endMs,
                zoneRaw: spec.zone.rawValue,
                engineAText: spec.text,
                engineBText: spec.text,
                editedText: spec.text,
                isItalic: spec.isItalic,
                isVerified: spec.isVerified,
                flagReasons: spec.flagReasons,
                sttOriginal: spec.sttOriginal,
                sttRomanized: spec.sttRomanized,
                sttEnglish: spec.sttEnglish,
                qaNote: spec.qaNote
            )
            cue.sttSpeakerLabel = spec.speakerLabel
            cue.isTypeset = spec.isTypeset
            cue.typesetCategory = spec.typesetCategory
            container.mainContext.insert(cue)
        }

        try? container.mainContext.save()

        let notes = sample.translatorNotes
        let notesStore = TranslatorNotesStore.forJob(sample.projectID, rootDirectory: presetAssetsRootDirectory)
        translatorNotesByProject[sample.projectID] = notes
        translatorNotesRevision &+= 1
        enqueueCacheWrite { _ in
            try? notesStore.save(notes)
        }

        selectedJobUID = job.uid
        selectedCueUID = sample.cues.first?.id
        sidebar = .captureQueue
        invalidateExportContext()
        syncMenuState()
        return job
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
        if prevIndex != audioIndex {
            stageCache.invalidateVocalIsolatedCache(for: jobUID)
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
            if best != prevTrackIndex {
                stageCache.invalidateVocalIsolatedCache(for: jobUID)
            }
        }
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { model in
            guard let target = model.fetchJob(uid: jobUID) else { return }
            let currentTrack = target.selectedAudioTrackIndex
            target.presetUID = prevPresetUID
            target.presetName = prevPresetName
            target.selectedAudioTrackIndex = prevTrackIndex
            target.selectedAudioTrackLabel = prevTrackLabel
            if currentTrack != prevTrackIndex {
                model.stageCache.invalidateVocalIsolatedCache(for: jobUID)
            }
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
        if job.fastVision { resolvedEngines.stage1Engine = .appleVision }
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
            engines: resolvedEngines,
            foreignReferenceFingerprint: job.foreignReferenceConfig?.stage1FingerprintComponent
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
        let result: Value = try await withCheckedThrowingContinuation { continuation in
            cacheFiles.async { continuation.resume(with: Result { try work() }) }
        }
        markProjectEdited()
        return result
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
        if !plan.runsStage2VLM, states[.stage2VisionOCR] != .running {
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

    func setFastVision(_ enabled: Bool, for job: ExtractionJob) {
        guard !job.inputSourceKind.isBitmapSubtitle, !isJobBusyForCacheCleanup(job.uid) else { return }
        job.enableStage2VLM = !enabled
        for cue in fetchCues(for: job.uid) where cue.engineBText.isEmpty && !cue.engineAText.isEmpty {
            cue.visionDraft = !enabled
            if enabled { cue.flagLowVisionConfidence() }
        }
        job.flaggedCount = fetchCues(for: job.uid).count(where: \.isFlagged)
        try? container.mainContext.save()
        cacheRevision &+= 1
    }

    func purgeStaleCache(for job: ExtractionJob) {
        let uid = job.uid
        guard !isJobBusyForCacheCleanup(uid) else { return }
        capturePipeline.clearPausedState(for: uid)
        enqueueCacheWrite { $0.clearJobCache(jobUID: uid) }
        job.staleStages = []
        try? container.mainContext.save()
        cacheRevision &+= 1
    }

    func clearAllStageCache(for jobUID: UUID) {
        guard let job = fetchJob(uid: jobUID) else { return }
        enqueueCacheWrite {
            $0.clearJobCache(jobUID: jobUID)
            $0.clearKaraokePreviews()
        }
        subReviewTools.animations.previews.forget()
        job.staleStages = []
        try? container.mainContext.save()
        cacheRevision &+= 1
    }
}
