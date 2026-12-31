import AppKit
import Foundation
import MultiLockOnSystemKit
import Observation
import SwiftData
import UniformTypeIdentifiers

// MARK: - 12-21c-2 Complete Project Archive & Restore (`.stts`)

struct ProjectArchiveNotice: Equatable {
    let title: String
    let message: String
    let isError: Bool
}

@Observable
final class ProjectArchiveExportSession: Identifiable {
    let id = UUID()
    let jobUID: UUID
    let jobTitle: String
    let presetName: String?
    let cueCount: Int
    let checkpointCount: Int
    let theaterQCNoteCount: Int
    let exportRecordCount: Int
    let translatorNoteCount: Int
    let hasSubCompareSession: Bool
    var includeActiveSubCompare: Bool
    var isExporting = false
    var errorMessage: String?

    init(
        jobUID: UUID,
        jobTitle: String,
        presetName: String?,
        cueCount: Int,
        checkpointCount: Int,
        theaterQCNoteCount: Int,
        exportRecordCount: Int,
        translatorNoteCount: Int,
        hasSubCompareSession: Bool
    ) {
        self.jobUID = jobUID
        self.jobTitle = jobTitle
        self.presetName = presetName
        self.cueCount = cueCount
        self.checkpointCount = checkpointCount
        self.theaterQCNoteCount = theaterQCNoteCount
        self.exportRecordCount = exportRecordCount
        self.translatorNoteCount = translatorNoteCount
        self.hasSubCompareSession = hasSubCompareSession
        self.includeActiveSubCompare = hasSubCompareSession
    }
}

@Observable
final class ProjectArchiveRestoreSession: Identifiable {
    let id = UUID()
    let archiveURL: URL
    var isInspecting = true
    var isRestoring = false
    var preview: ProjectArchivePreview?
    var policy: RestoreConflictPolicy = .createAsNewCopy
    var errorMessage: String?

    @ObservationIgnored var task: Task<Void, Never>?

    let importing: Bool
    var importsWorkspace: Bool { importing || preview?.stateSnapshot.workspace != nil }

    init(archiveURL: URL, importing: Bool = false) {
        self.importing = importing
        self.archiveURL = archiveURL
    }
}

