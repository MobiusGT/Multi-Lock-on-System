import AppKit
import MultiLockOnSystemKit
import SwiftData
import UniformTypeIdentifiers

extension UTType {
    static var stts: UTType { UTType(filenameExtension: ProjectArchiveEngine.pathExtension) ?? .data }
}

enum WorkspaceProjectTransitionAlert {
    case newProject, openProject

    var discardTitle: String { self == .newProject ? "Discard & Start New" : "Discard & Open" }
}

/// A project that waits for a choice, because its Show Presets differ from the current ones.
struct ProjectPresetConflict {
    let url: URL
    let conflict: WorkspacePresetConflict
}

extension AppModel {
    var activeProjectFileURL: URL? {
        get { presentation.activeProjectFileURL }
        set { presentation.activeProjectFileURL = newValue }
    }

    var activeProjectName: String { activeProjectFileURL?.deletingPathExtension().lastPathComponent ?? "Untitled Project" }
    var hasUnsavedProjectChanges: Bool {
        presentation.projectEdited || presetDrafts.hasUnsavedChanges || container.mainContext.hasChanges
    }
    var windowProjectSubtitle: String {
        (activeProjectFileURL?.lastPathComponent ?? activeProjectName) + (hasUnsavedProjectChanges ? " — Edited" : "")
    }

    func markProjectEdited() {
        presentation.projectRevision &+= 1
        if !presentation.projectEdited { presentation.projectEdited = true }
    }

    private func checkProjectTransition() throws {
        guard !isExtracting, !isBatchRunning, subReviewTools.activity == nil,
              !karaokeIsAligning, subReviewTools.songs.working == nil,
              seasonAutoMasterSession?.isRunning != true else {
            throw ProjectArchiveError.ioFailed("Stop the running extraction or worker task before changing projects.")
        }
    }

    private func performProjectAction(_ action: @escaping @MainActor () async throws -> Void) {
        guard !presentation.projectBusy else { return }
        Task {
            do { try await action() }
            catch is CancellationError {}
            catch { presentation.projectError = error.localizedDescription }
        }
    }

    func saveActiveProject() {
        guard let url = activeProjectFileURL else { return saveActiveProjectAs() }
        performProjectAction { try await self.saveActiveProject(to: url) }
    }

    func saveActiveProjectAs() {
        guard let url = chooseProjectDestination() else { return }
        performProjectAction { try await self.saveActiveProject(to: url) }
    }

    private func chooseProjectDestination() -> URL? {
        let panel = NSSavePanel()
        panel.title = "Save Project As"
        panel.allowedContentTypes = [.stts]
        panel.nameFieldStringValue = activeProjectName + ".stts"
        panel.directoryURL = activeProjectFileURL?.deletingLastPathComponent()
        return panel.runModal() == .OK ? panel.url : nil
    }

    func requestNewProject(undoManager: UndoManager?) {
        requestTransition(.newProject, undoManager: undoManager)
    }

    func requestOpenProject(undoManager: UndoManager?) {
        requestTransition(.openProject, undoManager: undoManager)
    }

    func requestImportProject(undoManager: UndoManager?) {
        presentRestoreProjectArchivePanel(importing: true)
    }

    private func requestTransition(_ action: WorkspaceProjectTransitionAlert, undoManager: UndoManager?) {
        do {
            try checkProjectTransition()
            if try needsSaveBeforeTransition() {
                presentation.projectTransition = action
            } else {
                continueProjectTransition(action, save: false, undoManager: undoManager)
            }
        } catch { presentation.projectError = error.localizedDescription }
    }

    /// Whether the workspace is in a project file on this Mac. One that was moved or deleted can't bring the episodes back.
    var hasProjectFile: Bool { activeProjectFileURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false }

    /// A saved project without changes can go without a question.
    func needsSaveBeforeTransition() throws -> Bool {
        if hasUnsavedProjectChanges { return true }
        if hasProjectFile { return false }
        let context = container.mainContext
        return try !activeArchiveSessions.isEmpty || context.fetchCount(FetchDescriptor<ExtractionJob>()) > 0
            || context.fetchCount(FetchDescriptor<SubtitleCue>()) > 0
    }

