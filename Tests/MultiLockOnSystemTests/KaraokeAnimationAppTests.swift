import AVFoundation
import AppKit
import MultiLockOnSystemKit
import PsychoFrame
import SwiftData
import SwiftUI
import Testing
@testable import MultiLockOnSystem

/// The animations of lines, without a window.
@Suite("19d-2 Karaoke animation of lines")
@MainActor
struct KaraokeAnimationLineTests {
    private static let neon = KaraokeAnimationPreset.combos[1]

    /// Three sung lines. The first two have syllables.
    private func page() throws -> (page: Page, undo: UndoManager, all: Set<UUID>) {
        let page = try Page(lines: 3, mode: .compact)
        for (cue, text) in zip(page.cues, ["ki mi", "no mo", "ko e"]) { cue.editedText = text }
        page.model.selectedCueUID = page.cues[0].uid
        page.model.spaceSyllablesEvenly(in: [page.cues[0].uid, page.cues[1].uid])
        return (page, UndoManager(), Set(page.cues.map(\.uid)))
    }

    @Test("A preset changes all timed lines in one undo step, leaves locked text and the look alone, and is kept for the next lines")
    func apply() throws {
        let (page, undo, all) = try page(), model = page.model, neon = Self.neon
        defer { page.close() }
        page.cues[1].cueLocks = .text
        let before = page.cues.map(\.karaoke)
        model.setKaraokeAnimation(neon.animation, fill: .ko, of: all, undoManager: undo)
        #expect(page.cues[0].karaoke?.animation == neon.animation && page.cues[0].karaoke?.tagStyle == .ko)
        #expect(page.cues[1].karaoke == before[1] && page.cues[2].karaoke == nil && page.cues.map(\.editedText) == ["ki mi", "no mo", "ko e"])
        #expect(page.cues[0].karaoke?.syllables == before[0]?.syllables && undo.undoActionName == "Karaoke Animation")
        undo.undo()
        #expect(page.cues.map(\.karaoke) == before && !undo.canUndo)
        undo.redo()
        #expect(page.cues[0].karaoke?.animation == neon.animation)
        // The records of an archive and a checkpoint.
        let record = CueEditState(page.cues[0]).record
        #expect(try JSONDecoder().decode(type(of: record), from: JSONEncoder().encode(record)).karaokeRaw == page.cues[0].karaokeRaw)
        #expect(CheckpointCueSnapshot(record: page.cues[0]).karaoke?.animation == neon.animation)

        // A single effect has no fill of its own.
        model.setKaraokeAnimation(KaraokeAnimationPreset.singles[0].animation, fill: nil, of: [page.cues[0].uid], undoManager: undo)
        #expect(page.cues[0].karaoke?.tagStyle == .ko && page.cues[0].karaoke?.animation.effectCount == 1)
        model.spaceSyllablesEvenly(in: [page.cues[2].uid])
        #expect(page.cues[2].karaoke?.animation.effectCount == 1 && page.cues[2].karaoke?.tagStyle == .ko)
    }

    @Test("A style changes the look and not the movement, and taking the animation away brings the plain line back")
    func style() throws {
        let (page, undo, _) = try page(), model = page.model, uid = page.cues[0].uid, plain = page.cues[0].karaokeRaw
        defer { page.close() }
        model.setKaraokeAnimation(Self.neon.animation, fill: nil, of: [uid], undoManager: undo)
        model.setKaraokeStyle(KaraokeStyle.presets[3], of: [uid], undoManager: undo)
        let style = try #require(page.cues[0].karaoke?.style)
        #expect(style.name == "Gold Stage" && style.animation == Self.neon.animation && model.subReviewTools.style == style)
        model.setKaraokeStyle(KaraokeStyle(), of: [uid], undoManager: undo)
        model.setKaraokeAnimation(.none, fill: nil, of: [uid], undoManager: undo)
        #expect(page.cues[0].karaokeRaw == plain, "Stored as before 19d-2")
    }

