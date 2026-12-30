import Foundation
@testable import MultiLockOnSystem
@testable import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI
import Testing

@Suite(.serialized)
struct Milestone22qAppTests {
    private static let root = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static let bundle = root.appending(path: "Resources/karaoke_packs", directoryHint: .isDirectory)
    private static let packID = "mls.bundled.sungfx-mega-pack"
    private static let pack = Result { try KaraokePackCodec.read(bundle.appending(path: "sungfx-mega-pack.mlspack")) }
    private static let compact = CGSize(width: 880, height: 560)

    @Test func timings() async throws {
        let scratch = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let store = KaraokePackStore(layout: .init(baseURL: scratch), bundledDirectory: Self.bundle)
        let clock = ContinuousClock(), start = clock.now
        let manifests = try await store.discover()
        let discovery = start.duration(to: clock.now)
        #expect(manifests.count == 7 && manifests.allSatisfy(\.isBundled))
        #expect(await store.loadedPackCount == 0)
        let decodeStart = clock.now
        let pack = try await store.document(for: Self.packID)
        let decode = decodeStart.duration(to: clock.now)
        #expect(pack.sungFX.count == 1_687)
        let firstStart = clock.now
        let first = try await store.search("pokémon", in: .sungFX)
        let firstQuery = firstStart.duration(to: clock.now)
        let warmStart = clock.now
        let warm = try await store.search("pokémon", in: .sungFX)
        let warmQuery = warmStart.duration(to: clock.now)
        #expect(!first.isEmpty && first.map(\.id) == warm.map(\.id))
        #expect(await store.loadedPackCount == 1)
        print("22q discovery \(discovery), decode \(decode), first query \(firstQuery), warm alias \(warmQuery)")
    }