    func continueProjectTransition(_ action: WorkspaceProjectTransitionAlert, save: Bool, undoManager: UndoManager?) {
        presentation.projectTransition = nil
        performProjectAction { [self] in
            try checkProjectTransition()
            if save {
                guard let url = activeProjectFileURL ?? chooseProjectDestination() else { return }
                try await saveActiveProject(to: url)
                guard !hasUnsavedProjectChanges else {
                    throw ProjectArchiveError.ioFailed("The project changed while saving. Save again before continuing.")
                }
            }
            switch action {
            case .newProject:
                try await newProject(undoManager: undoManager)
            case .openProject:
                let panel = NSOpenPanel()
                panel.title = "Open Project"
                panel.allowedContentTypes = [.stts]
                guard panel.runModal() == .OK, let url = panel.url else { return }
                try await openProjectOrAsk(from: url, undoManager: undoManager)
            }
        }
    }

    /// Opens the project, or leaves everything as it is and asks which Show Presets to keep.
    func openProjectOrAsk(from url: URL, undoManager: UndoManager?) async throws {
        do { try await openProject(from: url, undoManager: undoManager) }
        catch let conflict as WorkspacePresetConflict {
            presentation.projectPresetConflict = .init(url: url, conflict: conflict)
        }
    }

    func resolveProjectPresetConflict(_ request: ProjectPresetConflict, presets: WorkspacePresetPolicy, undoManager: UndoManager?) {
        presentation.projectPresetConflict = nil
        performProjectAction { [self] in
            try await openProject(from: request.url, presets: presets, undoManager: undoManager)
        }
    }

    // MARK: Workspace snapshot

    func saveActiveProject(to url: URL) async throws {
        guard !presentation.projectBusy else { throw CancellationError() }
        presentation.projectBusy = true
        defer { presentation.projectBusy = false }
        try await flushPendingSavesBeforeArchive()
        let context = container.mainContext
        let jobs = try context.fetch(FetchDescriptor<ExtractionJob>(sortBy: [SortDescriptor(\.queueOrder), SortDescriptor(\.createdAt)]))
        let cues = try context.fetch(FetchDescriptor<SubtitleCue>(sortBy: [SortDescriptor(\.index)]))
        let byJob = Dictionary(grouping: cues, by: \.jobUID)
        let allPresets = try context.fetch(FetchDescriptor<ShowPreset>())
        let owners = Set(jobs.map(\.uid))
        // Old episodes know their Show Preset only by name.
        func presetUID(of job: ExtractionJob) -> UUID? {
            job.presetUID ?? (job.presetName == "Default" ? nil : allPresets.first { $0.name == job.presetName }?.uid)
        }
        let linkedPresets = Set(jobs.compactMap(presetUID(of:)))
        let presets = allPresets.filter { linkedPresets.contains($0.uid) }
        guard Set(byJob.keys).isSubset(of: owners) else {
            throw ProjectArchiveError.ioFailed("Some lines have no episode. Restore their episode before saving.")
        }
        for preset in presets { refreshSeasonThemes(of: preset) }
        if context.hasChanges { try context.save() }
        let episodes = jobs.map { job in
            var archived = ArchivedExtractionJob(record: job)
            archived.presetUID = presetUID(of: job)
            return ArchivedWorkspaceEpisode(job: archived, cues: (byJob[job.uid] ?? []).map(ArchivedSubtitleCue.init(record:)),
                                            karaokeState: karaokeJobUID == job.uid ? currentKaraokeState() : nil)
        }
        let snapshot = ArchivedWorkspaceSnapshot(
            episodes: episodes, showPresets: presets.map(ArchivedShowPreset.init(record:)),
            selectedJobUID: selectedJobUID.flatMap { owners.contains($0) ? $0 : nil },
            subCompareSession: activeArchiveSessions.isEmpty ? nil : makeCurrentSubCompareSessionSnapshot()
        )
        let revision = presentation.projectRevision
        let layout = projectStorage, store = zgmfxStore, version = archiveAppVersion
        let songs = subReviewTools.songs.songs
        try await BackgroundIO.run {
            var workspace = snapshot
            for i in workspace.episodes.indices where workspace.episodes[i].karaokeState == nil {
                try Task.checkCancellation()
                let uid = workspace.episodes[i].job.uid
                var state = store.loadKaraokeState(jobUID: uid)
                if let blocks = songs[uid] {
                    if state == nil && !blocks.isEmpty { state = .init(rawLyrics: "", songStartMs: 0, songEndMs: 0) }
                    state?.importedBlocks = blocks.isEmpty ? nil : blocks
                }
                workspace.episodes[i].karaokeState = state
            }
            for preset in workspace.showPresets { workspace.themeSignaturesByPreset[preset.uid] = store.signatures(of: preset) }
            try ProjectArchiveEngine.createWorkspaceArchive(
                projectTitle: url.deletingPathExtension().lastPathComponent, appVersion: version, workspace: workspace,
                storageLayout: layout, presetAssetsRoot: store.rootDirectory, to: url
            )
        }
        activeProjectFileURL = url
        if revision == presentation.projectRevision { presentation.projectEdited = false }
        projectArchiveNotice = .init(title: "Project Saved", message: url.lastPathComponent, isError: false)
    }