    @Test("Combinations are saved, replaced, copied and deleted, and are there again after a restart")
    func shelf() throws {
        let name = "mls-19d2-\(UUID().uuidString)", store = try #require(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        let shelf = SubReviewTools(defaults: store).animations, builtIn = KaraokeAnimationPreset.curated + KaraokeAnimationPreset.combos
        #expect(shelf.combinations == builtIn && shelf.singles == KaraokeAnimationPreset.singles)
        var mine = KaraokeAnimationChoice(fill: .k, animation: builtIn[2].animation)
        shelf.save(mine, named: "  Mine ")
        mine.animation.beats[.tilt] = KaraokeEffectAmount(intensity: 2, speed: 3)
        shelf.save(mine, named: "Mine")
        shelf.save(mine, named: "   ")
        #expect(shelf.saved.map(\.name) == ["Mine"] && mine.matches(shelf.saved[0]) && shelf.isSaved("Mine "))
        #expect(shelf.duplicate(mine, named: "Mine") == "Mine Copy" && shelf.duplicate(mine, named: "Mine") == "Mine Copy 2")
        // One of the app can be replaced, and comes back.
        shelf.save(mine, named: "Shonen Flash")
        #expect(shelf.combinations.filter { $0.name == "Shonen Flash" }.count == 1)
        let next = SubReviewTools(defaults: store).animations
        #expect(next.saved == shelf.saved && next.saved.count == 4)
        for name in ["Shonen Flash", "Mine Copy", "Mine Copy 2", "Mine", "Classic Sweep"] { next.delete(named: name) }
        #expect(SubReviewTools(defaults: store).animations.combinations == builtIn)
        store.set(Data("nonsense".utf8), forKey: KaraokeAnimationShelf.key)
        #expect(SubReviewTools(defaults: store).animations.saved.isEmpty)
    }

    @Test("While someone tries an animation, only the lines that Apply changes show it, and the script is the one of the export")
    func draft() async throws {
        let (page, undo, all) = try page(), model = page.model, shelf = model.subReviewTools.animations, neon = Self.neon
        defer { page.close() }
        page.cues[1].cueLocks = .text
        let raw = page.cues.map(\.karaokeRaw)
        model.editKaraokeAnimation(of: all)
        #expect(shelf.editing?.lines == all && shelf.draft?.lines == [page.cues[0].uid, page.cues[2].uid])
        #expect(shelf.draft?.choice == KaraokeAnimationChoice(fill: .kf))
        shelf.draft?.choice = KaraokeAnimationChoice(fill: .k, animation: neon.animation)
        let shown = page.cues.map { model.lineSubtitleCue(of: $0) }
        #expect(shown[0].karaoke?.animation == neon.animation && shown[1].karaoke?.animation == KaraokeAnimation.none)
        #expect(shown[2].karaoke?.syllables.map(\.text) == ["ko ", "e"], "Even syllables for a line without times")
        #expect(page.cues.map(\.karaokeRaw) == raw, "No line changed")
        shelf.editing = nil
        #expect(shelf.draft == nil && model.lineSubtitleCue(of: page.cues[0]).karaoke?.animation == KaraokeAnimation.none)

        model.setKaraokeAnimation(neon.animation, fill: .k, of: all, undoManager: undo)
        let applied = model.lineSubtitleCue(of: page.cues[0]), options = try #require(model.lineSubtitleOptions(of: page.cues[0].jobUID))
        #expect(applied == shown[0])
        let script = try #require(await LineSubtitle(cue: applied, options: options).script())
        #expect(script == ASSExporter.render([applied], options: options) && script.contains(#"\an5"#) && script.contains(#"\t("#))
        #expect(!script.contains(#"\p1"#) && ASSExporter.render([ExportableSubtitleCue(record: page.cues[0])], options: options).contains(#"\an5"#))
    }

    @Test("On the Karaoke page, a click and a whole drag of a slider are one undo step each")
    func karaokePage() throws {
        let page = try Page(lines: 1, mode: .compact), model = page.model, undo = UndoManager()
        defer { page.close() }
        undo.groupsByEvent = false
        func change(_ make: () -> Void) {
            let before = model.karaokeAnimationChoice
            undo.beginUndoGrouping()
            make()
            model.keepKaraokeAnimation(from: before, undoManager: undo)
            undo.endUndoGrouping()
        }
        change { model.karaokeAnimationChoice.use(Self.neon) }
        #expect(model.karaokeRenderConfig.animation == Self.neon.animation)
        change { for step in 1...10 { model.karaokeAnimationChoice.animation.beats[.glow]?.intensity = Double(step) / 5 } }
        #expect(model.karaokeRenderConfig.animation.beats[.glow]?.intensity == 2 && undo.undoActionName == "Karaoke Animation")
        undo.undo()
        #expect(model.karaokeRenderConfig.animation == Self.neon.animation)
        undo.undo()
        #expect(model.karaokeRenderConfig == KaraokeRenderConfig() && !undo.canUndo)
        undo.redo()
        #expect(model.karaokeRenderConfig.animation == Self.neon.animation)
    }
}

