import Foundation
import MultiLockOnSystemKit
import PsychoFrame

/// The episode that the gallery of STT Compare or its frame sheet plays, and where its video waits.
struct GalleryVideo: Equatable {
    enum State {
        /// Looks for the file, and waits for a player that is still closing.
        case opening
        case opened
        /// The episode has no video, or its drive is not connected. The view says **Media Offline**.
        case missing
    }

    /// The view that shows it. When another one takes over, the one that leaves must not close its video.
    let owner: UUID
    let source: MediaSource?
    let jobUID: UUID
    var state: State
    /// Where it waits, which is the start of the line in view until someone moves the video.
    var cueMs: Int
    /// 18k: the player shows that line. Until then its picture is the one of the last line, which 19c keeps out of sight.
    var isAtLine = false
    /// Play was pressed on the way to the line.
    var playsAtLine = false
    /// 18o: and so many frame steps.
    var stepsAtLine = 0
}

/// 18c: the real video in the gallery, and since 18k in the frame sheet. It always waits at the start of the line in view, so one press of Play plays that line.
extension AppModel {
    /// The first frame of the line can be seen, or the video plays.
    var isGalleryVideoReady: Bool {
        galleryVideo?.state == .opened && galleryPlayer.isFileLoaded && !galleryPlayer.isLoadingMedia
    }

    /// 19d-2: whether another view has the player at the moment, as a sheet over the page.
    func isGalleryVideoAway(from owner: UUID?) -> Bool {
        guard let owner, let video = galleryVideo else { return false }
        return video.owner != owner
    }

    /// The shape of the open video.
    var galleryAspectRatio: Double? {
        guard isGalleryVideoReady, let size = galleryPlayer.probeResult?.displaySize, size.height > 0 else { return nil }
        return Double(size.width) / Double(size.height)
    }

    /// 19c: the shape of the video of a line. Until it is open, or without one, what is known about the file decides.
    func lineVideoAspectRatio(of cue: SubtitleCue?) -> Double {
        galleryAspectRatio ?? cue.flatMap { fetchJob(uid: $0.jobUID) }?.probedMediaInfo.displayAspectRatioValue ?? 16 / 9
    }