    // MARK: Replacement and copy import

    func newProject(undoManager: UndoManager? = nil) async throws {
        guard !presentation.projectBusy else { throw CancellationError() }
        presentation.projectBusy = true
        defer { presentation.projectBusy = false }
        try await prepareWorkspaceReplacement()
        let empty = ArchivedWorkspaceSnapshot(episodes: [])
        let outgoing = Set(fetchJobs().map(\.uid))
        try commitWorkspace(empty, replacing: true)
        finishWorkspaceReplacement(empty, url: nil, undoManager: undoManager)
        await removeReplacedEpisodes(outgoing)
    }

    /// Throws `WorkspacePresetConflict` before any change when a Show Preset differs and `presets` doesn't say what to do.
    func openProject(from url: URL, presets: WorkspacePresetPolicy = .ask, undoManager: UndoManager? = nil) async throws {
        try await restoreWorkspace(from: url, replacing: true, presetPolicy: presets, undoManager: undoManager)
    }

    func importProject(from url: URL, undoManager: UndoManager? = nil) async throws {
        try await restoreWorkspace(from: url, replacing: false, undoManager: undoManager)
    }

    private func restoreWorkspace(from url: URL, replacing: Bool, presetPolicy: WorkspacePresetPolicy = .ask,
                                  undoManager: UndoManager?) async throws {
        guard !presentation.projectBusy else { throw CancellationError() }
        presentation.projectBusy = true
        defer { presentation.projectBusy = false }
        if replacing { try checkProjectTransition() }
        let context = container.mainContext
        guard savePresetDrafts() else {
            throw ProjectArchiveError.ioFailed(presetDrafts.saveError ?? "Could not save pending Show Preset edits.")
        }
        let jobIDs = Set(try context.fetch(FetchDescriptor<ExtractionJob>()).map(\.uid))
        let presets = try context.fetch(FetchDescriptor<ShowPreset>()).map(ArchivedShowPreset.init(record:))
        let signatures = zgmfxStore
        let current = await BackgroundIO.run {
            presets.map { CurrentShowPreset(preset: $0, themeSignatures: signatures.signatures(of: $0)) }
        }
        let workspace = try await ProjectArchiveEngine.restoreWorkspaceAndCommit(
            from: url, to: projectStorage, policy: replacing ? .replaceExisting : .createAsNewCopy,
            existingProjectIDs: jobIDs, existingPresetIDs: Set(presets.map(\.uid)),
            existingSessionIDs: activeArchiveSessions, currentPresets: current, presetPolicy: presetPolicy,
            prepare: { [self] in
                if replacing { try await prepareWorkspaceReplacement() }
                else { try await flushPendingSavesBeforeArchive() }
            },
            commit: { [self] workspace in
                if replacing { try checkProjectTransition() }
                try commitWorkspace(workspace, replacing: replacing)
            }
        )
        if replacing {
            finishWorkspaceReplacement(workspace, url: url, undoManager: undoManager)
            let opened = workspace.episodes.map(\.job.uid) + (workspace.subCompareSession.map { [$0.id] } ?? [])
            await removeReplacedEpisodes(jobIDs.subtracting(opened))
        } else {
            if let session = workspace.subCompareSession, activeArchiveSessions.isEmpty { applySubCompareSession(session) }
            if let first = workspace.episodes.first { selectEpisode(uid: first.job.uid) }
            markProjectEdited()
        }
        for episode in workspace.episodes where episode.job.isSpotlightIndexingEnabled == true || jobIDs.contains(episode.job.uid) {
            syncSpotlightIndex(for: episode.job.uid)
        }
        let store = subCompareSessionStore
        subCompareSavedSessions = await BackgroundIO.run { store.listSummaries() }
    }

