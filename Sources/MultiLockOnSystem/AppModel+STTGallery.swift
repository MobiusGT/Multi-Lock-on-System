import Foundation
import MultiLockOnSystemKit
import PsychoFrame

/// The episode that the gallery of STT Compare plays, and where its video waits.
struct GalleryVideo: Equatable {
    enum State {
        /// Looks for the file, and waits for a player that is still closing.
        case opening
        case opened
        /// The episode has no video, or its drive is not connected. The gallery shows still frames.
        case missing
    }

    /// The view that shows it. When another one takes over, the one that leaves must not close its video.
    let owner: UUID
    let source: MediaSource?
    var state: State
    /// The start of the line in view.
    var cueMs: Int
}

/// 18c: the real video in the gallery. It always waits at the start of the line in view, so one press of Play plays that line.
extension AppModel {
    /// The first frame of the line can be seen, or the video plays.
    var isGalleryVideoReady: Bool {
        galleryVideo?.state == .opened && galleryPlayer.isFileLoaded && !galleryPlayer.isLoadingMedia
    }

    /// Opens the video of a line, or pauses the open one at the line's start.
    func showGalleryVideo(for cue: SubtitleCue, owner: UUID) {
        let source = theaterQCMediaSource(for: .job(cue.jobUID)), ms = cue.startMs
        if galleryVideo?.owner == owner, galleryVideo?.source == source {
            galleryVideo?.cueMs = ms
            // The drive can be back by the next line.
            if galleryVideo?.state == .missing, let source { openGalleryVideo(source, owner: owner) } else { holdGalleryVideo() }
            return
        }
        galleryVideo = GalleryVideo(owner: owner, source: source, state: source == nil ? .missing : .opening, cueMs: ms)
        // The video of the last episode must not play on behind a still frame.
        if galleryPlayer.loadedSource != nil { teardownGalleryPlayer() }
        galleryOpenTask?.cancel()
        if let source { openGalleryVideo(source, owner: owner) }
    }

    private func openGalleryVideo(_ source: MediaSource, owner: UUID) {
        let closing = galleryTeardownTask
        galleryOpenTask?.cancel()
        galleryOpenTask = Task { [weak self] in
            // A drive that sleeps can take seconds to answer.
            let exists = await BackgroundIO.run { Self.mediaExists(source) }
            await closing?.value
            guard !Task.isCancelled, let self, let video = galleryVideo, video.owner == owner, video.source == source else { return }
            galleryVideo?.state = exists ? .opened : .missing
            if exists { galleryPlayer.openVideo(source: source, initialSeekMs: video.cueMs) }
        }
    }

    /// Pauses at the start of the line in view. Before the video is ready there is nothing to pause, so the view calls this
    /// again once it is.
    func holdGalleryVideo() {
        guard isGalleryVideoReady, let video = galleryVideo else { return }
        galleryPlayer.hold(atMs: video.cueMs)
    }

    func toggleGalleryPlayback() {
        guard isGalleryVideoReady else { return }
        if galleryPlayer.isPlaying { return galleryPlayer.pause() }
        pauseOtherPlaybackControllers(except: galleryPlayer)
        galleryPlayer.play()
    }

    /// Plays the line once from its start and stops at its end.
    func replayGalleryLine(_ cue: SubtitleCue) {
        guard isGalleryVideoReady else { return }
        pauseOtherPlaybackControllers(except: galleryPlayer)
        galleryPlayer.playRange(startMs: cue.startMs, endMs: cue.endMs, preRollMs: 0)
    }

    /// Releases the decoder when the gallery goes away.
    func closeGalleryVideo(owner: UUID) {
        guard galleryVideo?.owner == owner else { return }
        galleryOpenTask?.cancel()
        galleryVideo = nil
        teardownGalleryPlayer()
    }

    private func teardownGalleryPlayer() {
        let player = galleryPlayer, previous = galleryTeardownTask
        galleryTeardownTask = Task {
            await previous?.value
            await player.teardown()
        }
    }

    private nonisolated static func mediaExists(_ source: MediaSource) -> Bool {
        switch source {
        case .file(let url): FileManager.default.fileExists(atPath: url.path)
        case .bdmvPlaylist(let folder, _, _): BDMVLocationDetector.detect(folder) != nil
        case .dvdTitle: false
        }
    }
}
