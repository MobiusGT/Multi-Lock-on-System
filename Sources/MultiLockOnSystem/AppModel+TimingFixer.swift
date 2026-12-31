import AppKit
import Foundation
import MultiLockOnSystemKit
import PsychoFrame
import SwiftData
import UniformTypeIdentifiers

// MARK: - Timing Fixer Models (S-054)

/// Supported single-video FPS rescale presets for Timing Fixer dry-run and commit.
enum TimingFixerFPSPreset: String, CaseIterable, Identifiable, Sendable {
    case none = "none"
    case ntscFilmToPAL = "23976_to_25000"
    case palToNTSCFilm = "25000_to_23976"
    case ntscFilmToNTSCVideo = "23976_to_29970"
    case ntscVideoToNTSCFilm = "29970_to_23976"
    case ntscFilmToTrue24 = "23976_to_24000"
    case true24ToNTSCFilm = "24000_to_23976"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: "None (1.0×)"
        case .ntscFilmToPAL: "23.976 → 25.000 fps"
        case .palToNTSCFilm: "25.000 → 23.976 fps"
        case .ntscFilmToNTSCVideo: "23.976 → 29.97 fps"
        case .ntscVideoToNTSCFilm: "29.97 → 23.976 fps"
        case .ntscFilmToTrue24: "23.976 → 24.000 fps"
        case .true24ToNTSCFilm: "24.000 → 23.976 fps"
        }
    }

    var scaleFactor: Double {
        let ntscFilm = 24_000.0 / 1_001.0
        let ntscVideo = 30_000.0 / 1_001.0
        return switch self {
        case .none: 1.0
        case .ntscFilmToPAL: ntscFilm / 25.0
        case .palToNTSCFilm: 25.0 / ntscFilm
        case .ntscFilmToNTSCVideo: ntscFilm / ntscVideo
        case .ntscVideoToNTSCFilm: ntscVideo / ntscFilm
        case .ntscFilmToTrue24: ntscFilm / 24.0
        case .true24ToNTSCFilm: 24.0 / ntscFilm
        }
    }

    static func closestPreset(for scale: Double) -> TimingFixerFPSPreset {
        guard abs(scale - 1.0) > 0.0002 else { return .none }
        return allCases
            .filter { $0 != .none }
            .min { abs($0.scaleFactor - scale) < abs($1.scaleFactor - scale) }
            .flatMap { abs($0.scaleFactor - scale) < 0.002 ? $0 : nil }
            ?? .none
    }
}

/// Active live `.ass` comparison slot for Original vs. Suggested A/B preview.
enum TimingFixerPreviewSlot: String, CaseIterable, Identifiable, Sendable {
    case original = "original"
    case suggested = "suggested"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .original: "Original (A)"
        case .suggested: "Suggested (B)"
        }
    }

    var liveSlot: LiveASSSlot {
        switch self {
        case .original: .primary
        case .suggested: .secondary
        }
    }
}

/// Filter modes for dialogue cues in Timing Fixer.
enum TimingFixerFilterMode: String, CaseIterable, Identifiable, Sendable {
    case issuesOnly = "issues_only"
    case allDialogue = "all_dialogue"
    case bookmarked = "bookmarked"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .issuesOnly: "Issues"
        case .allDialogue: "All Dialogue"
        case .bookmarked: "Bookmarked"
        }
    }
}

/// Editable timing cue record owned by the Timing Fixer workspace (standalone script or linked SwiftData job).
struct TimingFixerCueState: Identifiable, Equatable, Sendable {
    let id: UUID
    let linkedJobCueUID: UUID?
    var cue: SubCompareCue
    var userApprovedTiming: Bool
    var userModifiedTiming: Bool
    var isBookmarked: Bool
}

/// One before → after row in the Global Offset / FPS Rescale Dry-Run Preview.
struct TimingFixerDryRunRow: Identifiable, Equatable, Sendable {
    let id: UUID
    let index: Int
    let text: String
    let beforeStartMs: Int
    let beforeEndMs: Int
    let afterStartMs: Int
    let afterEndMs: Int

    var deltaStartMs: Int { afterStartMs - beforeStartMs }
    var deltaEndMs: Int { afterEndMs - beforeEndMs }
    var changed: Bool { deltaStartMs != 0 || deltaEndMs != 0 }
}

/// Summary and diff rows for a pending Global Offset / FPS Rescale operation.
struct TimingFixerDryRunPreview: Equatable, Sendable {
    let offsetMs: Int
    let fpsScale: Double
    let fpsLabel: String
    let affectedCount: Int
    let totalCount: Int
    let changedRows: [TimingFixerDryRunRow]

    var hasChanges: Bool { affectedCount > 0 }
}

/// Collapsed sign or motion-tracked sign run shown under **Ignored Signs**.
struct TimingFixerIgnoredSignGroup: Identifiable, Equatable, Sendable {
    let id: UUID
    let reason: String
    let text: String
    let startMs: Int
    let endMs: Int
    let frameCount: Int
    let styleName: String?
}

// MARK: - AppModel Timing Fixer Controller (S-054) & Smart Drop Router

extension AppModel {
    static let timingFixerMajorSceneCutThreshold: Double = 0.30

    var timingFixerEffectiveFPSScale: Double {
        if let custom = timingFixerCustomFPSScale, custom.isFinite, custom > 0.25, custom < 4.0 {
            return custom
        }
        return timingFixerFPSPreset.scaleFactor
    }

    var timingFixerIsVFR: Bool {
        if timingFixerVideoInfo?.isVariableFrameRate == true { return true }
        if timingFixerPlayer.videoInfo?.isVariableFrameRate == true { return true }
        if !timingFixerPlayer.isPreviewMode, timingFixerPlayer.engine.packetIndex?.isVariableFrameRate == true {
            return true
        }
        return false
    }

    var timingFixerIsPacketIndexReady: Bool {
        !timingFixerPlayer.isPreviewMode && timingFixerPlayer.engine.packetIndex != nil
    }

    var timingFixerMajorSceneCutMs: [Int] {
        timingFixerSceneBoundaries.compactMap { boundary in
            guard let score = boundary.visualChangeScore, score.isFinite else {
                return boundary.timestampMs
            }
            return score >= Self.timingFixerMajorSceneCutThreshold ? boundary.timestampMs : nil
        }
    }

    var timingFixerAuditByCueID: [UUID: TimingAuditResult] {
        Dictionary(uniqueKeysWithValues: timingFixerAuditResults.map { ($0.id, $0) })
    }

    var timingFixerDialogueResults: [TimingAuditResult] {
        timingFixerAuditResults.filter { $0.status != .ignoredSign }
    }

    var timingFixerIssueCount: Int {
        timingFixerDialogueResults.filter { $0.status != .good || $0.hasTimingSuggestion }.count
    }

    var timingFixerSafeBatchAcceptCount: Int {
        timingFixerDialogueResults.filter(\.isSafeForBatchAccept).count
    }

    var timingFixerIgnoredSignGroups: [TimingFixerIgnoredSignGroup] {
        let ignored = timingFixerAuditResults.filter { $0.status == .ignoredSign }
        guard !ignored.isEmpty else { return [] }

        var groupedByRun: [UUID: [TimingAuditResult]] = [:]
        var standalone: [TimingAuditResult] = []
        var orderKeys: [UUID] = []

        for result in ignored {
            if let groupID = result.signGroupID {
                if groupedByRun[groupID] == nil {
                    orderKeys.append(groupID)
                }
                groupedByRun[groupID, default: []].append(result)
            } else {
                orderKeys.append(result.id)
                standalone.append(result)
            }
        }

        let standaloneByID = Dictionary(uniqueKeysWithValues: standalone.map { ($0.id, $0) })
        return orderKeys.compactMap { key in
            if let members = groupedByRun[key], let first = members.first {
                let startMs = members.map(\.cue.startMs).min() ?? first.cue.startMs
                let endMs = members.map(\.cue.endMs).max() ?? first.cue.endMs
                return TimingFixerIgnoredSignGroup(
                    id: key,
                    reason: "Motion-tracked sign (\(members.count) frames)",
                    text: first.cue.text,
                    startMs: startMs,
                    endMs: endMs,
                    frameCount: members.count,
                    styleName: first.cue.styleName
                )
            }
            if let single = standaloneByID[key] {
                return TimingFixerIgnoredSignGroup(
                    id: single.id,
                    reason: single.signReason ?? "Sign / Typesetting",
                    text: single.cue.text,
                    startMs: single.cue.startMs,
                    endMs: single.cue.endMs,
                    frameCount: 1,
                    styleName: single.cue.styleName
                )
            }
            return nil
        }
    }

