import AppKit
import MultiLockOnSystemKit
import SwiftUI

/// 18c: small groups of captures that a change to one place needs, instead of every page.
extension Snapshot {
    /// STT Compare's list, its gallery with the real video, and the full frame, for a 16:9 and a 4:3 episode.
    static func captureSTTStage(model: AppModel, dir: String, mode: String) async {
        let previous = model.selectedJobUID
        guard let window = NSApp.windows.first(where: { $0.canBecomeMain && !$0.isSheet }) else { return }
        for (shape, frame) in [("16x9", NSSize(width: 1_280, height: 720)), ("4x3", NSSize(width: 960, height: 720))] {
            guard let sample = await openSTTStudioSample(model: model, frame: frame) else { return }
            let uids = sample.cues.map(\.uid), player = model.galleryPlayer
            let aspect = frame.width / frame.height
            // No jump, which would scroll the list to the line.
            model.selectedCueUID = uids[1]
            try? await Task.sleep(for: .seconds(1))
            if shape == "16x9" {
                capture(to: "\(dir)/stt-stage-list-\(mode).png")
                await captureKaraoke(model: model, sample: sample, window: window, dir: dir, mode: mode)
                model.goToCue(uids[1])
            }

            model.sttCompareViewMode = .gallery
            let isOpen = await wait { model.isGalleryVideoReady }
            try? await Task.sleep(for: .seconds(0.6))
            let start = sample.cues[1].startMs
            report("stt-gallery-video-\(shape)-\(mode)", isOpen && !player.isPlaying && abs(player.currentPlayheadMs() - start) <= 2,
                   "open \(isOpen), playing \(player.isPlaying), at \(player.currentPlayheadMs()) for \(start)")
            capture(to: "\(dir)/stt-stage-gallery-\(shape)-\(mode).png")
            checkShape("stt-picture", aspect, name: "stt-gallery-shape-\(shape)-\(mode)")
            if shape == "16x9" { await checkGalleryKeys(model: model, window: window, uids: uids, dir: dir, mode: mode) }
            for (cue, name) in [(3, "sign"), (4, "locked")] {
                model.goToCue(uids[cue])
                try? await Task.sleep(for: .seconds(0.8))
                capture(to: "\(dir)/stt-stage-gallery-\(shape)-\(name)-\(mode).png")
            }
            fill(sample.cues[1])
            model.goToCue(uids[1])
            try? await Task.sleep(for: .seconds(0.8))
            capture(to: "\(dir)/stt-stage-gallery-\(shape)-full-\(mode).png")
            checkOverflow(window, name: "stt-gallery-whole-\(shape)-\(mode)")
            await captureNotices(model: model, sample: sample, window: window, path: "\(dir)/stt-stage-gallery-\(shape)", mode: mode)

            model.sttCompareViewMode = .detailed
            model.goToCue(uids[1])
            let isClosed = await wait { model.galleryVideo == nil && player.loadedSource == nil }
            report("stt-gallery-closes-\(shape)-\(mode)", isClosed, "the player still holds its video")
            try? await Task.sleep(for: .seconds(1))
            if let handle = views(RowHandle.HandleView.self, in: window.contentView).first(where: { $0.rowID == uids[1] }) {
                let frame = handle.convert(handle.bounds, to: nil)
                await click(at: NSPoint(x: frame.maxX + Space.section, y: frame.midY), in: window)
            }
            if await wait({ window.attachedSheet != nil }), let sheet = window.attachedSheet {
                try? await Task.sleep(for: .seconds(1.2))
                capture(to: "\(dir)/stt-stage-lightbox-\(shape)-\(mode).png", window: sheet, area: "frame-sheet")
                checkShape("frame-picture", aspect, name: "stt-lightbox-shape-\(shape)-\(mode)")
                checkOverflow(sheet, name: "stt-lightbox-whole-\(shape)-\(mode)")
                // The shape is known only after the sheet has opened, and the sheet has to follow it.
                let behind = window.contentView?.bounds.size ?? .zero, size = CueFrameSheet.size(in: behind, aspectRatio: aspect)
                report("stt-lightbox-size-\(shape)-\(mode)", abs(sheet.frame.width - size.width) < 1 && abs(sheet.frame.height - size.height) < 1,
                       "\(sheet.frame.size) instead of \(size)")
                let isLive = await wait { model.galleryVideo?.isAtLine == true && !player.isPlaying }
                report("stt-lightbox-video-\(shape)-\(mode)", isLive && abs(player.currentPlayheadMs() - start) <= 2,
                       "live \(isLive), at \(player.currentPlayheadMs()) for \(start)")
                // Trash is red once the line has no lock.
                sample.cues[1].cueLocks = []
                try? await Task.sleep(for: .seconds(0.4))
                capture(to: "\(dir)/stt-stage-lightbox-\(shape)-unlocked-\(mode).png", window: sheet, area: "frame-sheet")
                // Undo puts back a new object for the line, so this comes after everything that uses the sample.
                if shape == "4x3" { await clickTrash(model: model, sample: sample, sheet: sheet, mode: mode) }
                await closeFullFrame(sheet, of: window, name: "\(shape)-\(mode)")
                if shape == "4x3" {
                    // The window goes on with the history of the sheet.
                    let knows = await wait { window.undoManager?.undoActionName == "Delete Cue" }
                    if knows { window.undoManager?.undo() }
                    let isBack = await wait { model.fetchCue(uid: uids[1]) != nil && model.selectedCueUID == uids[1] }
                    report("stt-lightbox-undo-\(mode)", knows && isBack, "⌘Z after the sheet: step \(knows), line back \(isBack)")
                }
            } else {
                print("SNAPSHOT missing stt-stage-lightbox-\(shape)-\(mode)")
            }
            if shape == "16x9" { await captureOffline(model: model, sample: sample, window: window, dir: dir, mode: mode) }
            await model.waitForCacheWrites()
            sample.remove(from: model.container.mainContext)
            model.selectedJobUID = previous
            try? await Task.sleep(for: .seconds(0.4))
        }
    }

