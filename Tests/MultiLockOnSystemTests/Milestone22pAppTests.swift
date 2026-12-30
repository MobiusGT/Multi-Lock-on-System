import Foundation
@testable import MultiLockOnSystem
@testable import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI
import Testing

@Suite(.serialized)
struct Milestone22pAppTests {
    private static let root = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static let bundle = root.appending(path: "Resources/karaoke_packs", directoryHint: .isDirectory)
    private static let packID = "mls.bundled.handoff-mega-pack"
    private static let pack = Result { try KaraokePackCodec.read(bundle.appending(path: "handoff-mega-pack.mlspack")) }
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
        #expect(pack.handoffs.count == 1_367)
        let firstStart = clock.now
        let first = try await store.search("pokémon", in: .handoff)
        let firstQuery = firstStart.duration(to: clock.now)
        let warmStart = clock.now
        let warm = try await store.search("pokémon", in: .handoff)
        let warmQuery = warmStart.duration(to: clock.now)
        #expect(!first.isEmpty && first.map(\.id) == warm.map(\.id))
        #expect(await store.loadedPackCount == 1)
        print("22p discovery \(discovery), decode \(decode), first query \(firstQuery), warm alias \(warmQuery)")
    }

    @MainActor @Test func shelfAndUndo() async throws {
        let studio = try Studio()
        defer { studio.close() }
        let shelf = KaraokePackShelf(layout: .init(baseURL: studio.folder), bundledDirectory: Self.bundle)
        await shelf.refresh()
        #expect(shelf.manifests.count == 7 && shelf.enabledCount(for: .handoff) == 1_367)
        let browser = KaraokeEffectBrowser()
        await browser.prepare()
        browser.search = "pokémon"
        await browser.searchPacks(shelf)
        let hit = try #require(browser.results.first { $0.id.hasSuffix(":handoff:pack.handoff.h23") })
        let labels = [hit.item.title, hit.item.subtitle, hit.item.groupTitle, hit.matchedTag ?? ""]
        #expect(hit.item.keywords.isEmpty && !labels.joined().localizedCaseInsensitiveContains("pokémon"))
        studio.cues[1].cueLocks = .text
        let ids = Set(studio.cues.map(\.uid)), original = studio.cues.map(\.karaokeRaw)
        var choice = KaraokeAnimationChoice(), changes = 0
        choice.animation.lineTransition = .init(handoff: .batonPass, windowMs: 720)
        let steps = KaraokeChoiceSteps(choice: .init(get: { choice }, set: { choice = $0 })) { _ in
            changes += 1
            studio.model.setKaraokeAnimation(choice.animation, fill: choice.fill, of: ids, undoManager: studio.undo)
        }
        studio.step { browser.select(hit.item, steps: steps) }
        let line = try #require(choice.animation.lineTransition), spec = try #require(line.packHandoff)
        #expect(line.handoffMode == .none && line.handoffWindowMs == 720 && line.hasHandoff)
        #expect(changes == 1 && browser.selectedTab == .handoffs && browser.jump == .part(.transition))
        #expect(KaraokeAnimationEffects.Slot.transition.used(in: choice.animation) == [spec.title])
        let applied = studio.cues.map(\.karaokeRaw)
        #expect(applied[1] == original[1] && applied[0] != original[0])
        let rendered = script(spec, vertical: false)
        #expect(!rendered.localizedCaseInsensitiveContains("pokémon"))
        await shelf.setEnabled(false, for: Self.packID)
        #expect(shelf.enabledCount(for: .handoff) == 0)
        #expect(await shelf.items(for: .handoff).isEmpty)
        #expect(await shelf.search("pokémon", in: .handoff).isEmpty)
        browser.search = "pokémon"
        await browser.searchPacks(shelf)
        #expect(!browser.results.contains { $0.id == hit.id })
        let saved = try #require(studio.cues[0].karaoke?.animation.lineTransition?.packHandoff)
        #expect(script(saved, vertical: false) == rendered)
        studio.step { steps.change { $0.animation.lineTransition?.handoffMode = .knockOff } }
        #expect(changes == 2 && choice.animation.lineTransition?.packHandoff == nil)
        #expect(studio.cues[1].karaokeRaw == original[1])
        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == applied)
        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == original && !studio.undo.canUndo)
    }

    @MainActor @Test(.onScreen) func hostedControls() async throws {
        let page = try Page(lines: 1, mode: .compact)
        defer { page.close() }
        let animations = page.model.subReviewTools.animations, browser = animations.gallery.effects
        let scratch = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let shelf = KaraokePackShelf(layout: .init(baseURL: scratch), bundledDirectory: Self.bundle)
        await shelf.refresh()
        var choice = KaraokeAnimationChoice(), edits = 0
        let binding = Binding(get: { choice }, set: { choice = $0 })
        let steps = KaraokeChoiceSteps(choice: binding) { _ in edits += 1 }
        let popover = KaraokePackBrowserPopover(shelf: shelf, slot: .handoff) { item in
            browser.select(KaraokeEffectBrowser.packEntry(item), steps: steps)
        }
        page.window.setContentSize(Self.compact)
        page.show(popover, size: Self.compact)
        let first = try #require(await shelf.items(for: .handoff).first { $0.groupTitle == "Action & Battle" })
        try await page.wait("Pack handoff") { !page.buttons(first.title).isEmpty }
        try await page.press(first.title) { edits == 1 && choice.animation.lineTransition?.packHandoff?.title == first.title }
        animations.gallery.page = .customize
        browser.selectedTab = .currentSettings
        let view = KaraokeAnimationLibraryView(choice: binding, name: .constant(""), inPage: true) { _ in edits += 1 }
        page.show(ScrollView { view }, size: Self.compact)
        try await page.wait("Active pack handoff") { !page.buttons("Pack Handoffs…").isEmpty && page.describes(first.title) }
        page.window.contentView?.layoutSubtreeIfNeeded()
        let scroll = try #require(page.views(NSScrollView.self, in: page.window.contentView).first)
        #expect((scroll.documentView?.frame.width ?? 0) <= Self.compact.width)
        let button = try #require(page.frames("Pack Handoffs…").first)
        #expect(button.width > 0 && button.minX >= 0 && button.maxX <= Self.compact.width)
        try await page.press("Clear") { edits == 2 && choice.animation.lineTransition == nil }
        page.show(KaraokePackManagerSheet(shelf: shelf, recipes: []).sheetCanvas(), size: Self.compact)
        try await page.wait("Pack summary") {
            page.describes("Two-Line Handoff Mega-Pack") && (page.describes("Handoffs 1,367") || page.describes("Handoffs 1367"))
        }
        let frames = try ["Import .mlspack…", "Export Custom Recipes as .mlspack…", "Done"].map { try #require(page.frames($0).first) }
        #expect(frames.allSatisfy { $0.minX >= 0 && $0.maxX <= Self.compact.width })
    }

    private func script(_ spec: KaraokePackHandoff, vertical: Bool, scene: Bool = false) -> String {
        func line(_ index: Int, _ text: String) -> KaraokeLine {
            let start = 1_000 + index * 2_000
            return .init(index: index, startMs: start, endMs: start + 1_800, text: text, japanese: text, romaji: "",
                         syllables: text.map { KaraokeSyllable(text: String($0), romaji: "", durationCs: 45) })
        }
        var config = KaraokeRenderConfig()
        config.layout = vertical ? .verticalRight : .classicFansub
        config.videoWidth = 1_280
        config.videoHeight = 720
        config.showRomaji = false
        config.showTranslation = false
        config.showRuby = false
        config.japaneseFontName = "MLS Test"
        config.safeAreaFraction = 0.2
        config.animation = KaraokeAnimation(choreography: .init(entrance: nil, transition: .init(packHandoff: spec)),
                                             scene: scene ? .init(.citySkylineDusk) : nil).varied
        return KaraokeEngine.script(.init(lines: [line(0, "TAIL"), line(1, "ALIT")]), config: config)
    }

    @Test(arguments: KaraokePackHandoff.Archetype.allCases, [false, true])
    func libass(_ kind: KaraokePackHandoff.Archetype, vertical: Bool) async throws {
        let items = try Self.pack.get().handoffs
        let item = try #require(items.first { $0.archetype == kind && $0.accent != .none && !$0.usesSharedLetters })
        try await checkInk(item, vertical: vertical, scene: false)
    }

    @Test func sceneInLibass() async throws {
        let item = try #require(Self.pack.get().handoffs.first { $0.accent == .petalScatter })
        try await checkInk(item, vertical: false, scene: true)
    }

    private func checkInk(_ spec: KaraokePackHandoff, vertical: Bool, scene: Bool) async throws {
        let ass = script(spec, vertical: vertical, scene: scene)
        #expect(ass == script(spec, vertical: vertical, scene: scene))
        let events = ass.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
        try #require(!events.isEmpty && events.count <= KaraokeEventBudget.hardEventCeiling)
        let shape = Set(events.indices.filter { events[$0].contains(#"\p1}"#) })
        #expect(!shape.isEmpty)
        if scene { #expect(events.contains { $0.hasPrefix("Dialogue: 0,") && $0.contains(#"\p1}"#) }) }
        let font = Self.root.appending(path: "Tests/MultiLockOnSystemKitTests/Fixtures/KaraokeTest.ttf")
        // Original CC0 fixture with four geometric glyphs, horizontal and vertical metrics.
        let fonts: [ASSFontSource] = [.data(name: font.lastPathComponent, data: try Data(contentsOf: font))]
        let config = PsychoFramePlayerController.makeBatchInspectionConfiguration()
        let size = VideoSize(width: 1_280, height: 720), times = [2.85, 2.95, 3.05]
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
