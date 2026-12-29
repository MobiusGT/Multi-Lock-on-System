import AppKit
import MultiLockOnSystemKit
import SwiftUI

/// 18m: the picker with its four modes, and **Classic** with a 16:9 and a 4:3 video. `APP_SNAPSHOT_PAGES=stt-classic`.
extension Snapshot {
    static func captureSTTClassic(model: AppModel, dir: String, mode: String) async {
        let previous = model.selectedJobUID, splits = model.classicSplits
        guard let window = NSApp.windows.first(where: { $0.canBecomeMain && !$0.isSheet }) else { return }
        for (shape, frame) in [("16x9", NSSize(width: 1_280, height: 720)), ("4x3", NSSize(width: 960, height: 720))] {
            guard let sample = await openSTTStudioSample(model: model, frame: frame) else { return }
            let uids = sample.cues.map(\.uid), aspect = frame.width / frame.height, path = "\(dir)/stt-classic-\(shape)"
            // 18q: each of the three colors is in sight in every view.
            for (line, song) in [(1, SongTag(section: .op, isKaraoke: true)), (0, SongTag(section: .ed)), (2, SongTag(isKaraoke: true))] {
                sample.cues[line].song = song
            }
            if shape == "16x9" {
                for view in [STTCompareViewMode.detailed, .compact, .gallery] {
                    model.sttCompareViewMode = view
                    model.selectedCueUID = uids[1]
                    if view == .gallery { _ = await wait { model.isGalleryVideoReady } }
                    try? await Task.sleep(for: .seconds(0.9))
                    capture(to: "\(dir)/stt-classic-picker-\(view.rawValue)-\(mode).png")
                }
                await checkDisplayMenu(window, mode: mode)
            }
            model.sttCompareViewMode = .classic
            model.goToCue(uids[1])
            report("stt-classic-video-\(shape)-\(mode)", await isWaiting(at: sample.cues[1], model), "at \(model.galleryPlayer.currentPlayheadMs())")
            try? await Task.sleep(for: .seconds(0.8))
            capture(to: "\(path)-\(mode).png")
            checkShape("classic-picture", aspect, name: "stt-classic-shape-\(shape)-\(mode)")
            checkPanes(window, name: "stt-classic-panes-\(shape)-\(mode)")

            fill(sample.cues[1])
            await captureEpisodeNotices(model: model, sample: sample, path: path, mode: mode)
            checkPanes(window, name: "stt-classic-panes-full-\(shape)-\(mode)")
            await captureSelection(model: model, path: path, mode: mode)

            for (name, share) in [("wide", ClassicWorkspaceLayoutSolver.Splits(top: 0.9, video: 0.9)), ("small", .init(top: 0.1, video: 0.1))] {
                model.classicSplits = share
                try? await Task.sleep(for: .seconds(0.6))
                capture(to: "\(path)-\(name)-\(mode).png")
                checkShape("classic-picture", aspect, name: "stt-classic-shape-\(name)-\(shape)-\(mode)")
                checkPanes(window, name: "stt-classic-panes-\(name)-\(shape)-\(mode)")
            }
            model.classicSplits = .init()
            if shape == "16x9" {
                await checkClassicEvents(model: model, window: window, mode: mode)
                AppModel.drawsSampleFrames = false
                sample.job.sourcePath = "/Volumes/Archive/Sample Show/Sample Show - 02 (1080p).mkv"
                _ = await wait { model.galleryVideo?.state == .missing }
                try? await Task.sleep(for: .seconds(0.8))
                capture(to: "\(path)-offline-\(mode).png")
                AppModel.drawsSampleFrames = true
            }
            model.sttCompareViewMode = .detailed
            _ = await wait { model.galleryVideo == nil && model.galleryPlayer.loadedSource == nil }
            await model.waitForCacheWrites()
            sample.remove(from: model.container.mainContext)
            model.selectedJobUID = previous
            try? await Task.sleep(for: .seconds(0.4))
        }
        model.classicSplits = splits
    }