/// The animations on a real video in a window off the screen, without sound.
@Suite("19d-2 Karaoke animation on video", .serialized, .onScreen, .enabled(if: DependencyResolver.resolve(tool: .ffmpeg).executablePath != nil))
@MainActor
struct KaraokeAnimationVideoTests {
    private func makeClip() async throws -> URL {
        let ffmpeg = try #require(DependencyResolver.resolve(tool: .ffmpeg).executablePath)
        let clip = FileManager.default.temporaryDirectory.appending(path: "mls-19d2-\(UUID().uuidString).mkv")
        let output = try await LocalProcessBox().run(executable: ffmpeg, arguments: [
            "-nostdin", "-v", "error", "-f", "lavfi", "-i", "testsrc=s=320x180:r=25:d=6", "-c:v", "ffv1", clip.path,
        ])
        try #require(output.status == 0, "\(output.detail)")
        return clip
    }

    private func shoot(_ view: NSView?, _ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SHOTS"], let view, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
    }

    @Test("The sheet tries an animation on the live video, Cancel changes nothing, Apply is one step, and the page gets its video back",
          .timeLimit(.minutes(1)), arguments: [STTCompareViewMode.classic, .gallery])
    func sheet(_ mode: STTCompareViewMode) async throws {
        let clip = try await makeClip()
        defer { try? FileManager.default.removeItem(at: clip) }
        let page = try Page(lines: 3, mode: mode, video: clip), model = page.model, player = model.galleryPlayer, cue = page.cues[1]
        defer { page.close() }
        cue.editedText = "ki mi no"
        model.selectedCueUID = cue.uid
        model.spaceSyllablesEvenly(in: [cue.uid])
        func rects() -> [RenderedSubtitleRect] { player.engine.renderedSubtitleRects }
        func isPaused() -> Bool { model.galleryVideo?.isAtLine == true && !player.isPlaying && abs(player.currentPlayheadMs() - cue.startMs) <= 2 }
        try await page.wait("The line on the page") { isPaused() && rects().count == 1 }
        let owner = model.galleryVideo?.owner, plain = cue.karaokeRaw

        for isApplied in [false, true] {
            model.editKaraokeAnimation(of: [cue.uid])
            try await page.wait("The sheet with the video") { page.window.shownSheet != nil && model.galleryVideo?.owner != owner && isPaused() && !rects().isEmpty }
            if isApplied {
                let size = try #require(page.window.shownSheet?.contentView?.fittingSize)
                #expect(size.width <= 832 && size.height <= 528, "It fits the smallest window: \(size)")
            }
            // Each syllable has events of its own.
            // Many presets have a pop and a hop, so the search names the shelf too.
            model.subReviewTools.animations.gallery.search = "Pop & Hop More Combinations"
            try await page.press("Pop & Hop") { model.subReviewTools.animations.draft?.choice.animation == KaraokeAnimationPreset.combos[2].animation }
            // 21c: the video redraws on its frame and does not start.
            try await page.wait("Its syllables") { rects().count >= 3 }
            try await page.settle()
            #expect(isPaused() && !player.abLoopEnabled)
            if isApplied { shoot(page.window.shownSheet?.contentView, "animation-sheet-\(mode.rawValue)") }
            #expect(cue.karaokeRaw == plain)
            try await page.press("Duplicate") { model.subReviewTools.animations.isSaved("Pop & Hop Copy") }
            #expect(page.isEnabled("Save") == false, "It is saved")
            try await page.press("Delete") { model.subReviewTools.animations.saved.isEmpty }
            try await page.press(isApplied ? "Apply" : "Cancel") { page.window.shownSheet == nil }
            try await page.wait("The page has its video back") { model.galleryVideo?.owner == owner && isPaused() }
            #expect(cue.karaoke?.animation.isEmpty == !isApplied)
        }
        // The sheet is gone for good, and took nothing off the picture.
        try await page.settle()
        #expect(cue.karaoke?.animation == KaraokeAnimationPreset.combos[2].animation && cue.karaoke?.tagStyle == .k)
        model.toggleGalleryPlayback()
        try await page.wait("The animated line on the page") { rects().count >= 3 }
        player.pause()
        let undo = try #require(page.window.undoManager)
        #expect(undo.undoActionName == "Karaoke Animation")
        undo.undo()
        #expect(cue.karaokeRaw == plain)
        page.show(Text("Closed"))
        try await page.wait("Closed") { model.galleryVideo == nil }
        await model.galleryTeardownTask?.value
    }

    private struct FrameSheet: View {
        let index: CueReviewIndex

