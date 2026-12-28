import AppKit
import CoreGraphics
import Foundation
@testable import MultiLockOnSystem
@testable import MultiLockOnSystemKit
import os
import PsychoFrame
import SwiftData
import SwiftUI
import Testing

// MARK: - B Doubtful words and Frame & Subtitle

@MainActor
@Suite("20n-QA2 • OCR confidence and Frame & Subtitle", .serialized, .onScreen)
struct LiveQA2Tests {
    // MARK: B2, B3

    @Test("Doubtful words and marks flag a line and lower its confidence. Names of the show do not, and locked, approved and sung lines stay as they are")
    func ocrText() throws {
        let studio = try Studio(), model = studio.model, job = ExtractionJob(title: "Episode 3", sourcePath: "", status: .completed)
        defer { studio.close() }
        let preset = try #require(model.resolvedPreset(for: studio.job))
        preset.glossaryEntries = [ShowGlossaryEntry(term: "Hoshimiya", readingOrAlias: "Hoshi", category: "Name")]
        preset.characterSheet = ShowCharacterSheet(characters: [CharacterSheetEntry(canonicalName: "Tamaki")])
        (job.presetUID, job.presetName) = (preset.uid, preset.name)
        model.container.mainContext.insert(job)
        let texts = [
            "Hello there, my friend.", "Helo there, my frend.", "Tamaki-san, Hoshimiya is here.", "Wait. what happened?", "Let's go, They are waiting.", "I'm Helo.", "The wrold is lost.", "Sora ni hibbiku.",
        ]
        let cues = texts.enumerated().map { place, text in
            SubtitleCue(jobUID: job.uid, index: place + 1, startMs: place * 3_000, endMs: place * 3_000 + 2_500, engineAText: text, engineBText: "", editedText: text)
        }
        for cue in cues { (cue.stage2Confidence, cue.isVerified) = (0.99, false); model.container.mainContext.insert(cue) }
        cues[5].cueLocks = .text
        cues[6].userApprovedText = true
        cues[7].song = SongTag(section: .op, isKaraoke: true)
        try model.container.mainContext.save()
        model.checkOCRText(for: job.uid)

        #expect(cues.map { $0.flagReasons.contains { OCRTextConfidence.isFinding($0) } } == [false, true, false, true, true, false, false, false], "\(cues.map(\.flagReasonsRaw))")
        #expect(cues[1].flagReasons.contains("Possible Misspelling: “Helo”, “frend”") && cues[3].flagReasonsRaw.contains("“Wait. what”") && cues[4].flagReasonsRaw.contains("“go, They”"))
        #expect(cues[1].textConfidence < 0.88 && cues[3].textConfidence < 0.88 && cues[0].textConfidence == cues[2].textConfidence && cues[1].textConfidence < cues[0].textConfidence)
        #expect(cues.map(\.editedText) == texts, "No text changes")
        // Twice is once, and a correction takes the flag away.
        let first = cues[1].textConfidence
        model.checkOCRText(for: job.uid)
        #expect(cues[1].textConfidence == first)
        cues[1].editedText = "Hello there, my friend."
        model.checkOCRText(for: job.uid, onlyFlagged: true)
        #expect(!cues[1].flagReasonsRaw.contains("“") && cues[1].textConfidence > first)
    }

    // MARK: B4

    @Test("A click on the window behind the sheet closes it, except for its edges, its title bar and whatever is open over the sheet") func clickAway() {
        let size = CGSize(width: 1_000, height: 700), content = CGRect(x: 0, y: 0, width: 1_000, height: 640)
        func answer(_ x: CGFloat, _ y: CGFloat, isBehind: Bool = true, isCovered: Bool = false) -> SheetClickAwayMonitor.Answer {
            SheetClickAwayMonitor.answer(point: CGPoint(x: x, y: y), window: size, content: content, isBehind: isBehind, isCovered: isCovered)
        }
        #expect(answer(40, 300) == .close && answer(500, 670) == .closeAndPass, "The title bar still moves the window")
        #expect(answer(2, 300) == .ignore && answer(998, 300) == .ignore && answer(500, 698) == .ignore, "An edge resizes the window")
        #expect(answer(40, 300, isBehind: false) == .ignore, "In the sheet, or in another window")
        #expect(answer(40, 300, isCovered: true) == .ignore, "A popover or a second sheet is open")
    }

