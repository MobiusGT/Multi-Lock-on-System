import AppKit
import Foundation
import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

// MARK: - S-176 Sub Review Subtitle Import UI State (Kept out of Models.swift)

struct PendingSubtitleImportPrompt: Identifiable {
    let id = UUID()
    let subtitleURL: URL
    let companionVideoURL: URL?
    let parsed: SubtitleImportResult
    let targetJobUID: UUID
    let targetJobTitle: String
    let warning: SubtitleImportReplaceWarning
}

struct PendingImportedStageOverwrite: Identifiable {
    let id = UUID()
    let jobUID: UUID
    let jobTitle: String
    let stage: PipelineStage
    let warning: SubtitleImportReplaceWarning
    let proceed: @MainActor () -> Void

    var alertTitle: String {
        "Overwrite Imported Lines with \(stage.title)?"
    }

    var alertMessage: String {
        let count = warning.existingCueCount
        let noun = count == 1 ? "line" : "lines"
        if warning.lockedOrApprovedCount > 0 {
            return "“\(jobTitle)” has \(count) imported \(noun), including \(warning.lockedOrApprovedCount) locked or approved (\(warning.lockedCount) locked, \(warning.approvedCount) approved). Running \(stage.title) may replace imported text or timing."
        }
        return "“\(jobTitle)” has \(count) imported \(noun). Running \(stage.title) may replace imported text or timing."
    }
}

/// Owned by `SubReviewTools` so UI-only prompt/summary state stays completely out of `Models.swift`.
@MainActor
@Observable
final class SubReviewSubtitleImportState {
    var pendingPrompt: PendingSubtitleImportPrompt?
    var pendingStageOverwrite: PendingImportedStageOverwrite?
    var summaries: [UUID: SubtitleImportSummary] = [:]
    var errorMessage: String?
    @ObservationIgnored var activeTask: Task<Void, Never>?

    func cancel() {
        activeTask?.cancel()
        activeTask = nil
    }

    func dismissSummary(for jobUID: UUID) {
        summaries.removeValue(forKey: jobUID)
    }
}

// MARK: - AppModel Subtitle Import Flow

