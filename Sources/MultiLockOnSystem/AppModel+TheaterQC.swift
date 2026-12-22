import AppKit
import Foundation
import MultiLockOnSystemKit
import Observation
import PsychoFrame
import SwiftData

// MARK: - 12-15a Distraction-Free Theater QC Review Mode

/// What Theater QC plays: one extraction job's episode, or the open Sub Compare session.
enum TheaterQCScope: Hashable, Sendable {
    case job(UUID)
    case subCompareSession(UUID)

    var jobUID: UUID? {
        if case .job(let uid) = self { return uid }
        return nil
    }

    var isJob: Bool { jobUID != nil }

    var episodeID: UUID {
        switch self {
        case .job(let id), .subCompareSession(let id): id
        }
    }

    /// Where **Jump to Edit** lands.
    var editWorkspace: SidebarItem {
        isJob ? .flaggedReview : .subCompare
    }
}

/// Mirror for `View > Theater QC Mode…` (⌃⌘T). SwiftUI `Commands` do not reliably observe `@Observable`.
@MainActor
final class TheaterQCMenuState: ObservableObject {
    static let shared = TheaterQCMenuState()

    @Published private(set) var canOpen = false

    func update(canOpen: Bool) {
        if self.canOpen != canOpen { self.canOpen = canOpen }
    }
}

/// The note being written in the floating composer. Saving turns it into a `TheaterQCNote`.
struct TheaterQCDraft: Equatable {
    enum FrameState: Equatable {
        case capturing
        case ready
        case unavailable
    }

    let noteID: UUID
    let timestampMs: Int
    let cueID: UUID?
    let cueText: String
    let trackLabel: String
    var category: TheaterQCCategory = .other
    var note = ""
    /// Job cues only: also add a `Theater QC` flag so the cue appears in Flagged Review.
    var flagForReview: Bool
    var frameRelativePath: String?
    var frameState: FrameState = .capturing
}

/// Live state for one Theater QC presentation. Notes mirror `theater_qc_notes.json`.
@Observable
final class TheaterQCSession {
    let scope: TheaterQCScope
    let title: String
    let mediaURL: URL
    let store: TheaterQCNoteStore

    var slots: TheaterTrackSlotPair?
    var isPreparingSlots = true
    var slotsInstalled = false
    var activePosition: TheaterSlotPosition = .a
    var subtitlesVisible = true
    /// 17b: letterbox bands for burned-in video, full-frame overlay for everything else.
    var layout: TheaterQCSubtitleLayout = .overlay
    /// Cues under the playhead in the active slot. The scrubber's clock tick writes it only on change.
    var visibleCues: [TheaterQCCueSpan] = []
    var inlineEdit: TheaterQCInlineEdit?
    /// The text-locked cue the last click was refused for.
    var refusedLockedCueID: UUID?
    /// The rules that split one stored line into `eng` and `enm`, for mapping an `eng` edit back.
    @ObservationIgnored var honorifics = HonorificsExportEngine()
    /// The main window's undo manager, set by the view that presents this session.
    @ObservationIgnored weak var undoManager: UndoManager?
    var statusMessage: String?
    var mediaMissing = false
    /// Set once this session's `openVideo` runs, so a previous session's still-loaded player state
    /// (teardown pending) never receives this session's scripts.
    var playerOpened = false

    var notes: [TheaterQCNote] = []
    var notesLoaded = false
    var draft: TheaterQCDraft?
    var showsDrawer = false
    var transientPill: String?

    // 12-20a-2 5-mode range review playlist & persisted viewing progress
    var reviewMode: TheaterQCReviewMode = .entireEpisode
    var reviewPlaylist: TheaterQCReviewPlaylist = TheaterQCReviewPlaylist(mode: .entireEpisode, ranges: [])
    var activeRangeIndex: Int? = nil
    var baselineCues: [CheckpointCueSnapshot]? = nil
    var baselineStyleProfile: ShowPresetASSStyleProfile? = nil
    var baselineLabel: String? = nil
    var baselineLoaded = false
    var viewingProgress: TheaterQCViewingProgress = TheaterQCViewingProgress()
    var viewingProgressLoaded = false
    @ObservationIgnored var lastPlaybackTickMs: Int? = nil
    @ObservationIgnored var lastProgressPersistedAtMs: Int64 = 0
    @ObservationIgnored var lastAutoAdvanceTargetMs: Int? = nil

    // 12-21b Theater QC QoL: Loop Current Cue & Side-by-Side Frame Compare
    var loopedCueRange: ClosedRange<Int>? = nil
    var isSideBySideCompareEnabled: Bool = false
    var sideBySideReferenceImage: CGImage? = nil
    var sideBySideReferenceLabel: String = "Reference Frame"
    var isCapturingSideBySideFrame: Bool = false

    /// 17d: OP and ED ranges with only one end set so far. Complete ones live in the season's Show Preset.
    var songDrafts: [OPEDKind: SeasonSongRangeDraft] = [:]

    @ObservationIgnored var fontFiles: [URL] = []
    /// The picture as drawn, without its black borders, in points. Snapshots check that it grows without the bars.
    @ObservationIgnored var renderedVideoSize: CGSize = .zero
    /// Where the title starts in its window. Snapshots check that it clears the window's buttons.
    @ObservationIgnored var titleLeading: CGFloat?

    init(scope: TheaterQCScope, title: String, mediaURL: URL, store: TheaterQCNoteStore) {
        self.scope = scope
        self.title = title
        self.mediaURL = mediaURL
        self.store = store
    }

    var activeSlot: TheaterTrackSlot? { slots?.slot(activePosition) }
    var canFlip: Bool { slotsInstalled && slots?.hasSlotB == true }
    /// A QC note or a cue is being written, so transport and single-key shortcuts wait.
    var isComposing: Bool { draft != nil || inlineEdit != nil }
    /// Frame Compare needs subtitles on the picture, so bands step aside while it is on.
    var showsBands: Bool { layout == .bands && !isSideBySideCompareEnabled }
}

extension AppModel {
    nonisolated static let theaterQCFrameMaxWidth = 1_280
    static let theaterQCPreRollMs = 1_500
    static let theaterQCPillDwell: Duration = .milliseconds(1_600)
    static let theaterQCJumpMs = 5_000
    static let theaterQCIncludeNotesKey = "theaterQC.includeInReleaseNotes"

    // MARK: Availability

    /// Resolves the `MediaSource` Theater QC should play (supports local files and decrypted `.bdmvPlaylist`).
    func theaterQCMediaSource(for scope: TheaterQCScope) -> MediaSource? {
        switch scope {
        case .job(let uid):
            guard let job = fetchJob(uid: uid) else { return nil }
            if let desc = job.mediaSourceDescriptor,
               case let .bdmvPlaylist(rootPath, playlistID, angle, _) = desc.kind
            {
                return .bdmvPlaylist(folderURL: URL(fileURLWithPath: rootPath), playlistID: playlistID, angle: angle)
            }
            return Self.theaterQCPlayableURL(path: job.effectiveMediaPath, kind: job.inputSourceKind).map(MediaSource.file)
        case .subCompareSession(let id):
            guard id == subCompareSessionID, !subCompareRows.isEmpty else { return nil }
            if let desc = subCompareMediaSourceDescriptor,
               case let .bdmvPlaylist(rootPath, playlistID, angle, _) = desc.kind
            {
                return .bdmvPlaylist(folderURL: URL(fileURLWithPath: rootPath), playlistID: playlistID, angle: angle)
            }
            return subCompareVideoURL.map(MediaSource.file)
        }
    }