    @MainActor @Test func shelfAndUndo() async throws {
        let studio = try Studio()
        defer { studio.close() }
        let shelf = KaraokePackShelf(layout: .init(baseURL: studio.folder), bundledDirectory: Self.bundle)
        await shelf.refresh()
        #expect(shelf.manifests.count == 7 && shelf.enabledCount(for: .sungFX) == 1687)
        let syllables = await shelf.search("", in: .sungFX, scope: .perSyllable)
        let scenes = await shelf.search("", in: .sungFX, scope: .wholeLine)
        #expect(syllables.count == 1481 && scenes.count == 206)
        #expect(Set(syllables.map(\.id)).isDisjoint(with: scenes.map(\.id)))
        let browser = KaraokeEffectBrowser()
        await browser.prepare()
        browser.search = "pokémon"
        await browser.searchPacks(shelf)
        let hit = try #require(browser.results.first { $0.id.hasSuffix(":sungFX:pack.sungfx.e327") })
        let labels = [hit.item.title, hit.item.subtitle, hit.item.groupTitle, hit.matchedTag ?? ""]
        #expect(hit.item.keywords.isEmpty && !labels.joined().localizedCaseInsensitiveContains("pokémon"))
        studio.cues[1].cueLocks = .text
        let ids = Set(studio.cues.map(\.uid)), original = studio.cues.map(\.karaokeRaw)
        var choice = KaraokeAnimationChoice(), changes = 0
        let steps = KaraokeChoiceSteps(choice: .init(get: { choice }, set: { choice = $0 })) { _ in
            changes += 1
            studio.model.setKaraokeAnimation(choice.animation, fill: choice.fill, of: ids, undoManager: studio.undo)
        }
        studio.step { browser.select(hit.item, steps: steps) }
        let spec = try #require(choice.animation.packSungFX.first)
        #expect(changes == 1 && browser.selectedTab == .currentSettings)
        #expect(KaraokeAnimationEffects.Slot.sung.used(in: choice.animation) == [spec.title])
        let applied = studio.cues.map(\.karaokeRaw)
        #expect(applied[1] == original[1] && applied[0] != original[0])
        let rendered = script(spec, vertical: false)
        #expect(!rendered.localizedCaseInsensitiveContains("pokémon"))
        await shelf.setEnabled(false, for: Self.packID)
        #expect(shelf.enabledCount(for: .sungFX) == 0)
        #expect(await shelf.items(for: .sungFX).isEmpty)
        #expect(await shelf.search("pokémon", in: .sungFX).isEmpty)
        let saved = try #require(studio.cues[0].karaoke?.animation.packSungFX.first)
        #expect(script(saved, vertical: false) == rendered)
        let row = KaraokePackSungFXRow(effect: spec, steps: steps)
        studio.step {
            let before = steps.now
            for value in [0.5, 0.7, 1.65] { row.set(\.intensity, value) }
            steps.settle(before)
        }
        let tuned = studio.cues.map(\.karaokeRaw)
        #expect(changes == 2 && tuned[1] == original[1] && tuned[0] != applied[0])
        studio.step { browser.clear(hit.item, steps: steps) }
        #expect(changes == 3 && choice.animation.packSungFX.isEmpty)
        for expected in [tuned, applied, original] {
            studio.undo.undo()
            #expect(studio.cues.map(\.karaokeRaw) == expected)
        }
        #expect(!studio.undo.canUndo)
        for hit in scenes.prefix(5) {
            studio.step { browser.select(KaraokeEffectBrowser.packEntry(hit.item), steps: steps) }
        }
        #expect(changes == 7 && choice.animation.packSungFX.count == 4)
        let full = studio.cues.map(\.karaokeRaw)
        studio.step { KaraokeSungFXBar(steps: steps).clear() }
        #expect(changes == 8 && choice.animation.packSungFX.isEmpty)
        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == full && full[1] == original[1])
    }

    // Like the Customizer, project the current binding from the host's body.
    // A bare steps value captured before selection still has its initial SwiftUI snapshot.
    private struct SettingsHost: View {
        @Binding var choice: KaraokeAnimationChoice
        let settle: @MainActor (KaraokeAnimationChoice) -> Void

        var body: some View {
            let steps = KaraokeChoiceSteps(choice: $choice, settle: settle)
            ScrollView {
                VStack(alignment: .leading) {
                    KaraokeSungFXBar(steps: steps)
                    KaraokeLineSceneRow(steps: steps)
                }
            }
        }
    }

    @MainActor @Test(.onScreen) func hostedControls() async throws {
        let page = try Page(lines: 1, mode: .compact)
        defer { page.close() }
        let scratch = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let shelf = KaraokePackShelf(layout: .init(baseURL: scratch), bundledDirectory: Self.bundle)
        await shelf.refresh()
        let browser = KaraokeEffectBrowser()
        var choice = KaraokeAnimationChoice(), edits = 0
        let steps = KaraokeChoiceSteps(choice: .init(get: { choice }, set: { choice = $0 })) { _ in edits += 1 }
        page.window.setContentSize(Self.compact)
        let popover = KaraokePackBrowserPopover(shelf: shelf, slot: .sungFX, scope: .wholeLine) { item in
            browser.select(KaraokeEffectBrowser.packEntry(item), steps: steps)
        }
        page.show(popover, size: Self.compact)
        try await page.wait("Pack scene") { !page.buttons("Hundred Golden Palms").isEmpty }
        try await page.press("Hundred Golden Palms") { edits == 1 && choice.animation.lineWidePackSungFX.count == 1 }
        let current = Binding(get: { choice }, set: { choice = $0 })
        page.show(SettingsHost(choice: current, settle: steps.settle), size: Self.compact)
        try await page.wait("Pack controls") { !page.buttons("Pack Sung FX…").isEmpty && !page.buttons("Pack Scenes…").isEmpty }
        for name in ["Pack Sung FX…", "Pack Scenes…", "Clear All", "Remove"] {
            try await page.wait(name) { !page.frames(name).isEmpty }
            let rect = try #require(page.frames(name).first, "\(name)")
            #expect(rect.width > 0 && rect.minX >= 0 && rect.maxX <= Self.compact.width)
        }
        try await page.press("Remove") { edits == 2 && choice.animation.packSungFX.isEmpty }
        page.show(KaraokePackManagerSheet(shelf: shelf, recipes: []).sheetCanvas(), size: Self.compact)
        try await page.wait("Pack summary") {
            page.describes("Sung FX & Line Scenes Mega-Pack") && (page.describes("Sung FX 1,687") || page.describes("Sung FX 1687"))
        }
    }

    private func script(_ spec: KaraokePackSungFX, vertical: Bool) -> String {
        let text = "TAIL"
        let line = KaraokeLine(index: 0, startMs: 1000, endMs: 2800, text: text, japanese: text, romaji: "",
                               syllables: text.map { KaraokeSyllable(text: String($0), romaji: "", durationCs: 45) })
        var config = KaraokeRenderConfig()
        config.layout = vertical ? .verticalRight : .classicFansub
        config.videoWidth = 1280
        config.videoHeight = 720
        config.showRomaji = false
        config.showTranslation = false
        config.showRuby = false
        config.japaneseFontName = "MLS Test"
        config.safeAreaFraction = 0.2
        config.tagStyle = .kf
        config.animation = KaraokeAnimation(packSungFX: [spec]).varied
        return KaraokeEngine.script(.init(lines: [line]), config: config)
    }

    @Test(arguments: KaraokePackSungFX.SyllableStyle.allCases, [false, true])
    func syllable(_ style: KaraokePackSungFX.SyllableStyle, vertical: Bool) async throws {
        let item = try #require(Self.pack.get().sungFX.first { !$0.isLineWide && $0.syllableStyle == style })
        let ass = script(item, vertical: vertical)
        #expect(ass == script(item, vertical: vertical))
        try await checkInk(ass, scene: false)
    }

    @Test(arguments: KaraokePackSungFX.SceneStyle.allCases, [false, true])
    func scene(_ style: KaraokePackSungFX.SceneStyle, vertical: Bool) async throws {
        let item = try #require(Self.pack.get().sungFX.first { $0.isLineWide && $0.sceneStyle == style })
        let ass = script(item, vertical: vertical)
        #expect(ass == script(item, vertical: vertical))
        try await checkInk(ass, scene: true)
    }

    @Test func handoffsAndPair() async throws {
        let scenes = try Self.pack.get().sungFX.filter(\.isLineWide)
        func cue(_ index: Int, _ item: KaraokePackSungFX, paired: Bool) -> ExportableSubtitleCue {
            let start = paired ? 1000 : 1000 + index * 2000, text = index == 0 ? "TAIL" : "ALIT"
            let animation = KaraokeAnimation(choreography: paired ? nil : .init(transition: .init(handoff: .knockOff)), packSungFX: [item])
            let style = KaraokeStyle(name: index == 0 ? "Romaji" : "Japanese", fontName: "MLS Test").animated(animation)
            let karaoke = CueKaraoke(leadCs: 0, syllables: text.map { .init(text: String($0), durationCs: 45) }, tagStyle: .kf, style: style)
            return .init(index: index, startMs: start, endMs: start + 1800, zone: paired && index == 1 ? .top : .bottom, text: text, karaoke: karaoke)
        }
        let options = SubtitleExportOptions(videoWidth: 1280, videoHeight: 720)
        for same in [true, false] {
            let cues = [cue(0, scenes[0], paired: false), cue(1, scenes[same ? 0 : 1], paired: false)]
            let ass = ASSExporter.render(cues, options: options)
            #expect(ass == ASSExporter.render(cues, options: options))
            #expect(ass.contains(#"\fad(360,"#) == !same)
            try await checkInk(ass, scene: true, times: [2.75, 2.9, 3.05])
        }
        let one = cue(0, scenes[0], paired: true)
        let pair = ASSExporter.render([one, cue(1, scenes[0], paired: true)], options: options)
        #expect(pair.components(separatedBy: #"\p1}"#).count == ASSExporter.render([one], options: options).components(separatedBy: #"\p1}"#).count)
        try await checkInk(pair, scene: true)
    }

    private func checkInk(_ ass: String, scene: Bool, times: [Double] = [1.15, 1.65, 2.15]) async throws {
        let events = ass.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
        try #require(!events.isEmpty && events.count <= KaraokeEventBudget.hardEventCeiling)
        #expect(events.allSatisfy { $0.contains(#/^Dialogue: \d+,\d+:\d\d:\d\d\.\d\d,\d+:\d\d:\d\d\.\d\d,/#) })
        let shape = Set(events.indices.filter { events[$0].contains(#"\p1}"#) })
        #expect(!shape.isEmpty)
        if scene { #expect(events.contains { $0.hasPrefix("Dialogue: 0,") && $0.contains(#"\p1}"#) }) }
        let font = Self.root.appending(path: "Tests/MultiLockOnSystemKitTests/Fixtures/KaraokeTest.ttf")
        // Original CC0 fixture with four geometric glyphs, horizontal and vertical metrics.
        let fonts: [ASSFontSource] = [.data(name: font.lastPathComponent, data: try Data(contentsOf: font))]
        let config = PsychoFramePlayerController.makeBatchInspectionConfiguration()
        let size = VideoSize(width: 1_280, height: 720)
        let request = ASSBatchInspectionRequest(script: .string(ass), canvasSize: size, times: .seconds(times),
            fonts: fonts, allowSystemFontFallback: false, configuration: config)
        var visible = Set<Int>()
        for try await sample in PsychoFrameTools.inspectASS(request) {
            let diagnostics = sample.fontDiagnostics.filter { $0.confidence == .authoritativeLibass }
            #expect(diagnostics.allSatisfy { !$0.isFallback && $0.missingCharacters.isEmpty })
            visible.formUnion(sample.events.filter { $0.visiblePixelCount > 0 }.map(\.index))
        }
        #expect(!visible.isDisjoint(with: shape) && !visible.subtracting(shape).isEmpty)
        let bitmap = ASSBitmapRasterizationRequest(script: .string(ass), canvasSize: size, fonts: fonts,
            times: .seconds(times), cropToTightBounds: true, allowSystemFontFallback: false, configuration: config)
        var frames = 0
        for try await frame in PsychoFrameTools.rasterizeASSBitmaps(bitmap) {
            #expect(!frame.isEmpty && KaraokeAnimeGenreRenderTests.ink(frame) > 0)
            frames += 1
        }
        #expect(frames == times.count)
    }
}
