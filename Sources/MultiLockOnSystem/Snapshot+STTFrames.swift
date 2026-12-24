import AppKit
import MultiLockOnSystemKit
import SwiftUI

/// 18o: every view of STT Compare with frame numbers, once with short and once with the longest ones, and with times for
/// comparison. `APP_SNAPSHOT_PAGES=stt-frames`.
extension Snapshot {
    static func captureSTTFrames(model: AppModel, dir: String, mode: String) async {
        let previous = model.selectedJobUID, display = model.sttCompareTimingDisplay
        guard let window = NSApp.windows.first(where: { $0.canBecomeMain && !$0.isSheet }) else { return }
        for (shape, frame) in [("16x9", NSSize(width: 1_280, height: 720)), ("4x3", NSSize(width: 960, height: 720))] {
            guard let sample = await openSTTStudioSample(model: model, frame: frame) else { return }
            let job = sample.job.uid
            sample.cues[2].cueLocks = [.timing]
            model.sttCompareTimingDisplay = .frames
            let isRead = await wait { model.frameTimelines[job]?.state == .exact }
            let frames = model.episodeFrames(of: job)
            report("stt-frames-read-\(shape)-\(mode)", isRead, "\(frames.state), \(frames.timeline.label)")
            print("SNAPSHOT measure stt-frames-read-\(shape)-\(mode): \(frames.timeline.label), \(frames.timeline.frameCount ?? 0) frames")

            await captureViews(model: model, sample: sample, window: window, path: "\(dir)/stt-frames", shape: shape, mode: mode)
            if shape == "16x9" { await checkFrameEvents(model: model, sample: sample, window: window, mode: mode) }
            model.frameTimelines[job] = EpisodeFrames(timeline: longFrames(like: frames.timeline), state: .exact, path: frames.path)
            await captureViews(model: model, sample: sample, window: window, path: "\(dir)/stt-frames-long", shape: shape, mode: mode)
            model.frameTimelines[job] = frames
            if shape == "16x9" {
                model.sttCompareTimingDisplay = .time
                await captureViews(model: model, sample: sample, window: window, path: "\(dir)/stt-times", shape: shape, mode: mode)
            }
            await model.waitForCacheWrites()
            sample.remove(from: model.container.mainContext)
            model.selectedJobUID = previous
            try? await Task.sleep(for: .seconds(0.4))
        }
        model.sttCompareTimingDisplay = display
    }

    /// Frame numbers as long as they get, those of a film after 90 minutes. That many frames come before the first line.
    private static func longFrames(like timeline: VideoFrameTimeline) -> VideoFrameTimeline {
        let before = (0..<130_000).map { Double($0) * 0.000_003 }
        let after = (0..<240).map { timeline.startTime(ofFrame: $0) }.filter { $0 > 0.4 }
        return VideoFrameTimeline(frameStartTimes: before + after) ?? timeline
    }