    /// 18k: a click on Trash deletes the line and goes on with the next one, where the video waits too.
    private static func clickTrash(model: AppModel, sample: ClipSample, sheet: NSWindow, mode: String) async {
        let uid = sample.cues[1].uid, player = model.galleryPlayer
        // The last button of the last row.
        await click(at: NSPoint(x: sheet.frame.width - Space.xl - Space.md, y: Space.xl + Space.md), in: sheet)
        let isDeleted = await wait { model.fetchCue(uid: uid) == nil && model.galleryVideo?.isAtLine == true }
        let next = model.selectedCueUID.flatMap { model.fetchCue(uid: $0) }
        report("stt-lightbox-trash-\(mode)", isDeleted && next.map { abs(player.currentPlayheadMs() - $0.startMs) <= 2 } == true,
               "deleted \(isDeleted), at \(player.currentPlayheadMs()) for \(next?.startMs ?? -1)")
    }

    /// Esc closes the sheet. Without the keyboard, as behind a locked screen, that check fails and a click on Done closes it,
    /// so that the sheet does not cover the pages after it.
    static func closeFullFrame(_ sheet: NSWindow, of window: NSWindow, name: String) async {
        let hasKeys = await makeKey(sheet)
        press("\u{1B}", 53, in: sheet)
        let isClosed = await wait { window.attachedSheet == nil }
        report("stt-lightbox-esc-\(name)", isClosed, hasKeys ? "Esc leaves the sheet open, active \(NSApp.isActive)" : "another app keeps the focus")
        guard !isClosed else { return }
        await click(at: NSPoint(x: sheet.frame.width - Space.xl - Space.xxl, y: sheet.frame.height - Space.xl - Space.xxl / 2), in: sheet)
        report("stt-lightbox-done-\(name)", await wait { window.attachedSheet == nil }, "Done leaves the sheet open")
    }

