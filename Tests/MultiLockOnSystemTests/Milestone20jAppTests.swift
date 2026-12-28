import Foundation
@testable import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI
import Testing
@testable import MultiLockOnSystem

@Suite("20j Sung effects in libass", .serialized)
struct Milestone20jRenderTests {
    typealias Kind = KaraokeSungFXKind
    private static let arial = URL(filePath: "/System/Library/Fonts/Supplemental/Arial.ttf")
    private static let times = [1.55, 1.75, 2.05, 2.45, 2.85, 3.25, 3.65, 3.9]

    /// Six syllables from 1.5 s to 4 s, the last one held.
    static func row(_ animation: KaraokeAnimation, _ fill: KaraokeTagStyle = .kf) -> String {
        let sung = [("so", 30), ("ra ", 30), ("ni ", 40), ("hi", 30), ("ka", 30), ("ri", 90)]
        let karaoke = CueKaraoke(leadCs: 50, syllables: sung.map { .init(text: $0.0, durationCs: $0.1) }, tagStyle: fill, style: KaraokeStyle(fontName: "Arial").animated(animation)), size = KaraokeAnimeGenreRenderTests.size
        return ASSExporter.render([ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 4_200, text: karaoke.text, karaoke: karaoke)], options: .init(videoWidth: size.width, videoHeight: size.height))
    }

    /// The same in a column.
    static func column(_ animation: KaraokeAnimation) -> String {
        let words = ["そ", "ら", "に", "ひ", "か", "り"], line = KaraokeLine(
            index: 0, startMs: 1_500, endMs: 4_200, text: words.joined(), romaji: "", syllables: zip(words, [30, 30, 40, 30, 30, 90]).map { KaraokeSyllable(text: $0, romaji: "la", durationCs: $1) }
        )
        var config = KaraokeRenderConfig()
        (config.layout, config.showRomaji, config.showTranslation, config.showRuby, config.animation) = (.verticalRight, false, false, false, animation)
        return KaraokeEngine.script(KaraokeDocument(lines: [line]), config: config)
    }

    /// The events of a script, and which of them are shapes.
    static func events(_ script: String) -> (count: Int, shapes: Set<Int>) {
        let events = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
        return (events.count, Set(events.indices.filter { events[$0].contains("\\p1}") }))
    }

    static func onlyShapes(_ script: String) -> String {
        script.split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.hasPrefix("Dialogue:") || $0.contains("\\p1}") }.joined(separator: "\n")
    }

    /// libass has nothing but Arial, and may not look for another font.
    static func strict(_ script: String) async throws -> [RenderedInspectionSampleInput] {
        let size = KaraokeAnimeGenreRenderTests.size
        return try await RenderedSubtitleQCEngine.collectSamplesWithPsychoFrame(
            script: script, canvasWidth: size.width, canvasHeight: size.height, fontSources: [.data(name: "Arial.ttf", data: try Data(contentsOf: arial))], times: .seconds(times), allowSystemFontFallback: false
        )
    }

    @Test("All 60 effects draw in rows with one font and no other, and move while the line is sung", arguments: Array(Kind.allCases.prefix(60)))
    func rows(_ kind: Kind) async throws {
        let script = Self.row(KaraokeAnimation(sungFX: [.init(kind)])), (count, shapes) = Self.events(script)
        #expect(count < KaraokeEventBudget.playbackWarningThreshold, "\(kind): \(count)")
        let samples = try await Self.strict(script)
        #expect(samples.count == Self.times.count && samples.allSatisfy { $0.fontDiagnostics.allSatisfy { !$0.isFallback && $0.missingCharacters.isEmpty } }, "\(kind): \(samples.flatMap(\.fontDiagnostics).filter { $0.isFallback || !$0.missingCharacters.isEmpty })")
        #expect(shapes.isEmpty || samples.contains { $0.events.contains { shapes.contains($0.eventIndex) && $0.visiblePixelCount > 0 } }, "\(kind) draws nothing")
        let frames = try await KaraokeAnimeGenreRenderTests.frames(script, at: Self.times)
        #expect(Set(frames.map(\.rgbaData)).count >= 6 && frames.allSatisfy { KaraokeAnimeGenreRenderTests.ink($0) > 1_000 }, "\(kind)")
        guard !shapes.isEmpty else { return }
        let drawn = try await KaraokeAnimeGenreRenderTests.frames(Self.onlyShapes(script), at: Self.times)
        #expect(drawn.contains { KaraokeAnimeGenreRenderTests.ink($0) > 40 }, "\(kind): \(drawn.map(KaraokeAnimeGenreRenderTests.ink))")
    }

    @Test("All 60 effects draw in columns, and none of their shapes needs a font", arguments: Array(Kind.allCases.prefix(60)))
    func columns(_ kind: Kind) async throws {
        let script = Self.column(KaraokeAnimation(sungFX: [.init(kind)])), (count, shapes) = Self.events(script)
        #expect(count < KaraokeEventBudget.playbackWarningThreshold)
        let frames = try await KaraokeAnimeGenreRenderTests.frames(script, at: Self.times)
        #expect(Set(frames.map(\.rgbaData)).count >= 6, "\(kind)")
        guard !shapes.isEmpty else { return }
        // A drawing has no letters, but libass asks for the font of its style even so. Here all of them have the only one there is.
        let samples = try await Self.strict(Self.onlyShapes(script).replacing(/(?m)^Style: ([^,]*),[^,]*,/) { "Style: \($0.output.1),Arial," })
        #expect(samples.contains { $0.events.contains { $0.visiblePixelCount > 0 } }, "\(kind) draws nothing")
        #expect(samples.allSatisfy { $0.fontDiagnostics.allSatisfy { $0.missingCharacters.isEmpty } }, "\(kind)")
    }

    @Test("Numbers, codes, runes, sounds, tiles and calls are drawings and never letters", arguments: [Kind.powerReading, .cipherDecode, .incantationRing, .giantSoundLetters, .fanChant, .viewfinder])
    func glyphs(_ kind: Kind) {
        let events = Self.row(KaraokeAnimation(sungFX: [.init(kind)]), .k).split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
        let letters = Set(events.filter { !$0.contains("\\p1}") }.flatMap { $0.split(separator: ",", maxSplits: 9, omittingEmptySubsequences: false)[9].replacing(/\{[^}]*\}/, with: "") })
        #expect(letters.isSubset(of: Set("soranihikari ")) && events.contains { $0.contains("\\p1}") }, "\(kind): \(letters)")
    }

    @Test("All 20 presets draw with one font and no other, in their colors, and their cards move", arguments: KaraokePresetCategory.sungEffectsPack.presets)
    func preset(_ preset: KaraokeAnimationPreset) async throws {
        let script = Self.row(preset.animation, preset.fill ?? .kf), (count, shapes) = Self.events(script), samples = try await Self.strict(script)
        #expect(count < KaraokeEventBudget.playbackWarningThreshold && !shapes.isEmpty, "\(preset.name): \(count)")
        #expect(samples.allSatisfy { $0.fontDiagnostics.allSatisfy { !$0.isFallback && $0.missingCharacters.isEmpty } }, "\(preset.name)")
        #expect(samples.count { $0.events.contains { shapes.contains($0.eventIndex) && $0.visiblePixelCount > 0 } } >= 5, "\(preset.name)")
        let frames = try await KaraokeAnimeGenreRenderTests.frames(KaraokePreviewSample(preset).script, at: KaraokePreviewSample.frameTimes)
        #expect(Set(frames.map(\.rgbaData)).count >= 6 && frames.contains { KaraokeAnimeGenreRenderTests.ink($0) > 2_000 }, "\(preset.name): \(frames.map(KaraokeAnimeGenreRenderTests.ink))")
    }
}

