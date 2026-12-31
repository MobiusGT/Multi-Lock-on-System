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
            let context = container.mainContext
            if try hasUnsavedProjectChanges || !activeArchiveSessions.isEmpty
                || context.fetchCount(FetchDescriptor<ExtractionJob>()) > 0
                || context.fetchCount(FetchDescriptor<SubtitleCue>()) > 0 {
                presentation.projectTransition = action
            } else {
                continueProjectTransition(action, save: false, undoManager: undoManager)
            }
        } catch { presentation.projectError = error.localizedDescription }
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
                try await openProject(from: url, undoManager: undoManager)
            }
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
        let presets = try context.fetch(FetchDescriptor<ShowPreset>())
        let owners = Set(jobs.map(\.uid))
        let linkedPresets = Set(jobs.compactMap(\.presetUID))
        guard Set(byJob.keys).isSubset(of: owners) else {
            throw ProjectArchiveError.ioFailed("Some lines have no episode. Restore their episode before saving.")
        }
        for preset in presets where linkedPresets.contains(preset.uid) { refreshSeasonThemes(of: preset) }
        if context.hasChanges { try context.save() }
        let episodes = jobs.map { job in
            ArchivedWorkspaceEpisode(job: .init(record: job), cues: (byJob[job.uid] ?? []).map(ArchivedSubtitleCue.init(record:)),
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
            for preset in workspace.showPresets {
                var signatures = store.loadSignatures(presetUID: preset.uid)
                for entry in preset.series?.audioSignatures ?? [] {
                    signatures.removeAll { $0.label.caseInsensitiveCompare(entry.signature.label) == .orderedSame }
                    signatures.append(entry.signature)
                }
                workspace.themeSignaturesByPreset[preset.uid] = signatures
            }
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
        try commitWorkspace(empty, replacing: true)
        finishWorkspaceReplacement(empty, url: nil, undoManager: undoManager)
    }

    func openProject(from url: URL, undoManager: UndoManager? = nil) async throws {
        try await restoreWorkspace(from: url, replacing: true, undoManager: undoManager)
    }

    func importProject(from url: URL, undoManager: UndoManager? = nil) async throws {
        try await restoreWorkspace(from: url, replacing: false, undoManager: undoManager)
    }

    private func restoreWorkspace(from url: URL, replacing: Bool, undoManager: UndoManager?) async throws {
        guard !presentation.projectBusy else { throw CancellationError() }
        presentation.projectBusy = true
        defer { presentation.projectBusy = false }
        if replacing { try checkProjectTransition() }
        let context = container.mainContext
        let jobs = try context.fetch(FetchDescriptor<ExtractionJob>())
        let presets = try context.fetch(FetchDescriptor<ShowPreset>())
        let workspace = try await ProjectArchiveEngine.restoreWorkspaceAndCommit(
            from: url, to: projectStorage, policy: replacing ? .replaceExisting : .createAsNewCopy,
            existingProjectIDs: Set(jobs.map(\.uid)), existingPresetIDs: Set(presets.map(\.uid)),
            existingSessionIDs: activeArchiveSessions,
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
        } else {
            if let session = workspace.subCompareSession, activeArchiveSessions.isEmpty { applySubCompareSession(session) }
            if let first = workspace.episodes.first { selectEpisode(uid: first.job.uid) }
            markProjectEdited()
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