    /// 18h: a line with everything it can have: three badges, a lock, a warning, two tracks and three transcripts.
    static func fill(_ cue: SubtitleCue) {
        (cue.cueLocks, cue.isVerified, cue.flagReasonsRaw) = ([.text], true, CueFlagReason.sttMeaningDivergence.rawValue)
        cue.sttEnglish = "Akari, wait for me before the gate closes!"
    }

    /// 18h: nothing in a window or sheet has to be scrolled down to see all of it.
    static func checkOverflow(_ window: NSWindow, name: String) {
        func all(in view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(all) }
        let wrong = (window.contentView.map(all) ?? []).filter { ($0.documentView?.frame.height ?? 0) > $0.contentView.bounds.height + 0.5 }
            // The sidebar and other lists that are longer than the window.
            .filter { $0.frame.width > LayoutMetric.stageEditorMinWidth - Space.sm }
        report(name, wrong.isEmpty, wrong.map { "\($0.documentView?.frame.size ?? .zero) in \($0.contentView.bounds.size)" }.joined(separator: ", "))
    }

    /// 18k: the notice in the editor of a line with everything a line can have and of a karaoke line without transcripts, two
    /// notices closed, and several lines picked in the filmstrip. Lines 11 and 12 say the same here.
    private static func captureNotices(model: AppModel, sample: ClipSample, window: NSWindow, path: String, mode: String) async {
        let job = sample.job.uid, song = sample.cues[8], twins = Array(sample.cues[10...]), before = sample.cues.map(CueEditState.init)
        let name = (path as NSString).lastPathComponent
        for cue in twins {
            (cue.editedText, cue.sttOriginal, cue.sttRomanized, cue.sttEnglish) = ("They already know it.", "もう知ってる。", "Mou shitteru.", "They already know.")
        }
        song.editedText = "Hoshi o tsukamu yume no naka e"
        song.song = SongTag(section: .op, isKaraoke: true)
        // Starts the search for near-duplicates, as an edit does.
        model.invalidateExportContext()
        let hasNotice = await wait { GridProbes.shared.probes["probe:near-duplicates"] != nil }
        try? await Task.sleep(for: .seconds(0.6))
        let stage = GridProbes.shared.probes["probe:stt-picture"], notice = GridProbes.shared.probes["probe:near-duplicates"]
        report("\(name)-notice-\(mode)", hasNotice && (notice?.x ?? 0) > (stage.map { $0.x + $0.width } ?? .infinity), "notice at \(notice.debugDescription)")
        capture(to: "\(path)-notice-full-\(mode).png")
        checkOverflow(window, name: "\(name)-notice-whole-\(mode)")

        model.seasonThemeNotices[job] = SeasonThemeNotice(
            songs: [.init(label: "OP1", source: "Ep 1", startMs: 7_100)], skippedLocked: 0, before: [:], after: [:]
        )
        try? await Task.sleep(for: .seconds(0.6))
        capture(to: "\(path)-notices-\(mode).png")
        checkOverflow(window, name: "\(name)-notices-whole-\(mode)")
        model.seasonThemeNotices[job] = nil

        let rows = model.sttCompareRows
        for (line, keys) in [(1, []), (4, .shift), (6, .command)] as [(Int, NSEvent.ModifierFlags)] {
            model.clickCue(rows[line], in: rows, modifiers: keys)
        }
        try? await Task.sleep(for: .seconds(0.6))
        report("\(name)-selection-\(mode)", model.lineSelection.ids.count == 5, "\(model.lineSelection.ids.count) lines")
        capture(to: "\(path)-selection-\(mode).png")
        checkOverflow(window, name: "\(name)-selection-whole-\(mode)")
        model.clickCue(rows[0], in: rows, modifiers: [])

        // A list shows lines without transcripts only when no line has any.
        for cue in sample.cues { (cue.sttOriginal, cue.sttRomanized, cue.sttEnglish) = ("", "", "") }
        model.goToCue(song.uid)
        try? await Task.sleep(for: .seconds(1))
        capture(to: "\(path)-notice-karaoke-\(mode).png")
        checkOverflow(window, name: "\(name)-notice-karaoke-whole-\(mode)")
        for (cue, state) in zip(sample.cues, before) { state.install(on: cue) }
        model.invalidateExportContext()
        model.goToCue(sample.cues[1].uid)
        try? await Task.sleep(for: .seconds(0.8))
    }