    @Test("Frame & Subtitle keeps what is being typed when a click outside closes it, and opens again", .timeLimit(.minutes(1))) func clickOutsideFrame() async throws {
        let page = try Page(lines: 3, mode: .classic)
        defer { page.close() }
        page.model.selectedCueUID = page.cues[0].uid
        page.show(STTComparePage(), size: CGSize(width: 1_160, height: 760))
        let list = try await page.list()
        func open() async throws -> SheetClickAwayMonitor.Host {
            let grip = try list.handle(page.cues[0].uid)
            let click = try #require(NSEvent.mouseEvent(
                with: .rightMouseDown, location: grip.convert(CGPoint(x: grip.bounds.midX, y: grip.bounds.midY), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: page.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
            let menu = try #require(grip.menu(for: click)), item = try #require(menu.items.firstIndex { $0.title == "Open Frame & Subtitle" })
            menu.performActionForItem(at: item)
            try await page.wait("The sheet") { page.window.shownSheet != nil }
            var host: SheetClickAwayMonitor.Host?
            try await page.wait("The monitor") {
                host = page.views(SheetClickAwayMonitor.Host.self, in: page.window.shownSheet?.contentView).first
                return host != nil
            }
            host?.behind = page.window
            return host!
        }
        let host = try await open(), sheet = try #require(page.window.shownSheet)
        var field: NSTextField?
        try await page.wait("The line") {
            field = page.views(NSTextField.self, in: sheet.contentView).first { $0.stringValue == "Line 1" }
            return field != nil
        }
        try await page.settle()
        sheet.makeFirstResponder(field)
        try #require(sheet.firstResponder as? NSTextView).insertText("Now ", replacementRange: NSRange(location: 0, length: 0))
        #expect(!host.takes(windowNumber: sheet.windowNumber, point: CGPoint(x: 200, y: 200)) && page.window.shownSheet != nil, "A click inside does nothing")
        #expect(host.takes(windowNumber: page.window.windowNumber, point: CGPoint(x: 200, y: 200)), "The list below does not get the click")
        try await page.wait("The sheet closes") { page.window.shownSheet == nil }
        #expect(page.cues[0].editedText == "Now Line 1" && page.model.pendingCueEdit == nil && !page.container.mainContext.hasChanges)
        #expect(!page.model.galleryPlayer.isPlaying)
        // The button has no memory of the sheet that a click closed.
        let again = try await open()
        #expect(again !== host && again.takes(windowNumber: page.window.windowNumber, point: CGPoint(x: 200, y: 200)))
        try await page.wait("It closes again") { page.window.shownSheet == nil }
    }
}

// MARK: - C The Karaoke page

@MainActor
@Suite("20n-QA2 • Karaoke Studio and Synthesis", .serialized, .onScreen)
struct LiveQA2KaraokeTests {
    private typealias Browser = KaraokeEffectBrowser

    // MARK: C5, C6, C8

    @Test("The page starts with the stage, has no “No AI”, and Customize This Preset takes a preset over with everything in it", .timeLimit(.minutes(1))) func page() async throws {
        let page = try Page(lines: 1, mode: .compact), model = page.model, gallery = model.subReviewTools.animations.gallery
        defer { page.close() }
        page.show(KaraokePage(), size: CGSize(width: 1_100, height: 1_400))
        try await page.wait("The stage") { page.frame(describedAs: "Design Preview") != nil }
        #expect(!page.describes("No AI"))
        let loop = try #require(page.frame(describedAs: "Design Preview")), lyrics = try #require(page.frame(describedAs: "Japanese Lyrics"))
        #expect(loop.maxY < lyrics.minY && loop.minY < 260, "\(loop) \(lyrics)")

        let preset = try #require(KaraokeAnimationPreset.curated.first { $0.palette != nil && !$0.isOnlyForSongs && $0.animation.scene != nil } ?? KaraokeAnimationPreset.curated.first)
        page.window.undoManager?.removeAllActions()
        gallery.search = preset.name
        try await page.selectKaraoke(.style) { !page.buttons(preset.name).isEmpty }
        try await page.press(preset.name) { model.karaokeAnimationChoice.animation == preset.animation }
        #expect(page.window.undoManager?.undoActionName == "Karaoke Animation")
        try await page.press("Customize This Preset") { gallery.page == .customize }
        #expect(model.karaokeAnimationChoice.animation == preset.animation && preset.fill.map { $0 == model.karaokeAnimationChoice.fill } != false)
        // One step brings back what was there before the preset.
        page.window.undoManager?.undo()
        #expect(model.karaokeAnimationChoice.animation.isEmpty && page.window.undoManager?.canUndo == false)
    }