    private static func captureViews(model: AppModel, sample: ClipSample, window: NSWindow, path: String, shape: String, mode: String) async {
        let uids = sample.cues.map(\.uid), aspect = shape == "4x3" ? 4.0 / 3 : 16.0 / 9, name = (path as NSString).lastPathComponent
        // The two lists do not depend on the shape of the video.
        for view in shape == "16x9" ? [STTCompareViewMode.detailed, .compact] : [] {
            model.sttCompareViewMode = view
            model.goToCue(uids[1])
            try? await Task.sleep(for: .seconds(0.9))
            // The list is at its top, however far the line was scrolled to.
            for list in views(ReusedRowScrollView.self, in: window.contentView) {
                let clip = list.contentView
                clip.scroll(to: clip.constrainBoundsRect(CGRect(origin: CGPoint(x: 0, y: -1_000), size: clip.bounds.size)).origin)
                list.reflectScrolledClipView(clip)
                list.rows.updateProbe()
            }
            try? await Task.sleep(for: .seconds(0.3))
            capture(to: "\(path)-\(view.rawValue)-\(mode).png")
        }
        for view in [STTCompareViewMode.classic, .gallery] {
            model.sttCompareViewMode = view
            model.goToCue(uids[1])
            _ = await wait { model.isGalleryVideoReady && model.galleryVideo?.isAtLine == true }
            try? await Task.sleep(for: .seconds(0.8))
            capture(to: "\(path)-\(view.rawValue)-\(shape)-\(mode).png")
            checkShape(view == .classic ? "classic-picture" : "stt-picture", aspect, name: "\(name)-\(view.rawValue)-shape-\(shape)-\(mode)")
            if view == .classic {
                checkPanes(window, name: "\(name)-classic-panes-\(shape)-\(mode)")
                await captureSelection(model: model, path: "\(path)-classic-\(shape)", mode: mode)
            } else {
                checkOverflow(window, name: "\(name)-gallery-whole-\(shape)-\(mode)")
            }
        }
        // The locked line, with a note about it.
        model.goToCue(uids[2])
        _ = await wait { model.galleryVideo?.isAtLine == true }
        model.nudgeFrame(by: 1, .start, of: uids[2])
        try? await Task.sleep(for: .seconds(0.6))
        capture(to: "\(path)-gallery-\(shape)-locked-\(mode).png")

        model.sttCompareViewMode = .detailed
        model.goToCue(uids[1])
        _ = await wait { model.galleryVideo == nil && model.galleryPlayer.loadedSource == nil }
        try? await Task.sleep(for: .seconds(1))
        if let handle = views(RowHandle.HandleView.self, in: window.contentView).first(where: { $0.rowID == uids[1] }) {
            let frame = handle.convert(handle.bounds, to: nil)
            await click(at: NSPoint(x: frame.maxX + Space.section, y: frame.midY), in: window)
        }
        guard await wait({ window.attachedSheet != nil }), let sheet = window.attachedSheet else {
            return print("SNAPSHOT missing \(name)-lightbox-\(shape)-\(mode)")
        }
        _ = await wait { model.galleryVideo?.isAtLine == true }
        try? await Task.sleep(for: .seconds(1.2))
        capture(to: "\(path)-lightbox-\(shape)-\(mode).png", window: sheet, area: "frame-sheet")
        checkShape("frame-picture", aspect, name: "\(name)-lightbox-shape-\(shape)-\(mode)")
        checkOverflow(sheet, name: "\(name)-lightbox-whole-\(shape)-\(mode)")
        await closeFullFrame(sheet, of: window, name: "\(name)-\(shape)-\(mode)")
    }

    /// Real keys and a real drag in **Classic**: two frames on, `[` and `]`, and the end of the line in the waveform.
    private static func checkFrameEvents(model: AppModel, sample: ClipSample, window: NSWindow, mode: String) async {
        let uid = sample.cues[5].uid, timeline = model.episodeFrames(of: sample.job.uid).timeline, player = model.galleryPlayer
        model.sttCompareViewMode = .classic
        model.goToCue(uid)
        _ = await wait { model.galleryVideo?.isAtLine == true && !player.isPlaying }
        guard let cue = model.fetchCue(uid: uid) else { return }
        let times = [cue.startMs, cue.endMs], first = timeline.frameIndex(atPlayerMs: player.currentPlayheadMs())
        if await makeKey(window) {
            for _ in 0..<2 { press(".", 47, in: window) }
            press("[", 33, in: window)
            let starts = await wait { cue.startMs == timeline.startMs(ofFrame: first + 2) }
            for _ in 0..<2 { press(".", 47, in: window) }
            press("]", 30, in: window)
            let ends = await wait { cue.endMs == timeline.endMs(ofFrame: first + 4) }
            let range = model.frameRange(of: cue)
            for _ in 0..<2 { window.undoManager?.undo() }
            let undone = [cue.startMs, cue.endMs] == times
            report("stt-frames-keys-\(mode)", starts && ends && range == FrameRange(start: first + 2, end: first + 4) && undone,
                   "[ \(starts), ] \(ends), \(range.label) from F \(first), undo \(undone)")
        } else {
            report("stt-frames-keys-\(mode)", false, "another app keeps the focus")
        }

        guard let strip = probeFrame("classic-waveform") else { return report("stt-frames-waveform-\(mode)", false, "no waveform") }
        guard await makeKey(window) else { return report("stt-frames-waveform-\(mode)", false, "another app keeps the focus") }
        let window0 = AudioWaveformExtractor.computeWindowRange(cueStartMs: cue.startMs, cueEndMs: cue.endMs, mediaDurationMs: nil)
        let scale = strip.width / CGFloat(window0.endMs - window0.startMs)
        // Inwards, because the next line starts where this one ends.
        await drag(from: CGPoint(x: strip.minX + scale * CGFloat(cue.endMs - window0.startMs), y: strip.midY),
                   by: CGSize(width: -scale * 250, height: 0), in: window)
        let moved = await wait { abs(cue.endMs - times[1] + 250) < 60 }
        let range = model.frameRange(of: cue), isExact = cue.endMs == timeline.endMs(ofFrame: range.end)
        window.undoManager?.undo()
        let undone = await wait { [cue.startMs, cue.endMs] == times }
        report("stt-frames-waveform-\(mode)", moved && isExact && undone, "moved \(moved), on a frame \(isExact), undo \(undone)")
    }
}
