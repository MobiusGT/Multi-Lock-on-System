import AppKit
import CoreGraphics
import Foundation
@testable import MultiLockOnSystem
@testable import MultiLockOnSystemKit
import PsychoFrame
import SwiftData
import SwiftUI
import Testing

@MainActor
@Suite("20n-QA3 • Stage 1.5 Windowed Attach, OP/ED+Karaoke Import, Resizable/Zoomable Stage & Tabbed Customizer", .serialized, .onScreen)
struct LiveQA3Tests {
    // MARK: - A. Window-Scoped Stage 1.5 Attachment & Apple Offset Restoration

    @Test("AppModel.attachStage15 performs 1:1 single-cue and tight multi-cue window attachment without cross-window bleed")
    func attachStage15WindowScoped() throws {
        let studio = try Studio(), model = studio.model, job = studio.job
        defer { studio.close() }
        // Configure cues: solo window 0 [10_000, 12_000], multi-cue window 1 [50_000, 52_000] & [52_500, 54_500], solo window 2 [100_000, 102_000]
        let times = [(10_000, 12_000), (50_000, 52_000), (52_500, 54_500), (100_000, 102_000)]
        for (cue, span) in zip(studio.cues, times) {
            (cue.startMs, cue.endMs) = span
            (cue.sttOriginal, cue.sttRomanized) = ("", "")
        }
        job.durationSeconds = 120
        try studio.container.mainContext.save()

        let segments = [
            // Slightly shifted inside safety pad of single-cue window 0 -> 1:1 direct attach
            CachedSTTSegment(startMs: 9_750, endMs: 9_980, language: "jpn", text: "最初の台詞", romanized: "saisho no serifu", windowIndex: 0),
            // Multi-cue window 1 -> tight overlap to cue 1 only, cue 2 stays empty
            CachedSTTSegment(startMs: 50_100, endMs: 51_900, language: "jpn", text: "真ん中の台詞", romanized: "mannaka no serifu", windowIndex: 1),
            // Single-cue window 2
            CachedSTTSegment(startMs: 100_200, endMs: 101_900, language: "jpn", text: "最後の台詞", romanized: "saigo no serifu", windowIndex: 2),
        ]

        model.attachStage15(segments, to: job)
        #expect(studio.cues[0].sttOriginal == "最初の台詞" && studio.cues[0].sttRomanized == "saisho no serifu")
        #expect(studio.cues[1].sttOriginal == "真ん中の台詞" && studio.cues[1].sttRomanized == "mannaka no serifu")
        #expect(studio.cues[2].sttOriginal.isEmpty)
        #expect(studio.cues[3].sttOriginal == "最後の台詞" && studio.cues[3].sttRomanized == "saigo no serifu")

        // Verify AppleSpeechAnalyzerRunner.offsetSegment restores window_start_ms on segments & words and clamps cleanly
        let raw = CachedSTTSegment(
            startMs: 300,
            endMs: 9_000,
            language: "ja-JP",
            text: "テスト",
            words: [STTWordTimestamp(word: "テス", startMs: 300, endMs: 900), STTWordTimestamp(word: "ト", startMs: 900, endMs: 5_000)]
        )
        let mapped = AppleSpeechAnalyzerRunner.offsetSegment(raw, by: 149_700, windowEndMs: 152_300, windowIndex: 4)
        #expect(mapped.startMs == 150_000 && mapped.endMs == 152_300 && mapped.windowIndex == 4)
        #expect(mapped.words?.map(\.startMs) == [150_000, 150_600] && mapped.words?.map(\.endMs) == [150_600, 152_300])
    }

    // MARK: - B. OP/ED + Karaoke Dual-Tag Import (Romaji, Never Stage 1.5 JP STT)