    /// 18q: the items of **Display** in the open menu. VoiceOver's press opens it, so the window need not be in front. A picture of
    /// a menu comes out white.
    private static func checkDisplayMenu(_ window: NSWindow, mode: String) async {
        var titles: [String] = []
        let token = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { note in
            guard let menu = note.object as? NSMenu else { return }
            nonisolated(unsafe) let open = menu
            // The menu keeps the event loop until it closes, so this timer has to run in its mode.
            let timer = Timer(timeInterval: 0.4, repeats: false) { _ in MainActor.assumeIsolated { open.cancelTracking() } }
            MainActor.assumeIsolated {
                titles = open.items.filter { !$0.isSeparatorItem }.map { ($0.state == .on ? "✓ " : "") + $0.title }
                RunLoop.main.add(timer, forMode: .common)
            }
        }
        func describe(_ isOn: Bool) {
            _ = NSApp.perform(
                NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: isOn as NSNumber, with: "AXEnhancedUserInterface"
            )
        }
        func ask(_ node: NSObject, _ method: String) -> Any? {
            let selector = NSSelectorFromString(method)
            return node.responds(to: selector) ? node.perform(selector)?.takeUnretainedValue() : nil
        }
        func find(in node: NSObject) -> NSObject? {
            if ask(node, "accessibilityRole") as? String == NSAccessibility.Role.menuButton.rawValue,
               (ask(node, "accessibilityTitle") as? NSAttributedString)?.string == "Display" { return node }
            return (ask(node, "accessibilityChildren") as? [NSObject] ?? []).lazy.compactMap(find).first
        }
        describe(true)
        let button = window.contentView.flatMap(find)
        _ = button?.perform(NSSelectorFromString("accessibilityPerformPress"))
        _ = await wait { !titles.isEmpty }
        try? await Task.sleep(for: .seconds(0.6))
        describe(false)
        NotificationCenter.default.removeObserver(token)
        report("stt-classic-display-\(mode)", ["✓ Original STT", "✓ Romanized", "✓ English STT", "Sort by Time", "Restore 1 Dismissed"]
            .allSatisfy(titles.contains), "\(titles), button \(button != nil)")
    }

    private static func isWaiting(at cue: SubtitleCue, _ model: AppModel) async -> Bool {
        await wait {
            model.galleryVideo?.isAtLine == true && !model.galleryPlayer.isPlaying
                && abs(model.galleryPlayer.currentPlayheadMs() - cue.startMs) <= 2
        }
    }

    /// Every part of the two upper panes is inside of its pane, and none is on top of another. The waveform is above the editor or
    /// below the video, and on neither.
    static func checkPanes(_ window: NSWindow, name: String) {
        window.contentView?.layoutSubtreeIfNeeded()
        var wrong: [String] = []
        for (pane, parts) in [
            ("classic-video", ["classic-picture"]),
            ("classic-editor", ["classic-timing", "classic-notes", "classic-actions"]),
        ] {
            guard let outer = probeFrame(pane)?.insetBy(dx: -0.5, dy: -0.5) else { wrong.append("no \(pane)"); continue }
            var end = outer.minY
            for part in parts {
                guard let inner = probeFrame(part) else { wrong.append("no \(part)"); continue }
                if !outer.contains(inner) { wrong.append("\(part) \(inner) leaves \(outer)") }
                if inner.minY < end - 0.5 { wrong.append("\(part) starts at \(inner.minY) before \(end)") }
                end = inner.maxY
            }
        }
        if let waveform = probeFrame("classic-waveform")?.insetBy(dx: 0.5, dy: 0.5) {
            for pane in ["classic-video", "classic-editor", "classic-list-divider"] where probeFrame(pane)?.intersects(waveform) == true {
                wrong.append("classic-waveform \(waveform) is on \(pane)")
            }
        } else {
            wrong.append("no classic-waveform")
        }
        report(name, wrong.isEmpty, wrong.joined(separator: ", "))
    }