extension AppModel {
    var archiveAppVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.3.0"
    }

    // MARK: - Snapshot & Export

    /// Captures live SwiftData models (including unsnapshotted manual edits and `CueLockFlags`) into a `Sendable` snapshot.
    /// Strictly excludes saved credentials, disposable `Cache/`, downloaded ML models, and source media files.
    func makeProjectArchiveSnapshot(
        for job: ExtractionJob,
        includeActiveSubCompare: Bool = false
    ) throws -> ProjectArchiveStateSnapshot {
        try flushArchiveEdits()
        let uid = job.uid
        let descriptor = FetchDescriptor<SubtitleCue>(
            predicate: #Predicate { $0.jobUID == uid }, sortBy: [SortDescriptor(\.index)]
        )
        let cues = try container.mainContext.fetch(descriptor).map(ArchivedSubtitleCue.init(record:))
        let preset = try job.presetUID.flatMap { uid in
            try container.mainContext.fetch(FetchDescriptor<ShowPreset>(predicate: #Predicate { $0.uid == uid })).first
        }
        if let preset { refreshSeasonThemes(of: preset) }
        let archivedPreset = preset.map(ArchivedShowPreset.init(record:))
        let liveKaraoke: ZGMFXKaraokeState? = {
            if karaokeJobUID == job.uid {
                return currentKaraokeState()
            }
            var loaded = zgmfxStore.loadKaraokeState(jobUID: job.uid)
            if subReviewTools.songs.isLoaded(job.uid) {
                let loadedSongs = karaokeSongs(of: job.uid)
                if loaded == nil && !loadedSongs.isEmpty {
                    loaded = ZGMFXKaraokeState(
                        rawLyrics: "",
                        songStartMs: 0,
                        songEndMs: 0,
                        importedBlocks: loadedSongs
                    )
                } else if loaded != nil {
                    loaded?.importedBlocks = loadedSongs.isEmpty ? nil : loadedSongs
                }
            }
            return loaded
        }()
        let signatures = archivedPreset.map(zgmfxStore.signatures(of:)) ?? []
        let subCompare: SubCompareSession? = (includeActiveSubCompare && !subCompareRows.isEmpty)
            ? makeCurrentSubCompareSessionSnapshot()
            : nil

        return ProjectArchiveStateSnapshot(
            job: ArchivedExtractionJob(record: job),
            cues: cues,
            showPreset: archivedPreset,
            karaokeState: liveKaraoke,
            themeSignatures: signatures,
            subCompareSession: subCompare
        )
    }

    /// Explicitly flushes all pending debounced and queued persistence (cue edits, Show Preset drafts,
    /// SwiftData `mainContext` changes, karaoke state/songs/presets, and project JSON writes on
    /// `sessionFiles` & `cacheFiles`) before building a `.stts` archive so an export started right
    /// after an edit never misses the latest change.
    func flushPendingSavesBeforeArchive(for jobUID: UUID? = nil) async throws {
        try flushArchiveEdits()
        guard savePresetDrafts() else {
            throw ProjectArchiveError.ioFailed(presetDrafts.saveError ?? "Could not save pending Show Preset edits.")
        }
        if container.mainContext.hasChanges {
            do {
                try container.mainContext.save()
            } catch {
                throw ProjectArchiveError.ioFailed(error.localizedDescription)
            }
        }
        await karaokeStateRestoreTask?.value
        if let activeKaraokeJob = karaokeJobUID, jobUID == nil || activeKaraokeJob == jobUID {
            persistKaraokeState(markEdited: false)
        }
        try await subReviewTools.animations.flushPendingSaves()
        await subReviewTools.songs.finish()

        let sessions = sessionFiles
        await withCheckedContinuation { continuation in
            sessions.async { continuation.resume() }
        }
        await waitForCacheWrites()
        try Task.checkCancellation()
    }

    /// Exports a complete SHA-256 verified `.stts` off `@MainActor`.
    @discardableResult
    func exportProjectArchive(
        for job: ExtractionJob,
        to destinationURL: URL,
        includeActiveSubCompare: Bool = false
    ) async throws -> ProjectArchiveManifest {
        try await flushPendingSavesBeforeArchive(for: job.uid)
        let snapshot = try makeProjectArchiveSnapshot(for: job, includeActiveSubCompare: includeActiveSubCompare)
        let projectID = job.uid
        let title = job.title
        let layout = projectStorage
        let assetsRoot = presetAssetsRootDirectory
        let version = archiveAppVersion

        return try await BackgroundIO.run {
            try ProjectArchiveEngine.createArchive(
                projectID: projectID,
                projectTitle: title,
                episodeTitle: title,
                appVersion: version,
                stateSnapshot: snapshot,
                storageLayout: layout,
                presetAssetsRoot: assetsRoot,
                to: destinationURL
            )
        }
    }

    // MARK: - Inspect & Restore

    private func flushArchiveEdits() throws {
        guard flushPendingCueEdits() else {
            throw ProjectArchiveError.ioFailed(extractionErrorMessage ?? "Could not save pending cue edits.")
        }
    }

    var activeArchiveSessions: Set<UUID> {
        subCompareRows.isEmpty && subCompareTracks.isEmpty ? [] : [subCompareSessionID]
    }

    func inspectProjectArchive(at url: URL) async throws -> ProjectArchivePreview {
        let jobs = try container.mainContext.fetch(FetchDescriptor<ExtractionJob>())
        let existingJobs = Set(jobs.map(\.uid))
        let existingPresets = Set(try container.mainContext.fetch(FetchDescriptor<ShowPreset>()).map(\.uid))
        let sessions = activeArchiveSessions
        let layout = projectStorage
        var preview = try await BackgroundIO.run {
            try ProjectArchiveEngine.inspect(
                archiveURL: url, existingProjectIDs: existingJobs, existingPresetIDs: existingPresets,
                existingSessionIDs: sessions, storageLayout: layout
            )
        }
        if let preset = preview.manifest.showPresetID {
            preview.otherProjectsUsingPreset = jobs.count { $0.uid != preview.manifest.projectID && $0.presetUID == preset }
        }
        return preview
    }

    @discardableResult
    func restoreProjectArchive(
        from archiveURL: URL,
        policy: RestoreConflictPolicy = .createAsNewCopy,
        undoManager: UndoManager? = nil
    ) async throws -> ExtractionJob? {
        try flushArchiveEdits()
        let context = container.mainContext
        let jobs = Set(try context.fetch(FetchDescriptor<ExtractionJob>()).map(\.uid))
        let presets = Set(try context.fetch(FetchDescriptor<ShowPreset>()).map(\.uid))
        var cues = FetchDescriptor<SubtitleCue>()
        cues.propertiesToFetch = [\.uid]
        let cueIDs = Set(try context.fetch(cues).map(\.uid))
        let sessions = activeArchiveSessions
        let queue = sessionFiles
        await BackgroundIO.run { queue.sync {} }
        let extracted = try await ProjectArchiveEngine.restoreAndCommit(
            from: archiveURL, to: projectStorage, policy: policy, existingProjectIDs: jobs,
            existingPresetIDs: presets, existingSessionIDs: sessions, existingCueIDs: cueIDs
        ) { [self] result in
            try commitArchiveModels(result.remappedSnapshot, policy: policy)
        }
        // Earlier undo steps describe cues that no longer exist, so ⌘Z must not replay them.
        if policy == .replaceExisting { undoManager?.removeAllActions() }

        let snapshot = extracted.remappedSnapshot
        if let session = snapshot.subCompareSession {
            if session.id == subCompareSessionID { applySubCompareSession(session) }
            let store = subCompareSessionStore
            subCompareSavedSessions = await BackgroundIO.run { store.listSummaries() }
        }
        let restoredJob = snapshot.job.flatMap { fetchJob(uid: $0.uid) }
        if let restoredJob {
            subReviewTools.songs.forget(restoredJob.uid)
            if karaokeJobUID == restoredJob.uid {
                applyKaraokeState(snapshot.karaokeState ?? .init(rawLyrics: "", songStartMs: 0, songEndMs: 0))
            }
            selectedJobUID = restoredJob.uid
            selectedCueUID = fetchCues(for: restoredJob.uid).first?.uid
            translatorNotesByProject[restoredJob.uid] = nil
            ensureTranslatorNotesLoaded(for: restoredJob.uid)
            refreshMediaStatus(for: restoredJob.uid)
            if policy == .replaceExisting || restoredJob.isSpotlightIndexingEnabled { syncSpotlightIndex(for: restoredJob.uid) }
        }
        markProjectEdited()
        invalidateExportContext()
        syncMenuState()
        return restoredJob
    }

    /// One non-autosaving context owns all mutations. An error cannot roll back unrelated UI edits.
    func commitArchiveModels(_ snapshot: ProjectArchiveStateSnapshot, policy: RestoreConflictPolicy) throws {
        try Task.checkCancellation()
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let conflict = ProjectArchiveError.ioFailed("A restore destination changed. Inspect the archive again.")
        do {
            if let preset = snapshot.showPreset {
                let uid = preset.uid
                let descriptor = FetchDescriptor<ShowPreset>(predicate: #Predicate { $0.uid == uid })
                let matches = try context.fetch(descriptor)
                guard matches.count <= 1 else { throw conflict }
                if let existing = matches.first {
                    guard policy == .replaceExisting else { throw conflict }
                    preset.apply(to: existing)
                } else {
                    context.insert(ShowPreset(archived: preset))
                }
            }
            if var job = snapshot.job {
                job.detachArchiveMedia()
                let uid = job.uid
                let descriptor = FetchDescriptor<ExtractionJob>(predicate: #Predicate { $0.uid == uid })
                let matches = try context.fetch(descriptor)
                guard matches.count <= 1 else { throw conflict }
                if let existing = matches.first {
                    guard policy == .replaceExisting else { throw conflict }
                    job.apply(to: existing)
                } else {
                    context.insert(ExtractionJob(archived: job))
                }
                var descriptorCues = FetchDescriptor<SubtitleCue>()
                descriptorCues.propertiesToFetch = [\.uid, \.jobUID]
                let ids = Set(snapshot.cues.map(\.uid))
                guard ids.count == snapshot.cues.count else { throw conflict }
                for cue in try context.fetch(descriptorCues) {
                    if cue.jobUID == uid {
                        guard policy == .replaceExisting else { throw conflict }
                        context.delete(cue)
                    } else if ids.contains(cue.uid) {
                        throw conflict
                    }
                }
                for cue in snapshot.cues {
                    try Task.checkCancellation()
                    context.insert(SubtitleCue(archived: cue))
                }
            }
            try Task.checkCancellation()
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    // MARK: - Sheet Presenters

    func openProjectArchiveExportSheet(for job: ExtractionJob? = nil) {
        guard projectArchiveExportSession == nil else { return }
        let target = job ?? selectedJobUID.flatMap { fetchJob(uid: $0) } ?? fetchJobs().first
        guard let target else { return }
        let project = projectStorage.project(target.uid)
        let checkpoints = (try? project.checkpoints.list().count) ?? 0
        let qcNotes = (try? project.theaterQC.load().count) ?? 0
        let exports = (try? project.exportHistory.list().count) ?? 0
        let tlNotes = (try? project.translatorNotes.load().count) ?? 0
        let cuesCount = fetchCues(for: target.uid).count
        let presetName = target.presetUID.flatMap { uid in fetchPresets().first { $0.uid == uid }?.name }

        projectArchiveExportSession = ProjectArchiveExportSession(
            jobUID: target.uid,
            jobTitle: target.title,
            presetName: presetName,
            cueCount: cuesCount,
            checkpointCount: checkpoints,
            theaterQCNoteCount: qcNotes,
            exportRecordCount: exports,
            translatorNoteCount: tlNotes,
            hasSubCompareSession: !subCompareRows.isEmpty
        )
    }

    func presentRestoreProjectArchivePanel(importing: Bool = false) {
        guard projectArchiveRestoreSession == nil else { return }
        let panel = NSOpenPanel()
        panel.title = importing ? "Import Project" : "Restore Project Archive (.stts)"
        panel.message = "Choose a .stts file to verify its SHA-256 integrity manifest and preview its contents before restoring."
        panel.prompt = "Inspect"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            UTType(filenameExtension: ProjectArchiveEngine.pathExtension) ?? .data,
        ]
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let session = ProjectArchiveRestoreSession(archiveURL: url, importing: importing)
        projectArchiveRestoreSession = session
        let run = activity("Inspect Project Archive", page: .captureQueue) { [weak session] in session?.isInspecting = false }
        session.task = run.task { [weak self, weak session] in
            guard let self, let session else { return }
            do {
                let preview = try await self.inspectProjectArchive(at: url)
                guard !Task.isCancelled, self.projectArchiveRestoreSession === session else { return }
                session.preview = preview
                session.isInspecting = false
            } catch {
                guard !Task.isCancelled, self.projectArchiveRestoreSession === session else { return }
                run.fail(error)
                session.errorMessage = error.localizedDescription
                session.isInspecting = false
            }
        }
    }

}

// MARK: - SwiftData Model Conversions

extension ArchivedExtractionJob {
    mutating func detachArchiveMedia() {
        // Keep the filename in the descriptor for Relink. A relative name must
        // never open a similarly named file in the app's working directory.
        let hint = self.companionVideoPath.isEmpty ? self.sourcePath : self.companionVideoPath
        if self.mediaSourceDescriptor == nil, !hint.isEmpty { self.mediaSourceDescriptor = .file(path: hint) }
        self.sourcePath = ""
        self.companionVideoPath = ""
        self.companionIFOPath = ""
        self.companionSubPath = ""
    }

    init(record job: ExtractionJob) {
        self.init(
            uid: job.uid,
            title: job.title,
            sourcePath: job.sourcePath,
            statusRaw: job.statusRaw,
            selectedAudioTrackIndex: job.selectedAudioTrackIndex,
            sttLanguageOverrideRaw: job.sttLanguageOverrideRaw,
            sttExtraVocabularyRaw: job.sttExtraVocabularyRaw,
            selectedAudioTrackLabel: job.selectedAudioTrackLabel,
            isAudioTrackManuallyPinned: job.isAudioTrackManuallyPinned,
            probedAudioTracks: job.probedAudioTracks,
            probedSubtitleTracks: job.probedSubtitleTracks,
            probedChapters: job.probedChapters,
            hasOrderedChapters: job.hasOrderedChapters,
            selectedSubtitleTrackIndex: job.selectedSubtitleTrackIndex,
            selectedSubtitleCodec: job.selectedSubtitleCodec,
            forcedSubtitlesOnly: job.forcedSubtitlesOnly,
            presetUID: job.presetUID,
            presetName: job.presetName,
            cueCount: job.cueCount,
            flaggedCount: job.flaggedCount,
            durationSeconds: job.durationSeconds,
            videoCodec: job.videoCodec,
            videoWidth: job.videoWidth,
            videoHeight: job.videoHeight,
            sampleAspectRatio: job.sampleAspectRatio,
            displayAspectRatio: job.displayAspectRatio,
            frameRate: job.frameRate,
            activeStageSummary: job.activeStageSummary,
            staleStagesRaw: job.staleStagesRaw,
            enableTranslationQA: job.enableTranslationQA,
            isAIDraft: job.isAIDraft,
            draftWarningDismissed: job.draftWarningDismissed,
            translationRevisions: job.translationRevisions,
            queueOrder: job.queueOrder,
            autoExportOnCompletion: job.autoExportOnCompletion,
            lastErrorMessage: job.lastErrorMessage,
            inputSourceKindRaw: job.inputSourceKindRaw,
            companionVideoPath: job.companionVideoPath,
            companionIFOPath: job.companionIFOPath,
            companionSubPath: job.companionSubPath,
            dvdTitleNumber: job.dvdTitleNumber,
            dvdSubtitleStreamID: job.dvdSubtitleStreamID,
            dvdSubtitleTrackLabel: job.dvdSubtitleTrackLabel,
            enableStage2VLM: job.enableStage2VLM,
            enableAudioCrossCheck: job.enableAudioCrossCheck,
            mediaSourceDescriptor: job.mediaSourceDescriptor,
            speakerCentroids: job.speakerCentroids,
            trackCueInclusionOverrides: job.trackCueInclusionOverrides,
            localLyrics: job.localLyricsJSON == nil ? nil : job.localLyrics,
            mossSpeakerMappings: job.mossSpeakerMappings.isEmpty ? nil : job.mossSpeakerMappings,
            importedSubtitleDocument: job.importedSubtitleDocument,
            selectedSubtitleLanguage: job.selectedSubtitleLanguage,
            foreignReferenceConfig: job.foreignReferenceConfig,
            vocalIsolationModeRaw: job.vocalIsolationModeRawValue,
            isSpotlightIndexingEnabled: job.isSpotlightIndexingEnabled,
            createdAtMs: EpisodeCheckpoint.milliseconds(since1970: job.createdAt)
        )
    }

    func apply(to job: ExtractionJob) {
        job.uid = uid
        job.title = title
        job.sourcePath = sourcePath
        job.statusRaw = statusRaw
        job.selectedAudioTrackIndex = selectedAudioTrackIndex
        job.sttLanguageOverrideRaw = sttLanguageOverrideRaw
        job.sttExtraVocabularyRaw = sttExtraVocabularyRaw
        job.selectedAudioTrackLabel = selectedAudioTrackLabel
        job.isAudioTrackManuallyPinned = isAudioTrackManuallyPinned
        job.probedAudioTracks = probedAudioTracks
        job.probedSubtitleTracks = probedSubtitleTracks
        job.probedChapters = probedChapters
        job.hasOrderedChapters = hasOrderedChapters
        job.selectedSubtitleTrackIndex = selectedSubtitleTrackIndex
        job.selectedSubtitleCodec = selectedSubtitleCodec
        job.forcedSubtitlesOnly = forcedSubtitlesOnly
        job.presetUID = presetUID
        job.presetName = presetName
        job.cueCount = cueCount
        job.flaggedCount = flaggedCount
        job.durationSeconds = durationSeconds
        job.videoCodec = videoCodec
        job.videoWidth = videoWidth
        job.videoHeight = videoHeight
        job.sampleAspectRatio = sampleAspectRatio
        job.displayAspectRatio = displayAspectRatio
        job.videoResolution = "\(videoWidth)×\(videoHeight)"
        job.frameRate = frameRate
        job.activeStageSummary = activeStageSummary
        job.staleStagesRaw = staleStagesRaw
        job.enableTranslationQA = enableTranslationQA
        job.isAIDraft = isAIDraft
        job.draftWarningDismissed = draftWarningDismissed
        job.translationRevisions = translationRevisions
        job.queueOrder = queueOrder
        job.autoExportOnCompletion = autoExportOnCompletion
        job.lastErrorMessage = lastErrorMessage
        job.inputSourceKindRaw = inputSourceKindRaw
        job.companionVideoPath = companionVideoPath
        job.companionIFOPath = companionIFOPath
        job.companionSubPath = companionSubPath
        job.dvdTitleNumber = dvdTitleNumber
        job.dvdSubtitleStreamID = dvdSubtitleStreamID
        job.dvdSubtitleTrackLabel = dvdSubtitleTrackLabel
        job.enableStage2VLM = enableStage2VLM
        job.enableAudioCrossCheck = enableAudioCrossCheck
        job.mediaSourceDescriptor = mediaSourceDescriptor
        job.speakerCentroids = speakerCentroids
        job.trackCueInclusionOverrides = trackCueInclusionOverrides
        job.localLyrics = localLyrics ?? [:]
        job.mossSpeakerMappings = mossSpeakerMappings ?? []
        job.importedSubtitleDocument = importedSubtitleDocument
        job.selectedSubtitleLanguage = selectedSubtitleLanguage
        job.foreignReferenceConfig = foreignReferenceConfig
        // Both came with 22v. An older archive has neither and leaves an existing episode as it is.
        if let isSpotlightIndexingEnabled {
            job.isSpotlightIndexingEnabled = isSpotlightIndexingEnabled
            job.vocalIsolationModeRawValue = vocalIsolationModeRaw
        }
        job.createdAt = Date(timeIntervalSince1970: Double(createdAtMs) / 1_000)
    }
}

extension ExtractionJob {
    @MainActor
    convenience init(archived: ArchivedExtractionJob) {
        self.init(uid: archived.uid, title: archived.title, sourcePath: archived.sourcePath)
        archived.apply(to: self)
    }
}

extension ArchivedSubtitleCue {
    init(record cue: SubtitleCue) {
        self.init(
            uid: cue.uid,
            jobUID: cue.jobUID,
            index: cue.index,
            startMs: cue.startMs,
            endMs: cue.endMs,
            zoneRaw: cue.zoneRaw,
            engineAText: cue.engineAText,
            engineBText: cue.engineBText,
            editedText: cue.editedText,
            isItalic: cue.isItalic,
            isDualSpeaker: cue.isDualSpeaker,
            secondaryText: cue.secondaryText,
            isNoise: cue.isNoise,
            noiseReason: cue.noiseReason,
            isMissingLineProbe: cue.isMissingLineProbe,
            isVerified: cue.isVerified,
            flagReasonsRaw: cue.flagReasonsRaw,
            sttOriginal: cue.sttOriginal,
            sttRomanized: cue.sttRomanized,
            sttEnglish: cue.sttEnglish,
            sttSpeakerLabel: cue.sttSpeakerLabel,
            sttPrimaryDialogueText: cue.sttPrimaryDialogueText,
            sttMossDialogueText: cue.sttMossDialogueText,
            sttReconciliationSource: cue.sttReconciliationSource,
            sttReconciliationNote: cue.sttReconciliationNote,
            sttHonorificsJSON: cue.sttHonorificsJSON,
            qaNote: cue.qaNote,
            qaFlagReason: cue.qaFlagReason,
            qaSuggestion: cue.qaSuggestion,
            qaSuggestionIsAI: cue.qaSuggestionIsAI,
            cropFilename: cue.cropFilename,
            effectiveCropRect: cue.effectiveCropRect,
            wasAutoExpanded: cue.wasAutoExpanded,
            clippedEdgesRaw: cue.clippedEdgesRaw,
            isTextClipped: cue.isTextClipped,
            isTypeset: cue.isTypeset,
            isForced: cue.isForced,
            typesetCategory: cue.typesetCategory,
            textColorHex: cue.textColorHex,
            isTypesetSweepProbe: cue.isTypesetSweepProbe,
            typesetBounds: cue.typesetBounds,
            stage2Confidence: cue.stage2Confidence,
            hasLowTimingConfidence: cue.hasLowTimingConfidence,
            timingWarningReason: cue.timingWarningReason,
            userModifiedText: cue.userModifiedText,
            userModifiedTiming: cue.userModifiedTiming,
            userApprovedText: cue.userApprovedText,
            userApprovedTiming: cue.userApprovedTiming,
            isBookmarked: cue.isBookmarked,
            cueLocksRawValue: cue.cueLocksRawValue,
            wasEscalated: cue.wasEscalated,
            escalatedByModel: cue.escalatedByModel,
            isSignMarked: cue.isSignMarked,
            signComment: cue.signComment,
            listOrder: cue.listOrder,
            dismissedHygieneRaw: cue.dismissedHygieneRaw,
            song: cue.song,
            frameTiming: cue.frameTiming,
            karaokeRaw: cue.karaokeRaw,
            sttRawSpeakerTag: cue.sttRawSpeakerTag,
            importedASSState: cue.importedASSState,
            foreignReferenceText: cue.foreignReferenceText,
            visionDraft: cue.visionDraft
        )
    }
}

extension SubtitleCue {
    convenience init(archived cue: ArchivedSubtitleCue) {
        self.init(uid: cue.uid, jobUID: cue.jobUID, index: cue.index, startMs: cue.startMs, endMs: cue.endMs,
                  engineAText: cue.engineAText, engineBText: cue.engineBText, editedText: cue.editedText)
        restoreFields(from: cue)
    }

    func restoreFields(from cue: ArchivedSubtitleCue) {
        index = cue.index
        startMs = cue.startMs
        endMs = cue.endMs
        zoneRaw = cue.zoneRaw
        engineAText = cue.engineAText
        engineBText = cue.engineBText
        editedText = cue.editedText
        isItalic = cue.isItalic
        isDualSpeaker = cue.isDualSpeaker
        secondaryText = cue.secondaryText
        isNoise = cue.isNoise
        noiseReason = cue.noiseReason
        isMissingLineProbe = cue.isMissingLineProbe
        isVerified = cue.isVerified
        flagReasonsRaw = cue.flagReasonsRaw
        sttOriginal = cue.sttOriginal
        sttRomanized = cue.sttRomanized
        sttEnglish = cue.sttEnglish
        sttSpeakerLabel = cue.sttSpeakerLabel
        sttPrimaryDialogueText = cue.sttPrimaryDialogueText
        sttMossDialogueText = cue.sttMossDialogueText
        sttReconciliationSource = cue.sttReconciliationSource
        sttReconciliationNote = cue.sttReconciliationNote
        sttHonorificsJSON = cue.sttHonorificsJSON
        qaNote = cue.qaNote
        qaFlagReason = cue.qaFlagReason
        qaSuggestion = cue.qaSuggestion
        qaSuggestionIsAI = cue.qaSuggestionIsAI
        cropFilename = cue.cropFilename
        effectiveCropRect = cue.effectiveCropRect
        wasAutoExpanded = cue.wasAutoExpanded
        clippedEdgesRaw = cue.clippedEdgesRaw
        isTextClipped = cue.isTextClipped
        isTypeset = cue.isTypeset
        isForced = cue.isForced
        typesetCategory = cue.typesetCategory
        textColorHex = cue.textColorHex
        isTypesetSweepProbe = cue.isTypesetSweepProbe
        typesetBounds = cue.typesetBounds
        stage2Confidence = cue.stage2Confidence
        hasLowTimingConfidence = cue.hasLowTimingConfidence
        timingWarningReason = cue.timingWarningReason
        userModifiedText = cue.userModifiedText
        userModifiedTiming = cue.userModifiedTiming
        userApprovedText = cue.userApprovedText
        userApprovedTiming = cue.userApprovedTiming
        isBookmarked = cue.isBookmarked
        cueLocksRawValue = cue.cueLocksRawValue
        wasEscalated = cue.wasEscalated
        escalatedByModel = cue.escalatedByModel
        isSignMarked = cue.isSignMarked ?? false
        signComment = cue.signComment ?? ""
        listOrder = cue.listOrder ?? 0
        dismissedHygieneRaw = cue.dismissedHygieneRaw ?? ""
        song = cue.song ?? SongTag()
        frameTiming = cue.frameTiming
        karaokeRaw = cue.karaokeRaw ?? ""
        sttRawSpeakerTag = cue.sttRawSpeakerTag ?? ""
        importedASSState = cue.importedASSState
        foreignReferenceText = cue.foreignReferenceText
        visionDraft = cue.visionDraft ?? false
    }
}

extension ArchivedShowPreset {
    init(record preset: ShowPreset) {
        let sheet = preset.characterSheet
        let credits = preset.staffCredits
        let tm = preset.translationMemory
        let ocr = preset.ocrCorrectionMemory
        let songs = preset.seasonSongMarks
        let noise = preset.showNoise
        let series = preset.series
        self.init(
            uid: preset.uid,
            name: preset.name,
            sourceLanguage: preset.sourceLanguage,
            hasTopZone: preset.hasTopZone,
            bottomZone: preset.bottomZone,
            topZone: preset.topZone,
            exclusionMasks: preset.exclusionMasks,
            styleSamples: preset.styleSamples,
            timingRules: preset.timingRules,
            glossaryEntries: preset.glossaryEntries,
            honorificsPolicy: preset.honorificsPolicy,
            customHonorifics: preset.customHonorifics,
            skipOPEDChaptersInOCR: preset.skipOPEDChaptersInOCR,
            assStyleOptions: preset.assStyleOptions,
            assStyleProfile: preset.assStyleProfile,
            characterSheet: sheet.isEmpty ? nil : sheet,
            staffCredits: credits.isEmpty ? nil : credits,
            exportFilenameTemplate: preset.exportFilenameTemplate,
            translationMemory: tm.isEmpty ? nil : tm,
            ocrCorrectionMemory: ocr.isEmpty ? nil : ocr,
            seasonSongMarks: songs.isEmpty ? nil : songs,
            showNoise: noise.isEmpty ? nil : noise,
            series: series.isEmpty ? nil : series,
            subtitleOCRLanguage: preset.subtitleOCRLanguage,
            cleanCopy: preset.cleanCopy,
            createdAtMs: EpisodeCheckpoint.milliseconds(since1970: preset.createdAt)
        )
    }

    func apply(to preset: ShowPreset) {
        preset.uid = uid
        preset.name = name
        preset.sourceLanguage = sourceLanguage
        preset.hasTopZone = hasTopZone
        preset.bottomZone = bottomZone
        preset.topZone = topZone
        preset.exclusionMasks = exclusionMasks
        preset.styleSamples = styleSamples
        preset.timingRules = timingRules
        preset.glossaryEntries = glossaryEntries
        preset.honorificsPolicy = honorificsPolicy
        preset.customHonorifics = customHonorifics
        preset.skipOPEDChaptersInOCR = skipOPEDChaptersInOCR
        preset.assStyleOptions = assStyleOptions
        preset.assStyleProfile = assStyleProfile
        preset.characterSheet = characterSheet ?? .empty
        preset.staffCredits = staffCredits ?? .empty
        preset.exportFilenameTemplate = exportFilenameTemplate
        preset.translationMemory = translationMemory ?? .empty
        preset.ocrCorrectionMemory = ocrCorrectionMemory ?? .empty
        preset.seasonSongMarks = seasonSongMarks ?? .empty
        preset.showNoise = showNoise ?? .empty
        preset.series = series ?? .empty
        preset.subtitleOCRLanguage = subtitleOCRLanguage
        if let cleanCopy { preset.cleanCopy = cleanCopy }
        preset.createdAt = Date(timeIntervalSince1970: Double(createdAtMs) / 1_000)
    }
}

extension ShowPreset {
    @MainActor
    convenience init(archived: ArchivedShowPreset) {
        self.init(uid: archived.uid, name: archived.name)
        archived.apply(to: self)
    }
}