    @Test("All 619 presets come over whole: effects, fill, colors, and every slot that Customize then opens") func handOver() throws {
        let presets = KaraokeAnimationPreset.curated
        #expect(presets.count == 619)
        for preset in presets {
            var choice = KaraokeAnimationChoice(fill: .k, animation: KaraokeAnimation(beats: [.pop: .init()]), palette: nil)
            choice.use(preset)
            #expect(choice.animation == preset.animation && (preset.fill == nil || choice.fill == preset.fill) && (preset.palette == nil || choice.palette == preset.palette), "\(preset.name)")
            let browser = Browser()
            browser.open(for: choice)
            // A fill without anything special says so in its row and stays folded, as before.
            for part in Browser.Part.allCases where !part.used(in: choice).isEmpty && (part != .fill || choice.animation.fillEffect != nil || choice.animation.gradient != nil) {
                #expect(browser.isOpen(.part(part)), "\(preset.name): \(part.rawValue)")
            }
        }
    }

    @Test("A preset is one undo step for all lines, and a line with locked text keeps its look") func locks() throws {
        let studio = try Studio(), model = studio.model, preset = try #require(KaraokeAnimationPreset.curated.first { !$0.animation.needsSound })
        defer { studio.close() }
        studio.cues[1].cueLocks = .text
        let before = studio.cues.map(\.karaokeRaw)
        studio.step { model.setKaraokeAnimation(preset.animation, fill: preset.fill, palette: preset.palette, of: Set(studio.cues.map(\.uid)), undoManager: studio.undo) }
        #expect(studio.cues[1].karaokeRaw == before[1] && [0, 2, 3].allSatisfy { studio.cues[$0].karaoke?.animation == preset.animation })
        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == before && !studio.undo.canUndo)
    }

    // MARK: C7

    /// Films that nobody has to wait for, and a list of what was asked for.
    private actor Films {
        private(set) var asked: [(scene: KaraokeBackdropScene, isDraft: Bool)] = []
        private let film: KaraokeBackdropFilm
        init(_ film: KaraokeBackdropFilm) { self.film = film }
        func draw(_ scene: KaraokeBackdropScene, _ quality: KaraokeBackdropFilm.Quality) async throws -> KaraokeBackdropFilm? {
            asked.append((scene, quality == .draft))
            try await Task.sleep(for: .milliseconds(20))
            return film
        }
    }

    @Test("The design preview draws every change again and shows the last film until the next one is there", .timeLimit(.minutes(1))) func looping() async throws {
        func scene(_ make: (inout KaraokeAnimation) -> Void) -> KaraokeBackdropScene {
            var animation = KaraokeAnimation()
            make(&animation)
            return .sample(KaraokePreviewSample(KaraokeAnimationPreset(name: "Stage", animation: animation)))
        }
        // Every kind of setting is another design.
        let changes: [KaraokeBackdropScene] = [
            scene { _ in }, scene { $0.gradient = KaraokeGradientConfig(.twilight) }, scene { $0.glowOutline = KaraokeVariant(.softDissolveHollow, KaraokeEffectAmount()) }, scene { $0.fillEffect = .bouncingBallGuide }, scene { ($0.fillEffect, $0.guideMotion) = (.bouncingBallGuide, KaraokeGuideMotion(movement: .staircase)) },
            scene { $0.setGuideTrack(KaraokeGuideTrackKind.activeCases[0]) }, scene { $0[sung: KaraokeSungFXKind.allCases[0]] = KaraokeSungFX(KaraokeSungFXKind.allCases[0]) },
            scene { $0.particles = KaraokeParticleLayer(shape: .heart) }, scene { $0.lineTransition = .init(entry: .hyperBeamSweep) }, scene { $0.lineTransition = .init(handoff: .batonPass) }, scene { $0.setScene(KaraokeLineSceneKind.allCases[0]) },
        ]
        #expect(changes.indices.allSatisfy { place in !changes[..<place].contains(changes[place]) })
        let film = try #require(try await KaraokeBackdropFilm.film(changes[0], quality: .draft)), films = Films(film), loop = KaraokeDesignLoop { try await films.draw($0, $1) }
        let page = try Page(lines: 1, mode: .compact)
        defer { page.close() }
        loop.show(changes[0])
        try await page.wait("The sharp film") { loop.isSharp }
        #expect(loop.shown == changes[0] && loop.film != nil)
        // A slider goes through many designs. The film never goes away, and the last one is what stays.
        for change in changes.dropFirst() {
            loop.show(change)
            #expect(loop.film != nil && loop.problem == nil)
        }
        try await page.wait("The last design") { loop.shown == changes.last && loop.isSharp }
        let asked = await films.asked
        #expect(asked.count <= 6 && asked.last?.scene == changes.last && asked.last?.isDraft == false, "\(asked.count) films")
        loop.show(changes[changes.count - 1])
        try await page.settle()
        #expect(await films.asked.count == asked.count, "The same design is not drawn again")
        for change in changes.dropFirst().prefix(3) {
            loop.show(change)
            try await page.wait("Each change") { loop.shown == change && loop.isSharp }
        }
        loop.stop()
    }