    /// A line with everything a line can have, and two notices about its episode.
    private static func captureEpisodeNotices(model: AppModel, sample: ClipSample, path: String, mode: String) async {
        let twins = Array(sample.cues[10...]), before = twins.map(CueEditState.init), job = sample.job.uid
        for cue in twins { cue.editedText = "They already know it." }
        model.invalidateExportContext()
        model.seasonThemeNotices[job] = SeasonThemeNotice(
            songs: [.init(label: "OP1", source: "Ep 1", startMs: 7_100)], skippedLocked: 0, before: [:], after: [:]
        )
        report("\((path as NSString).lastPathComponent)-notices-\(mode)", await wait { GridProbes.shared.probes["probe:near-duplicates"] != nil },
               "no notice in the editor")
        try? await Task.sleep(for: .seconds(0.8))
        capture(to: "\(path)-notices-\(mode).png")
        model.seasonThemeNotices[job] = nil
        for (cue, state) in zip(twins, before) { state.install(on: cue) }
        model.invalidateExportContext()
        _ = await wait { GridProbes.shared.probes["probe:near-duplicates"] == nil }
    }

    static func captureSelection(model: AppModel, path: String, mode: String) async {
        let rows = model.sttCompareRows
        for (line, keys) in [(1, []), (4, .shift), (6, .command)] as [(Int, NSEvent.ModifierFlags)] {
            model.clickCue(rows[line], in: rows, modifiers: keys)
        }
        try? await Task.sleep(for: .seconds(0.6))
        capture(to: "\(path)-selection-\(mode).png")
        model.clickCue(rows[1], in: rows, modifiers: [])
    }

    /// Real clicks, keys and drags: a click on a row, ↓ and ↑, both dividers with their double-click, and the waveform.
    private static func checkClassicEvents(model: AppModel, window: NSWindow, mode: String) async {
        let rows = model.sttCompareRows
        // Only the keys need a window in front.
        if await makeKey(window) {
            try? await Task.sleep(for: .seconds(0.4))
            if let grip = views(RowHandle.HandleView.self, in: window.contentView).first(where: { $0.rowID == rows[2] }) {
                // 20s: left of the text, where a click only selects.
                await click(at: grip.convert(NSPoint(x: LayoutMetric.classicTagsInset - Space.md, y: grip.bounds.midY), to: nil), in: window)
            }
            let clicked = await wait { model.selectedCueUID == rows[2] }
            press("\u{F701}", 125, in: window)
            let down = await wait { model.selectedCueUID == rows[3] }
            press("\u{F700}", 126, in: window)
            let up = await wait { model.selectedCueUID == rows[2] }
            let follows = if let cue = model.fetchCue(uid: rows[2]) { await isWaiting(at: cue, model) } else { false }
            report("stt-classic-keys-\(mode)", clicked && down && up && follows, "click \(clicked), ↓ \(down), ↑ \(up), video \(follows)")
            // 20s: one click on the text opens its box, and Esc closes it.
            if let grip = views(RowHandle.HandleView.self, in: window.contentView).first(where: { $0.rowID == rows[2] }) {
                await click(at: grip.convert(NSPoint(x: LayoutMetric.classicTextInset + Space.xl, y: grip.bounds.midY), to: nil), in: window)
                func hasBox() -> Bool { (window.firstResponder as? NSTextView)?.isDescendant(of: grip.enclosingScrollView ?? grip) == true }
                let opened = await wait { hasBox() }
                press("\u{1B}", 53, in: window)
                let closed = await wait { !hasBox() }
                report("stt-classic-click-\(mode)", opened && closed && model.selectedCueUID == rows[2], "opened \(opened), closed \(closed)")
            }
        } else {
            report("stt-classic-keys-\(mode)", false, "another app keeps the focus")
            model.stepToCue(rows[2])
            if let cue = model.fetchCue(uid: rows[2]) { _ = await isWaiting(at: cue, model) }
        }
        await checkWaveform(model: model, window: window, mode: mode)

        // The smallest window has no room to give.
        guard window.frame.height > 700 else { return }
        let before = model.classicSplits
        for (name, distance) in [("classic-list-divider", CGSize(width: 0, height: -40)), ("classic-editor-divider", CGSize(width: -60, height: 0))] {
            guard let start = probeFrame(name) else { report("stt-classic-divider-\(mode)", false, "no \(name)"); continue }
            await drag(from: CGPoint(x: start.midX, y: start.midY), by: distance, in: window)
            try? await Task.sleep(for: .seconds(0.5))
            let end = probeFrame(name) ?? .zero
            let moved = abs(end.midX - start.midX - distance.width) <= 2 && abs(end.midY - start.midY - distance.height) <= 2
            for count in [1, 2] { await drag(from: CGPoint(x: end.midX, y: end.midY), by: .zero, clicks: count, in: window) }
            let reset = await wait { model.classicSplits == before }
            report("stt-\(name)-\(mode)", moved && reset, "moved \(moved) from \(start) to \(end), reset \(reset), now \(model.classicSplits)")
        }
    }