    /// Called only after every archive member has been verified and staged.
    private func prepareWorkspaceReplacement() async throws {
        try checkProjectTransition()
        try await flushPendingSavesBeforeArchive()
        try checkProjectTransition()
        presentation.episodeRefreshTask?.cancel()
        batchRecoveryTask?.cancel()
        inspectionTask?.cancel()
        smartDropTask?.cancel()
        sessionLoadTask?.cancel()
        nativeBitmapProbeTask?.cancel()
        karaokeProbeTask?.cancel()
        karaokeRenderTask?.cancel()
        cancelKaraokeShotCutDetection()
        cancelSubCompareImports()
        cancelSubCompareBackgroundWork()
        cancelTimingFixerBackgroundWork()
        cancelAIDraftsBackgroundWork()
        cancelGlossaryExtractBackgroundWork()
        cancelDialoguePolisherBackgroundWork()
        cancelSeasonConsistencyAudit()
        cancelSeasonProgress()
        cancelTheaterQCBackgroundWork()
        cancelBDMVBackgroundWork()
        cancelMediaRelinkBackgroundWork()
        cancelCaptureZoneDetection()
        subReviewTools.stop()
        frameScrubber.cancelAll()
        cueStills.cancelAll()
        voiceClipAudition.stop()
        await teardownAllPlaybackControllers()
        try checkProjectTransition()
    }

    /// One save is the commit point for all episodes. Pending user edits were saved before staging was published.
    private func commitWorkspace(_ workspace: ArchivedWorkspaceSnapshot, replacing: Bool) throws {
        try Task.checkCancellation()
        let context = container.mainContext
        let jobs = try context.fetch(FetchDescriptor<ExtractionJob>())
        let cues = try context.fetch(FetchDescriptor<SubtitleCue>())
        let presets = try context.fetch(FetchDescriptor<ShowPreset>())
        let conflict = ProjectArchiveError.ioFailed("A project destination changed. Try again.")
        if !replacing {
            let jobIDs = Set(workspace.episodes.map(\.job.uid))
            let cueIDs = Set(workspace.episodes.flatMap { $0.cues.map(\.uid) })
            guard !jobs.contains(where: { jobIDs.contains($0.uid) }), !cues.contains(where: { cueIDs.contains($0.uid) }),
                  (jobs.map(\.queueOrder).max() ?? 0) <= Int.max - workspace.episodes.count else { throw conflict }
        }
        let known = Set(presets.map(\.uid) + workspace.showPresets.map(\.uid))
        guard workspace.episodes.allSatisfy({ $0.job.presetUID.map(known.contains) ?? true }) else { throw conflict }
        if context.hasChanges { try context.save() }
        do {
            if replacing {
                for cue in cues { context.delete(cue) }
                for job in jobs { context.delete(job) }
            }
            for preset in workspace.showPresets {
                let matches = presets.filter { $0.uid == preset.uid }
                if let existing = matches.first {
                    guard replacing, matches.count == 1 else { throw conflict }
                    preset.apply(to: existing)
                } else { context.insert(ShowPreset(archived: preset)) }
            }
            var order = replacing ? 0 : jobs.map(\.queueOrder).max() ?? 0
            for episode in workspace.episodes {
                var job = episode.job
                job.detachArchiveMedia()
                if !replacing {
                    order += 1
                    job.queueOrder = order
                }
                context.insert(ExtractionJob(archived: job))
                for cue in episode.cues {
                    try Task.checkCancellation()
                    context.insert(SubtitleCue(archived: cue))
                }
            }
            try Task.checkCancellation()
            try saveEditedModels()
        } catch {
            context.rollback()
            throw error
        }
    }