    @Test("The film of a design has its text in the middle and starts over without a gap") func film() async throws {
        let film = try #require(try await KaraokeBackdropFilm.film(.sample(KaraokePreviewSample(KaraokeAnimationPreset.curated[0])), quality: .draft))
        let place = film.rect(of: film.focus, in: CGSize(width: 400, height: 160))
        #expect(abs(place.midX - 200) < 1 && abs(place.midY - 80) < 1 && film.durationMs > 1_000 && film.frames.count >= 12)
        #expect(film.place(atMs: 0) == film.place(atMs: film.durationMs), "The end is the start")
        // A line of the song is at the top of the video, and the preview looks at it from close up.
        for preset in [KaraokeAnimationPreset.curated[0], KaraokeAnimationPreset.curated[40]] {
            var config = KaraokeRenderConfig()
            config.animation = preset.animation
            let song = Self.document([(1_000, "ki mi no ko e", ["ki ", "mi ", "no ", "ko ", "e"])])
            let line = try #require(KaraokeSongLoop(document: song, selected: 0, config: config)), film = try #require(try await KaraokeBackdropFilm.film(.song(line), quality: .draft))
            let text = film.rect(of: film.frames[film.restPlace].place, in: CGSize(width: 400, height: 160))
            #expect(abs(text.midX - 200) < 8 && abs(text.midY - 80) < 8 && text.height > 20, "\(preset.name): \(text)")
        }
    }

    // MARK: C9