    /// A click on the waveform moves the video. A drag of an edge moves that time, one undo takes it back, and a locked time stays.
    private static func checkWaveform(model: AppModel, window: NSWindow, mode: String) async {
        guard let cue = model.selectedCueUID.flatMap(model.fetchCue), let strip = probeFrame("classic-waveform") else {
            return report("stt-classic-waveform-\(mode)", false, "no waveform")
        }
        let times = [cue.startMs, cue.endMs], locks = cue.cueLocks
        let range = AudioWaveformExtractor.computeWindowRange(cueStartMs: cue.startMs, cueEndMs: cue.endMs, mediaDurationMs: nil)
        func place(_ ms: Int) -> CGPoint {
            CGPoint(x: strip.minX + strip.width * CGFloat(ms - range.startMs) / CGFloat(range.endMs - range.startMs), y: strip.midY)
        }
        let target = cue.endMs + 600, width = strip.width * 400 / CGFloat(range.endMs - range.startMs)
        await drag(from: place(target), by: .zero, in: window)
        let seeks = await wait { abs(model.galleryPlayer.currentPlayheadMs() - target) < 60 } && [cue.startMs, cue.endMs] == times
        await drag(from: place(cue.endMs), by: CGSize(width: width, height: 0), in: window)
        let drags = await wait { abs(cue.endMs - times[1] - 400) < 60 && cue.startMs == times[0] }
        window.undoManager?.undo()
        let undone = await wait { [cue.startMs, cue.endMs] == times }
        cue.cueLocks = [.timing]
        try? await Task.sleep(for: .seconds(0.3))
        await drag(from: place(cue.endMs), by: CGSize(width: width, height: 0), in: window)
        try? await Task.sleep(for: .seconds(0.3))
        let holds = [cue.startMs, cue.endMs] == times
        cue.cueLocks = locks
        report(
            "stt-classic-waveform-\(mode)", seeks && drags && undone && holds,
            "click \(seeks) at \(model.galleryPlayer.currentPlayheadMs()) for \(target), drag \(drags), undo \(undone), lock \(holds), \([cue.startMs, cue.endMs]) of \(times)"
        )
    }

    static func probeFrame(_ name: String) -> CGRect? {
        GridProbes.shared.probes["probe:\(name)"].map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
    }

    /// Presses the mouse at a point measured from the top left corner of the window, moves it and lets go.
    static func drag(from start: CGPoint, by distance: CGSize, clicks: Int = 1, in window: NSWindow) async {
        guard let height = window.contentView?.bounds.height else { return }
        let steps = distance == .zero ? [] : (1...8).map { CGFloat($0) / 8 }
        for (type, part) in [(.leftMouseDown, 0)] + steps.map({ (.leftMouseDragged, $0) }) + [(.leftMouseUp, 1)] as [(NSEvent.EventType, CGFloat)] {
            let event = NSEvent.mouseEvent(
                with: type, location: NSPoint(x: start.x + distance.width * part, y: height - start.y - distance.height * part), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                clickCount: clicks, pressure: 1
            )
            if let event { NSApp.postEvent(event, atStart: false) }
            if distance != .zero { try? await Task.sleep(for: .seconds(0.03)) }
        }
    }
}
