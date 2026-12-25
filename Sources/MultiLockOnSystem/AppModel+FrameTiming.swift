import AppKit
import MultiLockOnSystemKit
import SwiftUI

/// 18o: the frames of an episode, and where they come from.
struct EpisodeFrames: Equatable {
    enum State {
        /// Counted with the rate of the episode, for a video that is away or that has no list of frames.
        case estimated
        /// Counted with that rate until ffprobe has read the video.
        case reading
        case exact
    }

    var timeline = VideoFrameTimeline()
    var state = State.estimated
    /// The video that exact times belong to.
    var path: String?

    var help: String {
        switch state {
        case .exact: "\(timeline.label). The time of every frame comes from the video, so frame numbers are exact"
        case .reading: "\(timeline.label). Reading the time of every frame. Until then, frames are counted at \(timeline.rate.label) per second"
        case .estimated: "\(timeline.label). The video is not available, so frames are counted at \(timeline.rate.label) per second"
        }
    }
}

enum CueEdge: Hashable, CaseIterable {
    case start, end

    var title: String { self == .start ? "Start" : "End" }

    func isLocked(_ locks: CueLockFlags) -> Bool { !(self == .start ? locks.canMutateStart : locks.canMutateEnd) }
}

/// Why an edit of the frames of a line did nothing. It shows beside them for a moment.
struct FrameTimingNote: Equatable {
    let cueUID: UUID
    let text: String
    private let id = UUID()

    init(_ text: String, on cueUID: UUID) { (self.text, self.cueUID) = (text, cueUID) }
}

/// What **Snap to Frames** did.
struct FrameSnapResult: Equatable {
    var changed = 0
    var locked = 0

    /// The lines that moved show it themselves.
    var message: String? {
        if locked > 0 { return "\(locked) \(locked == 1 ? "line" : "lines") with locked timing skipped" }
        return changed == 0 ? "Already on frames" : nil
    }
}

/// 18o: the times of the lines of STT Compare in frames of their video.
extension AppModel {
    // MARK: - The frames of an episode

    /// Always there. Exact times take over as soon as ffprobe has read them.
    func episodeFrames(of jobUID: UUID) -> EpisodeFrames {
        if let known = frameTimelines[jobUID] { return known }
        if let estimate = estimatedFrames[jobUID] { return estimate }
        let estimate = EpisodeFrames(timeline: estimatedTimeline(of: fetchJob(uid: jobUID)))
        estimatedFrames[jobUID] = estimate
        return estimate
    }

    private func estimatedTimeline(of job: ExtractionJob?) -> VideoFrameTimeline {
        guard let job else { return VideoFrameTimeline() }
        return VideoFrameTimeline(rate: FrameRate(nominal: job.frameRate), duration: job.durationSeconds)
    }

    /// The video whose frames can be read. A disc is no single file, so its frames are counted.
    func frameSource(of jobUID: UUID) -> String? {
        guard case .file(let url)? = theaterQCMediaSource(for: .job(jobUID)), !["vob", "ifo"].contains(url.pathExtension.lowercased())
        else { return nil }
        return url.path
    }

    /// Reads the time of every frame away from the main thread. Files that were read before are there at once.
    func readFrames(of jobUID: UUID) async {
        guard let job = fetchJob(uid: jobUID) else { return }
        let estimate = EpisodeFrames(timeline: estimatedTimeline(of: job)), path = frameSource(of: jobUID), known = frameTimelines[jobUID]
        guard let path, let ffprobe = dependencies.probes[.ffprobe]?.executablePath, !ffprobe.isEmpty else {
            // The drive of a video that was read before can be away for a while. Its frames are still where they were.
            if known?.state != .exact || known?.path != path { showFrames(estimate, of: jobUID) }
            return
        }
        if known?.state != .exact || known?.path != path {
            showFrames(EpisodeFrames(timeline: estimate.timeline, state: .reading), of: jobUID)
        }
        let timeline = try? await frameTimelineLoader.timeline(forVideoAt: path, ffprobePath: ffprobe)
        if let timeline, !Task.isCancelled {
            showFrames(EpisodeFrames(timeline: timeline, state: .exact, path: path), of: jobUID)
        } else if frameTimelines[jobUID]?.state == .reading {
            showFrames(estimate, of: jobUID)
        }
    }