    /// 18h: a romanized song without red underlines, between lines that keep theirs. The tag takes them off and brings them back
    /// while the list is open.
    private static func captureKaraoke(model: AppModel, sample: ClipSample, window: NSWindow, dir: String, mode: String) async {
        let song = sample.cues[8], other = sample.cues[9]
        (song.editedText, other.editedText) = ("Hoshi o tsukamu , yume no naka e", "Ychko nevver came back.")
        song.song = SongTag(section: .op, isKaraoke: true)
        try? model.container.mainContext.save()
        func marks(_ cue: SubtitleCue) -> [String] {
            guard let text = views(SubtitleField.self, in: window.contentView).first(where: { $0.stringValue == cue.editedText })?.attributedStringValue
            else { return ["no text box"] }
            var found: [String] = []
            text.enumerateAttribute(.underlineStyle, in: NSRange(location: 0, length: text.length)) { style, range, _ in
                if style != nil { found.append((text.string as NSString).substring(with: range)) }
            }
            return found
        }
        model.goToCue(song.uid)
        let isRight = await wait { marks(song) == [" , "] && marks(other) == ["Ychko", "nevver"] }
        report("stt-karaoke-marks-\(mode)", isRight, "\(marks(song)) and \(marks(other))")
        try? await Task.sleep(for: .seconds(0.6))
        capture(to: "\(dir)/stt-stage-list-karaoke-\(mode).png", probes: false)
        model.setTag(.karaoke, false, on: [song.uid])
        report("stt-karaoke-off-\(mode)", await wait { marks(song).contains("tsukamu") && marks(song).contains(" , ") }, "\(marks(song))")
        model.setTag(.karaoke, true, on: [song.uid])
        report("stt-karaoke-on-\(mode)", await wait { marks(song) == [" , "] }, "\(marks(song))")
    }

    /// 18f: what stands in for a video on a drive that is away.
    private static func captureOffline(model: AppModel, sample: ClipSample, window: NSWindow, dir: String, mode: String) async {
        let cue = sample.cues[1], path = sample.job.sourcePath
        model.sttCompareViewMode = .gallery
        model.goToCue(cue.uid)
        _ = await wait { model.isGalleryVideoReady }
        AppModel.drawsSampleFrames = false
        sample.job.sourcePath = "/Volumes/Archive/Sample Show/Sample Show - 02 (1080p).mkv"
        _ = await wait { model.galleryVideo?.state == .missing }
        try? await Task.sleep(for: .seconds(0.8))
        capture(to: "\(dir)/stt-stage-gallery-offline-\(mode).png")
        model.sttCompareViewMode = .detailed
        try? await Task.sleep(for: .seconds(1))
        if let handle = views(RowHandle.HandleView.self, in: window.contentView).first(where: { $0.rowID == cue.uid }) {
            let frame = handle.convert(handle.bounds, to: nil)
            await click(at: NSPoint(x: frame.maxX + Space.section, y: frame.midY), in: window)
        }
        if await wait({ window.attachedSheet != nil }), let sheet = window.attachedSheet {
            try? await Task.sleep(for: .seconds(1.2))
            capture(to: "\(dir)/stt-stage-lightbox-offline-\(mode).png", window: sheet, area: "frame-sheet")
            await closeFullFrame(sheet, of: window, name: "offline-\(mode)")
        } else {
            print("SNAPSHOT missing stt-stage-lightbox-offline-\(mode)")
        }
        sample.job.sourcePath = path
        AppModel.drawsSampleFrames = true
    }

