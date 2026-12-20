import AppKit
import Foundation
import MultiLockOnSystemKit
import Observation
import SwiftData
import UniformTypeIdentifiers

// MARK: - 12-21c-2 Complete Project Archive & Restore (`.mlosarchive`)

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

    init(archiveURL: URL) {
        self.archiveURL = archiveURL
    }
}

extension AppModel {
    private var archiveAppVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.2.0"
    }

    // MARK: - Snapshot & Export

    /// Captures live SwiftData models (including unsnapshotted manual edits and `CueLockFlags`) into a `Sendable` snapshot.
    /// Strictly excludes Keychain credentials, disposable `Cache/`, downloaded ML models, and source media files.
    func makeProjectArchiveSnapshot(
        for job: ExtractionJob,
        includeActiveSubCompare: Bool = false
    ) -> ProjectArchiveStateSnapshot {
        flushPendingCueEdits()
        let cues = fetchCues(for: job.uid).map(ArchivedSubtitleCue.init(record:))
        let preset = job.presetUID.flatMap { uid in fetchPresets().first { $0.uid == uid } }
        let archivedPreset = preset.map(ArchivedShowPreset.init(record:))
        let liveKaraoke = karaokeJobUID == job.uid ? currentKaraokeState() : zgmfxStore.loadKaraokeState(jobUID: job.uid)
        let signatures = preset.map { zgmfxStore.loadSignatures(presetUID: $0.uid) } ?? []
        let subCompare: SubCompareSession? = (includeActiveSubCompare && !subCompareRows.isEmpty)
            ? currentSubCompareSessionSnapshot()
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

    /// Exports a complete SHA-256 verified `.mlosarchive` off `@MainActor`.
    @discardableResult
    func exportProjectArchive(
        for job: ExtractionJob,
        to destinationURL: URL,
        includeActiveSubCompare: Bool = false
    ) async throws -> ProjectArchiveManifest {
        let snapshot = makeProjectArchiveSnapshot(for: job, includeActiveSubCompare: includeActiveSubCompare)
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

    /// Inspects and SHA-256 verifies a `.mlosarchive` off `@MainActor` without modifying any store or disk path.
    func inspectProjectArchive(at url: URL) async throws -> ProjectArchivePreview {
        let existingJobs = Set(fetchJobs().map(\.uid))
        let existingPresets = Set(fetchPresets().map(\.uid))
        return try await BackgroundIO.run {
            try ProjectArchiveEngine.inspect(
                archiveURL: url,
                existingProjectIDs: existingJobs,
                existingPresetIDs: existingPresets
            )
        }
    }

    /// Verifies SHA-256 digests, stages `Projects/<id>/` atomically off `@MainActor`, then restores
    /// SwiftData models (`ShowPreset`, `ExtractionJob`, live `SubtitleCue`s with locks/edits), karaoke state,
    /// theme signatures, and optional `SubCompareSession`. Works with offline source media (triggers `MediaRelinkBanner`).
    @discardableResult
    func restoreProjectArchive(
        from archiveURL: URL,
        policy: RestoreConflictPolicy = .createAsNewCopy
    ) async throws -> ExtractionJob? {
        flushPendingCueEdits()
        let existingJobs = Set(fetchJobs().map(\.uid))
        let existingPresets = Set(fetchPresets().map(\.uid))
        let layout = projectStorage
        let assetsRoot = presetAssetsRootDirectory

        let extracted = try await BackgroundIO.run {
            try ProjectArchiveEngine.restoreFiles(
                from: archiveURL,
                to: layout,
                presetAssetsRoot: assetsRoot,
                policy: policy,
                existingProjectIDs: existingJobs,
                existingPresetIDs: existingPresets
            )
        }

        let context = container.mainContext
        let snapshot = extracted.remappedSnapshot

        // 1. Restore ShowPreset (create or replace cleanly).
        if let archivedPreset = snapshot.showPreset {
            let existingPreset = fetchPresets().first { $0.uid == archivedPreset.uid }
            if let existingPreset, policy == .replaceExisting {
                archivedPreset.apply(to: existingPreset)
            } else if existingPreset == nil {
                let createdPreset = ShowPreset(archived: archivedPreset)
                context.insert(createdPreset)
            }
            if !snapshot.themeSignatures.isEmpty {
                let store = zgmfxStore
                let presetUID = archivedPreset.uid
                let sigs = snapshot.themeSignatures
                try await BackgroundIO.run {
                    _ = try store.mergeSignatures(sigs, presetUID: presetUID)
                }
            }
        }

        // 2. Restore ExtractionJob & live SubtitleCues (preserving unsnapshotted edits & CueLockFlags).
        var restoredJob: ExtractionJob?
        if let archivedJob = snapshot.job {
            if policy == .replaceExisting, let priorJob = fetchJob(uid: archivedJob.uid) {
                let priorCues = fetchCues(for: priorJob.uid)
                priorCues.forEach(context.delete)
                archivedJob.apply(to: priorJob)
                restoredJob = priorJob
            } else {
                let createdJob = ExtractionJob(archived: archivedJob)
                context.insert(createdJob)
                restoredJob = createdJob
            }

            for archivedCue in snapshot.cues {
                context.insert(SubtitleCue(archived: archivedCue))
            }

            if let karaoke = snapshot.karaokeState {
                let store = zgmfxStore
                let jobUID = archivedJob.uid
                try await BackgroundIO.run {
                    try store.saveKaraokeState(karaoke, jobUID: jobUID)
                }
            }
        }

        // 3. Restore SubCompareSession if bundled.
        if let restoredSC = snapshot.subCompareSession {
            let sessionStore = SubCompareSessionStore(rootDirectory: assetsRoot)
            try await BackgroundIO.run {
                try sessionStore.save(restoredSC, markAsLastActive: false)
            }
            subCompareSavedSessions = sessionStore.listSummaries()
        }

        try context.save()

        // 4. Refresh UI selection, translator notes cache, and offline media status (surfaces MediaRelinkBanner if moved).
        if let restoredJob {
            selectedJobUID = restoredJob.uid
            selectedCueUID = fetchCues(for: restoredJob.uid).first?.uid
            _ = loadTranslatorNotesSync(for: restoredJob.uid)
            refreshMediaStatus(for: restoredJob.uid)
        }
        invalidateExportContext()
        syncMenuState()
        return restoredJob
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

    func presentRestoreProjectArchivePanel() {
        guard projectArchiveRestoreSession == nil else { return }
        let panel = NSOpenPanel()
        panel.title = "Restore Project Archive (.mlosarchive)"
        panel.message = "Choose a .mlosarchive file to verify its SHA-256 integrity manifest and preview its contents before restoring."
        panel.prompt = "Inspect"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            UTType(filenameExtension: ProjectArchiveEngine.pathExtension) ?? .data,
        ]
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let session = ProjectArchiveRestoreSession(archiveURL: url)
        projectArchiveRestoreSession = session
        session.task = Task { [weak self, weak session] in
            guard let self, let session else { return }
            do {
                let preview = try await self.inspectProjectArchive(at: url)
                guard !Task.isCancelled, self.projectArchiveRestoreSession === session else { return }
                session.preview = preview
                session.isInspecting = false
            } catch {
                guard !Task.isCancelled, self.projectArchiveRestoreSession === session else { return }
                session.errorMessage = error.localizedDescription
                session.isInspecting = false
            }
        }
    }

    private func currentSubCompareSessionSnapshot() -> SubCompareSession {
        SubCompareSession(
            id: subCompareSessionID,
            title: subCompareSessionTitle,
            tracks: subCompareTracks,
            anchorSlotIndex: subCompareAnchorSlot,
            alignmentMode: subCompareAlignmentMode,
            timingMode: subCompareTimingMode,
            pinnedTimingSlot: subComparePinnedTimingSlot,
            rows: subCompareRows,
            selectedRowID: subCompareSelectedRowID,
            attachedVideoPath: subCompareVideoURL?.path,
            videoWidth: subCompareVideoWidth,
            videoHeight: subCompareVideoHeight,
            originalCCSourceLabel: subCompareOriginalCCSourceLabel,
            originalCCCues: subCompareOriginalCCCues,
            sceneCutMs: subCompareSceneCutMs,
            trackScores: subCompareTrackScores,
            recommendedTimingSlot: subCompareRecommendedSlot,
            mergeNonDialogueSlot: subCompareMergeNonDialogueSlot,
            mediaSourceDescriptor: subCompareMediaSourceDescriptor
        )
    }
}

// MARK: - SwiftData Model Conversions

extension ArchivedExtractionJob {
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
            escalatedByModel: cue.escalatedByModel
        )
    }
}