    private func showFrames(_ frames: EpisodeFrames, of jobUID: UUID) {
        let old = episodeFrames(of: jobUID).timeline
        estimatedFrames[jobUID] = nil
        guard frameTimelines[jobUID] != frames else { return }
        frameTimelines[jobUID] = frames
        if galleryVideo?.jobUID == jobUID { correctGalleryVideo(from: old) }
    }

    /// The frames that all of a line is on. **Snap to Frames** and every edit put it exactly there.
    func frameRange(of cue: SubtitleCue) -> FrameRange {
        episodeFrames(of: cue.jobUID).timeline.snapRange(startMs: cue.startMs, endMs: cue.endMs)
    }

    // MARK: - Edits

    /// Moves one end of a line to a frame. The start stays at or before the end.
    @discardableResult
    func setFrame(_ frame: Int, as edge: CueEdge, of uid: UUID, undoManager: UndoManager? = nil) -> Bool {
        guard let cue = fetchCue(uid: uid), canMove(edge, of: cue) else { return false }
        let timeline = episodeFrames(of: cue.jobUID).timeline, now = frameRange(of: cue)
        // A length that is only estimated never pulls a line back.
        let last = max(now.end, timeline.frameCount.map { $0 - 1 } ?? timeline.frameIndex(atMs: Self.lastFrameMs))
        let frame = min(max(0, frame), last)
        let range = edge == .start ? FrameRange(start: min(frame, now.end), end: now.end) : FrameRange(start: now.start, end: max(frame, now.start))
        guard put(uid, on: range, CueEdge.allCases, name: "Change \(edge.title) Frame", undoManager: undoManager) else { return false }
        if uid == selectedCueUID { showGalleryFrame(edge == .start ? range.start : range.end, of: cue.jobUID) }
        return true
    }

    /// `.ass` and `.srt` end before 100 hours.
    private static let lastFrameMs = 359_999_000

    /// Moves one end of a line by frames from where it is now.
    @discardableResult
    func nudgeFrame(by delta: Int, _ edge: CueEdge, of uid: UUID, undoManager: UndoManager? = nil) -> Bool {
        guard let cue = fetchCue(uid: uid) else { return false }
        let now = frameRange(of: cue)
        return setFrame((edge == .start ? now.start : now.end) + delta, as: edge, of: uid, undoManager: undoManager)
    }

    /// Starts or ends a line at the frame that the video shows. When the other end is on the wrong side of it, that one comes
    /// along, so the line has at least this frame. A frame step that is still on its way counts.
    func setEdgeToVideoFrame(_ edge: CueEdge, of uid: UUID, undoManager: UndoManager? = nil) {
        guard isGalleryVideoReady else { return }
        let isOnItsWay = galleryHoldTask == nil ? galleryPlayer.isTransporting : galleryVideo?.stepsAtLine != 0
        guard isOnItsWay else { return setEdge(edge, of: uid, undoManager: undoManager) }
        Task { [weak self, weak undoManager] in
            guard let self else { return }
            await galleryHoldTask?.value
            await galleryPlayer.settle()
            if selectedCueUID == uid, isGalleryVideoReady { setEdge(edge, of: uid, undoManager: undoManager) }
        }
    }

    private func setEdge(_ edge: CueEdge, of uid: UUID, undoManager: UndoManager?) {
        guard let cue = fetchCue(uid: uid), let frame = galleryFrame(of: cue.jobUID), canMove(edge, of: cue) else { return }
        let timeline = episodeFrames(of: cue.jobUID).timeline, now = frameRange(of: cue)
        let range = edge == .start ? FrameRange(start: frame, end: max(now.end, frame)) : FrameRange(start: min(now.start, frame), end: frame)
        let isShort = edge == .start ? cue.endMs < timeline.endMs(ofFrame: frame) : cue.startMs > timeline.startMs(ofFrame: frame)
        if isShort, !canMove(edge == .start ? .end : .start, of: cue) { return }
        // With times on screen, an end that nobody touched keeps its exact time.
        put(uid, on: range, sttCompareTimingDisplay == .frames || isShort ? CueEdge.allCases : [edge],
            name: "Set \(edge.title) to Video Frame", undoManager: undoManager)
    }