    /// The video Theater QC would play, or nil when the scope has nothing playable.
    func theaterQCMediaURL(for scope: TheaterQCScope) -> URL? {
        switch scope {
        case .job(let uid):
            guard let job = fetchJob(uid: uid) else { return nil }
            if let desc = job.mediaSourceDescriptor, case .bdmvPlaylist(let rootPath, _, _, _) = desc.kind {
                return URL(fileURLWithPath: rootPath)
            }
            return Self.theaterQCPlayableURL(path: job.effectiveMediaPath, kind: job.inputSourceKind)
        case .subCompareSession(let id):
            guard id == subCompareSessionID, !subCompareRows.isEmpty else { return nil }
            if let desc = subCompareMediaSourceDescriptor, case .bdmvPlaylist(let rootPath, _, _, _) = desc.kind {
                return URL(fileURLWithPath: rootPath)
            }
            return subCompareVideoURL
        }
    }

    /// DVD `VIDEO_TS` folders and Blu-ray playlists can't be opened by the embedded player.
    nonisolated static func theaterQCPlayableURL(path: String, kind: InputSourceKind) -> URL? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard kind != .dvdVideoTS, !trimmed.isEmpty else { return nil }
        let url = URL(fileURLWithPath: trimmed)
        guard url.pathExtension.lowercased() != "mpls", url.lastPathComponent.lowercased() != "bdmv" else { return nil }
        return url
    }

    /// ⌃⌘T target: the Sub Compare session on that page, otherwise the job Export would use.
    var defaultTheaterQCScope: TheaterQCScope? {
        if sidebar == .subCompare {
            let session = TheaterQCScope.subCompareSession(subCompareSessionID)
            if theaterQCMediaURL(for: session) != nil { return session }
        }
        guard hasExportableJob, let job = activeExportJob(),
              Self.theaterQCPlayableURL(path: job.effectiveMediaPath, kind: job.inputSourceKind) != nil
        else { return nil }
        return .job(job.uid)
    }

    func canOpenTheaterQC(_ scope: TheaterQCScope?) -> Bool {
        guard theaterQC == nil, let scope else { return false }
        return theaterQCMediaURL(for: scope) != nil
    }

    func theaterQCStore(for scope: TheaterQCScope) -> TheaterQCNoteStore {
        switch scope {
        case .job(let id), .subCompareSession(let id): projectStorage.project(id).theaterQC
        }
    }

    // MARK: Open & Close

    func openTheaterQC(scope requested: TheaterQCScope? = nil) {
        guard theaterQC == nil, let scope = requested ?? defaultTheaterQCScope,
              let url = theaterQCMediaURL(for: scope) else { return }
        flushPendingCueEdits()

        // Only one player makes sound at a time.
        audioClipPlayer.stop()
        _ = subCompareSection.stop(audioPlaying: false, videoPlaying: false)
        for player in playbackControllers where player !== theaterQCPlayer && player.isPlaying {
            player.pause()
        }

        let title: String
        let initialSeekMs: Int?
        switch scope {
        case .job(let uid):
            title = fetchJob(uid: uid)?.title ?? url.deletingPathExtension().lastPathComponent
            initialSeekMs = selectedCueUID.flatMap { fetchCue(uid: $0) }
                .flatMap { $0.jobUID == uid ? $0.startMs : nil }
        case .subCompareSession:
            title = subCompareSessionTitle
            initialSeekMs = subCompareSelectedRowID.flatMap { id in
                subCompareRows.first { $0.id == id }?.masterStartMs
            }
        }
        let session = TheaterQCSession(scope: scope, title: title, mediaURL: url, store: theaterQCStore(for: scope))
        session.layout = theaterQCDefaultLayout(for: scope)
        theaterQC = session

        let mediaSource = theaterQCMediaSource(for: scope) ?? .file(url)
        let isAvailable: Bool = switch mediaSource {
        case .bdmvPlaylist(let folderURL, _, _):
            BDMVLocationDetector.detect(folderURL) != nil
        case .file(let fileURL):
            FileManager.default.fileExists(atPath: fileURL.path)
        case .dvdTitle:
            false
        }
        if isAvailable {
            let fonts = theaterQCFontDirectories(scope: scope, mediaURL: url)
            let seek = initialSeekMs.map { max(0, $0 - Self.theaterQCPreRollMs) }
            let pendingTeardown = theaterQCTeardownTask
            theaterQCOpenTask = Task { [weak self, weak session] in
                // A quick close → reopen must not let the previous teardown cancel this load.
                await pendingTeardown?.value
                guard !Task.isCancelled, let self, let session, self.theaterQC === session else { return }
                self.theaterQCPlayer.openVideo(source: mediaSource, initialSeekMs: seek, projectFontDirectories: fonts)
                session.playerOpened = true
            }
        } else {
            session.mediaMissing = true
            session.statusMessage = "The video file isn’t available. Reconnect its drive or relink the episode."
        }
        loadTheaterQCNotes(session)
        loadTheaterQCViewingProgress(session)
        loadTheaterQCBaseline(session)
        prepareTheaterQCSlots(session)
    }

    /// Dismisses Theater QC and releases its decoder. Safe to call more than once.
    func closeTheaterQC() {
        guard let session = theaterQC else { return }
        if session.inlineEdit != nil { commitTheaterQCInlineEdit() }
        persistTheaterQCViewingProgressNow(for: session)
        if let draft = session.draft { discardTheaterQCDraft(draft, store: session.store) }
        session.draft = nil
        theaterGameController.stop()
        theaterQCOpenTask?.cancel()
        theaterQCSlotTask?.cancel()
        theaterQCNotesTask?.cancel()
        theaterQCPillTask?.cancel()
        theaterQCSubtitleTask?.cancel()
        theaterQCProgressTask?.cancel()
        theaterQCBaselineTask?.cancel()
        theaterQC = nil
        // Without a session the pop-out monitor has nothing to show.
        if popOutMonitorMode == .theaterQC { popOutMonitorMode = nil }
        let player = theaterQCPlayer
        let previous = theaterQCTeardownTask
        theaterQCTeardownTask = Task {
            await previous?.value
            await player.teardown()
        }
    }

    /// Termination path: cancel slot preparation and any frame grab still running.
    func cancelTheaterQCBackgroundWork() {
        theaterGameController.stop()
        if let session = theaterQC {
            persistTheaterQCViewingProgressNow(for: session)
        }
        theaterQCOpenTask?.cancel()
        theaterQCSlotTask?.cancel()
        theaterQCNotesTask?.cancel()
        theaterQCPillTask?.cancel()
        theaterQCSubtitleTask?.cancel()
        theaterQCProgressTask?.cancel()
        theaterQCBaselineTask?.cancel()
        for task in theaterQCFrameTasks.values { task.cancel() }
        theaterQCFrameTasks.removeAll()
    }

    private func theaterQCFontDirectories(scope: TheaterQCScope, mediaURL: URL) -> [URL] {
        var directories = [mediaURL.deletingLastPathComponent()]
        let preset: ShowPreset?
        switch scope {
        case .job(let uid):
            let job = fetchJob(uid: uid)
            preset = job.flatMap { resolvedPreset(for: $0) }
            if let source = job?.sourcePath, !source.isEmpty {
                directories.append(URL(fileURLWithPath: source).deletingLastPathComponent())
            }
        case .subCompareSession:
            preset = resolvedSubComparePreset()
            for path in subCompareTracks.compactMap(\.sourcePath) where !path.isEmpty {
                directories.append(URL(fileURLWithPath: path).deletingLastPathComponent())
            }
        }
        let parents = directories
        for parent in parents {
            for name in ["fonts", "Fonts", "attachments"] {
                directories.append(parent.appending(path: name, directoryHint: .isDirectory))
            }
        }
        for template in [preset?.openingTemplateASSPath, preset?.endingTemplateASSPath].compactMap({ $0 }) where !template.isEmpty {
            directories.append(URL(fileURLWithPath: template).deletingLastPathComponent())
        }
        var seen = Set<String>()
        return directories.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    // MARK: Notes Persistence

    /// Runs on the serial cache-file queue, so a load sees every write queued before it.
    private func loadTheaterQCNotes(_ session: TheaterQCSession) {
        let store = session.store
        let queue = cacheFiles
        theaterQCNotesTask?.cancel()
        theaterQCNotesTask = Task { [weak self, weak session] in
            let result: Result<[TheaterQCNote], any Error> = await withCheckedContinuation { continuation in
                queue.async { continuation.resume(returning: Result { try store.load() }) }
            }
            guard !Task.isCancelled, let self, let session, self.theaterQC === session else { return }
            switch result {
            case .success(let notes):
                session.notes = notes
            case .failure(let error):
                session.statusMessage = "Couldn’t read saved QC notes: \(error.localizedDescription)"
            }
            session.notesLoaded = true
            self.rebuildTheaterQCPlaylist(for: session)
        }
    }

    // MARK: 12-20a-2 5-Mode Range Playlist & Persisted Viewing Progress

    private func loadTheaterQCViewingProgress(_ session: TheaterQCSession) {
        let store = session.store
        let queue = cacheFiles
        theaterQCProgressTask?.cancel()
        theaterQCProgressTask = Task { [weak self, weak session] in
            let loaded: TheaterQCViewingProgress? = await withCheckedContinuation { continuation in
                queue.async { continuation.resume(returning: (try? store.loadViewingProgress()) ?? nil) }
            }
            guard !Task.isCancelled, let self, let session, self.theaterQC === session else { return }
            if let loaded {
                session.viewingProgress = loaded
            }
            session.viewingProgressLoaded = true
        }
    }

    /// Loads the latest Verified MKV / effective export baseline, falling back to the newest saved checkpoint.
    private func loadTheaterQCBaseline(_ session: TheaterQCSession) {
        let projectID: UUID = switch session.scope {
        case .job(let id), .subCompareSession(let id): id
        }
        let root = presetAssetsRootDirectory
        theaterQCBaselineTask?.cancel()
        theaterQCBaselineTask = Task { [weak self, weak session] in
            let loaded: (cues: [CheckpointCueSnapshot], style: ShowPresetASSStyleProfile?, label: String)? =
                await BackgroundIO.run {
                    let project = ProjectStorageLayout(baseURL: root).project(projectID)
                    if let records = try? project.exportHistory.list(),
                       let effective = EpisodeExportRecordStore.resolveEffectiveRecord(from: records),
                       !effective.cuesSnapshot.isEmpty
                    {
                        let tag = effective.verificationStatus.isVerified
                            ? "Last Verified Master"
                            : "Last Export"
                        return (effective.cuesSnapshot, effective.assStyleProfile, tag)
                    }
                    if let newest = (try? project.checkpoints.list())?.first,
                       let cp = try? project.checkpoints.load(id: newest.id)
                    {
                        return (cp.cues, cp.assStyleProfile, cp.name)
                    }
                    return nil
                }
            guard !Task.isCancelled, let self, let session, self.theaterQC === session else { return }
            session.baselineCues = loaded?.cues
            session.baselineStyleProfile = loaded?.style
            session.baselineLabel = loaded?.label
            session.baselineLoaded = true
            self.rebuildTheaterQCPlaylist(for: session)
        }
    }

    func rebuildTheaterQCPlaylist(for session: TheaterQCSession) {
        let currentCues: [CheckpointCueSnapshot]
        let currentStyle: ShowPresetASSStyleProfile?
        let flaggedIDs: Set<UUID>
        let fallbackDurationMs: Int

        switch session.scope {
        case .job(let uid):
            let cues = fetchCues(for: uid).sorted { $0.index < $1.index }
            currentCues = cues.map(CheckpointCueSnapshot.init(record:))
            flaggedIDs = Set(cues.filter(\.isFlagged).map(\.uid))
            let job = fetchJob(uid: uid)
            currentStyle = job.flatMap { resolvedPreset(for: $0) }?.assStyleProfile
            fallbackDurationMs = max(0, Int(((job?.durationSeconds ?? 0) * 1_000).rounded()))
        case .subCompareSession:
            currentCues = subCompareRows.map(CheckpointCueSnapshot.init(row:))
            flaggedIDs = Set(subCompareRows.filter { $0.status == .majorDiff || $0.needsRealignmentReview }.map(\.id))
            currentStyle = resolvedSubComparePreset()?.assStyleProfile
            fallbackDurationMs = 0
        }

        let durationMs = theaterQCPlayer.durationMs > 0 ? theaterQCPlayer.durationMs : fallbackDurationMs
        let input = TheaterQCReviewPlaylistInput(
            mode: session.reviewMode,
            currentCues: currentCues,
            baselineCues: session.baselineCues,
            baselineStyleProfile: session.baselineStyleProfile,
            currentStyleProfile: currentStyle,
            baselineLabel: session.baselineLabel,
            openNotes: session.notes.filter { !$0.isResolved },
            flaggedCueIDs: flaggedIDs,
            videoDurationMs: durationMs
        )
        let playlist = TheaterQCReviewPlaylistBuilder.build(input)
        session.reviewPlaylist = playlist
        let currentMs = theaterQCPlayer.currentPlayheadMs()
        session.activeRangeIndex = playlist.rangeIndex(atMs: currentMs) ?? (playlist.ranges.isEmpty ? nil : 0)
    }

    func setTheaterQCReviewMode(_ mode: TheaterQCReviewMode) {
        guard let session = theaterQC else { return }
        session.reviewMode = mode
        session.lastAutoAdvanceTargetMs = nil
        rebuildTheaterQCPlaylist(for: session)
        if mode != .entireEpisode, let first = session.reviewPlaylist.ranges.first, theaterQCPlayer.isFileLoaded {
            session.activeRangeIndex = 0
            theaterQCPlayer.seek(toMs: first.startMs, exact: true)
            showTheaterQCPill("\(mode.title) · \(session.reviewPlaylist.summaryText)")
        } else if mode != .entireEpisode, session.reviewPlaylist.ranges.isEmpty {
            let reason = (mode.requiresBaseline && session.baselineCues == nil)
                ? "No saved export or checkpoint baseline yet."
                : "No matching ranges for \(mode.title)."
            showTheaterQCPill(reason)
        } else {
            showTheaterQCPill(mode.title)
        }
    }

    func stepTheaterQCRange(delta: Int) {
        guard let session = theaterQC, !session.reviewPlaylist.ranges.isEmpty, theaterQCPlayer.isFileLoaded else { return }
        let ranges = session.reviewPlaylist.ranges
        let currentMs = theaterQCPlayer.currentPlayheadMs()
        let nextRange: TheaterPlaybackRange?
        if delta > 0 {
            nextRange = session.reviewPlaylist.nextRange(afterMs: currentMs) ?? ranges.first
        } else {
            nextRange = session.reviewPlaylist.previousRange(beforeMs: currentMs) ?? ranges.last
        }
        guard let target = nextRange, let idx = ranges.firstIndex(of: target) else { return }
        session.activeRangeIndex = idx
        session.lastAutoAdvanceTargetMs = nil
        theaterQCPlayer.seek(toMs: target.startMs, exact: true)
        showTheaterQCPill("Range \(idx + 1) of \(ranges.count)")
    }

    func resumeTheaterQCFromSavedPosition() {
        guard let session = theaterQC, theaterQCPlayer.isFileLoaded else { return }
        let pos = session.viewingProgress.lastPositionMs
        guard pos > 0 else { return }
        theaterQCPlayer.seek(toMs: pos, exact: true)
        showTheaterQCPill("Resumed at \(SeasonTranslationMemoryEngine.formatCompactTimestamp(pos))")
    }

    func toggleTheaterQCFullViewingCompleted() {
        guard let session = theaterQC else { return }
        var progress = session.viewingProgress
        progress.explicitlyMarkedComplete.toggle()
        progress.lastReviewedAtMs = EpisodeCheckpoint.milliseconds(since1970: .now)
        session.viewingProgress = progress
        persistTheaterQCViewingProgressNow(for: session)
        showTheaterQCPill(
            progress.hasCompletedFullViewing
                ? "Marked Full Viewing Completed"
                : "Unmarked Full Viewing"
        )
    }

    /// Called by the leaf `TheaterQCScrubber` clock observer: updates viewing coverage and
    /// automatically advances across review ranges in filtered modes.
    func handleTheaterQCPlaybackTick(currentMs: Int, isPlaying: Bool) {
        guard let session = theaterQC, session.playerOpened, theaterQCPlayer.isFileLoaded else { return }
        updateTheaterQCVisibleCues(atMs: currentMs)
        let durationMs = theaterQCPlayer.durationMs
        let nowMs = EpisodeCheckpoint.milliseconds(since1970: .now)

        // 1. Track viewing coverage while playing forward continuously.
        if let prev = session.lastPlaybackTickMs, isPlaying {
            let delta = currentMs - prev
            if delta > 0 && delta <= 2_500 {
                session.viewingProgress.recordPlayback(
                    from: prev,
                    to: currentMs,
                    videoDurationMs: durationMs,
                    nowMs: nowMs
                )
            } else {
                session.viewingProgress.lastPositionMs = max(0, currentMs)
                if durationMs > 0 { session.viewingProgress.videoDurationMs = durationMs }
            }
        } else if currentMs > 0 {
            session.viewingProgress.lastPositionMs = currentMs
            if durationMs > 0 { session.viewingProgress.videoDurationMs = durationMs }
        }
        session.lastPlaybackTickMs = currentMs

        if nowMs - session.lastProgressPersistedAtMs >= 5_000 {
            persistTheaterQCViewingProgressNow(for: session)
        }

        // 1b. Loop Current Cue guard (keeps loop active cleanly even when ticking manually).
        if let loop = session.loopedCueRange, isPlaying, currentMs >= loop.upperBound {
            theaterQCPlayer.seek(toMs: loop.lowerBound, exact: true)
            return
        }

        // 2. Filtered range playlist auto-advance.
        guard session.reviewMode != .entireEpisode else { return }
        let ranges = session.reviewPlaylist.ranges
        guard !ranges.isEmpty else { return }

        if let activeIdx = session.reviewPlaylist.rangeIndex(atMs: currentMs) {
            session.activeRangeIndex = activeIdx
            session.lastAutoAdvanceTargetMs = nil
            return
        }

        guard isPlaying else { return }
        if let currentIdx = session.activeRangeIndex, currentIdx < ranges.count {
            let currentRange = ranges[currentIdx]
            if currentMs > currentRange.endMs {
                let nextIdx = currentIdx + 1
                if nextIdx < ranges.count {
                    let target = ranges[nextIdx].startMs
                    if session.lastAutoAdvanceTargetMs != target {
                        session.lastAutoAdvanceTargetMs = target
                        session.activeRangeIndex = nextIdx
                        theaterQCPlayer.seek(toMs: target, exact: true)
                        showTheaterQCPill("Range \(nextIdx + 1) of \(ranges.count)")
                    }
                } else {
                    theaterQCPlayer.pause()
                    persistTheaterQCViewingProgressNow(for: session)
                    showTheaterQCPill("Finished \(ranges.count) \(ranges.count == 1 ? "range" : "ranges")")
                }
            }
        }
    }

    private func persistTheaterQCViewingProgressNow(for session: TheaterQCSession) {
        guard session.viewingProgressLoaded else { return }
        let progress = session.viewingProgress
        guard progress.lastPositionMs > 0 || !progress.watchedSegments.isEmpty || progress.explicitlyMarkedComplete else {
            return
        }
        session.lastProgressPersistedAtMs = EpisodeCheckpoint.milliseconds(since1970: .now)
        enqueueTheaterQCStoreWork(session.store) { try $0.saveViewingProgress(progress) }
        theaterQCViewingRevision &+= 1
    }

    /// Mirrors `enqueueCacheWrite`: serial and off the main actor, synchronous for isolated test stores.
    private func enqueueTheaterQCStoreWork(
        _ store: TheaterQCNoteStore,
        _ work: @escaping @Sendable (TheaterQCNoteStore) throws -> Void
    ) {
        let operation: @Sendable () -> Void = { [weak self] in
            do {
                try work(store)
            } catch {
                let message = error.localizedDescription
                Task { @MainActor in
                    self?.theaterQC?.statusMessage = "Couldn’t save QC notes: \(message)"
                }
            }
        }
        if Store.isOverridden { operation() } else { cacheFiles.async(execute: operation) }
    }

    /// Undo and late frame callbacks can outlive the job or session they were created for.
    private func hasTheaterQCOwner(_ scope: TheaterQCScope) -> Bool {
        switch scope {
        case .job(let id): fetchJob(uid: id) != nil
        case .subCompareSession(let id):
            !deletingSessionIDs.contains(id) && (id == subCompareSessionID || subCompareSavedSessions.contains { $0.id == id })
        }
    }

    private func insertTheaterQCNote(
        _ original: TheaterQCNote, scope: TheaterQCScope, store: TheaterQCNoteStore, undoManager: UndoManager?
    ) {
        guard hasTheaterQCOwner(scope) else { return }
        var note = original
        if note.frameSnapshotRelativePath == nil { note.frameSnapshotRelativePath = theaterQCFramePaths[note.id] }
        if let session = theaterQC, session.scope == scope {
            session.notes = TheaterQCNoteStore.ordered(session.notes.filter { $0.id != note.id } + [note])
            rebuildTheaterQCPlaylist(for: session)
        }
        let saved = note
        enqueueTheaterQCStoreWork(store) { try $0.append(saved) }
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.removeTheaterQCNote(saved, scope: scope, store: store, undoManager: undoManager)
        }
    }

    private func removeTheaterQCNote(
        _ note: TheaterQCNote, scope: TheaterQCScope, store: TheaterQCNoteStore, undoManager: UndoManager?
    ) {
        guard hasTheaterQCOwner(scope) else { return }
        var current = note
        if let session = theaterQC, session.scope == scope {
            current = session.notes.first { $0.id == note.id } ?? note
            session.notes.removeAll { $0.id == note.id }
            rebuildTheaterQCPlaylist(for: session)
        }
        let id = note.id
        enqueueTheaterQCStoreWork(store) { try $0.delete(id: id) }
        let restored = current
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.insertTheaterQCNote(restored, scope: scope, store: store, undoManager: undoManager)
        }
    }

    private func applyTheaterQCResolved(
        _ resolved: Bool, noteID: UUID, scope: TheaterQCScope, store: TheaterQCNoteStore, undoManager: UndoManager?
    ) {
        guard hasTheaterQCOwner(scope) else { return }
        if let session = theaterQC, session.scope == scope,
           let index = session.notes.firstIndex(where: { $0.id == noteID }) {
            session.notes[index].isResolved = resolved
            rebuildTheaterQCPlaylist(for: session)
        }
        enqueueTheaterQCStoreWork(store) { try $0.setResolved(resolved, id: noteID) }
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.applyTheaterQCResolved(!resolved, noteID: noteID, scope: scope, store: store, undoManager: undoManager)
        }
    }

    // MARK: Dual Live Slots

    func prepareTheaterQCSlots(_ session: TheaterQCSession) {
        theaterQCSlotTask?.cancel()
        let context: ExportContext
        do {
            context = switch session.scope {
            case .job(let uid): try makeExportContext(jobUID: uid)
            case .subCompareSession: try makeExportContext(comparison: true)
            }
        } catch {
            session.isPreparingSlots = false
            session.statusMessage = error.localizedDescription
            return
        }
        let isSession = !session.scope.isJob
        let rows = isSession ? subCompareRows : []
        let tracks = isSession ? subCompareTracks : []
        let reference = isSession ? theaterQCReferenceTrack() : nil
        let karaoke = karaokeMergeSnapshot()
        let customRules = context.presetUID.flatMap { uid in fetchPresets().first { $0.uid == uid } }?.customHonorifics ?? []
        let container = container
        theaterQCSlotTask = Task { [weak self, weak session] in
            do {
                let built = try await Self.buildTheaterQCSlots(
                    context: context, container: container, rows: rows, tracks: tracks,
                    reference: reference, karaoke: karaoke, customRules: customRules
                )
                guard !Task.isCancelled, let self, let session, self.theaterQC === session else { return }
                session.fontFiles = built.fonts
                session.honorifics = built.honorifics
                session.isPreparingSlots = false
                if session.slotsInstalled, let pair = built.pair {
                    self.replaceTheaterQCSlots(pair, in: session)
                    return
                }
                session.slots = built.pair
                if built.pair == nil { session.statusMessage = "There are no cues to show yet." }
                self.installTheaterQCSlotsIfReady()
            } catch is CancellationError {
                return
            } catch {
                guard let self, let session, self.theaterQC === session else { return }
                session.isPreparingSlots = false
                session.statusMessage = "Couldn’t build the subtitle preview: \(error.localizedDescription)"
            }
        }
    }

    /// Builds Slot A / Slot B exactly as Export would: Show Preset typography, OP/ED templates and a
    /// matching Karaoke merge, with honorific variants first.
    @concurrent
    nonisolated static func buildTheaterQCSlots(
        context: ExportContext,
        container: ModelContainer,
        rows: [SubCompareRow],
        tracks: [SubCompareTrack],
        reference: TheaterReferenceTrack?,
        karaoke: KaraokeMergeSnapshot?,
        customRules: [CustomHonorificRule]
    ) async throws -> (pair: TheaterTrackSlotPair?, fonts: [URL], honorifics: HonorificsExportEngine) {
        var prepared = try await context.prepare(container: container)
        if prepared.isComparison {
            prepared.options.cleanup.comparisonSources = try await SubtitleCleanupOptions.sources(rows: rows, tracks: tracks)
        }
        try Task.checkCancellation()
        var options = prepared.options
        options.extraASSBundles = prepared.templates.compactMap {
            ChapterHelper.loadTemplateBundle(fromPath: $0.templatePath, offsetMs: $0.chapter.startMs)
        }
        if let karaoke, karaoke.matches(mediaPath: prepared.mediaPath) {
            options.extraASSBundles.append(
                await karaoke.package(videoWidth: options.videoWidth, videoHeight: options.videoHeight)
            )
        }
        try Task.checkCancellation()
        let engine = HonorificsExportEngine(
            policy: prepared.policy, customHonorifics: customRules, glossary: prepared.glossaryEntries
        )
        let pair = try TheaterTrackSlotPair.make(
            master: prepared.table.honorifics,
            reference: reference,
            masterLabel: prepared.isComparison ? "Master" : "English",
            masterBadge: prepared.isComparison ? "A" : "eng",
            engine: engine,
            options: options
        )
        try Task.checkCancellation()
        var fonts: [URL] = []
        if let script = pair?.a.script {
            fonts = (try? await ASSFontInspector.inspect(ass: script))?.compactMap(\.fileURL) ?? []
        }
        return (pair, fonts, engine)
    }

    /// Sub Compare Slot B: the anchor track's own cues, keyed to the first row that shows each one.
    private func theaterQCReferenceTrack() -> TheaterReferenceTrack? {
        guard subCompareTracks.count >= 2,
              let track = subCompareTracks.first(where: { $0.slotIndex == subCompareAnchorSlot }) else { return nil }
        var seen = Set<String>()
        var cues: [HonorificsExportCue] = []
        for row in subCompareRows {
            guard let cell = row.cells[subCompareAnchorSlot],
                  seen.insert("\(cell.startMs)|\(cell.endMs)|\(cell.text)").inserted else { continue }
            let cue = ExportableSubtitleCue(
                index: cues.count + 1, startMs: cell.startMs, endMs: cell.endMs,
                zone: cell.isTopZone ? .top : .bottom, text: cell.text, isItalic: cell.isItalic
            )
            cues.append(HonorificsExportCue(cue, id: row.id.uuidString))
        }
        return TheaterReferenceTrack(label: track.label, cues: cues)
    }

    /// Loads both scripts into PsychoFrame's live slots once the video and the scripts are ready,
    /// so flipping later only switches the active slot.
    func installTheaterQCSlotsIfReady() {
        guard let session = theaterQC, session.playerOpened, !session.slotsInstalled, let slots = session.slots,
              theaterQCPlayer.isFileLoaded, !theaterQCPlayer.isLoadingMedia else { return }
        session.slotsInstalled = true
        session.activePosition = slots.preferred
        session.subtitlesVisible = true
        theaterQCPlayer.registerFonts(urls: session.fontFiles)
        let scriptA = slots.a.script
        let scriptB = slots.b?.script
        enqueueTheaterQCSubtitleWork { [weak self] engine in
            do {
                try await engine.setLiveASSOverride(scriptA, slot: .primary)
                if let scriptB { try await engine.setLiveASSOverride(scriptB, slot: .secondary) }
            } catch {
                self?.theaterQC?.statusMessage = "Couldn’t load the subtitle preview: \(error.localizedDescription)"
            }
        }
        applyTheaterQCSubtitleState()
        updateTheaterQCVisibleCues()
        rebuildTheaterQCPlaylist(for: session)
        showTheaterQCPill(slots.slot(slots.preferred).pillTitle)
    }

    /// Swaps in scripts rebuilt after an edit or undo. The shown track and playhead stay put.
    private func replaceTheaterQCSlots(_ pair: TheaterTrackSlotPair, in session: TheaterQCSession) {
        guard session.slots != pair else { return }
        session.slots = pair
        if !pair.hasSlotB { session.activePosition = .a }
        theaterQCPlayer.registerFonts(urls: session.fontFiles)
        enqueueTheaterQCSubtitleWork { [weak self] engine in
            do {
                try await engine.setLiveASSOverride(pair.a.script, slot: .primary)
                try await engine.setLiveASSOverride(pair.b?.script, slot: .secondary)
            } catch {
                self?.theaterQC?.statusMessage = "Couldn’t load the subtitle preview: \(error.localizedDescription)"
            }
        }
        applyTheaterQCSubtitleState()
        updateTheaterQCVisibleCues()
        rebuildTheaterQCPlaylist(for: session)
    }

    /// Engine calls run in order, so a quick flip can't land before the scripts it shows.
    private func enqueueTheaterQCSubtitleWork(_ work: @escaping @MainActor (PsychoFrameController) async -> Void) {
        let engine = theaterQCPlayer.engine
        let previous = theaterQCSubtitleTask
        theaterQCSubtitleTask = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            await work(engine)
        }
    }

    func applyTheaterQCSubtitleState() {
        guard let session = theaterQC, session.slotsInstalled else { return }
        let slot: LiveASSSlot = session.activePosition == .b ? .secondary : .primary
        // Bands draw the cues beside the picture, and an open editor replaces the line it covers.
        let visible = session.subtitlesVisible && !session.showsBands && session.inlineEdit == nil
        enqueueTheaterQCSubtitleWork { engine in
            await engine.setActiveLiveASSSlot(slot)
            await engine.setSubtitleVisibility(embedded: false, liveOverride: visible)
        }
    }

    /// `A` / `Tab`: flips Slot A ↔ Slot B, or selects `target` from the track picker.
    func flipTheaterQCTrack(to target: TheaterSlotPosition? = nil) {
        guard let session = theaterQC, session.canFlip, session.inlineEdit == nil, let slots = session.slots else { return }
        let next = target ?? session.activePosition.other
        guard next != session.activePosition else { return }
        session.activePosition = next
        if !session.subtitlesVisible { session.subtitlesVisible = true }
        applyTheaterQCSubtitleState()
        updateTheaterQCVisibleCues()
        showTheaterQCPill(slots.slot(next).pillTitle)
    }

    /// `S`: shows or hides the live subtitle layer. Embedded subtitles always stay off.
    func toggleTheaterQCSubtitles() {
        guard let session = theaterQC, session.slotsInstalled else { return }
        session.subtitlesVisible.toggle()
        applyTheaterQCSubtitleState()
        showTheaterQCPill(session.subtitlesVisible ? (session.activeSlot?.pillTitle ?? "Subtitles On") : "Subtitles Off")
    }

    func showTheaterQCPill(_ text: String) {
        guard let session = theaterQC else { return }
        session.transientPill = text
        theaterQCPillTask?.cancel()
        theaterQCPillTask = Task { [weak session] in
            try? await Task.sleep(for: Self.theaterQCPillDwell)
            guard !Task.isCancelled, let session, session.transientPill == text else { return }
            session.transientPill = nil
        }
    }

    // MARK: Transport

    func toggleTheaterQCPlayback() {
        guard theaterQC?.isComposing != true else { return }
        theaterQCPlayer.togglePlayPause()
    }

    func stepTheaterQC(frames: Int) {
        guard theaterQC?.isComposing != true else { return }
        theaterQCPlayer.stepFrame(by: frames)
    }

    func jumpTheaterQC(byMs delta: Int) {
        guard theaterQC?.isComposing != true, theaterQCPlayer.isFileLoaded else { return }
        let duration = theaterQCPlayer.durationMs
        var target = max(0, theaterQCPlayer.currentPlayheadMs() + delta)
        if duration > 0 { target = min(target, duration) }
        theaterQCPlayer.seek(toMs: target, exact: true)
    }

    func seekTheaterQC(toMs ms: Int) {
        theaterQCPlayer.seek(toMs: ms, exact: true)
    }

    // MARK: 12-21b Theater QC QoL & GameController Actions

    /// Starts native `GameController` bindings strictly while Theater QC is active.
    func startTheaterQCGameController(undoManager: UndoManager?) {
        theaterGameController.start { [weak self, weak undoManager] action in
            self?.handleTheaterQCGameControllerAction(action, undoManager: undoManager)
        }
    }

    func handleTheaterQCGameControllerAction(_ action: TheaterQCGameControllerAction, undoManager: UndoManager?) {
        guard let session = theaterQC, !session.isComposing else { return }
        switch action {
        case .playPause:
            toggleTheaterQCPlayback()
        case .quickMarkNote:
            quickMarkTheaterQCNote(undoManager: undoManager)
        case .flipTrack:
            flipTheaterQCTrack()
        case .toggleLoopCue:
            toggleTheaterQCLoopCurrentCue()
        case .replayBack5s:
            replayTheaterQCBack5s()
        case .skipForward5s:
            jumpTheaterQC(byMs: Self.theaterQCJumpMs)
        case .previousCueOrRange:
            stepTheaterQCCueOrRange(delta: -1)
        case .nextCueOrRange:
            stepTheaterQCCueOrRange(delta: 1)
        }
    }

    /// Replay -5 s without pausing playback.
    func replayTheaterQCBack5s() {
        guard theaterQC?.isComposing != true, theaterQCPlayer.isFileLoaded else { return }
        let target = TheaterQCEngine.replayTargetMs(
            from: theaterQCPlayer.currentPlayheadMs(),
            deltaMs: -Self.theaterQCJumpMs,
            durationMs: theaterQCPlayer.durationMs
        )
        theaterQCPlayer.seek(toMs: target, exact: true)
        showTheaterQCPill("Replay -5 s")
    }

    /// Toggles looping across the active cue (`[max(0, startMs - 300), endMs + 300]`).
    func toggleTheaterQCLoopCurrentCue() {
        guard let session = theaterQC, !session.isComposing, theaterQCPlayer.isFileLoaded else { return }
        if session.loopedCueRange != nil {
            session.loopedCueRange = nil
            theaterQCPlayer.clearABLoop()
            showTheaterQCPill("Cue Loop Off")
            return
        }
        let cues = session.activeSlot?.cues ?? []
        let playheadMs = theaterQCPlayer.currentPlayheadMs()
        guard let active = TheaterQCEngine.matchActiveCue(atMs: playheadMs, in: cues)
            ?? cues.min(by: { abs($0.startMs - playheadMs) < abs($1.startMs - playheadMs) })
        else {
            showTheaterQCPill("No cue to loop")
            return
        }
        let bounds = TheaterQCEngine.loopCueBounds(
            for: active,
            paddingMs: 300,
            durationMs: theaterQCPlayer.durationMs
        )
        session.loopedCueRange = bounds
        theaterQCPlayer.setABLoop(startMs: bounds.lowerBound, endMs: bounds.upperBound)
        showTheaterQCPill(
            "Looping Cue · \(TheaterQCEngine.formatTenthsTimestamp(bounds.lowerBound))–\(TheaterQCEngine.formatTenthsTimestamp(bounds.upperBound))"
        )
    }

    /// Steps previous/next review range in filtered modes, or previous/next cue in Entire Episode mode.
    func stepTheaterQCCueOrRange(delta: Int) {
        guard let session = theaterQC, !session.isComposing, theaterQCPlayer.isFileLoaded else { return }
        if session.reviewMode != .entireEpisode, !session.reviewPlaylist.ranges.isEmpty {
            stepTheaterQCRange(delta: delta)
            return
        }
        let cues = session.activeSlot?.cues ?? []
        guard !cues.isEmpty else { return }
        let currentMs = theaterQCPlayer.currentPlayheadMs()
        let target: TheaterQCCueSpan?
        if delta > 0 {
            target = cues.first(where: { $0.startMs > currentMs + 150 }) ?? cues.first
        } else {
            target = cues.last(where: { $0.startMs < max(0, currentMs - 400) }) ?? cues.last
        }
        guard let target else { return }
        theaterQCPlayer.seek(toMs: target.startMs, exact: true)
        showTheaterQCPill(TheaterQCEngine.formatTenthsTimestamp(target.startMs))
    }

    /// Drops a timestamped `TheaterQCNote` at the live playback PTS WITHOUT pausing playback,
    /// persists it under `Projects/<id>/theater_qc/`, grabs a frame off-clock, and shows a calm pill.
    @discardableResult
    func quickMarkTheaterQCNote(undoManager: UndoManager?) -> TheaterQCNote? {
        guard let session = theaterQC, !session.isComposing, session.notesLoaded,
              session.playerOpened || theaterQCPlayer.isPreviewMode,
              theaterQCPlayer.isFileLoaded else { return nil }
        let ms = theaterQCPlayer.currentPlayheadMs()
        let slot = session.activeSlot
        let match = slot.flatMap { TheaterQCEngine.matchActiveCue(atMs: ms, in: $0.cues) }
        let noteID = UUID()
        let note = TheaterQCNote(
            id: noteID,
            timestampMs: ms,
            cueID: match?.id,
            cueTextSnapshot: match?.text ?? "",
            category: .other,
            note: "Quick mark",
            activeTrackLabel: slot?.label ?? ""
        )
        theaterQCPendingFrameNoteIDs.insert(noteID)
        flushPendingCueEdits()
        insertTheaterQCNote(note, scope: session.scope, store: session.store, undoManager: undoManager)
        if let cueID = match?.id {
            switch session.scope {
            case .job:
                if let cue = fetchCue(uid: cueID), !cue.isBookmarked {
                    toggleCueBookmark(uid: cueID, undoManager: undoManager)
                }
            case .subCompareSession:
                if let row = subCompareRows.first(where: { $0.id == cueID }), !row.isBookmarked {
                    toggleSubCompareBookmark(rowID: cueID, undoManager: undoManager)
                }
            }
        }
        undoManager?.setActionName("Quick-Mark QC Note")
        if !theaterQCPlayer.isPreviewMode {
            startTheaterQCFrameGrab(noteID: noteID, atMs: ms, session: session)
        }
        showTheaterQCPill("Note marked at \(TheaterQCEngine.formatTenthsTimestamp(ms))")
        return note
    }

    /// Toggles Side-by-Side Frame Compare inside Theater QC; captures a reference frame automatically if none is pinned.
    func toggleTheaterQCSideBySideCompare() {
        guard let session = theaterQC else { return }
        session.isSideBySideCompareEnabled.toggle()
        applyTheaterQCSubtitleState()
        if session.isSideBySideCompareEnabled && session.sideBySideReferenceImage == nil {
            captureTheaterQCSideBySideReferenceFrame(compareAlternateTrack: session.canFlip)
        }
    }

    /// Captures the current playback frame (or the alternate `eng`/`enm` live slot at the current PTS)
    /// into `session.sideBySideReferenceImage` off-clock without disturbing playback.
    func captureTheaterQCSideBySideReferenceFrame(compareAlternateTrack: Bool = false) {
        guard let session = theaterQC, theaterQCPlayer.isFileLoaded, !theaterQCPlayer.isPreviewMode else { return }
        let ms = theaterQCPlayer.currentPlayheadMs()
        let engine = theaterQCPlayer.engine
        let currentPos = session.activePosition
        let targetLabel: String
        if compareAlternateTrack, let altSlot = session.slots?.slot(currentPos.other) {
            targetLabel = "\(altSlot.pillTitle) @ \(TheaterQCEngine.formatTenthsTimestamp(ms))"
        } else {
            targetLabel = "Pinned Frame @ \(TheaterQCEngine.formatTenthsTimestamp(ms))"
        }
        session.isCapturingSideBySideFrame = true
        Task { [weak self, weak session] in
            defer { session?.isCapturingSideBySideFrame = false }
            // The grab shows the subtitles as they are drawn, so let a pending change land first.
            await self?.theaterQCSubtitleTask?.value
            var captured: CGImage?
            if compareAlternateTrack, let session, session.canFlip {
                let altLiveSlot: LiveASSSlot = currentPos.other == .b ? .secondary : .primary
                let origLiveSlot: LiveASSSlot = currentPos == .b ? .secondary : .primary
                await engine.setActiveLiveASSSlot(altLiveSlot)
                captured = try? await engine.captureFrame(atMs: Double(ms), includeSubtitles: true)
                await engine.setActiveLiveASSSlot(origLiveSlot)
            } else {
                captured = try? await engine.captureFrame(atMs: Double(ms), includeSubtitles: true)
            }
            guard !Task.isCancelled, let self, let session, self.theaterQC === session else { return }
            if let captured {
                session.sideBySideReferenceImage = captured
                session.sideBySideReferenceLabel = targetLabel
                session.isSideBySideCompareEnabled = true
            }
        }
    }

    /// Loads a saved Theater QC note's frame grab into Side-by-Side Frame Compare.
    func pinTheaterQCNoteFrameForCompare(_ note: TheaterQCNote) {
        guard let session = theaterQC,
              let relativePath = note.frameSnapshotRelativePath,
              let url = session.store.frameURL(relativePath: relativePath)
        else { return }
        session.isCapturingSideBySideFrame = true
        let label = "QC Note @ \(TheaterQCEngine.formatTenthsTimestamp(note.timestampMs))"
        Task { [weak self, weak session] in
            defer { session?.isCapturingSideBySideFrame = false }
            let image: CGImage? = await BackgroundIO.run {
                guard let data = try? Data(contentsOf: url),
                      let src = CGImageSourceCreateWithData(data as CFData, nil)
                else { return nil }
                return CGImageSourceCreateImageAtIndex(src, 0, nil)
            }
            guard !Task.isCancelled, let self, let session, self.theaterQC === session, let image else { return }
            session.sideBySideReferenceImage = image
            session.sideBySideReferenceLabel = label
            session.isSideBySideCompareEnabled = true
            self.applyTheaterQCSubtitleState()
        }
    }

    // MARK: Log QC Note (N)

    /// Pauses, captures the playhead, matches the cue on screen and starts an off-main frame grab.
    func beginTheaterQCNote() {
        guard let session = theaterQC, !session.isComposing, session.notesLoaded, session.playerOpened,
              theaterQCPlayer.isFileLoaded else { return }
        theaterQCPlayer.pause()
        let ms = theaterQCPlayer.currentPlayheadMs()
        let slot = session.activeSlot
        let match = slot.flatMap { TheaterQCEngine.matchActiveCue(atMs: ms, in: $0.cues) }
        let noteID = UUID()
        session.draft = TheaterQCDraft(
            noteID: noteID, timestampMs: ms, cueID: match?.id, cueText: match?.text ?? "",
            trackLabel: slot?.label ?? "", flagForReview: session.scope.isJob && match?.id != nil
        )
        startTheaterQCFrameGrab(noteID: noteID, atMs: ms, session: session)
    }

    func cancelTheaterQCNote() {
        guard let session = theaterQC, let draft = session.draft else { return }
        session.draft = nil
        discardTheaterQCDraft(draft, store: session.store)
    }

    private func discardTheaterQCDraft(_ draft: TheaterQCDraft, store: TheaterQCNoteStore) {
        theaterQCFrameTasks.removeValue(forKey: draft.noteID)?.cancel()
        if let path = draft.frameRelativePath {
            enqueueTheaterQCStoreWork(store) { $0.removeFrame(relativePath: path) }
        }
    }

    /// Saves the draft and, for the matched cue, bookmarks it (and optionally flags it for Flagged
    /// Review) or bookmarks the Sub Compare row. Everything lands in one `⌘Z` step.
    func saveTheaterQCNote(undoManager: UndoManager?) {
        guard let session = theaterQC, let draft = session.draft else { return }
        session.draft = nil
        let note = TheaterQCNote(
            id: draft.noteID, timestampMs: draft.timestampMs, cueID: draft.cueID, cueTextSnapshot: draft.cueText,
            category: draft.category, note: draft.note.trimmingCharacters(in: .whitespacesAndNewlines),
            activeTrackLabel: draft.trackLabel, frameSnapshotRelativePath: draft.frameRelativePath
        )
        if draft.frameState == .capturing { theaterQCPendingFrameNoteIDs.insert(note.id) }
        flushPendingCueEdits()
        insertTheaterQCNote(note, scope: session.scope, store: session.store, undoManager: undoManager)

        if let cueID = draft.cueID {
            switch session.scope {
            case .job:
                if let cue = fetchCue(uid: cueID) {
                    if !cue.isBookmarked { toggleCueBookmark(uid: cueID, undoManager: undoManager) }
                    if draft.flagForReview, !cue.isFlagged, !cue.isNoise {
                        flagCueForTheaterQC(uid: cueID, undoManager: undoManager)
                    }
                }
            case .subCompareSession:
                if let row = subCompareRows.first(where: { $0.id == cueID }), !row.isBookmarked {
                    toggleSubCompareBookmark(rowID: cueID, undoManager: undoManager)
                }
            }
        }
        undoManager?.setActionName("Log QC Note")
    }

    func deleteTheaterQCNote(_ note: TheaterQCNote, undoManager: UndoManager?) {
        guard let session = theaterQC else { return }
        removeTheaterQCNote(note, scope: session.scope, store: session.store, undoManager: undoManager)
        undoManager?.setActionName("Delete QC Note")
    }

    /// Deletes every QC note of the open episode as one undo step.
    func clearTheaterQCNotes(undoManager: UndoManager?) {
        guard let session = theaterQC, !session.notes.isEmpty else { return }
        undoManager?.beginUndoGrouping()
        for note in session.notes {
            removeTheaterQCNote(note, scope: session.scope, store: session.store, undoManager: undoManager)
        }
        undoManager?.endUndoGrouping()
        undoManager?.setActionName("Clear QC Notes")
    }

    func setTheaterQCNoteResolved(_ resolved: Bool, noteID: UUID, undoManager: UndoManager?) {
        guard let session = theaterQC else { return }
        applyTheaterQCResolved(resolved, noteID: noteID, scope: session.scope, store: session.store, undoManager: undoManager)
        undoManager?.setActionName(resolved ? "Resolve QC Note" : "Reopen QC Note")
    }

    /// Adds the `Theater QC` flag reason (clearing Verified) so the cue shows in Flagged Review.
    private func flagCueForTheaterQC(uid: UUID, undoManager: UndoManager?) {
        guard let cue = fetchCue(uid: uid) else { return }
        var reasons = cue.flagReasons
        if !reasons.contains(TheaterQCEngine.flagReason) { reasons.append(TheaterQCEngine.flagReason) }
        restoreCueFlagState(
            uid: uid, flagReasonsRaw: reasons.joined(separator: "|"), isVerified: false, undoManager: undoManager
        )
    }

    private func restoreCueFlagState(uid: UUID, flagReasonsRaw: String, isVerified: Bool, undoManager: UndoManager?) {
        guard let cue = fetchCue(uid: uid) else { return }
        let previousRaw = cue.flagReasonsRaw
        let previousVerified = cue.isVerified
        cue.flagReasonsRaw = flagReasonsRaw
        cue.isVerified = isVerified
        do {
            try container.mainContext.save()
        } catch {
            cue.flagReasonsRaw = previousRaw
            cue.isVerified = previousVerified
            extractionErrorMessage = error.localizedDescription
            return
        }
        updateFlaggedCount(for: cue.jobUID)
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.restoreCueFlagState(
                uid: uid, flagReasonsRaw: previousRaw, isVerified: previousVerified, undoManager: undoManager
            )
        }
    }

    // MARK: Frame Grabs

    private func startTheaterQCFrameGrab(noteID: UUID, atMs ms: Int, session: TheaterQCSession) {
        let engine = theaterQCPlayer.engine
        let source = MediaSource.file(session.mediaURL)
        let store = session.store
        let scope = session.scope
        let filename = TheaterQCNoteStore.frameFilename(noteID: noteID, timestampMs: ms)
        theaterQCFrameTasks[noteID]?.cancel()
        theaterQCFrameTasks[noteID] = Task { [weak self] in
            var image: CGImage?
            do {
                // Off-clock decode with the visible live subtitles composited.
                image = try await engine.captureFrame(atMs: Double(ms), includeSubtitles: true)
            } catch {
                guard !Task.isCancelled else { return }
                image = try? await PsychoFrameTools.captureFrame(
                    from: source, at: RationalTime(milliseconds: Double(ms)),
                    displayPolicy: .init(cropMode: .mkvPixelCrop, aspectMode: .displayDAR)
                )
            }
            guard !Task.isCancelled else { return }
            var path: String?
            if let image, let data = await Self.encodeTheaterQCFrame(image), let self, self.hasTheaterQCOwner(scope) {
                path = try? await self.writeProjectFile { try store.writeFrame(pngData: data, filename: filename) }
            }
            guard !Task.isCancelled else {
                if let path { await BackgroundIO.run { store.removeFrame(relativePath: path) } }
                return
            }
            self?.finishTheaterQCFrame(noteID: noteID, path: path, scope: scope, store: store)
        }
    }

    @concurrent
    nonisolated static func encodeTheaterQCFrame(_ image: CGImage) async -> Data? {
        let scaled = downsampleCGImage(image, maxWidth: theaterQCFrameMaxWidth) ?? image
        guard !Task.isCancelled else { return nil }
        return TemporalMedianCompositor.encodeLosslessRGBPNG(from: scaled)
    }

    private func finishTheaterQCFrame(noteID: UUID, path: String?, scope: TheaterQCScope, store: TheaterQCNoteStore) {
        theaterQCFrameTasks[noteID] = nil
        guard hasTheaterQCOwner(scope) else {
            theaterQCPendingFrameNoteIDs.remove(noteID)
            return
        }
        if let session = theaterQC, session.draft?.noteID == noteID {
            session.draft?.frameRelativePath = path
            session.draft?.frameState = path == nil ? .unavailable : .ready
            return
        }
        guard theaterQCPendingFrameNoteIDs.remove(noteID) != nil else {
            // The draft was cancelled while the grab finished.
            if let path { enqueueTheaterQCStoreWork(store) { $0.removeFrame(relativePath: path) } }
            return
        }
        guard let path else { return }
        // Saved before the grab finished: patch the note in memory and on disk. Redo reuses the path.
        theaterQCFramePaths[noteID] = path
        if let session = theaterQC, session.scope == scope,
           let index = session.notes.firstIndex(where: { $0.id == noteID }) {
            session.notes[index].frameSnapshotRelativePath = path
        }
        enqueueTheaterQCStoreWork(store) { store in
            try store.update { notes in
                notes.map { note in
                    var copy = note
                    if copy.id == noteID, copy.frameSnapshotRelativePath == nil { copy.frameSnapshotRelativePath = path }
                    return copy
                }
            }
        }
    }

    // MARK: Jump to Edit & Markdown

    /// Closes Theater, tears down its player and selects the exact cue (⌘3) or Sub Compare row (⌘6).
    func jumpToTheaterQCNote(_ note: TheaterQCNote) {
        guard let session = theaterQC else { return }
        let scope = session.scope
        closeTheaterQC()
        switch scope {
        case .job(let jobUID):
            selectedJobUID = jobUID
            sidebar = scope.editWorkspace
            if let cueID = note.cueID, let cue = fetchCue(uid: cueID), cue.jobUID == jobUID {
                if !reviewFilter.matches(cue) { reviewFilter = cue.isNoise ? .noise : .allCues }
                selectedCueUID = cueID
            }
        case .subCompareSession:
            sidebar = scope.editWorkspace
            if let rowID = note.cueID, subCompareRows.contains(where: { $0.id == rowID }) {
                if !visibleSubCompareRows.contains(where: { $0.id == rowID }) { subCompareFilter = .all }
                seekSubComparePlayer(toRowID: rowID, autoPlay: false)
            }
        }
    }

    func copyTheaterQCMarkdown(_ notes: [TheaterQCNote]) {
        let markdown = TheaterQCEngine.formatMarkdownSection(notes: notes)
        guard !markdown.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(markdown, forType: .string)
        showTheaterQCPill(notes.count == 1 ? "Copied QC Note Markdown" : "Copied QC Notes Markdown")
    }
}