extension AppModel {
    /// Opens an `NSOpenPanel` from **File ▸ Import Subtitles…** (or Sub Review empty state).
    func requestImportSubtitlesPanel(undoManager: UndoManager? = nil, asEpisode: Bool = false) {
        let panel = NSOpenPanel()
        panel.title = "Import Subtitles"
        panel.message = asEpisode ? "Choose a subtitle file to add as a new episode." : "Choose an .ass, .ssa, .srt, or .vtt file to open or replace lines in Sub Review."
        panel.prompt = "Import"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = SubtitleImportFormat.allCases.compactMap { UTType(filenameExtension: $0.rawValue) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        _ = beginSubtitleImport(subtitleURL: url, companionVideoURL: nil, undoManager: undoManager, asEpisode: asEpisode)
    }

    /// Opens an `NSOpenPanel` to bind a video file later to a video-optional imported episode.
    func presentAttachVideoToImportedEpisodePanel(for jobUID: UUID, undoManager: UndoManager? = nil) {
        let panel = NSOpenPanel()
        panel.title = "Attach Video to Episode"
        panel.message = "Choose a video file (.mkv, .mp4, .mov, .m4v, .ts, .m2ts, .avi) to enable playback and Audio STT cross-checking."
        panel.prompt = "Attach Video"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            .movie,
            .mpeg4Movie,
            .quickTimeMovie,
            UTType(filenameExtension: "mkv") ?? .data,
            UTType(filenameExtension: "m2ts") ?? .data,
            UTType(filenameExtension: "ts") ?? .data,
            UTType(filenameExtension: "avi") ?? .data,
        ]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            _ = await attachVideoToImportedEpisode(url: url, jobUID: jobUID, undoManager: undoManager)
        }
    }

    /// Returns the episode currently open in Sub Review, or `nil` when no episode is open.
    func openSubReviewEpisode() -> ExtractionJob? {
        if let uid = selectedJobUID, let job = fetchJob(uid: uid) {
            return job
        }
        let jobsWithCues = fetchJobs().filter { hasCues(for: $0.uid) }
        return jobsWithCues.count == 1 ? jobsWithCues[0] : nil
    }

    /// Exact locked and approved line counts for the open episode before confirming **Replace Lines**.
    func subtitleImportReplaceWarning(for jobUID: UUID) -> SubtitleImportReplaceWarning {
        let cues = fetchCues(for: jobUID)
        let locked = cues.count { !$0.cueLocks.isEmpty }
        let approved = cues.count { $0.userApprovedText || $0.userApprovedTiming }
        let protected = cues.count { !$0.cueLocks.isEmpty || $0.userApprovedText || $0.userApprovedTiming }
        return SubtitleImportReplaceWarning(
            existingCueCount: cues.count,
            lockedCount: locked,
            approvedCount: approved,
            lockedOrApprovedCount: protected
        )
    }

    /// Parses a subtitle file off the main actor via `ActivityCenter` (no progress state on `AppModel`).
    /// Creates a new video-optional episode immediately when no episode is open, or opens the
    /// **Replace Lines / New Episode / Compare** prompt when an episode is already open.
    @discardableResult
    func beginSubtitleImport(
        subtitleURL: URL,
        companionVideoURL: URL? = nil,
        limits: SubtitleImportLimits = .default,
        undoManager: UndoManager? = nil,
        asEpisode: Bool = false
    ) -> Task<Void, Never> {
        let importState = subReviewTools.subtitleImport
        importState.activeTask?.cancel()
        importState.errorMessage = nil

        let stdSubtitleURL = subtitleURL.standardizedFileURL
        let stdVideoURL = companionVideoURL?.standardizedFileURL
        let run = activity(
            "Import Subtitles",
            page: .sttCompare,
            jobUID: selectedJobUID,
            step: "Reading \(stdSubtitleURL.lastPathComponent)…"
        )

        let task = run.task { [weak self] in
            guard let self else { return }
            do {
                run.report("Parsing \(stdSubtitleURL.lastPathComponent)…", fraction: 0.25)
                let parsed = try await BackgroundIO.run {
                    try Task.checkCancellation()
                    return try SubtitleImportEngine.parse(url: stdSubtitleURL, limits: limits)
                }
                guard !Task.isCancelled else { return }
                run.report("Preparing \(parsed.cues.count) lines…", fraction: 0.85)

                if !asEpisode, let openJob = self.openSubReviewEpisode() {
                    let warning = self.subtitleImportReplaceWarning(for: openJob.uid)
                    self.sidebar = .sttCompare
                    importState.pendingPrompt = PendingSubtitleImportPrompt(
                        subtitleURL: stdSubtitleURL,
                        companionVideoURL: stdVideoURL,
                        parsed: parsed,
                        targetJobUID: openJob.uid,
                        targetJobTitle: openJob.title,
                        warning: warning
                    )
                } else {
                    _ = await self.importSubtitlesAsNewEpisode(
                        parsed: parsed,
                        companionVideoURL: stdVideoURL,
                        undoManager: undoManager, keepTab: asEpisode
                    )
                }
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                run.fail(error)
                importState.errorMessage = error.localizedDescription
            }
        }
        importState.activeTask = task
        return task
    }

    /// Creates a new video-optional episode directly from parsed subtitles and optionally binds a companion video.
    @discardableResult
    func importSubtitlesAsNewEpisode(
        parsed: SubtitleImportResult,
        companionVideoURL: URL? = nil,
        undoManager: UndoManager? = nil,
        keepTab: Bool = false
    ) async -> ExtractionJob? {
        guard flushPendingCueEdits() else { return nil }
        let presets = fetchPresets()
        let activePreset = presets.first(where: { $0.uid == selectedPresetUID }) ?? presets.first

        var last = FetchDescriptor<ExtractionJob>(sortBy: [SortDescriptor(\.queueOrder, order: .reverse)])
        last.fetchLimit = 1
        let nextOrder = ((try? container.mainContext.fetch(last).first?.queueOrder) ?? 0) + 1

        let baseTitle = companionVideoURL?.lastPathComponent
            ?? URL(fileURLWithPath: parsed.document.sourceFileName).deletingPathExtension().lastPathComponent
        let resolvedTitle = baseTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? parsed.document.sourceFileName
            : baseTitle

        let job = ExtractionJob(
            title: resolvedTitle,
            sourcePath: "",
            status: .completed,
            selectedAudioTrackIndex: 0,
            selectedAudioTrackLabel: "No Video Attached",
            presetUID: activePreset?.uid,
            presetName: activePreset?.name ?? "Default",
            cueCount: parsed.cues.count,
            flaggedCount: 0,
            durationSeconds: parsed.durationSeconds,
            videoCodec: "",
            videoWidth: parsed.videoWidth,
            videoHeight: parsed.videoHeight,
            frameRate: 23.976
        )
        job.queueOrder = nextOrder
        job.enableStage2VLM = false
        job.enableAudioCrossCheck = false
        job.importedSubtitleDocument = parsed.document
        job.activeStageSummary = "Imported \(parsed.cues.count) \(parsed.cues.count == 1 ? "line" : "lines") from \(parsed.document.sourceFileName)"

        container.mainContext.insert(job)
        let inserted = insertImportedCues(parsed.cues, into: job.uid, avoidingOtherJobCollisions: true)
        job.cueCount = inserted.count
        job.flaggedCount = inserted.count(where: \.isFlagged)

        do {
            try saveEditedModels()
        } catch {
            container.mainContext.rollback()
            subReviewTools.subtitleImport.errorMessage = error.localizedDescription
            return nil
        }

        mediaStatusByJobUID[job.uid] = .available
        selectedJobUID = job.uid
        selectedCueUID = inserted.first?.uid
        lineSelection = LineSelection()
        cueToReveal = nil
        if keepTab { selectEpisode(uid: job.uid) } else { sidebar = .sttCompare }
        sttCompareSession &+= 1
        invalidateExportContext()
        cacheRevision &+= 1
        syncMenuState()

        var summary = parsed.summary
        if let companionVideoURL {
            if await attachVideoToImportedEpisode(url: companionVideoURL, jobUID: job.uid, undoManager: nil) {
                summary.companionVideoName = companionVideoURL.lastPathComponent
            }
        }
        subReviewTools.subtitleImport.summaries[job.uid] = summary

        let createdUID = job.uid
        undoManager?.registerUndo(withTarget: self) { model in
            model.subReviewTools.subtitleImport.dismissSummary(for: createdUID)
            _ = model.deleteJob(uid: createdUID)
        }
        undoManager?.setActionName("Import Subtitles as New Episode")
        return job
    }

    /// Confirms **Replace Lines** from the open-episode prompt in one atomic `⌘Z` step.
    @discardableResult
    func confirmReplaceLinesInOpenEpisode(undoManager: UndoManager? = nil) async -> Bool {
        guard let prompt = subReviewTools.subtitleImport.pendingPrompt else { return false }
        subReviewTools.subtitleImport.pendingPrompt = nil
        return await replaceLinesWithImportedSubtitles(
            in: prompt.targetJobUID,
            parsed: prompt.parsed,
            companionVideoURL: prompt.companionVideoURL,
            undoManager: undoManager
        )
    }

    /// Replaces all cues of `jobUID` with `parsed.cues` in one atomic `⌘Z` undo step.
    @discardableResult
    func replaceLinesWithImportedSubtitles(
        in jobUID: UUID,
        parsed: SubtitleImportResult,
        companionVideoURL: URL? = nil,
        undoManager: UndoManager? = nil
    ) async -> Bool {
        guard flushPendingCueEdits(), let job = fetchJob(uid: jobUID) else { return false }
        var attachment: Attachment?
        if let companionVideoURL, !job.hasAudioMedia {
            let baseline = CueBatchState(job, cues: fetchCues(for: jobUID), importedDocument: true)
            attachment = await inspectAttachment(companionVideoURL, jobUID: jobUID, duration: parsed.durationSeconds)
            guard !Task.isCancelled, flushPendingCueEdits(), fetchJob(uid: jobUID) === job else { return false }
            let current = CueBatchState(job, cues: fetchCues(for: jobUID), importedDocument: true)
            guard current.cues == baseline.cues, current.importedDocument == baseline.importedDocument else {
                subReviewTools.subtitleImport.errorMessage = "The episode changed while attaching video. Import again."
                return false
            }
        }
        let existingCues = fetchCues(for: job.uid)
        let previous = CueBatchState(
            job,
            cues: existingCues,
            selection: selectedCueUID,
            importedDocument: true
        )

        for cue in existingCues {
            container.mainContext.delete(cue)
        }
        let inserted = insertImportedCues(parsed.cues, into: job.uid, avoidingOtherJobCollisions: true)
        job.importedSubtitleDocument = parsed.document
        job.activeStageSummary = "Imported \(inserted.count) \(inserted.count == 1 ? "line" : "lines") from \(parsed.document.sourceFileName)"
        if !job.hasAudioMedia {
            job.videoWidth = parsed.videoWidth
            job.videoHeight = parsed.videoHeight
            job.videoResolution = "\(parsed.videoWidth)×\(parsed.videoHeight)"
            if parsed.durationSeconds > 0 {
                job.durationSeconds = parsed.durationSeconds
            }
        }
        selectedCueUID = inserted.first?.uid

        if let attachment { installAttachment(attachment, on: job) }
        guard finishCueBatch(previous, name: "Replace Lines with Imported Subtitles", manager: undoManager) else {
            selectedCueUID = previous.selection
            return false
        }

        selectedJobUID = job.uid
        lineSelection = LineSelection()
        cueToReveal = nil
        sidebar = .sttCompare
        sttCompareSession &+= 1
        cacheRevision &+= 1

        var summary = parsed.summary
        if let attachment {
            summary.companionVideoName = attachment.url.lastPathComponent
            stageCache.invalidateVocalIsolatedCache(for: jobUID)
            frameTimelines[jobUID] = nil
            estimatedFrames[jobUID] = nil
            mediaStatusByJobUID[jobUID] = .available
        }
        subReviewTools.subtitleImport.summaries[job.uid] = summary
        return true
    }

    /// Confirms **New Episode** from the open-episode prompt.
    @discardableResult
    func confirmImportAsNewEpisode(undoManager: UndoManager? = nil) async -> ExtractionJob? {
        guard let prompt = subReviewTools.subtitleImport.pendingPrompt else { return nil }
        subReviewTools.subtitleImport.pendingPrompt = nil
        return await importSubtitlesAsNewEpisode(
            parsed: prompt.parsed,
            companionVideoURL: prompt.companionVideoURL,
            undoManager: undoManager
        )
    }

    /// Confirms **Compare** from the open-episode prompt: loads open episode + dropped file into Sub Compare.
    @discardableResult
    func confirmCompareWithOpenEpisode() -> Bool {
        guard let prompt = subReviewTools.subtitleImport.pendingPrompt else { return false }
        subReviewTools.subtitleImport.pendingPrompt = nil

        let targetJob = fetchJob(uid: prompt.targetJobUID)
        newSubCompareSession()
        selectedJobUID = prompt.targetJobUID
        invalidateExportContext()
        if let targetJob, hasCues(for: targetJob.uid) {
            _ = importActiveJobAsSubCompareTrack()
        }
        let added = addSubCompareTrack(from: prompt.subtitleURL)
        if let videoURL = prompt.companionVideoURL {
            attachVideoToSubCompare(url: videoURL)
        } else if let jobPath = targetJob?.effectiveMediaPath, !jobPath.isEmpty {
            attachVideoToSubCompare(url: URL(fileURLWithPath: jobPath))
        }
        sidebar = .subCompare
        return added
    }

    private struct Attachment {
        let url: URL
        let info: ProbedMediaInfo?
        let fingerprint: ZGMFXMediaFingerprint?
    }

    private func inspectAttachment(_ url: URL, jobUID: UUID, duration: Double) async -> Attachment {
        let stdURL = url.standardizedFileURL
        let ffprobePath = dependencies.probes[.ffprobe]?.executablePath
        let run = activity("Attach Video", page: .sttCompare, jobUID: jobUID, step: "Inspecting \(stdURL.lastPathComponent)…")
        defer { run.finish() }

        var probedInfo: ProbedMediaInfo? = nil
        if let ffprobePath, !ffprobePath.isEmpty {
            probedInfo = try? await MediaProbeService.probe(videoURL: stdURL, ffprobePath: ffprobePath)
        }
        let durationMs = Int(((probedInfo?.durationSeconds ?? duration) * 1_000.0).rounded())
        let fingerprint = await BackgroundIO.run {
            try? ZGMFXMediaFingerprint.make(fileURL: stdURL, durationMs: max(0, durationMs))
        }
        return Attachment(url: stdURL, info: probedInfo, fingerprint: fingerprint)
    }

    private func installAttachment(_ attachment: Attachment, on job: ExtractionJob) {
        let (stdURL, probedInfo, fingerprint) = (attachment.url, attachment.info, attachment.fingerprint)
        job.sourcePath = stdURL.path
        job.enableAudioCrossCheck = true
        job.isAudioTrackManuallyPinned = false
        if let info = probedInfo {
            job.applyProbedInfo(info, preferredLanguage: resolvedPreset(for: job)?.sourceLanguage)
        } else {
            job.selectedAudioTrackLabel = stdURL.lastPathComponent
        }
        job.mediaSourceDescriptor = .file(
            path: stdURL.path,
            provenance: fingerprint.map { fp in
                .init(
                    fingerprintSummary: MediaSourceDescriptor.formatFingerprintSummary(fp),
                    mediaFingerprint: fp
                )
            }
        )
    }

    /// Binds a video file cleanly to a video-optional imported episode, probing streams off `@MainActor`.
    @discardableResult
    func attachVideoToImportedEpisode(
        url: URL,
        jobUID: UUID,
        undoManager: UndoManager? = nil
    ) async -> Bool {
        guard let initialJob = fetchJob(uid: jobUID) else { return false }
        let attachment = await inspectAttachment(url, jobUID: jobUID, duration: initialJob.durationSeconds)
        guard !Task.isCancelled, let job = fetchJob(uid: jobUID) else { return false }

        let prevSourcePath = job.sourcePath
        let prevCodec = job.videoCodec
        let prevWidth = job.videoWidth
        let prevHeight = job.videoHeight
        let prevSAR = job.sampleAspectRatio
        let prevDAR = job.displayAspectRatio
        let prevFPS = job.frameRate
        let prevDuration = job.durationSeconds
        let prevAudioTracksJSON = job.probedAudioTracksJSON
        let prevSubtitleTracksJSON = job.probedSubtitleTracksJSON
        let prevChaptersJSON = job.probedChaptersJSON
        let prevTrackIndex = job.selectedAudioTrackIndex
        let prevTrackLabel = job.selectedAudioTrackLabel
        let prevAudioCrossCheck = job.enableAudioCrossCheck
        let prevDescriptorJSON = job.mediaSourceDescriptorJSON

        installAttachment(attachment, on: job)
        let stdURL = attachment.url

        do {
            try saveEditedModels()
        } catch {
            container.mainContext.rollback()
            subReviewTools.subtitleImport.errorMessage = error.localizedDescription
            return false
        }

        if prevSourcePath != job.sourcePath {
            stageCache.invalidateVocalIsolatedCache(for: jobUID)
        }
        frameTimelines.removeValue(forKey: jobUID)
        estimatedFrames.removeValue(forKey: jobUID)
        mediaStatusByJobUID[jobUID] = .available
        if var summary = subReviewTools.subtitleImport.summaries[jobUID] {
            summary.companionVideoName = stdURL.lastPathComponent
            subReviewTools.subtitleImport.summaries[jobUID] = summary
        }
        invalidateExportContext()
        cacheRevision &+= 1
        syncMenuState()

        undoManager?.registerUndo(withTarget: self) { model in
            guard let target = model.fetchJob(uid: jobUID) else { return }
            target.sourcePath = prevSourcePath
            target.videoCodec = prevCodec
            target.videoWidth = prevWidth
            target.videoHeight = prevHeight
            target.videoResolution = "\(prevWidth)×\(prevHeight)"
            target.sampleAspectRatio = prevSAR
            target.displayAspectRatio = prevDAR
            target.frameRate = prevFPS
            target.durationSeconds = prevDuration
            target.probedAudioTracksJSON = prevAudioTracksJSON
            target.probedSubtitleTracksJSON = prevSubtitleTracksJSON
            target.probedChaptersJSON = prevChaptersJSON
            target.selectedAudioTrackIndex = prevTrackIndex
            target.selectedAudioTrackLabel = prevTrackLabel
            target.enableAudioCrossCheck = prevAudioCrossCheck
            target.mediaSourceDescriptorJSON = prevDescriptorJSON
            try? model.saveEditedModels()
            model.frameTimelines.removeValue(forKey: jobUID)
            model.estimatedFrames.removeValue(forKey: jobUID)
            model.refreshMediaStatus(for: jobUID)
            model.invalidateExportContext()
            model.cacheRevision &+= 1
            model.syncMenuState()
        }
        undoManager?.setActionName("Attach Video")
        return true
    }

    /// Protects imported lines from silent Stage 1 or Stage 2 overwrites by requiring explicit confirmation.
    /// Returns `true` when execution was paused to ask the user.
    func guardStageAgainstOverwritingImportedLines(
        stage: PipelineStage,
        jobUID: UUID,
        allowOverwriteImportedLines: Bool,
        proceed: @escaping @MainActor () -> Void
    ) -> Bool {
        guard !allowOverwriteImportedLines,
              let job = fetchJob(uid: jobUID),
              job.hasImportedSubtitleSource,
              hasCues(for: jobUID)
        else { return false }

        let warning = subtitleImportReplaceWarning(for: jobUID)
        subReviewTools.subtitleImport.pendingStageOverwrite = PendingImportedStageOverwrite(
            jobUID: jobUID,
            jobTitle: job.title,
            stage: stage,
            warning: warning,
            proceed: proceed
        )
        return true
    }

    // MARK: - Private Cue Insertion Helper

    private func insertImportedCues(
        _ importedCues: [ImportedSubtitleCue],
        into jobUID: UUID,
        avoidingOtherJobCollisions: Bool
    ) -> [SubtitleCue] {
        var usedUIDs = Set<UUID>()
        var inserted: [SubtitleCue] = []
        inserted.reserveCapacity(importedCues.count)

        for item in importedCues {
            var resolvedUID = item.cueID ?? UUID()
            if !usedUIDs.insert(resolvedUID).inserted {
                resolvedUID = UUID()
                usedUIDs.insert(resolvedUID)
            } else if avoidingOtherJobCollisions,
                      let existing = fetchCue(uid: resolvedUID),
                      existing.jobUID != jobUID
            {
                resolvedUID = UUID()
                usedUIDs.insert(resolvedUID)
            }

            let cue = SubtitleCue(
                uid: resolvedUID,
                jobUID: jobUID,
                index: item.index,
                startMs: item.startMs,
                endMs: item.endMs,
                zoneRaw: item.zone.rawValue,
                engineAText: item.text,
                engineBText: "",
                editedText: item.text,
                isItalic: item.isItalic,
                isDualSpeaker: item.isDualSpeaker,
                secondaryText: item.secondaryText,
                isNoise: false,
                isMissingLineProbe: false,
                isVerified: item.userApprovedText && item.userApprovedTiming,
                flagReasons: [],
                sttOriginal: item.sttOriginal,
                sttRomanized: item.sttRomanized,
                sttEnglish: item.sttEnglish
            )
            cue.isTypeset = item.isTypeset
            cue.typesetCategory = item.typesetCategory
            cue.textColorHex = item.textColorHex
            cue.typesetBounds = item.typesetBounds
            cue.isSignMarked = item.isSign
            cue.signComment = item.signComment
            cue.song = item.song
            cue.sttSpeakerLabel = item.speakerLabel
            cue.cueLocks = item.locks
            cue.userApprovedText = item.userApprovedText
            cue.userApprovedTiming = item.userApprovedTiming
            cue.userModifiedText = item.userModifiedText
            cue.userModifiedTiming = item.userModifiedTiming
            cue.isBookmarked = item.isBookmarked
            cue.frameTiming = item.frameTiming
            cue.karaoke = item.karaoke
            cue.importedASSState = item.importedASS
            cue.foreignReferenceText = item.foreignReferenceText

            container.mainContext.insert(cue)
            inserted.append(cue)
        }
        return inserted
    }
}