    private func finishWorkspaceReplacement(_ workspace: ArchivedWorkspaceSnapshot, url: URL?, undoManager: UndoManager?) {
        (undoManager ?? mainUndoManager)?.removeAllActions()
        searchText = ""
        frameTimelines = [:]
        estimatedFrames = [:]
        subReviewTools.episode = nil
        subReviewTools.subtitleImport.summaries = [:]
        subReviewTools.subtitleImport.pendingPrompt = nil
        subReviewTools.subtitleImport.pendingStageOverwrite = nil
        subReviewTools.subtitleImport.errorMessage = nil
        selectedJobUID = nil
        selectedCueUID = nil
        selectedPresetUID = nil
        lineSelection = .init()
        cueToReveal = nil
        selectKaraokeJob(nil)
        for uid in subReviewTools.songs.songs.keys { subReviewTools.songs.forget(uid) }
        for uid in subReviewTools.sceneCuts.keys { subReviewTools.setSceneCuts(nil, of: uid) }
        for task in translatorNotesLoadTasks.values { task.cancel() }
        translatorNotesLoadTasks = [:]
        translatorNotesByProject = [:]
        scrubTimestampByJob = [:]
        nativeBitmapProbeByJobUID = [:]
        mediaStatusByJobUID = [:]
        honorificsSourceMatches = [:]
        seasonThemeNotices = [:]
        themeLyricsNotices = [:]
        ignoredNoiseCounts = [:]
        batchCurrentIndex = 0
        batchTotalCount = 0
        batchCompletedCount = 0
        batchFailedCount = 0
        isBatchPausedAfterCurrent = false
        isBatchPausedRateLimited = false
        batchJobUIDs = []
        interruptedBatchJobUIDs = []
        interruptedBatchBannerMessage = nil
        persistBatchQueueState(wasRunningOrPaused: false)
        resetAIDraftsSession()
        resetTimingFixerSession()
        resetSubCompareSession()
        if let session = workspace.subCompareSession { applySubCompareSession(session) }
        if let uid = workspace.selectedJobUID ?? workspace.episodes.first?.job.uid { selectEpisode(uid: uid) }
        if url == nil { sidebar = .captureQueue }
        refreshAllJobMediaStatuses()
        sttCompareSession &+= 1
        cacheRevision &+= 1
        invalidateExportContext()
        syncMenuState()
        projectArchiveNotice = nil
        activeProjectFileURL = url
        presentation.projectEdited = false
    }

    func selectEpisode(uid: UUID) {
        guard let job = fetchJob(uid: uid), flushPendingCueEdits(), savePresetDrafts() else { return }
        if selectedJobUID != uid { markProjectEdited() }
        if karaokeJobUID != uid {
            persistKaraokeState(markEdited: false)
            selectKaraokeJob(uid)
        }
        selectedJobUID = uid
        selectedCueUID = fetchCues(for: uid).first?.uid
        selectedPresetUID = job.presetUID
        lineSelection = .init()
        ensureTranslatorNotesLoaded(for: uid)
        refreshMediaStatus(for: uid)
        presentation.episodeRefreshTask?.cancel()
        presentation.episodeRefreshTask = Task { [weak self] in
            guard !Task.isCancelled, self?.selectedJobUID == uid else { return }
            await self?.loadSceneCuts(of: uid)
        }
        invalidateExportContext()
        syncMenuState()
    }

    func switchToPreviousEpisode() { stepEpisode(-1) }
    func switchToNextEpisode() { stepEpisode(1) }

    private func stepEpisode(_ step: Int) {
        let jobs = orderedQueueJobs()
        guard !jobs.isEmpty else { return }
        let index = jobs.firstIndex { $0.uid == selectedJobUID } ?? (step > 0 ? -1 : 0)
        selectEpisode(uid: jobs[(index + step + jobs.count) % jobs.count].uid)
    }
}