    @Test("Every group and option of Customize has a picture of its own") func looks() throws {
        let plain = KaraokeAnimationChoice()
        var looks: Set<KaraokeOptionLook> = []
        for part in Browser.Part.allCases {
            looks.insert(Browser.look(of: part, in: plain))
            for group in part.groups { looks.insert(Browser.look(of: group, of: part, in: plain)) }
        }
        #expect(looks.count > 40)
        for entry in Browser.entries where entry.value.apply != nil { #expect(Browser.look(of: entry, colors: nil) != nil, "\(entry.title)") }
        // A group that is used shows what is chosen, in the colors of the line.
        var choice = KaraokeAnimationChoice(palette: KaraokeColorPalette.builtIn[0])
        choice.animation.particles = KaraokeParticleLayer(shape: .heart)
        let look = Browser.look(of: .particles, in: choice)
        #expect(look != Browser.look(of: .particles, in: plain) && look.sample.animation.particles?.shape == .heart && look.sample.palette.sungHex == choice.palette?.sungHex)
    }

    @Test("The pictures show the effects, are drawn once, and stay in memory", .timeLimit(.minutes(1))) func pictures() async throws {
        let drawn = OSAllocatedUnfairLock(initialState: 0), cache = KaraokePreviewThumbnailCache(layout: nil, maxStills: 40) { sample in
            drawn.withLock { $0 += 1 }
            return try await KaraokePreviewThumbnailCache.rasterize(sample)
        }
        let options: [KaraokeOptionLook] = [
            .init("Gradient", colors: nil) { $0.animation.gradient = KaraokeGradientConfig(.twilight) }, .init("Glow", colors: nil) { $0.animation.glowOutline = KaraokeVariant(.softDissolveHollow, KaraokeEffectAmount()) },
            .init("Guide", colors: nil) { $0.animation.setGuideEnabled(true) }, .init("Sung", colors: nil) { $0.animation[sung: KaraokeSungFXKind.allCases[0]] = KaraokeSungFX(KaraokeSungFXKind.allCases[0]) },
            .init("Transition", .entrance, colors: nil) { $0.animation.lineTransition = .init(entry: .hyperBeamSweep) }, .init("Handoff", .handoff, colors: nil) { $0.animation.lineTransition = .init(handoff: .batonPass) },
            .init("Particles", colors: nil) { $0.animation.particles = KaraokeParticleLayer(shape: .heart) }, .init("Scene", colors: nil) { $0.animation.setScene(KaraokeLineSceneKind.allCases[0]) },
        ]
        var pictures: Set<Data> = []
        for option in options { pictures.insert(try #require(try await cache.picture(of: option).dataProvider?.data as Data?)) }
        #expect(pictures.count == options.count, "Each of them looks different")
        let count = drawn.withLock { $0 }
        for option in options { _ = try await cache.picture(of: option) }
        #expect(drawn.withLock { $0 } == count && count == options.count + 1, "\(count) with the word without an effect")
    }

    @Test("Customize shows visual gallery cards in horizontal category tabs", .timeLimit(.minutes(1))) func picturesOnThePage() async throws {
        let page = try Page(lines: 1, mode: .compact), gallery = page.model.subReviewTools.animations.gallery
        defer { page.close() }
        gallery.page = .customize
        page.show(KaraokePage(), size: CGSize(width: 1_100, height: 2_400))
        try await page.selectKaraoke(.style) { !page.buttons("Fill & Gradients").isEmpty && !page.buttons("Current Settings").isEmpty }
        try await page.wait("Fill gallery") { !page.buttons("Smooth Sweep").isEmpty }
        try await page.press("Smooth Sweep") { page.model.karaokeAnimationChoice.fill == .kf }
        try await page.press("Guide Movement") { !page.buttons("Classic Hop").isEmpty }
    }

    // MARK: C10

    /// An episode with an opening and an ending tagged OP/ED + Karaoke in Romaji, paired ED translations, and dialogue.
    private struct Episode {
        let bench: Bench
        var model: AppModel { bench.model }

        @MainActor init() throws {
            bench = try Bench(["sora ni hibiku", "kimi no koe", "Good morning", "umi no hoshi", "asa made", "Stars in the sea", "Until the morning"])
            for (cue, start) in zip(bench.cues, [90_000, 93_500, 200_000, 1_300_000, 1_303_500, 1_300_000, 1_303_500]) { (cue.startMs, cue.endMs) = (start, start + 3_000) }
            for place in [0, 1] { bench.cues[place].song = SongTag(section: .op, isKaraoke: true) }
            for (place, heard) in [(3, "海の星"), (4, "朝まで")] { (bench.cues[place].song, bench.cues[place].sttOriginal) = (SongTag(section: .ed, isKaraoke: true), heard) }
            for place in [5, 6] { bench.cues[place].song = SongTag(section: .ed, isKaraoke: false) }
            bench.cues[0].sttEnglish = "Echoes in the sky"
            try bench.container.mainContext.save()
            bench.model.karaokeJobUID = bench.job.uid
        }
    }

    @Test("The songs of the episode become lyrics in one undo step, with their own time and translation") func importing() async throws {
        let episode = try Episode(), model = episode.model, undo = episode.bench.undo
        defer { episode.bench.close() }
        await model.readKaraokeCues()
        let blocks = model.karaokeCues.blocks
        #expect(blocks.map(\.title) == ["Opening", "Ending"] && blocks.map(\.lane) == [.romaji, .romaji] && model.karaokeCues.chosen == blocks.first)
        (model.karaokeLyricsText, model.karaokeTranslationText) = ("my own words", "")
        model.setKaraokeSongSpan(startMs: 5, endMs: 9_000)
        model.importKaraokeCues(blocks[1], undoManager: undo)
        #expect(model.karaokeLyricsText == "umi no hoshi\nasa made" && model.karaokeTranslationText == "Stars in the sea\nUntil the morning")
        #expect(model.karaokeSongStartMs == 1_300_000 && model.karaokeSongEndMs == 1_306_500 && undo.undoActionName == "Import Karaoke Cues")
        let linked = model.linkedKaraokeLyrics()
        #expect(linked.inputs.map(\.startMs) == [1_300_000, 1_303_500] && linked.rows.count == 2)
        undo.undo()
        #expect(model.karaokeLyricsText == "my own words" && model.karaokeSongStartMs == 5 && model.karaokeSongEndMs == 9_000 && model.karaokeCues.imported == nil && !undo.canUndo)
        undo.redo()
        #expect(model.karaokeLyricsText == "umi no hoshi\nasa made" && model.karaokeCues.imported == blocks[1])
    }

    @Test("The page offers the import while it has no lyrics, for the song that is chosen", .timeLimit(.minutes(1))) func offer() async throws {
        let page = try Page(lines: 3, mode: .compact), model = page.model
        defer { page.close() }
        for (place, text) in ["sora ni hibiku", "kimi no koe", "Good morning"].enumerated() { page.cues[place].editedText = text }
        for place in [0, 1] { page.cues[place].song = SongTag(section: .op, isKaraoke: true) }
        model.karaokeJobUID = page.cues[0].jobUID
        page.show(KaraokePage(), size: CGSize(width: 1_100, height: 1_400))
        try await page.wait("The offer") { page.describes("This Episode Has Its Lyrics Already") }
        try await page.press("Import from OP/ED Karaoke Cues") { model.karaokeLyricsText == "sora ni hibiku\nkimi no koe" }
        try await page.wait("It is a quiet row now") { !page.describes("This Episode Has Its Lyrics Already") && !page.buttons("Import from OP/ED Karaoke Cues").isEmpty }
        page.window.undoManager?.undo()
        #expect(model.karaokeLyricsText.isEmpty)
    }

    private static func document(_ lines: [(start: Int, text: String, parts: [String])]) -> KaraokeDocument {
        KaraokeDocument(lines: lines.enumerated().map { place, line in
            KaraokeLine(index: place, startMs: line.start, endMs: line.start + 2_000, text: line.text, romaji: line.text, syllables: line.parts.map { KaraokeSyllable(text: $0, romaji: $0, durationCs: 200 / line.parts.count) })
        })
    }

    @Test("The times go back to the lines of the episode in one undo step, and locked lines keep theirs") func writingBack() async throws {
        let episode = try Episode(), model = episode.model, bench = episode.bench
        defer { bench.close() }
        await model.readKaraokeCues()
        model.importKaraokeCues(try #require(model.karaokeCues.blocks.first), undoManager: nil)
        #expect(!model.hasKaraokeCueTargets)
        model.applyKaraokeDocument(Self.document([(90_500, "sora ni hibiku", ["so", "ra", "ni", "hi", "bi", "ku"]), (93_500, "kimi no koe", ["ki", "mi", "no", "ko", "e"])]), mediaPath: nil)
        #expect(model.hasKaraokeCueTargets)
        #expect(model.writeKaraokeTimingsToCues(undoManager: bench.undo) == CueToolResult(changed: 2))
        let karaoke = try #require(bench.cues[0].karaoke)
        #expect(karaoke.leadCs == 50 && karaoke.syllables.map(\.durationCs) == [Int](repeating: 33, count: 6) && karaoke.fits("sora ni hibiku") && bench.cues[1].karaoke?.syllables.count == 5)
        #expect(bench.cues[2].karaokeRaw.isEmpty && bench.undo.undoActionName == "Write Karaoke Timings")
        bench.undo.undo()
        #expect(bench.cues.allSatisfy(\.karaokeRaw.isEmpty) && !bench.undo.canUndo)

        bench.cues[0].cueLocks = .text
        #expect(model.writeKaraokeTimingsToCues(undoManager: bench.undo) == CueToolResult(changed: 1, skippedLocked: 1))
        #expect(bench.cues[0].karaokeRaw.isEmpty && !bench.cues[1].karaokeRaw.isEmpty && model.karaokeStatusMessage?.contains("1 locked line skipped") == true)
        // Lyrics that somebody changed after the synthesis belong to no line.
        model.karaokeLyricsText = "something else\nkimi no koe"
        #expect(model.writeKaraokeTimingsToCues(undoManager: bench.undo).changed == 0 && bench.cues[0].karaokeRaw.isEmpty)
    }

    @Test("Vocals are separated from the sound of the song and not of the episode", .timeLimit(.minutes(1))) func songSound() async throws {
        let ffmpeg = try #require(DependencyResolver.resolve(tool: .ffmpeg).executablePath), bench = try Bench(), model = bench.model
        defer { bench.close() }
        let wav = model.stageCache.stage15AudioURL(for: bench.job.uid)
        try FileManager.default.createDirectory(at: wav.deletingLastPathComponent(), withIntermediateDirectories: true)
        try #require(AudioClipPlayerService.synthesizeQuietPreviewTone(durationMs: 60_000)).write(to: wav)
        let source = AudioPCMSource(cachedWavURL: wav, videoURL: nil, audioTrackIndex: 0, ffmpegPath: ffmpeg)
        let song = try #require(await KaraokeSongSound.make(of: 20_000...26_000, from: source))
        #expect(song.sound.offsetMs == 19_000 && FileManager.default.fileExists(atPath: song.vocals.path))
        let seconds = try #require(AudioTrackExtractor.waveDurationSeconds(at: song.sound.url))
        #expect(abs(seconds - 8) < 0.1, "\(seconds) s and not 60")
        song.remove()
        #expect(!FileManager.default.fileExists(atPath: song.sound.url.path) && FileManager.default.fileExists(atPath: wav.path))
        #expect(await KaraokeSongSound.make(of: 0...1_000, from: AudioPCMSource(cachedWavURL: nil, videoURL: nil, audioTrackIndex: 0, ffmpegPath: ffmpeg)) == nil)

        // The worker gets one short file for all lines, with the times inside it.
        model.subReviewTools.pipeline.update("") { $0.vocalIsolation = .kimVocal2 }
        model.karaokeJobUID = bench.job.uid
        model.applyKaraokeDocument(Self.document([(20_000, "kimi", ["ki", "mi"]), (24_000, "sora", ["so", "ra"])]), mediaPath: nil)
        // Unlinked lyrics use the selected whole-song range, including its padding.
        (model.karaokeSongStartMs, model.karaokeSongEndMs) = (20_000, 26_000)
        model.autoTimeKaraokeLines(launchOverride: try bench.worker(), undoManager: bench.undo)
        await bench.tools.finish()
        let requests = bench.requests()
        #expect(requests.count == 1 && Set(requests.first?.lines?.compactMap(\.audioPath) ?? []).count == 1 && requests.first?.audioPath != wav.path, "\(bench.tools.failure?.detail ?? "")")
        #expect(requests.first?.lines?.map(\.startMs) == [1_000, 5_000] && requests.allSatisfy { !FileManager.default.fileExists(atPath: $0.audioPath) })
        #expect(model.karaokeDocument?.lines.map(\.startMs) == [20_050, 24_050])
    }
}

// MARK: - D Four shapes in libass

@Suite("20n-QA2 • T72, T78, H15 and H16 in libass", .serialized)
struct LiveQA2ShapeTests {
    /// Where an event stands at a time in its life, from its `\pos` or `\move`.
    private static func place(_ text: String, at share: Double, lengthMs: Double) throws -> CGPoint {
        if let point = text.firstMatch(of: /\\pos\((-?[\d.]+),(-?[\d.]+)\)/) { return CGPoint(x: Double(point.output.1) ?? 0, y: Double(point.output.2) ?? 0) }
        let move = try #require(text.firstMatch(of: /\\move\((-?[\d.]+),(-?[\d.]+),(-?[\d.]+),(-?[\d.]+)(?:,(\d+),(\d+))?\)/)).output
        let (x1, y1, x2, y2) = (Double(move.1) ?? 0, Double(move.2) ?? 0, Double(move.3) ?? 0, Double(move.4) ?? 0)
        let from = move.5.flatMap { Double($0) } ?? 0, to = move.6.flatMap { Double($0) } ?? lengthMs, part = min(max((share * lengthMs - from) / max(1, to - from), 0), 1)
        return CGPoint(x: x1 + (x2 - x1) * part, y: y1 + (y2 - y1) * part)
    }

    private static func box(_ frame: ASSRasterizedBitmapFrame) -> CGRect {
        let (width, height, row) = (frame.width, frame.height, frame.bytesPerRow)
        return frame.rgbaData.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> CGRect in
            var box = CGRect.null
            for y in 0..<height { for x in 0..<width where raw[y * row + x * 4 + 3] > 8 { box = box.union(CGRect(x: x, y: y, width: 1, height: 1)) } }
            return box.offsetBy(dx: frame.placementRect.minX, dy: frame.placementRect.minY)
        }
    }

    /// Draws each event alone, a little after its start, and compares the middle of its picture with its place.
    private static func check(_ events: [(text: String, startCs: Int, endCs: Int, line: String)], header: String, _ name: String) async throws {
        try #require(!events.isEmpty, "\(name) has the shape")
        for event in events.prefix(4) {
            let share = 0.3, length = Double(event.endCs - event.startCs) * 10, time = Double(event.startCs) / 100 + share * length / 1_000
            let script = header + event.line + "\n", point = try place(event.text, at: share, lengthMs: length)
            var request = ASSBatchInspectionRequest(script: .string(script), canvasSize: KaraokeAnimeGenreRenderTests.size, times: .seconds([time]))
            request.configuration = PsychoFramePlayerController.makeBatchInspectionConfiguration()
            var isSeen = false
            for try await sample in PsychoFrameTools.inspectASS(request) { isSeen = isSeen || sample.events.contains { $0.visiblePixelCount > 0 } }
            let drawn = box(try #require(try await KaraokeAnimeGenreRenderTests.frames(script, at: [time]).first))
            #expect(isSeen && abs(drawn.midX - point.x) <= 2 && abs(drawn.midY - point.y) <= 2, "\(name): \(drawn) around \(point)")
        }
    }

    private static func events(_ script: String, _ path: String) -> (header: String, events: [(text: String, startCs: Int, endCs: Int, line: String)]) {
        let lines = script.split(separator: "\n", omittingEmptySubsequences: false).map(String.init), header = lines.filter { !$0.hasPrefix("Dialogue:") && !$0.isEmpty }.joined(separator: "\n") + "\n"
        func cs(_ stamp: Substring) -> Int {
            let parts = stamp.split(separator: ":"), seconds = Double(parts.last ?? "0") ?? 0
            return ((Int(parts.first ?? "0") ?? 0) * 3_600 + (Int(parts.dropFirst().first ?? "0") ?? 0) * 60) * 100 + Int((seconds * 100).rounded())
        }
        return (header, lines.filter { $0.hasPrefix("Dialogue:") && $0.contains(path) }.compactMap { line in
            let fields = line.split(separator: ",", maxSplits: 9, omittingEmptySubsequences: false)
            guard fields.count == 10 else { return nil }
            return (String(fields[9]), cs(fields[1]), cs(fields[2]), line)
        })
    }

    /// Two lines on one row that hand over to each other.
    private static func script(_ transition: KaraokeLineTransitionConfig) -> String {
        func cue(_ index: Int, _ start: Int) -> ExportableSubtitleCue {
            let animation = KaraokeAnimation(choreography: .init(entrance: nil, transition: transition)), parts = ["so", "ra ", "ni ", "ta"]
            let karaoke = CueKaraoke(leadCs: 0, syllables: parts.map { .init(text: $0, durationCs: 45) }, tagStyle: .kf, style: KaraokeStyle().animated(animation))
            return ExportableSubtitleCue(index: index, startMs: start, endMs: start + 1_800, text: karaoke.text, karaoke: karaoke)
        }
        let size = KaraokeAnimeGenreRenderTests.size
        return ASSExporter.render([cue(1, 1_000), cue(2, 3_000)], options: .init(videoWidth: size.width, videoHeight: size.height))
    }

    @Test("The pointer of the dial and the leaves overnight are around their place", arguments: [(KaraokeWholeLineTransition.fourColorDoorDial, KaraokeHandoffShape.centeredWedge), (.treeOvernight, KaraokeHandoffShape.centeredPetal)])
    func transitions(_ kind: KaraokeWholeLineTransition, _ path: String) async throws {
        let found = Self.events(Self.script(.init(entry: kind, exit: kind, durationMs: 600)), path)
        try await Self.check(found.events, header: found.header, kind.title)
    }

    @Test("The veils of H15 and the spirit of H16 are at the height of the line", arguments: [KaraokeLineHandoffMode.twilightBodySwap, .otherSelf]) func handoffs(_ mode: KaraokeLineHandoffMode) async throws {
        let found = Self.events(Self.script(.init(handoff: mode, windowMs: 600)), KaraokeHandoffShape.centeredBar)
        try await Self.check(found.events, header: found.header, mode.title)
    }
}