    /// 18f: the sign scan rate of an old install with its hint, and the Romanizer with its caption.
    static func captureEngineHints(model: AppModel, dir: String, modes: [String], openSettings: OpenSettingsAction) async {
        let engines = model.engines.configuration
        model.engines.update(actionName: "Snapshot", undoManager: nil) { $0.stage1TypesetSweepFPS = 1 }
        Stage1Card.opensInSnapshots = true
        openSettings()
        for mode in modes {
            NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
            model.settingsTab = .dependencies
            try? await Task.sleep(for: .seconds(0.4))
            model.settingsTab = .engines
            try? await Task.sleep(for: .seconds(0.8))
            for (target, page) in [("engines-sign-scan", "sign-scan"), ("engines-romanizer", "romanizer")] {
                model.settingsScrollTarget = nil
                try? await Task.sleep(for: .seconds(0.1))
                model.settingsScrollTarget = target
                try? await Task.sleep(for: .seconds(0.8))
                guard let settings = settingsWindow, settings.isVisible else {
                    print("SNAPSHOT missing Settings window for \(page)")
                    continue
                }
                capture(to: "\(dir)/settings-engines-\(page)-\(mode).png", window: settings)
            }
        }
        model.settingsScrollTarget = nil
        Stage1Card.opensInSnapshots = false
        model.engines.update(actionName: "Snapshot", undoManager: nil) { $0 = engines }
    }

    /// The picture has the shape of its video to within half a point, so no black bar can stand beside it.
    static func checkShape(_ probe: String, _ aspect: CGFloat, name: String) {
        guard let picture = GridProbes.shared.probes["probe:\(probe)"] else { return report(name, false, "no \(probe)") }
        report(name, abs(picture.width / aspect - picture.height) <= 0.5, "\(picture.width) × \(picture.height)")
        print("SNAPSHOT measure \(name): \(picture.width) × \(picture.height)")
    }

    /// Real key presses in the running app. Every one of them has a use or none at all, and none may make macOS beep.
    private static func checkGalleryKeys(model: AppModel, window: NSWindow, uids: [UUID], dir: String, mode: String) async {
        guard await makeKey(window, seconds: 20) else { return report("stt-gallery-keys-\(mode)", false, "another app keeps the focus") }
        let player = model.galleryPlayer, rows = model.sttCompareRows
        func start(_ uid: UUID) -> Int { model.fetchCue(uid: uid)?.startMs ?? -1 }
        func waits(at uid: UUID) async -> Bool {
            await wait { model.selectedCueUID == uid && !player.isPlaying && abs(player.currentPlayheadMs() - start(uid)) <= 2 }
        }
        model.goToCue(rows[4])
        guard await waits(at: rows[4]) else { return report("stt-gallery-keys-\(mode)", false, "at \(player.currentPlayheadMs())") }
        var wrong: [String] = []
        press(" ", 49, in: window)
        if await !wait({ player.isPlaying && player.currentPlayheadMs() > start(rows[4]) + 100 }) { wrong.append("Space did not play") }
        press("\u{F703}", 124, in: window)
        if await !waits(at: rows[5]) { wrong.append("→ is at \(player.currentPlayheadMs()), playing \(player.isPlaying)") }
        press(".", 47, in: window)
        // The line starts somewhere inside of a frame, so the next frame is less than one frame away.
        if await !wait({ player.currentPlayheadMs() > start(rows[5]) + 2 }) { wrong.append("period stayed at \(player.currentPlayheadMs())") }
        press(",", 43, in: window)
        if await !wait({ player.currentPlayheadMs() <= start(rows[5]) + 2 }) { wrong.append("comma stayed at \(player.currentPlayheadMs())") }
        press("\u{F702}", 123, in: window)
        if await !waits(at: rows[4]) { wrong.append("← is at \(player.currentPlayheadMs())") }
        report("stt-gallery-keys-\(mode)", wrong.isEmpty, wrong.joined(separator: ", "))

        // The controls fade while the video plays and come back with a pause.
        TheaterQCControls.hidesInSnapshots = true
        press(" ", 49, in: window)
        try? await Task.sleep(for: .seconds(3.4))
        capture(to: "\(dir)/stt-stage-gallery-playing-\(mode).png", window: window, probes: false)
        TheaterQCControls.hidesInSnapshots = false
        // Nothing in the gallery uses these, with or without a line to go to.
        for (key, code) in [("\u{1B}", 53), ("x", 7), ("\u{F700}", 126), ("4", 21)] as [(String, UInt16)] { press(key, code, in: window) }
        press("z", 6, [.command, .shift], in: window)
        model.goToCue(rows[0])
        _ = await waits(at: rows[0])
        press("\u{F702}", 123, in: window)
        report("stt-gallery-first-line-\(mode)", await waits(at: rows[0]), "← left the first line")
        // The menu keeps every shortcut that has something to do.
        guard let line = model.fetchCue(uid: rows[0]) else { return }
        let text = line.editedText
        model.editLine(text + "!", uid: line.uid, undoManager: window.undoManager)
        try? await Task.sleep(for: .seconds(0.2))
        press("z", 6, .command, in: window)
        report("stt-gallery-undo-\(mode)", await wait { line.editedText == text }, "⌘Z left “\(line.editedText)”")
    }