        var body: some View {
            CueFrameSheet(
                index: index, hygiene: CueHygieneIndex(), spelling: SpellcheckIndex(), layers: STTLayerVisibility(),
                window: CGSize(width: 1_160, height: 760), track: .constant(.enm)
            )
        }
    }

    @Test("Over Frame & Subtitle it takes the player too, a second call does nothing, and the frame has its video and line again after it",
          .timeLimit(.minutes(1)))
    func overFrameSheet() async throws {
        let clip = try await makeClip()
        defer { try? FileManager.default.removeItem(at: clip) }
        let page = try Page(lines: 2, mode: .detailed, video: clip), model = page.model, player = model.galleryPlayer, cue = page.cues[0]
        defer { page.close() }
        let index = CueReviewIndex(followsListOrder: true)
        index.rebuild(page.cues)
        index.refresh(filter: nil, search: "", chip: nil)
        model.selectedCueUID = cue.uid
        model.spaceSyllablesEvenly(in: [cue.uid])
        page.show(FrameSheet(index: index), size: CueFrameSheet.fitting(CGSize(width: 1_160, height: 760)))
        func rects() -> Int { player.engine.renderedSubtitleRects.count }
        try await page.wait("The frame sheet") { model.galleryVideo?.isAtLine == true && rects() == 1 }
        let owner = model.galleryVideo?.owner
        model.editKaraokeAnimation(of: [cue.uid])
        try await page.wait("The animation sheet") { page.window.shownSheet != nil && model.galleryVideo?.owner != owner && model.isGalleryVideoReady }
        model.subReviewTools.animations.draft?.choice.fill = .ko
        model.editKaraokeAnimation(of: [cue.uid])
        #expect(model.subReviewTools.animations.draft?.choice.fill == .ko)
        try await page.press("Cancel") { page.window.shownSheet == nil }
        try await page.wait("Back in the frame sheet") { model.galleryVideo?.owner == owner && model.galleryVideo?.isAtLine == true && rects() == 1 }
        try await page.settle()
        #expect(rects() == 1 && cue.karaoke?.tagStyle == .kf)
        page.show(Text("Closed"))
        try await page.wait("Closed") { model.galleryVideo == nil }
        await model.galleryTeardownTask?.value
    }

    @Test("The Karaoke page shows its script on the video, follows an animation, and hides it with Subtitle on Video", .timeLimit(.minutes(1)))
    func karaokePage() async throws {
        let clip = try await makeClip()
        defer { try? FileManager.default.removeItem(at: clip) }
        let page = try Page(lines: 1, mode: .compact, video: clip), model = page.model, player = model.karaokePreviewPlayer
        defer {
            UserDefaults.standard.removeObject(forKey: LineSubtitles.storageKey)
            page.close()
        }
        model.sidebar = .karaoke
        model.karaokeVideoURL = clip
        (model.karaokeVideoWidth, model.karaokeVideoHeight) = (320, 180)
        model.applyKaraokeDocument(KaraokeDocument(lines: [KaraokeLine(index: 0, startMs: 1_000, endMs: 4_000, text: "きみ", romaji: "ki mi", syllables: [
            KaraokeSyllable(text: "き", romaji: "ki ", durationCs: 150), KaraokeSyllable(text: "み", romaji: "mi", durationCs: 150),
        ])]), mediaPath: clip.path)
        page.show(KaraokePage().background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: 880, height: 1_400))
        func rects() -> Int { player.engine.renderedSubtitleRects.count }
        try await page.wait("The video") { player.isFileLoaded && !player.isLoadingMedia && !model.karaokePreviewScript.isEmpty }
        player.seek(toMs: 2_000)
        try await page.wait("Romaji and Japanese") { rects() == 2 }