@MainActor @Suite("20j Sung FX picker, search, undo and text locks", .serialized)
struct Milestone20jAppTests {
    typealias Kind = KaraokeSungFXKind
    typealias Chooser = KaraokeSungFXChooser

    /// Lines of a song whose second one has locked text.
    struct Bench {
        let studio: Studio, before: [String?], choice: Choice, steps: KaraokeChoiceSteps

        final class Choice { var now = KaraokeAnimationChoice(), settled = 0 }

        @MainActor init() throws {
            let studio = try Studio(), choice = Choice()
            studio.cues[1].cueLocks = .text
            let ids = Set(studio.cues.map(\.uid))
            (self.studio, self.choice, before) = (studio, choice, studio.cues.map(\.karaokeRaw))
            choice.now.animation.beats = [.pop: .init()]
            steps = KaraokeChoiceSteps(choice: .init(get: { choice.now }, set: { choice.now = $0 })) { _ in
                choice.settled += 1
                studio.model.setKaraokeAnimation(choice.now.animation, fill: choice.now.fill, of: ids, undoManager: studio.undo)
            }
        }
    }

    @Test("The slot is the last one, and no slot, part or group has the name or the help of another") func slots() {
        typealias Slot = KaraokeAnimationEffects.Slot
        #expect(Set(Slot.allCases.map(\.rawValue)).count == Slot.allCases.count && Set(Slot.allCases.map(\.help)).count == Slot.allCases.count)
        #expect(KaraokeEffectBrowser.Part.allCases.last == .sung && KaraokeEffectBrowser.Part.sung.groups.map(\.title) == Kind.Family.allCases.map(\.title))
        for part in KaraokeEffectBrowser.Part.allCases { #expect(Set(part.groups.map(\.title)).count == part.groups.count) }
        let entries = KaraokeEffectBrowser.entries
        #expect(Set(entries.map(\.id)).count == entries.count && Set(entries.map(\.value.role)) == Set(KaraokeEffectBrowser.Role.allCases))
    }

    @Test("The popover has all 128 effects in eleven groups, and finds them by number, keyword and typo") func filter() {
        #expect(Chooser.entries.map(\.value) == Kind.allCases && Chooser.GenreFilter.allCases.count == 12)
        #expect(Chooser.filtered(query: "", genre: .all) == Kind.allCases && Chooser.filtered(query: "  ", genre: .all) == Kind.allCases)
        for family in Kind.Family.allCases { #expect(Chooser.filtered(query: "", genre: .genre(family)) == family.kinds && !family.kinds.isEmpty) }
        for kind in Kind.allCases {
            #expect(Chooser.filtered(query: "e\(kind.number)", genre: .all).first == kind, "e\(kind.number)")
            #expect(Chooser.filtered(query: kind.title, genre: .genre(.comedy)).first == kind, "A search looks through all groups")
        }
        for (query, kind) in [("torii", Kind.endlessGates), ("scouter", .powerReading), ("speech baloon", .speechBubbles), ("henshin", .transformationSilhouette), ("kumadori", .kabukiStripes), ("rhythm game", .noteHighway)] {
            #expect(Chooser.filtered(query: query, genre: .all).prefix(5).contains(kind), "\(query): \(Chooser.filtered(query: query, genre: .all).prefix(5).map(\.title))")
        }
        #expect(Chooser.filtered(query: "zzzxxyyy", genre: .all).isEmpty)
    }

    @Test("The popover, a checkbox and the search each turn one on in one step, and leave locked text alone", arguments: ["popover", "checkbox", "search"])
    func undo(_ way: String) async throws {
        let bench = try Bench(), studio = bench.studio, browser = KaraokeEffectBrowser(), kind = Kind.noteHighway
        defer { studio.close() }
        switch way {
        case "popover": studio.step { KaraokeSungFXBar(steps: bench.steps).toggle(kind) }
        case "checkbox":
            let row = KaraokeSungFXRow(kind: kind, steps: bench.steps)
            #expect(!row.isOn.wrappedValue)
            studio.step { row.isOn.wrappedValue = true }
        default:
            await browser.prepare()
            #expect(KaraokeEffectBrowser.entries.count { $0.id.hasPrefix("sung.") } == 128)
            browser.search = "e56"
            let hit = try #require(browser.results.first { $0.item.id == "sung.noteHighway" })
            studio.step { browser.select(hit.item, steps: bench.steps) }
            #expect(!browser.isSearching && browser.isOpen(.part(.sung)))
        }
        let applied = try #require(studio.cues[0].karaoke?.animation)
        #expect(bench.choice.settled == 1 && applied.sungFX == [KaraokeSungFX(kind)] && applied.beats[.pop] != nil)
        #expect(studio.cues[1].karaokeRaw == bench.before[1] && studio.cues[2].karaoke?.animation.sungFX.count == 1)
        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == bench.before && !studio.undo.canUndo)
    }

    @Test("Several effects stay together, one can go again, and Clear All takes one step") func several() throws {
        let bench = try Bench(), studio = bench.studio, bar = KaraokeSungFXBar(steps: bench.steps)
        defer { studio.close() }
        for kind in [Kind.snowGlobe, .fistBarrage, .laceFrill] { studio.step { bar.toggle(kind) } }
        #expect(studio.cues[0].karaoke?.animation.sungFX.map(\.kind) == [.fistBarrage, .laceFrill, .snowGlobe] && bench.choice.settled == 3)
        studio.step { bar.toggle(.laceFrill) }
        #expect(studio.cues[0].karaoke?.animation.sungFX.map(\.kind) == [.fistBarrage, .snowGlobe])
        studio.step { bar.clear() }
        #expect(studio.cues[0].karaoke?.animation.sungFX.isEmpty == true && studio.cues[0].karaoke?.animation.beats[.pop] != nil)
        studio.undo.undo()
        #expect(studio.cues[0].karaoke?.animation.sungFX.map(\.kind) == [.fistBarrage, .snowGlobe] && studio.cues[1].karaokeRaw == bench.before[1])
    }

    @Test("Rows of the popover turn effects on, a search shows only its hits, and Clear All is there when one is on", .timeLimit(.minutes(1))) func chooser() async throws {
        let page = try Page(lines: 1, mode: .compact)
        defer { page.close() }
        var toggled: [Kind] = [], cleared = 0
        page.show(Chooser(chosen: [.bladeLock], toggle: { toggled.append($0) }, clear: { cleared += 1 }).background(Surface.sheet), size: CGSize(width: 480, height: 520))
        try await page.wait("The first group") { page.describes("Battle") && page.describes("1 effect is on") && !page.buttons("Fist Barrage").isEmpty }
        KaraokeLibraryUITests.shoot(page.window.contentView, "sung-fx-chooser")
        try await page.press("Fist Barrage") { toggled == [.fistBarrage] }
        let field = try await page.field("")
        for (query, kind) in [("e47", Kind.endlessGates), ("snowglobe", .snowGlobe), ("sweatdrop", .sweatDrop)] {
            field.stringValue = query
            NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
            try await page.press(kind.title) { toggled.last == kind }
        }
        #expect(page.buttons("Fist Barrage").isEmpty)
        try await page.press("Clear All") { cleared == 1 }
    }

    @Test("The Customizer has the Sung FX gallery, its groups, and the settings of what is on", .timeLimit(.minutes(1))) func row() async throws {
        let page = try Page(lines: 1, mode: .compact), model = page.model
        defer { page.close() }
        page.show(KaraokePage().background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: 880, height: 2_300))
        try await page.selectKaraoke(.style) { !page.buttons("Magical Girl").isEmpty }
        model.subReviewTools.animations.gallery.page = .customize
        try await page.press("Sung FX") { !page.buttons("Rose Corners").isEmpty }
        #expect(page.describes(Kind.roseCorners.family.title) && page.buttons("Clear All").isEmpty)
        try await page.press("Rose Corners") { model.karaokeAnimationChoice.animation[sung: .roseCorners] != nil }
        try await page.press("Current Settings") { page.describes("Rose Corners") }
        try await page.press("Sung FX") { !page.buttons("Clear All").isEmpty }
        for _ in 0..<3 { try await page.settle() }
        KaraokeLibraryUITests.shoot(page.window.contentView, "sung-fx")
        try await page.press("Clear All") { model.karaokeAnimationChoice.animation.sungFX.isEmpty }
    }
}