    /// The Dependencies tab: every role, and the models over the budget with their list closed and open.
    static func captureDependencies(model: AppModel, dir: String, modes: [String], openSettings: OpenSettingsAction) async {
        let cache = model.modelCache
        // One of the large ones is on disk, as after a change to a smaller budget.
        let large = LocalModelSections(cache.statuses, budgetGB: cache.effectiveBudgetGB).overBudget.last?.spec
        let folder = large.map { cache.rootDirectory.appending(path: $0.directoryName, directoryHint: .isDirectory) }
        if let folder {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? Data("{\"model_type\":\"gemma4\"}".utf8).write(to: folder.appending(path: "config.json"))
            try? Data(repeating: 0x2A, count: 131_072).write(to: folder.appending(path: "weights.safetensors"))
            cache.refresh()
        }
        openSettings()
        model.settingsTab = .dependencies
        try? await Task.sleep(for: .seconds(1))
        let sections = LocalModelSections(cache.statuses, budgetGB: cache.effectiveBudgetGB)
        for mode in modes {
            NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
            var targets = sections.groups.map { ($0.role.sectionID, "\($0.role)-first") }
            targets += sections.groups.compactMap { group in group.models.last.map { ($0.id, "\(group.role)") } }
            targets.append((DependenciesSettings.overBudgetModelsID, "over-budget-closed"))
            if let first = sections.overBudget.first { targets.append((first.id, "over-budget-open")) }
            if let last = sections.overBudget.last { targets.append((last.id, "over-budget-end")) }
            for (target, page) in targets {
                model.settingsScrollTarget = nil
                try? await Task.sleep(for: .seconds(0.1))
                model.settingsScrollTarget = target
                try? await Task.sleep(for: .seconds(0.8))
                guard let settings = settingsWindow, settings.isVisible else {
                    print("SNAPSHOT missing Settings window for \(page)")
                    continue
                }
                capture(to: "\(dir)/settings-dependencies-\(page)-\(mode).png", window: settings)
            }
            model.settingsScrollTarget = nil
            await captureWiredLimit(model: model, dir: dir, mode: mode)
        }
        if let folder { try? FileManager.default.removeItem(at: folder) }
        cache.refresh()
    }
}