// MARK: - Open-Episode Subtitle Import Confirmation Sheet

struct SubtitleImportPromptSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let prompt: PendingSubtitleImportPrompt
    let undoManager: UndoManager?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        let hasProtected = prompt.warning.lockedOrApprovedCount > 0

        VStack(alignment: .leading, spacing: Space.lg) {
            HStack(alignment: .top, spacing: Space.md) {
                Image(systemName: "captions.bubble")
                    .font(.title2)
                    .foregroundStyle(Palette.accent)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Import Subtitles into Sub Review")
                        .font(.title3.weight(.semibold))
                    Text("\(prompt.parsed.document.sourceFileName) · \(prompt.parsed.cues.count) \(prompt.parsed.cues.count == 1 ? "line" : "lines")")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                if prompt.parsed.summary.hasReviewMetadata {
                    StatusBadge(title: "Review Metadata", symbol: "checkmark.seal.fill", tone: .ready)
                }
            }

            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.xs) {
                    Image(systemName: hasProtected ? "exclamationmark.triangle.fill" : "info.circle.fill")
                        .foregroundStyle(hasProtected ? Surface.warning : Palette.accent)
                        .accessibilityHidden(true)
                    Text("Episode “\(prompt.targetJobTitle)” is currently open")
                        .font(.headline)
                }

                Text(prompt.warning.message(episodeTitle: prompt.targetJobTitle))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if hasProtected {
                    HStack(spacing: Space.sm) {
                        StatusBadge(
                            title: "\(prompt.warning.lockedCount) Locked",
                            symbol: "lock.fill",
                            tone: prompt.warning.lockedCount > 0 ? .warning : .neutral
                        )
                        StatusBadge(
                            title: "\(prompt.warning.approvedCount) Approved",
                            symbol: "checkmark.circle.fill",
                            tone: prompt.warning.approvedCount > 0 ? .warning : .neutral
                        )
                    }
                }
            }
            .padding(Space.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hasProtected ? Surface.warningFill : Surface.card, in: shape)
            .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))

            if let video = prompt.companionVideoURL {
                Label("Paired video: \(video.lastPathComponent)", systemImage: "film")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Divider()

            HStack(spacing: Space.sm) {
                Button("Cancel") {
                    model.subReviewTools.subtitleImport.pendingPrompt = nil
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .help("Close without importing")

                Spacer()

                Button("Compare") {
                    _ = model.confirmCompareWithOpenEpisode()
                    dismiss()
                }
                .help("Open “\(prompt.parsed.document.sourceFileName)” beside “\(prompt.targetJobTitle)” in Sub Compare")

                Button("New Episode") {
                    dismiss()
                    Task {
                        _ = await model.confirmImportAsNewEpisode(undoManager: undoManager)
                    }
                }
                .help("Create a separate episode from “\(prompt.parsed.document.sourceFileName)” without changing “\(prompt.targetJobTitle)”")

                Button("Replace Lines", role: hasProtected ? .destructive : nil) {
                    dismiss()
                    Task {
                        _ = await model.confirmReplaceLinesInOpenEpisode(undoManager: undoManager)
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .help("Replace all lines in “\(prompt.targetJobTitle)” in one undoable step (⌘Z)")
            }
        }
        .padding(Space.xl)
        .frame(width: 560)
        .noInitialFocus()
    }
}