        // 21d: the single live PsychoFrame surface stays mounted with the same paused frame.
        func viewports() -> [NSView] {
            func attached(in view: NSView) -> [NSView] {
                let here = view.layer?.sublayers?.contains(where: { $0 is AVSampleBufferDisplayLayer }) == true ? [view] : []
                return here + view.subviews.flatMap(attached)
            }
            return page.window.contentView.map(attached) ?? []
        }
        func displayLayers() -> [AVSampleBufferDisplayLayer] {
            func collect(in layer: CALayer) -> [AVSampleBufferDisplayLayer] {
                let here = (layer as? AVSampleBufferDisplayLayer).map { [$0] } ?? []
                return here + (layer.sublayers ?? []).flatMap(collect)
            }
            return page.window.contentView?.layer.map(collect) ?? []
        }
        try await page.wait("Live display attached") { viewports().count == 1 && displayLayers().count == 1 }
        let viewport = try #require(viewports().first)
        let displayLayer = try #require(displayLayers().first)
        #expect(viewport !== page.window.contentView, "Inspection reaches the player viewport rather than the hosting root")
        try await page.selectKaraoke(.lines) { page.describes("Timeline") }
        #expect(viewports() == [viewport] && displayLayers() == [displayLayer] && !player.isLoadingMedia && abs(player.currentPlayheadMs() - 2_000) <= 2)
        try await page.selectKaraoke(.lyrics) { page.describes("Japanese Lyrics") }
        #expect(viewports() == [viewport] && displayLayers() == [displayLayer] && !player.isLoadingMedia && abs(player.currentPlayheadMs() - 2_000) <= 2)
        model.subReviewTools.animations.gallery.search = "Pop & Hop"
        try await page.selectKaraoke(.style) { !page.buttons("Magical Girl").isEmpty }
        #expect(viewports() == [viewport] && displayLayers() == [displayLayer] && !player.isLoadingMedia && abs(player.currentPlayheadMs() - 2_000) <= 2)
        shoot(page.window.contentView, "animation-page")
        try await page.press("Pop & Hop") { model.karaokeRenderConfig.animation == KaraokeAnimationPreset.combos[2].animation }
        try await page.wait("A picture for each syllable") { rects() == 4 && model.karaokePreviewScript.contains(#"\an5"#) }
        #expect(!player.isPlaying && !player.abLoopEnabled && abs(player.currentPlayheadMs() - 2_000) <= 2, "21c: the video stays on its frame and redraws")
        let undo = try #require(page.window.undoManager)
        #expect(undo.undoActionName == "Karaoke Animation" && model.karaokeRenderConfig.tagStyle == .k)

        UserDefaults.standard.set(false, forKey: LineSubtitles.storageKey)
        try await page.wait("Off") { rects() == 0 }
        model.karaokeAnimationChoice.animation.beats[.glow] = KaraokeEffectAmount()
        try await page.settle()
        #expect(rects() == 0 && model.karaokePreviewScript.contains(#"\blur"#), "A change does not bring it back")
        UserDefaults.standard.set(true, forKey: LineSubtitles.storageKey)
        try await page.wait("On") { rects() == 4 }
        await model.teardownAllPlaybackControllers()
    }

    @Test("Every effect can be switched on and mixed, with sliders for its strength and speed", .timeLimit(.minutes(1)))
    func effects() async throws {
        let page = try Page(lines: 1, mode: .compact), model = page.model
        defer { page.close() }
        page.show(KaraokePage().background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: 880, height: 2_400))
        let gallery = model.subReviewTools.animations.gallery
        gallery.page = .customize
        try await page.selectKaraoke(.style) { !page.buttons("Current Settings").isEmpty }
        await gallery.effects.prepare()
        func animation() -> KaraokeAnimation { model.karaokeRenderConfig.animation }
        // A line effect has two results with the same title. VoiceOver distinguishes them by side.
        func pick(_ effect: KaraokeLineEffect, for side: KaraokeEffectBrowser.Part) async throws {
            gallery.effects.search = effect.title
            func match() -> NSObject? {
                page.buttons(effect.title).first { $0.ask("accessibilityValue") as? String == side.rawValue }
            }
            try await page.wait("\(effect.title) for \(side.rawValue)") { match() != nil }
            _ = try #require(match()).perform(NSSelectorFromString("accessibilityPerformPress"))
            try await page.wait("The result opens its gallery") { !gallery.effects.isSearching }
        }
        try await pick(.wipe, for: .entrance)
        #expect(animation().entrances[.wipe] != nil && animation().exits.isEmpty)
        try await page.press("Current Settings") { page.describes("Curtain Wipe Speed") }
        #expect(!page.describes("Curtain Wipe Intensity"), "A curtain opens all the way")
        try await pick(.slide, for: .exit)
        #expect(animation().exits[.slide] != nil && animation().entrances[.slide] == nil)
        gallery.effects.search = "Gentle Tilt"
        try await page.press("Gentle Tilt") { animation().effectCount == 3 }
        try await page.press("Current Settings") { page.describes("Gentle Tilt Intensity") }
        try page.adjust("Gentle Tilt Intensity", up: true)
        try await page.wait("Stronger") { (animation().beats[.tilt]?.intensity ?? 0) > 1 }
        page.window.setContentSize(CGSize(width: 880, height: 1_600))
        try await page.settle()
        shoot(page.window.contentView, "animation-effects")
        let undo = try #require(page.window.undoManager)
        while undo.canUndo { undo.undo() }
        #expect(animation().isEmpty)
    }
}
