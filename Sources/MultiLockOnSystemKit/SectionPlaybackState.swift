import Foundation

// MARK: - 12-6a Split Audio-Only vs. Audio + Video Section Playback

/// The two mutually exclusive ways Sub Compare plays one row's `[startMs, endMs]` section.
public enum SectionPlaybackMode: String, Codable, Sendable, Equatable {
    /// A lightweight audio slice with zero video decode (Space).
    case audioOnly
    /// The embedded video player for the same bounds, audio included (⇧Space).
    case audioVideo
}

/// Side effects the app performs, in order, after a section playback decision.
public enum SectionPlaybackCommand: Equatable, Sendable {
    case stopAudio
    case pauseVideo
    case playAudio(startMs: Int, endMs: Int)
    /// `revealVideo` asks the host to expand a collapsed video pane first.
    case playVideo(startMs: Int, endMs: Int, revealVideo: Bool)
}

/// Pure decision state for section playback. Callers pass what each player is actually doing,
/// so a clip that ended on its own never leaves the state stuck in "playing".
public struct SectionPlaybackState: Equatable, Sendable {
    public static let minimumSectionMs = 100

    public private(set) var mode: SectionPlaybackMode?
    public private(set) var rowID: UUID?
    public private(set) var startMs = 0
    public private(set) var endMs = 0

    public init() {}

    /// True when `mode` is playing `rowID` according to both this state and the live player.
    public func isPlaying(_ mode: SectionPlaybackMode, rowID: UUID, audioPlaying: Bool, videoPlaying: Bool) -> Bool {
        guard self.mode == mode, self.rowID == rowID else { return false }
        return mode == .audioOnly ? audioPlaying : videoPlaying
    }

    /// Starts `mode` for the row, or stops it when that exact section is already playing.
    /// Starting one mode always silences the other first so audio never doubles up.
    public mutating func toggle(
        _ mode: SectionPlaybackMode,
        rowID: UUID,
        startMs: Int,
        endMs: Int,
        audioPlaying: Bool,
        videoPlaying: Bool,
        videoAvailable: Bool,
        videoPaneVisible: Bool
    ) -> [SectionPlaybackCommand] {
        if isPlaying(mode, rowID: rowID, audioPlaying: audioPlaying, videoPlaying: videoPlaying) {
            return stop(audioPlaying: audioPlaying, videoPlaying: videoPlaying)
        }
        let bounds = Self.bounds(startMs: startMs, endMs: endMs)
        switch mode {
        case .audioOnly:
            self.mode = .audioOnly
            self.rowID = rowID
            (self.startMs, self.endMs) = bounds
            return (videoPlaying ? [.pauseVideo] : []) + [.stopAudio, .playAudio(startMs: bounds.start, endMs: bounds.end)]
        case .audioVideo:
            guard videoAvailable else { return [] }
            self.mode = .audioVideo
            self.rowID = rowID
            (self.startMs, self.endMs) = bounds
            return (audioPlaying ? [.stopAudio] : [])
                + [.playVideo(startMs: bounds.start, endMs: bounds.end, revealVideo: !videoPaneVisible)]
        }
    }

    /// Stops whichever player is running and clears the state (close, teardown or toggle-off).
    public mutating func stop(audioPlaying: Bool = true, videoPlaying: Bool = true) -> [SectionPlaybackCommand] {
        let active = mode
        reset()
        var commands: [SectionPlaybackCommand] = []
        if audioPlaying || active == .audioOnly { commands.append(.stopAudio) }
        if videoPlaying { commands.append(.pauseVideo) }
        return commands
    }

    /// Records that `mode` ended on its own (clip finished or the range auto-paused).
    public mutating func finished(_ mode: SectionPlaybackMode) {
        if self.mode == mode { reset() }
    }

    /// True once the playhead reaches the section end, for hosts that poll instead of observing.
    public func hasReachedEnd(playheadMs: Int) -> Bool {
        mode != nil && playheadMs >= endMs
    }

    /// Clamped bounds with at least ``minimumSectionMs`` of material.
    public static func bounds(startMs: Int, endMs: Int) -> (start: Int, end: Int) {
        let start = max(0, SubtitleTime.clamp(startMs))
        return (start, max(start + minimumSectionMs, SubtitleTime.clamp(endMs)))
    }

    private mutating func reset() {
        mode = nil
        rowID = nil
        startMs = 0
        endMs = 0
    }
}
