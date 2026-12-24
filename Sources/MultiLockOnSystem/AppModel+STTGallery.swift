import Foundation
import MultiLockOnSystemKit
import PsychoFrame

/// The episode that the gallery of STT Compare or its frame sheet plays, and where its video waits.
struct GalleryVideo: Equatable {
    enum State {
        /// Looks for the file, and waits for a player that is still closing.
        case opening
        case opened
        /// The episode has no video, or its drive is not connected. The view shows still frames.
        case missing
    }

    /// The view that shows it. When another one takes over, the one that leaves must not close its video.
    let owner: UUID
    let source: MediaSource?
    var state: State
    /// The start of the line in view.
    var cueMs: Int
    /// 18k: the player shows that line. Until then the still frame of the line covers the picture of the last one.
    var isAtLine = false
    /// Play was pressed on the way to the line.
    var playsAtLine = false
}

/// 18c: the real video in the gallery, and since 18k in the frame sheet. It always waits at the start of the line in view, so one press of Play plays that line.
extension AppModel {
    /// The first frame of the line can be seen, or the video plays.
    var isGalleryVideoReady: Bool {
        galleryVideo?.state == .opened && galleryPlayer.isFileLoaded && !galleryPlayer.isLoadingMedia
    }

    /// The shape of the open video.
    var galleryAspectRatio: Double? {
        guard isGalleryVideoReady, let size = galleryPlayer.probeResult?.displaySize, size.height > 0 else { return nil }
        return Double(size.width) / Double(size.height)
    }

    /// Opens the video of a line, or pauses the open one at the line's start.
    func showGalleryVideo(for cue: SubtitleCue, owner: UUID) {
        let source = theaterQCMediaSource(for: .job(cue.jobUID)), ms = cue.startMs
        if galleryVideo?.owner == owner, galleryVideo?.source == source {
            galleryVideo?.cueMs = ms
            galleryVideo?.isAtLine = false
            galleryVideo?.playsAtLine = false
            // The drive can be back by the next line.
            if galleryVideo?.state == .missing, let source { openGalleryVideo(source, owner: owner) } else { holdGalleryVideo() }
            return
        }
        galleryVideo = GalleryVideo(owner: owner, source: source, state: source == nil ? .missing : .opening, cueMs: ms)
        // The video of the last episode must not play on behind a still frame.
        if galleryPlayer.loadedSource != nil { teardownGalleryPlayer() }
        galleryOpenTask?.cancel()
        galleryHoldTask?.cancel()
        galleryHoldTask = nil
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
    ///
    /// One step seeks at once. A step that comes while the last one is still on its way waits a moment, so a held arrow key
    /// starts no seek for the lines that only pass by.
    func holdGalleryVideo() {
        guard isGalleryVideoReady, let video = galleryVideo else { return }
        let isRushed = galleryHoldTask != nil, player = galleryPlayer
        galleryHoldTask?.cancel()
        if !isRushed { player.hold(atMs: video.cueMs) }
        galleryHoldTask = Task { [weak self] in
            if isRushed {
                do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
                player.hold(atMs: video.cueMs)
            }
            // The clock moves when the seek lands. A line after the end of the video never gets there.
            let target = player.durationMs > 0 ? min(video.cueMs, player.durationMs) : video.cueMs
            let deadline = ContinuousClock.now + .seconds(1.5)
            while player.isPlaying || abs(player.currentPlayheadMs() - target) > 2, ContinuousClock.now < deadline {
                do { try await Task.sleep(for: .milliseconds(10)) } catch { return }
            }
            guard !Task.isCancelled, let self else { return }
            let plays = galleryVideo?.playsAtLine == true
            endGalleryHold()
            if plays { toggleGalleryPlayback() }
        }
    }

    /// The player is at the line, or someone moves it by hand.
    private func endGalleryHold() {
        galleryHoldTask?.cancel()
        galleryHoldTask = nil
        galleryVideo?.isAtLine = true
        galleryVideo?.playsAtLine = false
    }

    func toggleGalleryPlayback() {
        guard isGalleryVideoReady else { return }
        // On the way to a line, it plays from there and not from where the player happens to be.
        if galleryHoldTask != nil { galleryVideo?.playsAtLine.toggle(); return }
        if galleryPlayer.isPlaying { return galleryPlayer.pause() }
        pauseOtherPlaybackControllers(except: galleryPlayer)
        galleryPlayer.play()
    }

    /// Plays the line once from its start and stops at its end.
    func replayGalleryLine(_ cue: SubtitleCue) {
        guard isGalleryVideoReady else { return }
        endGalleryHold()
        pauseOtherPlaybackControllers(except: galleryPlayer)
        galleryPlayer.playRange(startMs: cue.startMs, endMs: cue.endMs, preRollMs: 0)
    }

    func stepGalleryFrame(by delta: Int) {
        guard isGalleryVideoReady else { return }
        endGalleryHold()
        galleryPlayer.stepFrame(by: delta)
    }

    func jumpGalleryVideo(byMs delta: Int) {
        guard isGalleryVideoReady else { return }
        endGalleryHold()
        galleryPlayer.seek(byMs: delta)
    }

    /// Follows the scrubber. The last one of a drag lands on the exact frame.
    func scrubGalleryVideo(toMs ms: Int, isFinal: Bool) {
        guard isGalleryVideoReady else { return }
        endGalleryHold()
        galleryPlayer.seekCoalesced(toSeconds: Double(ms) / 1_000, exact: isFinal)
    }

    /// Releases the decoder when the gallery or the sheet goes away.
    func closeGalleryVideo(owner: UUID) {
        guard galleryVideo?.owner == owner else { return }
        galleryOpenTask?.cancel()
        galleryHoldTask?.cancel()
        galleryHoldTask = nil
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