    var timingFixerVisibleCueStates: [TimingFixerCueState] {
        let auditMap = timingFixerAuditByCueID
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)

        return timingFixerCues.filter { state in
            let result = auditMap[state.id]
            if result?.status == .ignoredSign { return false }

            switch timingFixerFilter {
            case .issuesOnly:
                guard let result else { return false }
                if result.status == .good && !result.hasTimingSuggestion { return false }
            case .allDialogue:
                break
            case .bookmarked:
                guard state.isBookmarked else { return false }
            }

            guard !query.isEmpty else { return true }
            return state.cue.text.localizedStandardContains(query)
                || (result?.issues.contains { $0.localizedStandardContains(query) } ?? false)
        }
    }

    // MARK: - Background Cancellation & Reset

    func cancelTimingFixerBackgroundWork() {
        timingFixerLoadTask?.cancel()
        timingFixerLoadTask = nil
        timingFixerAuditTask?.cancel()
        timingFixerAuditTask = nil
        timingFixerAttachTask?.cancel()
        timingFixerAttachProcessBox.cancel()
        timingFixerAttachTask = nil
        timingFixerWaveformTask?.cancel()
        timingFixerWaveformTask = nil
        timingFixerWaveformWindow = nil
        timingFixerWaveformError = nil
        isLoadingTimingFixerWaveform = false
        timingFixerWaveformCache = AudioWaveformWindowCache(capacity: 24)
        timingFixerExtractedPeaksCache = nil
        isTimingFixerBusy = false
    }

    private struct TimingFixerQueue {
        let sourceLabel: String
        let subtitleURL: URL?
        let jobUID: UUID?
        let videoURL: URL?
        let cues: [TimingFixerCueState]
        let selection: UUID?
        let offsetMs: Int
        let fpsPreset: TimingFixerFPSPreset
        let fpsScale: Double?
    }

    /// Unloads the loaded lines, their audit and the attached video. The subtitle file and the job stay as they are.
    func clearTimingFixerQueue(undoManager: UndoManager?) {
        guard !timingFixerCues.isEmpty else { return }
        installTimingFixerQueue(
            TimingFixerQueue(
                sourceLabel: "", subtitleURL: nil, jobUID: nil, videoURL: nil, cues: [], selection: nil,
                offsetMs: 0, fpsPreset: .none, fpsScale: nil
            ),
            undoManager: undoManager
        )
    }

    /// The lines belong to the episodes of one project. The filter, reading speed and waveform settings stay.
    func resetTimingFixerSession() {
        timingFixerUndoEpoch &+= 1
        installTimingFixerQueue(
            TimingFixerQueue(
                sourceLabel: "", subtitleURL: nil, jobUID: nil, videoURL: nil, cues: [], selection: nil,
                offsetMs: 0, fpsPreset: .none, fpsScale: nil
            ),
            undoManager: nil
        )
        timingFixerVFRRescaleAcknowledged = false
        timingFixerLastDetailWindow = nil
        refreshTimingFixerWordTimings()
    }

    private func installTimingFixerQueue(_ queue: TimingFixerQueue, undoManager: UndoManager?) {
        let previous = TimingFixerQueue(
            sourceLabel: timingFixerSourceLabel, subtitleURL: timingFixerSubtitleURL, jobUID: timingFixerSourceJobUID,
            videoURL: timingFixerVideoURL, cues: timingFixerCues, selection: timingFixerSelectedCueID,
            offsetMs: timingFixerGlobalOffsetMs, fpsPreset: timingFixerFPSPreset, fpsScale: timingFixerCustomFPSScale
        )
        cancelTimingFixerBackgroundWork()
        timingFixerSessionID = UUID()
        timingFixerSourceLabel = queue.sourceLabel
        timingFixerSubtitleURL = queue.subtitleURL
        timingFixerSourceJobUID = queue.jobUID
        timingFixerCues = queue.cues
        timingFixerSelectedCueID = queue.selection
        timingFixerGlobalOffsetMs = queue.offsetMs
        timingFixerFPSPreset = queue.fpsPreset
        timingFixerCustomFPSScale = queue.fpsScale
        timingFixerAuditResults = []
        timingFixerDetectedDrift = nil
        timingFixerPreviewSlot = .original
        timingFixerStatusMessage = nil
        timingFixerErrorMessage = nil
        if let videoURL = queue.videoURL {
            attachVideoToTimingFixer(url: videoURL)
        } else {
            timingFixerVideoURL = nil
            timingFixerVideoInfo = nil
            timingFixerSceneBoundaries = []
            timingFixerSpeechIntervals = []
            let player = timingFixerPlayer
            Task { await player.teardown() }
        }
        // The job may have changed since its lines were cleared.
        if queue.jobUID != nil { reloadTimingFixerFromLinkedJob() } else if !queue.cues.isEmpty { runTimingFixerAudit() }

        let epoch = timingFixerUndoEpoch
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            guard model.timingFixerUndoEpoch == epoch else { return }
            model.installTimingFixerQueue(previous, undoManager: undoManager)
        }
        undoManager?.setActionName("Clear Timing Queue")
    }

    // MARK: - Loading Subtitle Script / Active Job & Attaching Single Video

    func loadTimingFixerSession(subtitleURL: URL, videoURL: URL? = nil) {
        cancelTimingFixerBackgroundWork()
        timingFixerUndoEpoch &+= 1
        let sessionID = UUID()
        timingFixerSessionID = sessionID
        timingFixerSubtitleURL = subtitleURL
        timingFixerSourceJobUID = nil
        timingFixerSourceLabel = subtitleURL.lastPathComponent
        timingFixerErrorMessage = nil
        timingFixerStatusMessage = "Loading \(subtitleURL.lastPathComponent)…"
        timingFixerGlobalOffsetMs = 0
        timingFixerFPSPreset = .none
        timingFixerCustomFPSScale = nil
        timingFixerVFRRescaleAcknowledged = false
        timingFixerDetectedDrift = nil
        timingFixerPreviewSlot = .original
        isTimingFixerBusy = true

        timingFixerLoadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.timingFixerSessionID == sessionID {
                    self.isTimingFixerBusy = false
                    self.timingFixerLoadTask = nil
                }
            }
            do {
                let parsed = try await BackgroundIO.run {
                    try SubtitleFileParser.parse(url: subtitleURL)
                }
                guard !Task.isCancelled, self.timingFixerSessionID == sessionID else { return }
                self.timingFixerCues = parsed.map { cue in
                    TimingFixerCueState(
                        id: cue.id,
                        linkedJobCueUID: nil,
                        cue: cue,
                        userApprovedTiming: false,
                        userModifiedTiming: false,
                        isBookmarked: false
                    )
                }
                self.timingFixerSelectedCueID = self.timingFixerCues.first?.id
                self.timingFixerStatusMessage = "Loaded \(parsed.count) cues from \(subtitleURL.lastPathComponent)."

                if let videoURL {
                    self.attachVideoToTimingFixer(url: videoURL)
                } else if self.timingFixerVideoURL != nil {
                    self.runTimingFixerAudit()
                    self.refreshTimingFixerLiveSubtitles()
                } else {
                    self.runTimingFixerAudit()
                }
            } catch is CancellationError {
                return
            } catch {
                guard self.timingFixerSessionID == sessionID else { return }
                self.timingFixerErrorMessage = "Could not load \(subtitleURL.lastPathComponent): \(error.localizedDescription)"
                self.timingFixerStatusMessage = nil
            }
        }
    }

    @discardableResult
    func loadTimingFixerFromActiveJob() -> Bool {
        guard let job = activeExportJob() else {
            timingFixerErrorMessage = "No extraction job with cues is available to inspect."
            return false
        }
        let jobCues = fetchCues(for: job.uid).filter { !$0.isNoise }
        guard !jobCues.isEmpty else {
            timingFixerErrorMessage = "The selected job has no cues yet."
            return false
        }

        cancelTimingFixerBackgroundWork()
        timingFixerUndoEpoch &+= 1
        timingFixerSessionID = UUID()
        timingFixerSubtitleURL = nil
        timingFixerSourceJobUID = job.uid
        timingFixerSourceLabel = "\(job.title) (Job)"
        timingFixerErrorMessage = nil
        timingFixerGlobalOffsetMs = 0
        timingFixerFPSPreset = .none
        timingFixerCustomFPSScale = nil
        timingFixerVFRRescaleAcknowledged = false
        timingFixerDetectedDrift = nil
        timingFixerPreviewSlot = .original

        timingFixerCues = jobCues.map(Self.timingFixerState(linkedTo:))
        timingFixerSelectedCueID = timingFixerCues.first?.id
        timingFixerStatusMessage = "Loaded \(timingFixerCues.count) cues from \(job.title)."

        let mediaPath = job.effectiveMediaPath
        if !mediaPath.isEmpty, FileManager.default.fileExists(atPath: mediaPath) {
            attachVideoToTimingFixer(url: URL(fileURLWithPath: mediaPath))
        } else {
            runTimingFixerAudit()
        }
        return true
    }

    private static func timingFixerState(linkedTo cue: SubtitleCue) -> TimingFixerCueState {
        let subCue = SubCompareCue(
            id: cue.uid,
            index: cue.index,
            startMs: cue.startMs,
            endMs: cue.endMs,
            text: cue.editedText,
            rawText: cue.editedText,
            isItalic: cue.isItalic,
            isTopZone: cue.zoneRaw == "top",
            styleName: cue.isSign ? "Typeset" : (cue.typesetCategory.isEmpty ? nil : cue.typesetCategory),
            isASSFormat: true,
            actorName: cue.sttSpeakerLabel.isEmpty ? nil : cue.sttSpeakerLabel
        )
        return TimingFixerCueState(
            id: cue.uid,
            linkedJobCueUID: cue.uid,
            cue: subCue,
            userApprovedTiming: cue.userApprovedTiming,
            userModifiedTiming: cue.userModifiedTiming,
            isBookmarked: cue.isBookmarked
        )
    }

    /// 12-13: rebuilds a job-linked session after a Smart Rewrap (text, merges) or its undo/redo,
    /// keeping the selection when the cue still exists.
    func reloadTimingFixerFromLinkedJob() {
        guard let jobUID = timingFixerSourceJobUID else { return }
        let selected = timingFixerSelectedCueID
        timingFixerCues = fetchCues(for: jobUID).filter { !$0.isNoise }.map(Self.timingFixerState(linkedTo:))
        if let selected, !timingFixerCues.contains(where: { $0.id == selected }) {
            timingFixerSelectedCueID = timingFixerCues.first?.id
        }
        runTimingFixerAudit()
        refreshTimingFixerLiveSubtitles()
    }

    // MARK: - 12-13 Smart Rewrap (strictly manual)

    /// Rewrap candidates for the loaded script. Linked jobs read their SwiftData cues so the IDs match.
    func timingFixerSmartRewrapInputs() -> [SubtitleRewrapInput] {
        if let jobUID = timingFixerSourceJobUID { return smartRewrapInputs(forJob: jobUID) }
        let audit = timingFixerAuditByCueID
        return timingFixerCues.map { state in
            let cue = state.cue
            return SubtitleRewrapInput(
                id: state.id, startMs: cue.startMs, endMs: cue.endMs,
                text: cue.rawText.contains("{") ? cue.rawText : cue.text,
                isTopZone: cue.isTopZone, speaker: cue.actorName ?? "",
                isTypeset: audit[state.id]?.status == .ignoredSign
            )
        }
    }

    /// One `⌘Z` step either way: linked sessions commit to the job (then reload), standalone scripts
    /// use the workspace snapshot undo. Timing approvals and bookmarks are kept.
    func applyTimingFixerSmartRewrap(_ proposals: [SubtitleRewrapProposal], undoManager: UndoManager?) {
        guard !proposals.isEmpty else { return }
        if let jobUID = timingFixerSourceJobUID {
            applySmartRewrap(proposals, jobUID: jobUID, undoManager: undoManager, followUp: .timingFixer)
            return
        }
        let snapshot = timingFixerCues
        var cues = timingFixerCues
        var removed = Set<UUID>()
        var applied = 0
        for proposal in proposals {
            guard let first = cues.firstIndex(where: { $0.id == proposal.cueIDs[0] }), !removed.contains(cues[first].id),
                  Self.rewrapSource(cues[first].cue) == proposal.originalTexts[0] else { continue }
            if proposal.isMerge {
                guard let second = cues.firstIndex(where: { $0.id == proposal.cueIDs[1] }), !removed.contains(cues[second].id),
                      Self.rewrapSource(cues[second].cue) == proposal.originalTexts[1] else { continue }
                cues[first].cue.endMs = max(cues[first].cue.endMs, cues[second].cue.endMs)
                cues[first].userModifiedTiming = true
                removed.insert(cues[second].id)
            }
            Self.setRewrappedText(proposal.proposedText, on: &cues[first].cue)
            applied += 1
        }
        guard applied > 0 else { return }
        timingFixerCues = cues.filter { !removed.contains($0.id) }
        if let selected = timingFixerSelectedCueID, removed.contains(selected) {
            timingFixerSelectedCueID = proposals.first { $0.cueIDs.contains(selected) }?.cueIDs.first
        }
        registerTimingFixerSnapshotUndo(
            snapshot, actionName: applied == 1 ? "Smart Rewrap" : "Smart Rewrap (\(applied) Lines)", undoManager: undoManager
        )
        runTimingFixerAudit()
        refreshTimingFixerLiveSubtitles()
    }

    private static func rewrapSource(_ cue: SubCompareCue) -> String {
        cue.rawText.contains("{") ? cue.rawText : cue.text
    }

    /// Keeps `text` (visible, newline-separated) and `rawText` (tags and `\N` for ASS) consistent.
    private static func setRewrappedText(_ proposed: String, on cue: inout SubCompareCue) {
        if cue.rawText.contains("{") {
            cue.rawText = proposed
            cue.text = SubtitleRewrapper.visibleText(proposed)
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
        } else {
            cue.text = proposed
            cue.rawText = cue.isASSFormat && cue.rawText.contains("\\N")
                ? proposed.replacingOccurrences(of: "\n", with: "\\N")
                : proposed
        }
    }

    func syncTimingFixerFromLinkedJobIfNeeded() {
        guard let jobUID = timingFixerSourceJobUID else { return }
        let jobCues = Dictionary(uniqueKeysWithValues: fetchCues(for: jobUID).map { ($0.uid, $0) })
        var changed = false
        for idx in timingFixerCues.indices {
            guard let linkedID = timingFixerCues[idx].linkedJobCueUID,
                  let live = jobCues[linkedID]
            else { continue }
            if timingFixerCues[idx].cue.startMs != live.startMs
                || timingFixerCues[idx].cue.endMs != live.endMs
                || timingFixerCues[idx].userApprovedTiming != live.userApprovedTiming
                || timingFixerCues[idx].userModifiedTiming != live.userModifiedTiming
                || timingFixerCues[idx].isBookmarked != live.isBookmarked
            {
                timingFixerCues[idx].cue.startMs = live.startMs
                timingFixerCues[idx].cue.endMs = live.endMs
                timingFixerCues[idx].userApprovedTiming = live.userApprovedTiming
                timingFixerCues[idx].userModifiedTiming = live.userModifiedTiming
                timingFixerCues[idx].isBookmarked = live.isBookmarked
                changed = true
            }
        }
        if changed {
            runTimingFixerAudit()
            refreshTimingFixerLiveSubtitles()
        }
    }

    func attachVideoToTimingFixer(url: URL) {
        timingFixerAttachTask?.cancel()
        timingFixerAttachProcessBox.cancel()
        timingFixerWaveformTask?.cancel()
        timingFixerWaveformTask = nil
        timingFixerWaveformWindow = nil
        timingFixerWaveformError = nil
        timingFixerWaveformCache = AudioWaveformWindowCache(capacity: 24)
        timingFixerExtractedPeaksCache = nil

        timingFixerVideoURL = url
        timingFixerVideoInfo = nil
        timingFixerSceneBoundaries = []
        timingFixerSpeechIntervals = []
        timingFixerDetectedDrift = nil
        timingFixerVFRRescaleAcknowledged = false
        timingFixerErrorMessage = nil

        var fontDirs = [url.deletingLastPathComponent()]
        if let subURL = timingFixerSubtitleURL {
            fontDirs.append(subURL.deletingLastPathComponent())
        }
        let initialSeekMs = timingFixerSelectedCueState()?.cue.startMs
        timingFixerPlayer.openVideo(
            url: url,
            initialSeekMs: initialSeekMs,
            projectFontDirectories: fontDirs
        )
        refreshTimingFixerLiveSubtitles()

        let sessionID = timingFixerSessionID
        let ffprobePath = dependencies.probes[.ffprobe]?.executablePath
        let ffmpegPath = dependencies.probes[.ffmpeg]?.executablePath
        let cacheRoot = presetAssetsRootDirectory
        let box = LocalProcessBox()
        timingFixerAttachProcessBox = box

        let run = activity("Timing Fixer", page: .timingFixer, step: "Finding scene cuts…") { box.cancel() }
        timingFixerAttachTask = run.task { [weak self] in
            guard let self, self.timingFixerSessionID == sessionID, !Task.isCancelled else { return }
            defer {
                if self.timingFixerAttachProcessBox === box {
                    self.timingFixerAttachTask = nil
                }
            }

            if let ffprobePath, !ffprobePath.isEmpty {
                if let probed = try? await MediaProbeService.probe(videoURL: url, ffprobePath: ffprobePath, processBox: box),
                   self.timingFixerSessionID == sessionID, !Task.isCancelled
                {
                    self.timingFixerVideoInfo = probed
                    self.timingFixerPlayer.videoInfo = probed
                    self.refreshTimingFixerLiveSubtitles()
                }
            }

            // 1. Load or detect local FFmpeg scene boundaries (zero Cloud AI).
            let cutDir = cacheRoot.appending(path: "cache/scene_cuts", directoryHint: .isDirectory)
            let cachedCuts = await BackgroundIO.run {
                SceneCutDetector.loadCachedSceneBoundaries(in: cutDir, videoURL: url)
            }
            guard self.timingFixerSessionID == sessionID, !Task.isCancelled else { return }
            if let cachedCuts {
                self.timingFixerSceneBoundaries = cachedCuts
            } else if let ffmpegPath, !ffmpegPath.isEmpty, !Store.isOverridden {
                do {
                    let detected = try await Self.detectTimingFixerSceneCuts(video: url, ffmpeg: ffmpegPath, box: box)
                    guard self.timingFixerSessionID == sessionID, !Task.isCancelled else { return }
                    self.timingFixerSceneBoundaries = detected
                    await BackgroundIO.run {
                        SceneCutDetector.saveCachedSceneBoundaries(detected, in: cutDir, videoURL: url)
                    }
                } catch { run.fail(error) }
            }

            guard self.timingFixerSessionID == sessionID, !Task.isCancelled else { return }
            self.runTimingFixerAudit()

            run.report("Checking speech intervals…")
            // 2. Extract local waveform RMS speech envelopes via PsychoFrame (zero Cloud AI).
            if !Store.isOverridden {
                do {
                    let probe = try await PsychoFrameTools.probe(.file(url))
                    try Task.checkCancellation()
                    guard self.timingFixerSessionID == sessionID else { return }
                    let preferredStream = self.timingFixerPlayer.selectedAudioTrackID
                        ?? probe.audioTracks.first(where: { ISO639Language.matches($0.languageCode, "jpn") })?.streamIndex
                        ?? probe.audioTracks.first?.streamIndex
                    if let streamIndex = preferredStream {
                        let peaks = try await PsychoFrameTools.extractWaveformPeaks(
                            from: .file(url),
                            trackIndex: streamIndex,
                            bucketCount: 3_600
                        )
                        try Task.checkCancellation()
                        guard self.timingFixerSessionID == sessionID else { return }

                        let durationSec = probe.duration.map { PsychoFrameWaveformSlicer.seconds(from: $0) } ?? 0
                        let durationMs = max(1, Int((durationSec * 1_000.0).rounded()))
                        let offsetMs = PsychoFrameWaveformSlicer.audioOffsetMs(
                            peaksStartTime: peaks.startTime,
                            probeStartTime: probe.startTime
                        )
                        self.timingFixerExtractedPeaksCache = (
                            key: "\(url.path)#\(streamIndex)",
                            peaks: peaks,
                            probeStartTime: probe.startTime,
                            durationMs: durationMs
                        )
                        let rmsAmplitudes = peaks.buckets.map(\.rms)
                        let intervals = try await SubtitleTimingAuditEngine.extractSpeechIntervals(
                            fromAmplitudes: rmsAmplitudes,
                            durationMs: durationMs,
                            windowStartMs: max(0, offsetMs)
                        )
                        try Task.checkCancellation()
                        guard self.timingFixerSessionID == sessionID else { return }
                        self.timingFixerSpeechIntervals = intervals
                        self.runTimingFixerAudit()
                        self.loadTimingFixerWaveformForSelectedCue()
                    }
                } catch is CancellationError {
                    return
                } catch {
                    // Non-fatal: timing audit still works with scene cuts and technical hygiene.
                }
            }
        }
    }

    /// Shared by Timing Fixer and Karaoke's on-demand **Detect Shot Cuts**.
    @concurrent
    nonisolated static func detectTimingFixerSceneCuts(
        video: URL,
        ffmpeg: String,
        box: LocalProcessBox
    ) async throws -> [SceneCutBoundary] {
        let output = try await box.run(
            executable: ffmpeg,
            arguments: SceneCutDetector.ffmpegArguments(videoURL: video),
            timeout: 600,
            stdoutLimit: 0,
            stderrLimit: 32 * 1024 * 1024
        )
        guard output.status == 0, !output.stderrTruncated else { throw CocoaError(.fileReadCorruptFile) }
        try Task.checkCancellation()
        return SceneCutDetector.parseSceneBoundaries(String(decoding: output.stderr, as: UTF8.self))
    }

    // MARK: - Audit Engine & Frame-Accurate Snapping

    func setTimingFixerReadingPreset(_ preset: ReadingSpeedPreset) {
        guard timingFixerReadingPreset != preset else { return }
        timingFixerReadingPreset = preset
        runTimingFixerAudit()
    }

    func runTimingFixerAudit() {
        timingFixerAuditTask?.cancel()
        let sessionID = timingFixerSessionID
        let cues = timingFixerCues.map { TimingAuditCueInput($0.cue) }
        guard !cues.isEmpty else {
            timingFixerAuditResults = []
            timingFixerDetectedDrift = nil
            return
        }

        let boundaries = timingFixerSceneBoundaries
        let speech = timingFixerSpeechIntervals
        let preset = timingFixerReadingPreset
        let excludedStyles = Set(
            (resolvedTimingFixerPreset()?.portableStyles["ignored"] ?? [])
        )
        let options = TimingAuditOptions(
            excludedSignStyles: excludedStyles,
            autoTiming: FansubAutoTimingEngine(
                majorSceneCutScoreThreshold: Self.timingFixerMajorSceneCutThreshold,
                readingSpeedPreset: preset
            ),
            majorSceneCutScoreThreshold: Self.timingFixerMajorSceneCutThreshold
        )

        timingFixerAuditTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let audited = try await SubtitleTimingAuditEngine.audit(
                    cues: cues,
                    sceneBoundaries: boundaries,
                    speechIntervalsMs: speech,
                    options: options
                )
                try Task.checkCancellation()
                guard self.timingFixerSessionID == sessionID else { return }

                let drift = try await SubtitleTimingAuditEngine.detectGlobalDrift(
                    cues: cues,
                    speechIntervalsMs: speech,
                    excludedSignStyles: excludedStyles
                )
                try Task.checkCancellation()
                guard self.timingFixerSessionID == sessionID else { return }

                self.timingFixerAuditResults = audited
                self.timingFixerDetectedDrift = drift
                if self.timingFixerSelectedCueID == nil
                    || !self.timingFixerCues.contains(where: { $0.id == self.timingFixerSelectedCueID })
                {
                    self.timingFixerSelectedCueID = self.timingFixerVisibleCueStates.first?.id
                        ?? self.timingFixerCues.first?.id
                }
                self.refreshTimingFixerLiveSubtitles()
            } catch is CancellationError {
                return
            } catch {
                guard self.timingFixerSessionID == sessionID else { return }
                self.timingFixerErrorMessage = error.localizedDescription
            }
        }
    }

    /// Snaps a timestamp to the nearest exact video frame via `VideoPacketIndex.snapToNearestFrame(ms:)`
    /// when `timingFixerFrameSnapEnabled` is on and the packet index is ready, falling back cleanly otherwise.
    func snapTimingFixerTimestamp(_ ms: Int) -> Int {
        guard timingFixerFrameSnapEnabled else { return max(0, ms) }
        return max(0, timingFixerPlayer.snapMsToNearestVideoFrame(ms))
    }

    /// Returns the frame-snapped suggested `(startMs, endMs)` for an audit result without violating
    /// major scene-cut boundaries (`>= 0.30`) or collapsing cue duration.
    func frameSnappedSuggestion(for result: TimingAuditResult) -> (startMs: Int, endMs: Int) {
        guard timingFixerFrameSnapEnabled, timingFixerIsPacketIndexReady else {
            return (result.suggestedStartMs, result.suggestedEndMs)
        }
        let snappedStart = snapTimingFixerTimestamp(result.suggestedStartMs)
        let snappedEnd = snapTimingFixerTimestamp(result.suggestedEndMs)
        guard snappedEnd > snappedStart + 100 else {
            return (result.suggestedStartMs, result.suggestedEndMs)
        }
        // Never allow frame rounding to push an edge across a major >= 0.30 scene cut.
        let majorCuts = timingFixerMajorSceneCutMs
        let crossesCut = majorCuts.contains { cut in cut > snappedStart && cut < snappedEnd }
        if crossesCut {
            return (result.suggestedStartMs, result.suggestedEndMs)
        }
        return (snappedStart, snappedEnd)
    }

    // MARK: - Dual-Slot Live .ass A/B Preview & Pre-Roll Playback

    func timingFixerSelectedCueState() -> TimingFixerCueState? {
        if let id = timingFixerSelectedCueID,
           let match = timingFixerCues.first(where: { $0.id == id })
        {
            return match
        }
        return timingFixerVisibleCueStates.first ?? timingFixerCues.first
    }

    func refreshTimingFixerLiveSubtitles() {
        guard timingFixerPlayer.loadedVideoURL != nil, !timingFixerCues.isEmpty else { return }

        let auditMap = timingFixerAuditByCueID
        let width = max(320, timingFixerVideoInfo?.width ?? 1920)
        let height = max(240, timingFixerVideoInfo?.height ?? 1080)
        let style = resolvedTimingFixerPreset()?.assStyleOptions ?? .default
        var fontDirs: [URL] = []
        if let videoURL = timingFixerVideoURL {
            fontDirs.append(videoURL.deletingLastPathComponent())
        }
        if let subURL = timingFixerSubtitleURL {
            fontDirs.append(subURL.deletingLastPathComponent())
        }

        let originalExportables = makeTimingFixerExportableCues(applySuggestions: false, auditMap: auditMap)
        let suggestedExportables = makeTimingFixerExportableCues(applySuggestions: true, auditMap: auditMap)

        timingFixerPlayer.updateLiveMasterSubtitles(
            cues: originalExportables,
            videoWidth: width,
            videoHeight: height,
            style: style,
            slot: .primary,
            activate: timingFixerPreviewSlot == .original,
            projectFontDirectories: fontDirs
        )
        timingFixerPlayer.updateLiveMasterSubtitles(
            cues: suggestedExportables,
            videoWidth: width,
            videoHeight: height,
            style: style,
            slot: .secondary,
            activate: timingFixerPreviewSlot == .suggested,
            projectFontDirectories: fontDirs
        )
    }

    func setTimingFixerPreviewSlot(_ slot: TimingFixerPreviewSlot) {
        timingFixerPreviewSlot = slot
        guard timingFixerPlayer.loadedVideoURL != nil else { return }
        timingFixerPlayer.switchLiveASSSlot(slot.liveSlot)
    }

    func toggleTimingFixerABPreview() {
        setTimingFixerPreviewSlot(timingFixerPreviewSlot == .original ? .suggested : .original)
    }

    func selectTimingFixerCue(id: UUID, seekPlayer: Bool = true) {
        timingFixerSelectedCueID = id
        guard seekPlayer, timingFixerPlayer.loadedVideoURL != nil,
              let state = timingFixerCues.first(where: { $0.id == id })
        else { return }
        let targetStart: Int
        if timingFixerPreviewSlot == .suggested,
           let result = timingFixerAuditByCueID[id],
           result.hasTimingSuggestion
        {
            targetStart = frameSnappedSuggestion(for: result).startMs
        } else {
            targetStart = state.cue.startMs
        }
        timingFixerPlayer.seek(toMs: targetStart, exact: true)
    }

    /// Plays the selected cue using `PsychoFramePlayerController.playRange(...)` with clamped 1.0–2.0 s pre-roll
    /// and the chosen Original (`.primary`) vs. Suggested (`.secondary`) live `.ass` slot.
    func previewTimingFixerCue(id: UUID, useSuggested: Bool? = nil) {
        guard timingFixerPlayer.loadedVideoURL != nil,
              let state = timingFixerCues.first(where: { $0.id == id })
        else { return }

        let targetSlot: TimingFixerPreviewSlot
        if let useSuggested {
            targetSlot = useSuggested ? .suggested : .original
        } else {
            targetSlot = timingFixerPreviewSlot
        }
        setTimingFixerPreviewSlot(targetSlot)

        let startMs: Int
        let endMs: Int
        if targetSlot == .suggested,
           let result = timingFixerAuditByCueID[id],
           result.hasTimingSuggestion
        {
            let snapped = frameSnappedSuggestion(for: result)
            startMs = snapped.startMs
            endMs = snapped.endMs
        } else {
            startMs = state.cue.startMs
            endMs = max(state.cue.startMs + 100, state.cue.endMs)
        }

        let clampedPreRoll = min(2_000, max(1_000, timingFixerPreRollMs))
        timingFixerPlayer.playRange(
            startMs: startMs,
            endMs: endMs,
            preRollMs: clampedPreRoll,
            loop: false
        )
    }

    // MARK: - Waveform Window Loader

    func loadTimingFixerWaveformForSelectedCue() {
        timingFixerWaveformTask?.cancel()
        timingFixerWaveformTask = nil

        guard let state = timingFixerSelectedCueState() else {
            timingFixerWaveformWindow = nil
            timingFixerWaveformError = nil
            isLoadingTimingFixerWaveform = false
            return
        }

        let start = state.cue.startMs
        let end = max(start + 100, state.cue.endMs)
        let durationMs = timingFixerPlayer.durationMs > 0
            ? timingFixerPlayer.durationMs
            : timingFixerVideoInfo.map { Int(($0.durationSeconds * 1_000.0).rounded()) }
        let range = AudioWaveformExtractor.computeWindowRange(
            cueStartMs: start,
            cueEndMs: end,
            mediaDurationMs: durationMs
        )

        if Store.isOverridden {
            timingFixerWaveformWindow = AudioWaveformWindow.syntheticPreview(
                windowStartMs: range.startMs,
                windowEndMs: range.endMs
            )
            timingFixerWaveformError = nil
            isLoadingTimingFixerWaveform = false
            return
        }

        guard let videoURL = timingFixerVideoURL else {
            timingFixerWaveformWindow = nil
            timingFixerWaveformError = nil
            isLoadingTimingFixerWaveform = false
            return
        }

        // Fast path: slice directly from live `PsychoFrameController.audioPeaks` honoring non-zero PTS start time.
        if let sliced = timingFixerPlayer.sliceActiveAudioPeaks(
            windowStartMs: range.startMs,
            windowEndMs: range.endMs
        ) {
            timingFixerWaveformWindow = sliced
            timingFixerWaveformError = nil
            isLoadingTimingFixerWaveform = false
            return
        }

        let selectedStreamID = timingFixerPlayer.selectedAudioTrackID
        let audioOrdinal = max(0, timingFixerPlayer.selectedAudioTrackOrdinal)
        if let cached = timingFixerExtractedPeaksCache,
           let streamID = selectedStreamID,
           cached.key == "\(videoURL.path)#\(streamID)"
        {
            timingFixerWaveformWindow = PsychoFrameWaveformSlicer.sliceWindow(
                from: cached.peaks,
                probeStartTime: cached.probeStartTime,
                mediaDurationMs: cached.durationMs ?? durationMs,
                windowStartMs: range.startMs,
                windowEndMs: range.endMs
            )
            timingFixerWaveformError = nil
            isLoadingTimingFixerWaveform = false
            return
        }

        let sessionID = timingFixerSessionID
        let ffmpegPath = dependencies.probes[.ffmpeg]?.executablePath
        let cache = timingFixerWaveformCache
        isLoadingTimingFixerWaveform = true
        timingFixerWaveformError = nil

        timingFixerWaveformTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.timingFixerSessionID == sessionID {
                    self.isLoadingTimingFixerWaveform = false
                }
            }
            do {
                let loaded = try await cache.loadWindow(
                    cachedWavURL: nil,
                    videoURL: videoURL,
                    audioTrackIndex: audioOrdinal,
                    ffmpegPath: ffmpegPath,
                    cueStartMs: start,
                    cueEndMs: end,
                    mediaDurationMs: durationMs
                )
                guard !Task.isCancelled, self.timingFixerSessionID == sessionID else { return }
                self.timingFixerWaveformWindow = loaded
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, self.timingFixerSessionID == sessionID else { return }
                self.timingFixerWaveformError = error.localizedDescription
            }
        }
    }

    // MARK: - Dry-Run Preview & Undoable Commits

    func loadDetectedDriftIntoDryRun() {
        guard let drift = timingFixerDetectedDrift else { return }
        timingFixerGlobalOffsetMs = drift.offsetMs
        let matched = TimingFixerFPSPreset.closestPreset(for: drift.fpsScale)
        if matched != .none {
            timingFixerFPSPreset = matched
            timingFixerCustomFPSScale = nil
        } else if abs(drift.fpsScale - 1.0) > 0.0002 {
            timingFixerFPSPreset = .none
            timingFixerCustomFPSScale = drift.fpsScale
        } else {
            timingFixerFPSPreset = .none
            timingFixerCustomFPSScale = nil
        }
        timingFixerStatusMessage = "Loaded detected drift (\(drift.summary)) into Dry-Run Preview."
    }

    func computeTimingFixerDryRun() -> TimingFixerDryRunPreview {
        let offset = timingFixerGlobalOffsetMs
        let scale = timingFixerEffectiveFPSScale
        let fpsLabel: String
        if let custom = timingFixerCustomFPSScale, abs(custom - 1.0) > 0.0002 {
            fpsLabel = String(format: "Custom %.5f×", custom)
        } else {
            fpsLabel = timingFixerFPSPreset.title
        }

        let sourceCues = timingFixerCues.map(\.cue)
        let transformed = SubtitleTimingAuditEngine.applyGlobalShiftAndScale(
            cues: sourceCues,
            offsetMs: offset,
            fpsScale: scale
        )

        var changedRows: [TimingFixerDryRunRow] = []
        changedRows.reserveCapacity(sourceCues.count)
        for (before, rawAfter) in zip(sourceCues, transformed) {
            let afterStart = snapTimingFixerTimestamp(rawAfter.startMs)
            let afterEnd = max(afterStart + 100, snapTimingFixerTimestamp(rawAfter.endMs))
            let row = TimingFixerDryRunRow(
                id: before.id,
                index: before.index,
                text: before.text,
                beforeStartMs: before.startMs,
                beforeEndMs: before.endMs,
                afterStartMs: afterStart,
                afterEndMs: afterEnd
            )
            if row.changed {
                changedRows.append(row)
            }
        }

        return TimingFixerDryRunPreview(
            offsetMs: offset,
            fpsScale: scale,
            fpsLabel: fpsLabel,
            affectedCount: changedRows.count,
            totalCount: sourceCues.count,
            changedRows: changedRows
        )
    }

    func applyTimingFixerGlobalTransform(undoManager: UndoManager?) {
        let preview = computeTimingFixerDryRun()
        guard preview.hasChanges else { return }

        if timingFixerIsVFR && abs(preview.fpsScale - 1.0) > 0.0002 && !timingFixerVFRRescaleAcknowledged {
            timingFixerErrorMessage = "Acknowledge the Variable Frame Rate warning before applying an FPS rescale."
            return
        }

        let changedByID = Dictionary(uniqueKeysWithValues: preview.changedRows.map { ($0.id, $0) })
        var updates: [(id: UUID, startMs: Int, endMs: Int)] = []
        updates.reserveCapacity(changedByID.count)
        for state in timingFixerCues {
            if let row = changedByID[state.id] {
                updates.append((state.id, row.afterStartMs, row.afterEndMs))
            }
        }
        let actionName = abs(preview.fpsScale - 1.0) > 0.0002
            ? "Apply Global Offset & FPS Rescale"
            : "Apply Global Offset"
        commitTimingFixerBatchUpdates(updates, actionName: actionName, undoManager: undoManager)
        timingFixerGlobalOffsetMs = 0
        timingFixerFPSPreset = .none
        timingFixerCustomFPSScale = nil
        timingFixerStatusMessage = "Applied \(actionName.lowercased()) to \(updates.count) cues."
    }

    func acceptTimingFixerSuggestion(cueID: UUID, undoManager: UndoManager?) {
        guard let result = timingFixerAuditByCueID[cueID],
              result.status != .ignoredSign,
              result.hasTimingSuggestion
        else { return }
        let snapped = frameSnappedSuggestion(for: result)
        commitTimingFixerBatchUpdates(
            [(cueID, snapped.startMs, snapped.endMs)],
            actionName: "Accept Timing Suggestion",
            undoManager: undoManager
        )
        setTimingFixerPreviewSlot(.original)
    }

    /// Applies ONLY high-confidence suggestions with zero overlap or scene-cut bleed risk (`isSafeForBatchAccept`).
    func acceptAllHighConfidenceTimingFixerSuggestions(undoManager: UndoManager?) {
        let safe = timingFixerDialogueResults.filter(\.isSafeForBatchAccept)
        guard !safe.isEmpty else {
            timingFixerStatusMessage = "No safe high-confidence timing suggestions available."
            return
        }
        let updates = safe.map { result -> (id: UUID, startMs: Int, endMs: Int) in
            let snapped = frameSnappedSuggestion(for: result)
            return (result.id, snapped.startMs, snapped.endMs)
        }
        commitTimingFixerBatchUpdates(
            updates,
            actionName: "Accept High-Confidence Timing Suggestions",
            undoManager: undoManager
        )
        setTimingFixerPreviewSlot(.original)
        timingFixerStatusMessage = "Applied \(updates.count) high-confidence timing \(updates.count == 1 ? "suggestion" : "suggestions")."
    }

    func commitTimingFixerCueRange(
        cueID: UUID,
        startMs: Int,
        endMs: Int,
        undoManager: UndoManager?
    ) {
        let snappedStart = snapTimingFixerTimestamp(startMs)
        let snappedEnd = max(snappedStart + 150, snapTimingFixerTimestamp(endMs))
        commitTimingFixerBatchUpdates(
            [(cueID, snappedStart, snappedEnd)],
            actionName: "Adjust Cue Timing",
            undoManager: undoManager
        )
    }

    // MARK: - 12-12 Magnetic Timeline

    /// Dialogue lane blocks (ignored signs stay collapsed under **Ignored Signs**).
    var timingFixerMagneticCues: [MagneticTimelineCue] {
        let auditMap = timingFixerAuditByCueID
        let warningCPS = timingFixerReadingPreset.warningCPS
        return timingFixerCues.compactMap { state in
            let result = auditMap[state.id]
            guard result?.status != .ignoredSign else { return nil }
            var cue = MagneticTimelineCue(
                id: state.id, startMs: state.cue.startMs, endMs: state.cue.endMs,
                lane: state.cue.isTopZone ? .top : .bottom, label: state.cue.text
            )
            cue.isWarning = (result.map { $0.status != .good } ?? false) || cue.charactersPerSecond > warningCPS
            return cue
        }
    }

    /// Frame-snapped suggested bounds for dialogue cues overlapping `range`, drawn as lane ghosts.
    func timingFixerSuggestedGhosts(in range: ClosedRange<Int>) -> [UUID: ClosedRange<Int>] {
        var ghosts: [UUID: ClosedRange<Int>] = [:]
        for result in timingFixerAuditResults where result.status != .ignoredSign && result.hasTimingSuggestion {
            // Frame snapping moves an edge by under a frame, so a 1 s margin keeps the cheap check first.
            guard result.suggestedEndMs >= range.lowerBound - 1_000, result.suggestedStartMs <= range.upperBound + 1_000
            else { continue }
            let snapped = frameSnappedSuggestion(for: result)
            guard snapped.endMs > snapped.startMs, snapped.endMs >= range.lowerBound, snapped.startMs <= range.upperBound
            else { continue }
            ghosts[result.id] = snapped.startMs...snapped.endMs
        }
        return ghosts
    }

    var timingFixerPCMSource: AudioPCMSource {
        AudioPCMSource(
            cachedWavURL: nil,
            videoURL: timingFixerVideoURL,
            audioTrackIndex: max(0, timingFixerPlayer.selectedAudioTrackOrdinal),
            ffmpegPath: dependencies.probes[.ffmpeg]?.executablePath
        )
    }

    /// Padded Peak + RMS window for lane speech edges: ffmpeg slice, else PsychoFrame's coarse peaks.
    func loadTimingFixerDetailWindow(for viewport: WaveformViewport) async throws -> AudioWaveformDetailWindow {
        let duration = timingFixerPlayer.durationMs > 0 ? timingFixerPlayer.durationMs : nil
        if Store.isOverridden {
            let range = WaveformZoom.paddedCacheRange(for: viewport, mediaDurationMs: duration)
            return AudioWaveformDetailWindow.syntheticPreview(startMs: range.startMs, endMs: range.endMs)
        }
        let source = timingFixerPCMSource
        let window: AudioWaveformDetailWindow
        do {
            window = try await timingFixerPCMCache.window(for: viewport, source: source, mediaDurationMs: duration)
        } catch AudioWaveformExtractionError.missingFFmpeg {
            let range = WaveformZoom.paddedCacheRange(for: viewport, mediaDurationMs: duration)
            guard let coarse = timingFixerPlayer.sliceActiveAudioPeaks(
                windowStartMs: range.startMs, windowEndMs: range.endMs,
                bucketCount: max(16, (range.endMs - range.startMs) / 20)
            ) else { throw AudioWaveformExtractionError.missingFFmpeg }
            window = AudioWaveformDetailWindow(compact: coarse, mediaIdentity: source.identity)
        }
        timingFixerLastDetailWindow = window
        return window
    }

    // MARK: - 12-13 Detailed / Super Detailed Waveform

    var timingFixerMediaDurationMs: Int? {
        timingFixerPlayer.durationMs > 0 ? timingFixerPlayer.durationMs : nil
    }

    /// The last loaded window (strip or lane) when it still covers `viewport` for this media and track.
    func cachedTimingFixerDetailWindow(for viewport: WaveformViewport) -> AudioWaveformDetailWindow? {
        guard let window = timingFixerLastDetailWindow, window.covers(viewport),
              Store.isOverridden || window.mediaIdentity == timingFixerPCMSource.identity else { return nil }
        return window
    }

    func loadTimingFixerSpectrogram(for window: AudioWaveformDetailWindow) async throws -> SpectrogramFrame {
        try await timingFixerPCMCache.spectrogram(for: window)
    }

    /// Job-linked sessions read cached Stage 1.5 word timings and the job's STT lines off the main
    /// actor. Standalone scripts have no transcript, so the interval lane stays empty.
    func refreshTimingFixerWordTimings() {
        guard let jobUID = timingFixerSourceJobUID else {
            timingFixerWordTimingKey = nil
            timingFixerWordTimingTask?.cancel()
            timingFixerWordTimedSegments = []
            timingFixerIntervalReferences = []
            return
        }
        let key = "\(jobUID.uuidString)#\(cacheRevision)"
        guard timingFixerWordTimingKey != key else { return }
        timingFixerWordTimingKey = key
        timingFixerWordTimingTask?.cancel()
        let references = fetchCues(for: jobUID)
            .filter { !$0.isNoise && !$0.sttOriginal.isEmpty }
            .sorted { $0.startMs < $1.startMs }
            .map { WaveformTranscriptReference(startMs: $0.startMs, endMs: $0.endMs, japanese: $0.sttOriginal, romaji: $0.sttRomanized) }
        timingFixerIntervalReferences = references
        let cache = stageCache
        let sessionID = timingFixerSessionID
        timingFixerWordTimingTask = Task { [weak self] in
            let segments = await BackgroundIO.run { cache.loadStage15STT(jobUID: jobUID) }
            guard let self, !Task.isCancelled, self.timingFixerSessionID == sessionID,
                  self.timingFixerWordTimingKey == key else { return }
            self.timingFixerWordTimingTask = nil
            self.timingFixerWordTimedSegments = segments ?? []
        }
    }

    func timingFixerIntervalLane(for viewport: WaveformViewport, script: WaveformIntervalScript) -> WaveformTranscriptLane {
        WaveformTranscriptIntervalBuilder.build(
            wordSegments: timingFixerWordTimedSegments, references: timingFixerIntervalReferences,
            windowStartMs: viewport.startMs, windowEndMs: viewport.endMs, script: script
        )
    }

    /// Clicking a lane interval auditions exactly that span on the Timing Fixer player (no pre-roll).
    func auditionTimingFixerInterval(startMs: Int, endMs: Int) {
        guard timingFixerPlayer.loadedVideoURL != nil else { return }
        timingFixerPlayer.playRange(startMs: startMs, endMs: max(endMs, startMs + 400), preRollMs: 0, loop: false)
    }

    /// One drag (two cues for a `⇧`-chained boundary) → one frame-snapped batch and one `⌘Z` step.
    func commitTimingFixerMagneticEdits(
        _ updates: [MagneticCueUpdate],
        mode: MagneticTimelineEditMode,
        undoManager: UndoManager?
    ) {
        let snapped = updates.map { update in
            let start = snapTimingFixerTimestamp(update.startMs)
            return (id: update.id, startMs: start, endMs: max(start + 100, snapTimingFixerTimestamp(update.endMs)))
        }
        commitTimingFixerBatchUpdates(snapped, actionName: mode.title, undoManager: undoManager)
    }

    func toggleTimingFixerApproval(cueID: UUID, undoManager: UndoManager?) {
        guard let idx = timingFixerCues.firstIndex(where: { $0.id == cueID }) else { return }
        if let linkedID = timingFixerCues[idx].linkedJobCueUID {
            toggleCueTimingApproval(uid: linkedID, undoManager: undoManager)
            syncTimingFixerFromLinkedJobIfNeeded()
            return
        }
        timingFixerCues[idx].userApprovedTiming.toggle()
        let epoch = timingFixerUndoEpoch
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            guard model.timingFixerUndoEpoch == epoch else { return }
            model.toggleTimingFixerApproval(cueID: cueID, undoManager: undoManager)
        }
        undoManager?.setActionName("Approve Timing")
    }

    func toggleTimingFixerBookmark(cueID: UUID, undoManager: UndoManager?) {
        guard let idx = timingFixerCues.firstIndex(where: { $0.id == cueID }) else { return }
        if let linkedID = timingFixerCues[idx].linkedJobCueUID {
            toggleCueBookmark(uid: linkedID, undoManager: undoManager)
            syncTimingFixerFromLinkedJobIfNeeded()
            return
        }
        timingFixerCues[idx].isBookmarked.toggle()
        let epoch = timingFixerUndoEpoch
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            guard model.timingFixerUndoEpoch == epoch else { return }
            model.toggleTimingFixerBookmark(cueID: cueID, undoManager: undoManager)
        }
        undoManager?.setActionName("Bookmark Line")
    }

    private func commitTimingFixerBatchUpdates(
        _ updates: [(id: UUID, startMs: Int, endMs: Int)],
        actionName: String,
        undoManager: UndoManager?
    ) {
        guard !updates.isEmpty else { return }
        let updateMap = Dictionary(uniqueKeysWithValues: updates.map { ($0.id, ($0.startMs, $0.endMs)) })

        if timingFixerSourceJobUID != nil {
            let jobUpdates: [(uid: UUID, startMs: Int, endMs: Int)] = timingFixerCues.compactMap { state in
                guard let linkedUID = state.linkedJobCueUID,
                      let next = updateMap[state.id]
                else { return nil }
                return (linkedUID, next.0, next.1)
            }
            if !jobUpdates.isEmpty {
                applyBatchCueTimings(jobUpdates, actionName: actionName, undoManager: undoManager)
                syncTimingFixerFromLinkedJobIfNeeded()
                return
            }
        }

        let snapshot = timingFixerCues
        var didMutate = false
        for idx in timingFixerCues.indices {
            guard let next = updateMap[timingFixerCues[idx].id] else { continue }
            let clampedStart = max(0, min(359_999_999, next.0))
            let clampedEnd = max(clampedStart + 100, min(360_000_000, next.1))
            if timingFixerCues[idx].cue.startMs != clampedStart || timingFixerCues[idx].cue.endMs != clampedEnd {
                timingFixerCues[idx].cue.startMs = clampedStart
                timingFixerCues[idx].cue.endMs = clampedEnd
                timingFixerCues[idx].userModifiedTiming = true
                didMutate = true
            }
        }
        guard didMutate else { return }

        registerTimingFixerSnapshotUndo(snapshot, actionName: actionName, undoManager: undoManager)
        runTimingFixerAudit()
        refreshTimingFixerLiveSubtitles()
    }

    private func registerTimingFixerSnapshotUndo(
        _ snapshot: [TimingFixerCueState],
        actionName: String,
        undoManager: UndoManager?
    ) {
        let epoch = timingFixerUndoEpoch
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            guard model.timingFixerUndoEpoch == epoch else { return }
            let redoSnapshot = model.timingFixerCues
            model.timingFixerCues = snapshot
            model.runTimingFixerAudit()
            model.refreshTimingFixerLiveSubtitles()
            model.registerTimingFixerSnapshotUndo(redoSnapshot, actionName: actionName, undoManager: undoManager)
        }
        undoManager?.setActionName(actionName)
    }

    // MARK: - Non-Destructive Subtitle Export

    func exportTimingFixerSubtitles(asASS: Bool) {
        guard !timingFixerCues.isEmpty else { return }
        let panel = NSSavePanel()
        let ext = asASS ? "ass" : "srt"
        let baseName: String
        if let url = timingFixerSubtitleURL {
            baseName = url.deletingPathExtension().lastPathComponent + ".timed"
            panel.directoryURL = url.deletingLastPathComponent()
        } else {
            let cleaned = timingFixerSourceLabel.replacingOccurrences(of: " (Job)", with: "")
            baseName = (cleaned.isEmpty ? "subtitles" : cleaned) + ".timed"
        }
        panel.title = "Export Fixed Subtitles (.\(ext))"
        panel.nameFieldStringValue = "\(baseName).\(ext)"
        panel.allowedContentTypes = [UTType(filenameExtension: ext) ?? .plainText]

        guard panel.runModal() == .OK, let dest = panel.url else { return }

        let exportables = makeTimingFixerExportableCues(applySuggestions: false, auditMap: timingFixerAuditByCueID)
        let width = max(320, timingFixerVideoInfo?.width ?? 1920)
        let height = max(240, timingFixerVideoInfo?.height ?? 1080)
        let preset = resolvedTimingFixerPreset()
        let options = Self.makeTimingFixerExportOptions(
            asASS: asASS,
            videoWidth: width,
            videoHeight: height,
            title: timingFixerSourceLabel.isEmpty ? "Timing Fixer Export" : timingFixerSourceLabel,
            preset: preset
        )

        exportInBackground("Export Fixed Subtitles", page: .timingFixer) {
            let rendered = asASS
                ? ASSExporter.render(exportables, options: options)
                : SRTExporter.render(exportables)
            try Task.checkCancellation()
            try rendered.write(to: dest, atomically: true, encoding: .utf8)
        } completed: { [weak self] outcome in
            switch outcome {
            case .success:
                self?.timingFixerStatusMessage = "Exported \(exportables.count) cues to \(dest.lastPathComponent)."
                self?.timingFixerErrorMessage = nil
            case .failure(let error):
                self?.timingFixerErrorMessage = "Could not export subtitles: \(error.localizedDescription)"
            }
        }
    }

    static func makeTimingFixerExportOptions(
        asASS: Bool,
        videoWidth: Int,
        videoHeight: Int,
        title: String,
        preset: ShowPreset?
    ) -> SubtitleExportOptions {
        SubtitleExportOptions(
            exportSRT: !asASS,
            exportASS: asASS,
            exportReleaseNotes: false,
            videoWidth: videoWidth,
            videoHeight: videoHeight,
            title: title,
            presetName: preset?.name ?? "Default",
            sourceLanguage: preset?.sourceLanguage ?? "jpn",
            assStyle: preset?.assStyleOptions ?? .default,
            assStyleProfile: preset?.assStyleProfile,
            staffCredits: preset.flatMap { $0.staffCredits.isEmpty ? nil : $0.staffCredits }
        )
    }

    // MARK: - Internal Helpers

    private func resolvedTimingFixerPreset() -> ShowPreset? {
        let presets = fetchPresets()
        if let uid = selectedPresetUID, let match = presets.first(where: { $0.uid == uid }) {
            return match
        }
        return presets.first
    }

    private func makeTimingFixerExportableCues(
        applySuggestions: Bool,
        auditMap: [UUID: TimingAuditResult]
    ) -> [ExportableSubtitleCue] {
        timingFixerCues.enumerated().map { offset, state in
            let audit = auditMap[state.id]
            let isSign = audit?.status == .ignoredSign
            let startMs: Int
            let endMs: Int
            if applySuggestions, let audit, !isSign, audit.hasTimingSuggestion {
                let snapped = frameSnappedSuggestion(for: audit)
                startMs = snapped.startMs
                endMs = snapped.endMs
            } else {
                startMs = state.cue.startMs
                endMs = max(state.cue.startMs + 100, state.cue.endMs)
            }
            let warningReason = (!isSign && audit?.status == .poor) ? audit?.issues.first : nil
            return ExportableSubtitleCue(
                index: offset + 1,
                startMs: startMs,
                endMs: endMs,
                zone: state.cue.isTopZone ? .top : .bottom,
                text: state.cue.text,
                isItalic: state.cue.isItalic,
                isTypeset: isSign,
                typesetCategory: isSign ? (state.cue.styleName ?? "Sign") : "",
                hasLowTimingConfidence: !isSign && audit?.status == .poor,
                timingWarningReason: warningReason,
                userModifiedTiming: state.userModifiedTiming,
                userApprovedTiming: state.userApprovedTiming,
                speakerName: state.cue.actorName
            )
        }
    }

    // MARK: - Centralized Smart Drag-and-Drop Router

    /// Classifies dropped URLs off the main actor via `SmartDropRouter` (including non-recursive
    /// folder expansion capped at 64 supported files) and routes cleanly across workspaces.
    @discardableResult
    func handleSmartDrop(
        urls: [URL],
        from currentPage: SidebarItem? = nil,
        undoManager: UndoManager? = nil
    ) -> Bool {
        let fileURLs = urls.filter(\.isFileURL)
        guard !fileURLs.isEmpty else { return false }

        smartDropTask?.cancel()
        smartDropTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let classification = await BackgroundIO.run {
                SmartDropRouter.classify(urls: fileURLs)
            }
            guard !Task.isCancelled, let classification else { return }

            switch classification.destination {
            case let .subCompare(subtitleURLs, companionVideoURL, truncatedCount):
                self.sidebar = .subCompare
                let canAppendIntoCurrent = currentPage == .subCompare
                    && !self.subCompareTracks.isEmpty
                    && self.subCompareTracks.count + subtitleURLs.count <= 4
                if !canAppendIntoCurrent && !self.subCompareTracks.isEmpty {
                    self.newSubCompareSession()
                }
                for subURL in subtitleURLs {
                    _ = self.addSubCompareTrack(from: subURL)
                }
                if let companionVideoURL {
                    self.attachVideoToSubCompare(url: companionVideoURL)
                }
                if truncatedCount > 0 {
                    self.subCompareStatusMessage = "Loaded first 4 subtitle tracks (\(truncatedCount) additional file\(truncatedCount == 1 ? "" : "s") skipped)."
                }

            case let .timingFixer(videoURL, subtitleURL):
                // Preserve single-track drag-add behavior when already inside Sub Compare with no paired video.
                if currentPage == .subCompare, videoURL == nil, self.subCompareTracks.count < 4 {
                    _ = self.addSubCompareTrack(from: subtitleURL)
                    return
                }
                // 21l (S-176): scope single-subtitle drop import strictly to Sub Review so Timing Fixer drops keep working everywhere else.
                if currentPage == .sttCompare {
                    _ = self.beginSubtitleImport(
                        subtitleURL: subtitleURL,
                        companionVideoURL: videoURL,
                        undoManager: undoManager
                    )
                    return
                }
                self.sidebar = .timingFixer
                self.loadTimingFixerSession(subtitleURL: subtitleURL, videoURL: videoURL)

            case let .bitmapSubs(bitmapURLs):
                self.sidebar = .bitmapSubs
                _ = await self.importBitmapSources(urls: bitmapURLs, undoManager: undoManager)

            case let .bdmvDisc(rootURL, selectedPlaylistID):
                self.openBDMVPlaylistPicker(url: rootURL, initialPlaylistID: selectedPlaylistID)

            case let .captureQueue(videoURLs, batchFolderURL):
                // Respect active-page context for single-video drops into companion preview workspaces.
                if videoURLs.count == 1, batchFolderURL == nil, let singleVideo = videoURLs.first {
                    if currentPage == .subCompare {
                        self.attachVideoToSubCompare(url: singleVideo)
                        return
                    }
                    if currentPage == .timingFixer {
                        self.attachVideoToTimingFixer(url: singleVideo)
                        return
                    }
                    if currentPage == .bitmapSubs {
                        _ = await self.importBitmapSources(urls: [singleVideo], undoManager: undoManager)
                        return
                    }
                    if currentPage == .sttCompare,
                       let openJob = self.openSubReviewEpisode(),
                       !openJob.hasAudioMedia,
                       !openJob.isOfflineSample
                    {
                        _ = await self.attachVideoToImportedEpisode(
                            url: singleVideo,
                            jobUID: openJob.uid,
                            undoManager: undoManager
                        )
                        return
                    }
                }
                self.sidebar = .captureQueue
                if let batchFolderURL {
                    self.pendingFolderInitialScan = nil
                    self.pendingFolderImportURL = batchFolderURL
                    self.offerSeriesSetup(for: [batchFolderURL], isFolder: true)
                    return
                }
                let items = await AppModel.scanImportURLs(videoURLs, queued: self.existingQueuedPaths())
                guard !Task.isCancelled else { return }
                let newItems = items.filter { !$0.isAlreadyQueued }
                if !newItems.isEmpty {
                    _ = await self.enqueueBatchItems(newItems, undoManager: undoManager)
                } else {
                    _ = await self.importVideos(urls: videoURLs, undoManager: undoManager)
                }
                self.offerSeriesSetup(for: videoURLs)
            }
        }
        return true
    }
}