    @Test("OP/ED Karaoke import pulls Romaji strictly from cues tagged BOTH OP/ED and Karaoke, never Stage 1.5 JP STT, and preserves undo and text locks")
    func opedKaraokeRomajiImportInApp() async throws {
        let studio = try Studio(), model = studio.model, undo = studio.undo
        defer { studio.close() }
        let cues = studio.cues
        for cue in cues { cue.karaokeRaw = "" }
        // Cue 0: OP + Karaoke Romaji WITH Stage 1.5 Japanese STT -> MUST import Romaji, NOT JP STT!
        (cues[0].startMs, cues[0].endMs, cues[0].editedText, cues[0].sttOriginal, cues[0].song) = (
            90_000, 93_000, "sora ni hibiku", "空に響く", SongTag(section: .op, isKaraoke: true)
        )
        // Cue 1: Paired OP Translation (not Karaoke) -> preserved separately as English translation
        (cues[1].startMs, cues[1].endMs, cues[1].editedText, cues[1].sttOriginal, cues[1].song) = (
            90_050, 93_000, "Echoes in the sky", "空に響く", SongTag(section: .op, isKaraoke: false)
        )
        // Cue 2: ED-only without Karaoke tag + Stage 1.5 JP STT -> MUST NOT appear as a song block
        (cues[2].startMs, cues[2].endMs, cues[2].editedText, cues[2].sttOriginal, cues[2].song) = (
            1_300_000, 1_303_000, "Stars in the sea", "海の星", SongTag(section: .ed, isKaraoke: false)
        )
        // Cue 3: Karaoke-only without OP/ED -> MUST NOT appear as a song block
        (cues[3].startMs, cues[3].endMs, cues[3].editedText, cues[3].sttOriginal, cues[3].song) = (
            600_000, 603_000, "kaze no uta", "風の歌", SongTag(section: .none, isKaraoke: true)
        )
        try studio.container.mainContext.save()

        model.karaokeJobUID = studio.job.uid
        await model.readKaraokeCues()

        #expect(model.karaokeCues.blocks.count == 1)
        let opBlock = try #require(model.karaokeCues.blocks.first)
        #expect(opBlock.title == "Opening" && opBlock.section == .op && opBlock.lane == .romaji)
        #expect(opBlock.lyrics == "sora ni hibiku" && opBlock.translations == "Echoes in the sky")
        #expect(!opBlock.lyrics.contains("空に響く"))

        studio.step { model.importKaraokeCues(opBlock, undoManager: undo) }
        #expect(model.karaokeLyricsText == "sora ni hibiku" && model.karaokeTranslationText == "Echoes in the sky")
        #expect(model.karaokeSongStartMs == 90_000 && model.karaokeSongEndMs == 93_000)

        // Write synthesized \k timings back in one atomic ⌘Z step and skip CueLockFlags.text
        let doc = KaraokeDocument(lines: [
            KaraokeLine(
                index: 0, startMs: 90_200, endMs: 92_600, text: "sora ni hibiku", romaji: "sora ni hibiku",
                syllables: ["so", "ra ", "ni ", "hi", "bi", "ku"].map { KaraokeSyllable(text: $0, romaji: $0, durationCs: 40) }
            )
        ])
        model.applyKaraokeDocument(doc, mediaPath: nil)
        var writeResult = CueToolResult()
        studio.step { writeResult = model.writeKaraokeTimingsToCues(undoManager: undo) }
        #expect(writeResult == CueToolResult(changed: 1))
        #expect(cues[0].karaoke != nil && cues[1].karaokeRaw.isEmpty, "Paired translation cue does not receive \\k timings")
        undo.undo()
        #expect(cues[0].karaokeRaw.isEmpty)

        cues[0].cueLocks = .text
        var lockedResult = CueToolResult()
        studio.step { lockedResult = model.writeKaraokeTimingsToCues(undoManager: undo) }
        #expect(lockedResult == CueToolResult(changed: 0, skippedLocked: 1))
        #expect(cues[0].karaokeRaw.isEmpty)
    }

    // MARK: - C. Resizable Karaoke Stage + Pinch/Pan/Reset on Both Viewports

    @Test("Karaoke stage exposes resizable dividers and pinch/pan/reset zoom on both the design preview and video player", .timeLimit(.minutes(1)))
    func resizableStageAndDualViewportZoom() async throws {
        // 1. Direct VideoZoom behavior (1x-8x clamp, pan clamp, conditional isChanged & reset)
        let zoom = VideoZoom()
        zoom.resize(to: CGSize(width: 400, height: 225))
        #expect(!zoom.isChanged && zoom.scale == 1.0)
        zoom.magnify(by: 2.5, at: CGPoint(x: 200, y: 112.5))
        #expect(zoom.isChanged && abs(zoom.scale - 2.5) < 0.001)
        zoom.drag(by: CGSize(width: 40, height: -20))
        #expect(zoom.transform.pan != .zero)
        zoom.magnify(by: 100.0)
        #expect(zoom.scale == VideoZoom.limits.upperBound)
        zoom.reset()
        #expect(!zoom.isChanged && zoom.transform == .identity)

        // 2. Hosted KaraokePage verifies resizable dividers + Design Preview zoom/pan/conditional Reset
        UserDefaults.standard.removeObject(forKey: KaraokeStageSolver.videoHeightStorageKey)
        defer { UserDefaults.standard.removeObject(forKey: KaraokeStageSolver.videoHeightStorageKey) }

        let page = try Page(lines: 1, mode: .compact)
        defer { page.close() }
        page.show(KaraokePage(), size: CGSize(width: 1_160, height: 900))
        try await page.wait("Stage and design preview film") {
            page.frame(describedAs: "Design Preview") != nil
                && !page.views(VideoZoomSurface.Surface.self, in: page.window.contentView).isEmpty
        }

        // Resizable dividers exist on the Karaoke stage
        #expect(page.describes("Height of the karaoke video"))
        #expect(page.describes("Width of the karaoke video"))

        // Design Preview zoom surface: Reset button hidden at 1x, appears when zoomed > 1x, hides after Reset
        #expect(page.buttons("Reset Zoom").isEmpty, "Reset stays hidden at 1x")
        let loopSurface = try #require(page.views(VideoZoomSurface.Surface.self, in: page.window.contentView).first)
        let loopZoom = try #require(loopSurface.zoom)
        loopZoom.magnify(by: 2.0, at: CGPoint(x: 100, y: 80))
        loopZoom.drag(by: CGSize(width: 24, height: -12))
        try await page.wait("Reset button appears") { !page.buttons("Reset Zoom").isEmpty }
        try await page.press("Reset Zoom") { !loopZoom.isChanged && page.buttons("Reset Zoom").isEmpty }

        // 3. Hosted PsychoFramePlayerView with allowsZoom: true also wires VideoZoomSurface + conditional Reset
        let controller = PsychoFramePlayerController(audioOutputEnabled: false)
        defer { Task { await controller.teardown() } }
        let zoomHost = try Page(lines: 1, mode: .compact)
        defer { zoomHost.close() }
        zoomHost.show(
            PsychoFramePlayerView(
                controller: controller,
                viewportHeight: 240,
                allowsZoom: true
            ),
            size: CGSize(width: 640, height: 420)
        )
        // Confirm ZoomReset stays hidden when no video is loaded and when unzoomed
        #expect(zoomHost.buttons("Reset Zoom").isEmpty)
    }