    /// Puts lines on whole frames in one undo step: the start up and the end down, so nothing shows on the scene before or after.
    @discardableResult
    func snapToFrames(_ uids: Set<UUID>, undoManager: UndoManager? = nil) -> FrameSnapResult {
        let locked = uids.compactMap { fetchCue(uid: $0) }.count { !$0.cueLocks.canMutateStart && !$0.cueLocks.canMutateEnd }
        let changed = changeCues(uids, name: "Snap to Frames", respectsTextLock: false, undoManager: undoManager) { cue in
            let timeline = episodeFrames(of: cue.jobUID).timeline
            // A line after the end of the video belongs to another cut. The last frame would be the wrong place for it.
            guard timeline.endTime.map({ Double(cue.startMs) / 1_000 < $0 }) ?? true else { return }
            cue.move(to: timeline.snapRange(startMs: cue.startMs, endMs: cue.endMs), CueEdge.allCases, in: timeline)
        }.changed
        return FrameSnapResult(changed: changed, locked: locked)
    }

    /// The same for the line in view, which says beside its frames when nothing happened.
    func snapLineToFrames(_ uid: UUID, undoManager: UndoManager? = nil) {
        let result = snapToFrames([uid], undoManager: undoManager)
        if let message = result.message { note(result.locked > 0 ? "Timing locked" : message, on: uid) }
    }

    /// A handle of the waveform was dropped. The strip snapped it to a frame already.
    func dropFrameEdge(_ edge: CueEdge, atMs ms: Int, of uid: UUID, undoManager: UndoManager? = nil) {
        guard let cue = fetchCue(uid: uid) else { return }
        let timeline = episodeFrames(of: cue.jobUID).timeline, time = Double(ms) / 1_000
        // The end of a line is the start of the frame after its last one.
        setFrame(edge == .start ? timeline.frameIndex(at: time) : timeline.snapEnd(time), as: edge, of: uid, undoManager: undoManager)
    }

    private func canMove(_ edge: CueEdge, of cue: SubtitleCue) -> Bool {
        guard edge.isLocked(cue.cueLocks) else { return true }
        let isAll = CueEdge.allCases.allSatisfy { $0.isLocked(cue.cueLocks) }
        note(isAll ? "Timing locked" : "\(edge.title) locked", on: cue.uid)
        return false
    }

    @discardableResult
    private func put(_ uid: UUID, on range: FrameRange, _ edges: [CueEdge], name: String, undoManager: UndoManager?) -> Bool {
        changeCues([uid], name: name, respectsTextLock: false, undoManager: undoManager) { cue in
            cue.move(to: range, edges, in: episodeFrames(of: cue.jobUID).timeline)
        }.changed > 0
    }

    // MARK: - Notes

    func note(_ text: String, on uid: UUID) {
        let note = FrameTimingNote(text, on: uid)
        frameTimingNote = note
        AccessibilityNotification.Announcement(text).post()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            if self?.frameTimingNote == note { self?.frameTimingNote = nil }
        }
    }

    // MARK: - The video

    /// The frame that the video of the gallery shows. On the way to a line, it is the first one of that line.
    func galleryFrame(of jobUID: UUID) -> Int? {
        guard isGalleryVideoReady, let video = galleryVideo else { return nil }
        let timeline = episodeFrames(of: jobUID).timeline
        return video.isAtLine && galleryHoldTask == nil
            ? timeline.frameIndex(atPlayerMs: galleryPlayer.currentPlayheadMs()) : timeline.frameIndex(atMs: video.cueMs)
    }
}

extension SubtitleCue {
    /// Puts the ends of the line that are not locked on these frames and marks them. A locked end can leave no room for a frame,
    /// and then the line stays as it is.
    func move(to range: FrameRange, _ edges: [CueEdge], in timeline: VideoFrameTimeline) {
        let target = timeline.timing(of: range), locks = cueLocks
        var mark = frameTiming ?? FrameTiming(start: nil, end: nil), start = startMs, end = endMs
        if edges.contains(.start), locks.canMutateStart, let edge = target.start { (start, mark.start) = (edge.ms, edge) }
        if edges.contains(.end), locks.canMutateEnd, let edge = target.end { (end, mark.end) = (edge.ms, edge) }
        guard start < end else { return }
        if start != startMs || end != endMs {
            keepSyllablesInPlace(startMovedBy: start - startMs)
            (startMs, endMs) = (start, end)
            userModifiedTiming = true
        }
        if mark.start?.ms != start { mark.start = nil }
        if mark.end?.ms != end { mark.end = nil }
        frameTiming = mark
    }
}