extension SubtitleCue {
    convenience init(archived cue: ArchivedSubtitleCue) {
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
            isMissingLineProbe: cue.isMissingLineProbe,
            isVerified: cue.isVerified,
            sttOriginal: cue.sttOriginal,
            sttRomanized: cue.sttRomanized,
            sttEnglish: cue.sttEnglish,
            qaNote: cue.qaNote,
            cropFilename: cue.cropFilename,
            effectiveCropRect: cue.effectiveCropRect,
            wasAutoExpanded: cue.wasAutoExpanded,
            isTextClipped: cue.isTextClipped
        )
        noiseReason = cue.noiseReason
        flagReasonsRaw = cue.flagReasonsRaw
        sttSpeakerLabel = cue.sttSpeakerLabel
        sttPrimaryDialogueText = cue.sttPrimaryDialogueText
        sttMossDialogueText = cue.sttMossDialogueText
        sttReconciliationSource = cue.sttReconciliationSource
        sttReconciliationNote = cue.sttReconciliationNote
        sttHonorificsJSON = cue.sttHonorificsJSON
        qaFlagReason = cue.qaFlagReason
        qaSuggestion = cue.qaSuggestion
        qaSuggestionIsAI = cue.qaSuggestionIsAI
        clippedEdgesRaw = cue.clippedEdgesRaw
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
    }
}

extension ArchivedShowPreset {
    init(record preset: ShowPreset) {
        let sheet = preset.characterSheet
        let credits = preset.staffCredits
        let tm = preset.translationMemory
        let ocr = preset.ocrCorrectionMemory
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