    /// Opens the video of a line, or pauses the open one at the line's start.
    func showGalleryVideo(for cue: SubtitleCue, owner: UUID) {
        let source = theaterQCMediaSource(for: .job(cue.jobUID)), ms = galleryRange(of: cue).lowerBound
        if galleryVideo?.owner == owner, galleryVideo?.source == source {
            galleryVideo?.cueMs = ms
            galleryVideo?.isAtLine = false
            galleryVideo?.playsAtLine = false
            galleryVideo?.stepsAtLine = 0
            // The drive can be back by the next line.
            if galleryVideo?.state == .missing, let source { openGalleryVideo(source, owner: owner) } else { holdGalleryVideo() }
            return
        }
        galleryVideo = GalleryVideo(
            owner: owner, source: source, jobUID: cue.jobUID, state: source == nil ? .missing : .opening, cueMs: ms
        )
        // The video of the last episode must not play on out of sight.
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
            if exists { galleryPlayer.openVideo(source: source, initialSeekMs: playerMs(for: video)) }
        }
    }

    /// Pauses at the start of the line in view. Before the video is ready there is nothing to pause, so the view calls this
    /// again once it is.
    ///
    /// One step seeks at once. A step that comes while the last one is still on its way waits a moment, so a held arrow key
    /// starts no seek for the lines that only pass by.
    func holdGalleryVideo() {
        guard isGalleryVideoReady, let video = galleryVideo else { return }
        let isRushed = galleryHoldTask != nil, player = galleryPlayer, start = playerMs(for: video)
        galleryHoldTask?.cancel()
        if !isRushed { player.hold(atMs: start) }
        galleryHoldTask = Task { [weak self] in
            if isRushed {
                do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
                player.hold(atMs: start)
            }
            // The clock moves when the seek lands. A line after the end of the video never gets there.
            let target = player.durationMs > 0 ? min(start, player.durationMs) : start
            let deadline = ContinuousClock.now + .seconds(1.5)
            while player.isPlaying || abs(player.currentPlayheadMs() - target) > 2, ContinuousClock.now < deadline {
                do { try await Task.sleep(for: .milliseconds(10)) } catch { return }
            }
            guard !Task.isCancelled, let self else { return }
            let plays = galleryVideo?.playsAtLine == true, steps = galleryVideo?.stepsAtLine ?? 0
            endGalleryHold()
            if plays { toggleGalleryPlayback() } else if steps != 0 { player.stepFrame(by: steps) }
        }
    }

    /// The player is at the line, or someone moves it by hand.
    private func endGalleryHold() {
        galleryHoldTask?.cancel()
        galleryHoldTask = nil
        galleryVideo?.isAtLine = true
        galleryVideo?.playsAtLine = false
        galleryVideo?.stepsAtLine = 0
    }

    func toggleGalleryPlayback() {
        guard isGalleryVideoReady else { return }
        // On the way to a line, it plays from there and not from where the player happens to be.
        if galleryHoldTask != nil { galleryVideo?.playsAtLine.toggle(); return }
        if galleryPlayer.isPlaying { return galleryPlayer.pause() }
        pauseOtherPlaybackControllers(except: galleryPlayer)
        galleryPlayer.play()
    }

    /// Plays the line from its start and stops at its end.
    /// - Parameter loops: 19g: goes on from the start again, for the stage of the animation library.
    func replayGalleryLine(_ cue: SubtitleCue, loops: Bool = false) {
        guard isGalleryVideoReady else { return }
        endGalleryHold()
        pauseOtherPlaybackControllers(except: galleryPlayer)
        let timeline = episodeFrames(of: cue.jobUID).timeline, range = galleryRange(of: cue)
        // 19i: a line with a choreography is on screen before and after it is sung.
        let leads = (shownKaraoke(of: cue)?.animation ?? .none).shownLeads(startMs: range.lowerBound)
        galleryPlayer.playRange(
            startMs: timeline.playerMs(forMs: range.lowerBound - leads.inMs), endMs: timeline.playerMs(forMs: range.upperBound + leads.outMs), preRollMs: 0, loop: loops
        )
    }

    /// 18o: with frames on screen, a line starts at its first whole frame, so the video shows the number that the line has. A time
    /// between two frames would show the one before.
    private func galleryRange(of cue: SubtitleCue) -> ClosedRange<Int> {
        guard sttCompareTimingDisplay == .frames else { return cue.startMs...max(cue.startMs, cue.endMs) }
        let timeline = episodeFrames(of: cue.jobUID).timeline, range = frameRange(of: cue)
        return timeline.startMs(ofFrame: range.start)...timeline.endMs(ofFrame: range.end)
    }

    /// 18o: the exact times of the frames came after the video was paused at its line. It goes to the exact place, unless it is
    /// playing or someone moved it.
    func correctGalleryVideo(from old: VideoFrameTimeline) {
        guard let video = galleryVideo else { return }
        let place = old.playerMs(forMs: video.cueMs)
        let waits = galleryHoldTask != nil || !galleryPlayer.isPlaying && abs(galleryPlayer.currentPlayheadMs() - place) <= 2
        if sttCompareTimingDisplay == .frames, let cue = selectedCueUID.flatMap(fetchCue), cue.jobUID == video.jobUID,
           video.cueMs == old.startMs(ofFrame: old.snapRange(startMs: cue.startMs, endMs: cue.endMs).start) {
            galleryVideo?.cueMs = galleryRange(of: cue).lowerBound
        }
        if waits, let moved = galleryVideo, playerMs(for: moved) != place { holdGalleryVideo() }
    }

    /// 18o: the player counts from the first picture, and lines from the start of the file. Both are the same in most files.
    private func playerMs(for video: GalleryVideo) -> Int { episodeFrames(of: video.jobUID).timeline.playerMs(forMs: video.cueMs) }

    /// 18o: pauses at a frame that was just given to a line.
    func showGalleryFrame(_ frame: Int, of jobUID: UUID) {
        guard isGalleryVideoReady, galleryVideo?.jobUID == jobUID else { return }
        galleryVideo?.cueMs = episodeFrames(of: jobUID).timeline.startMs(ofFrame: frame)
        galleryVideo?.playsAtLine = false
        galleryVideo?.stepsAtLine = 0
        holdGalleryVideo()
    }

    /// A step on the way to a line counts from there.
    func stepGalleryFrame(by delta: Int) {
        guard isGalleryVideoReady else { return }
        if galleryHoldTask != nil { galleryVideo?.stepsAtLine += delta; return }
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