extension Snapshot {
    /// 18n: one full edit, from the preset to the sheet, its Auto-Fix button and the notice on a song and on dialogue.
    static func captureThemeLyrics(model: AppModel, dir: String, mode: String) async {
        guard let window = NSApp.windows.first(where: { $0.canBecomeMain && !$0.isSheet }),
              let preset = model.fetchPresets().last else { return }
        let previous = model.selectedJobUID, saved = preset.series, slot = ThemeSlot(.op, 1)
        let lyrics = ThemeLyrics(
            japaneseLyrics: "風の中で聞こえる\n遠い海の声が\n\n夜明けの空へ\n光を探しに",
            romajiLyrics: "Kaze no naka de kikoeru\nTooi umi no koe ga\n\nYoake no sora e\nHikari o sagashi ni",
            englishLyrics: "I can hear it in the wind\nThe voice of a distant sea\n\nInto the morning sky\nIn search of light"
        )
        var series = saved
        series.themes = AnimeThemes(openings: [AnimeTheme(title: "Harbor Light")], endings: [AnimeTheme(title: "Evening Tide")])
        series.themes.setLyrics(lyrics, for: slot)
        preset.series = series
        model.selectedPresetUID = preset.uid
        model.expandedLyricsSlot = slot
        model.sidebar = .presetsGlossary
        try? await Task.sleep(for: .seconds(1))
        capture(to: "\(dir)/preset-lyrics-\(mode).png")
        guard let sample = await openSTTStudioSample(model: model) else { return }
        let job = sample.job.uid, song = sample.cues[8], second = sample.cues[9]
        model.assignPreset(preset, to: job)
        fill(sample.cues[1])
        song.song = SongTag(section: .op, isKaraoke: true)
        song.zoneRaw = "top"
        song.editedText = "Kaze no naka de kikocru"
        (song.sttOriginal, song.sttRomanized, song.sttEnglish) = ("風の中で聞こえる", "Kaze no naka de kikoeru", "I hear it in the wind")
        second.song = SongTag(section: .op)
        second.editedText = "The voice of a distant sec"
        (second.sttOriginal, second.sttRomanized, second.sttEnglish) = ("遠い海の声が", "Tooi umi no koe ga", "A distant sea calls")
        model.sttCompareViewMode = .gallery
        model.goToCue(song.uid)
        _ = await wait { model.isGalleryVideoReady }
        model.openThemeLyrics(for: job, section: song.song.section)
        if await wait({ window.attachedSheet != nil }), let sheet = window.attachedSheet {
            try? await Task.sleep(for: .seconds(0.8))
            capture(to: "\(dir)/gallery-lyrics-sheet-\(mode).png", window: sheet, area: "lyrics-sheet")
            await click(at: NSPoint(x: sheet.frame.width - 88, y: Space.xl + Space.md), in: sheet)
        }
        let applied = await wait { window.attachedSheet == nil && model.themeLyricsNotices[job]?.after.count == 2 }
        report("lyrics-fix-\(mode)", applied, "The sheet did not apply both corrections")
        model.themeLyricsSheet = nil
        for (name, cue) in [("song", song), ("dialogue", sample.cues[1])] {
            model.goToCue(cue.uid)
            try? await Task.sleep(for: .seconds(0.8))
            let note = GridProbes.shared.probes["probe:theme-lyrics-fixed"], picture = GridProbes.shared.probes["probe:stt-picture"]
            report("lyrics-card-\(name)-\(mode)", (note?.x ?? 0) > (picture.map { $0.x + $0.width } ?? .infinity), "Notice outside editor")
            capture(to: "\(dir)/gallery-lyrics-\(name)-\(mode).png")
            checkOverflow(window, name: "lyrics-whole-\(name)-\(mode)")
        }
        model.sttCompareViewMode = .detailed
        _ = await wait { model.galleryVideo == nil }
        model.themeLyricsNotices[job] = nil
        model.expandedLyricsSlot = nil
        preset.series = saved
        sample.remove(from: model.container.mainContext)
        model.selectedJobUID = previous
    }
}