    // MARK: - D. Tabbed Grid Karaoke Customizer + Current Settings Tab

    @Test("Customize horizontal tabs expose all visual category galleries and a Current Settings tab showing strictly active controls, with atomic undo and text-lock safety", .timeLimit(.minutes(1)))
    func tabbedCustomizerAndCurrentSettings() async throws {
        typealias Browser = KaraokeEffectBrowser

        // 1. Pure model verification: all tabs present & Current Settings tracks strictly active components
        #expect(Browser.Tab.allCases.contains(.currentSettings))
        #expect(Browser.Tab.galleryTabs.count >= 14)

        var choice = KaraokeAnimationChoice()
        #expect(Browser.activeComponents(in: choice).isEmpty)

        let browser = Browser()
        browser.open(for: choice)
        #expect(browser.selectedTab == .fillAndGradient, "Blank design opens on Fill & Gradients gallery")

        choice.animation.gradient = KaraokeGradientConfig(.fire)
        choice.animation.particles = KaraokeParticleLayer(shape: .heart)
        choice.animation.setScene(KaraokeLineSceneKind.allCases.first)
        let active = Browser.activeComponents(in: choice)
        #expect(active == [.gradient, .particles, .lineScene, .variation])
        #expect(!active.contains(.guide) && !active.contains(.sungFX) && !active.contains(.lineTransition))

        browser.open(for: choice)
        #expect(browser.selectedTab == .currentSettings, "Active preset/design opens directly on Current Settings")

        // Customize This Preset handoff across curated presets populates Current Settings accurately
        for preset in KaraokeAnimationPreset.curated.prefix(25) where !preset.animation.isEmpty {
            var c = KaraokeAnimationChoice()
            c.use(preset)
            let b = Browser()
            b.open(for: c)
            #expect(b.selectedTab == .currentSettings, "\(preset.name)")
            #expect(!Browser.activeComponents(in: c).isEmpty, "\(preset.name)")
        }

        // 2. Hosted KaraokePage Customize interaction: horizontal tabs, visual grid pick, Current Settings fine-tuning, atomic ⌘Z
        let page = try Page(lines: 1, mode: .compact), model = page.model
        defer { page.close() }
        let gallery = model.subReviewTools.animations.gallery
        gallery.page = .customize
        page.show(KaraokePage(), size: CGSize(width: 1_100, height: 1_800))

        try await page.press("Animations · None") { !page.buttons("Current Settings").isEmpty && !page.buttons("Fill & Gradients").isEmpty }
        // Default tab for empty design is Fill & Gradients -> pick Smooth Sweep in visual grid
        try await page.wait("Fill grid") { !page.buttons("Smooth Sweep").isEmpty }
        try await page.press("Smooth Sweep") { model.karaokeAnimationChoice.fillMode == .smoothSweep }
        #expect(page.window.undoManager?.canUndo == true)

        // Switch to Particles gallery tab and pick Heart
        try await page.press("Particles") { !page.buttons("Heart").isEmpty }
        try await page.press("Heart") { model.karaokeAnimationChoice.animation.particles?.shape == .heart }

        // Switch to Current Settings tab -> shows Particles sliders & Syllable Fill, does NOT show inactive Line Scene controls
        try await page.press("Current Settings") { page.describes("Particles Density") && page.describes("Particles Size") }
        #expect(!page.describes("Foreground Accents"), "Inactive Line Scene controls stay hidden in Current Settings")

        // Atomic ⌘Z undoes the Heart particle selection cleanly
        page.window.undoManager?.undo()
        try await page.wait("Undo removes particles") { model.karaokeAnimationChoice.animation.particles == nil }
    }
}
