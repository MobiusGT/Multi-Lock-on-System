import Foundation
@testable import MultiLockOnSystem
@testable import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI
import Testing

@Suite(.serialized)
struct Milestone22rAppTests {
    private static let root = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static let bundle = root.appending(path: "Resources/karaoke_packs", directoryHint: .isDirectory)
    private static let packID = "mls.bundled.transition-mega-pack"
    private static let pack = Result { try KaraokePackCodec.read(bundle.appending(path: "transition-mega-pack.mlspack")) }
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
        #expect(pack.transitions.count == 1_416)
        let firstStart = clock.now
        let first = try await store.search("argevollen", in: .transition)
        let firstQuery = firstStart.duration(to: clock.now)
        let warmStart = clock.now
        let warm = try await store.search("argevollen", in: .transition)
        let warmQuery = warmStart.duration(to: clock.now)
        #expect(first.count >= 2 && first.map(\.id) == warm.map(\.id))
        #expect(await store.loadedPackCount == 1)
        print("22r discovery \(discovery), decode \(decode), first query \(firstQuery), warm alias \(warmQuery)")
    }

    @MainActor @Test func shelfAndUndo() async throws {
        let studio = try Studio()
        defer { studio.close() }
        let shelf = KaraokePackShelf(layout: .init(baseURL: studio.folder), bundledDirectory: Self.bundle)
        await shelf.refresh()
        #expect(shelf.manifests.count == 7 && shelf.enabledCount(for: .transition) == 1_416)
        let alias = "argevollen"
        let hits = await shelf.search(alias, in: .transition)
        #expect(hits.count >= 2 && hits.allSatisfy { $0.matchedTag?.contains(alias) != true })
        let browser = KaraokeEffectBrowser()
        await browser.prepare()
        browser.search = alias
        await browser.searchPacks(shelf)
        let entry = try #require(browser.results.first { $0.id.hasSuffix(":transition:pack.transition.t351") })
        let exit = try #require(browser.results.first { $0.id.hasSuffix(":transition:pack.transition.t352") })
        for hit in [entry, exit] {
            let labels = [hit.item.title, hit.item.subtitle, hit.item.groupTitle, hit.matchedTag ?? ""]
            #expect(hit.item.value.hasExit && hit.item.keywords.isEmpty && !labels.joined().localizedCaseInsensitiveContains(alias))
        }
        studio.cues[1].cueLocks = .text
        let ids = Set(studio.cues.map(\.uid)), original = studio.cues.map(\.karaokeRaw)
        var choice = KaraokeAnimationChoice(), changes = 0
        let steps = KaraokeChoiceSteps(choice: .init(get: { choice }, set: { choice = $0 })) { _ in
            changes += 1
            studio.model.setKaraokeAnimation(choice.animation, fill: choice.fill, of: ids, undoManager: studio.undo)
        }
        studio.step { browser.select(entry.item, steps: steps) }
        let first = studio.cues.map(\.karaokeRaw)
        #expect(first[0] != original[0] && first[1] == original[1])
        #expect(browser.selectedTab == .transitions && !browser.transitionSideIsExit)
        studio.step { browser.select(exit.item, steps: steps, exit: true) }
        let both = studio.cues.map(\.karaokeRaw)
        let line = try #require(choice.animation.lineTransition)
        #expect(browser.transitionSideIsExit && changes == 2 && both[1] == original[1])
        #expect(line.packEntryTransition?.title == entry.item.title && line.packExitTransition?.title == exit.item.title)
        #expect(KaraokeAnimationEffects.Slot.transition.used(in: choice.animation) == [entry.item.title + " → " + exit.item.title])
        let rendered = script(line, vertical: false)
        #expect(!rendered.localizedCaseInsensitiveContains(alias))
        await shelf.setEnabled(false, for: Self.packID)
        #expect(shelf.enabledCount(for: .transition) == 0)
        #expect(await shelf.items(for: .transition).isEmpty)
        #expect(await shelf.search(alias, in: .transition).isEmpty)
        browser.search = alias
        await browser.searchPacks(shelf)
        #expect(!browser.results.contains { $0.id == entry.id || $0.id == exit.id })
        let saved = try #require(studio.cues[0].karaoke?.animation.lineTransition)
        #expect(script(saved, vertical: false) == rendered)
        studio.step {
            let before = steps.now
            for value in [540, 560, 650] { steps.choice.wrappedValue.animation.lineTransition?.durationMs = value }
            steps.settle(before)
        }
        let tuned = studio.cues.map(\.karaokeRaw)
        #expect(changes == 3 && tuned[1] == original[1] && tuned[0] != both[0])
        let editor = KaraokeTransitionEditor(steps: steps)
        studio.step { editor.swapSides() }
        let swapped = studio.cues.map(\.karaokeRaw)
        #expect(choice.animation.lineTransition?.packEntryTransition == line.packExitTransition)
        #expect(choice.animation.lineTransition?.packExitTransition == line.packEntryTransition)
        studio.step { browser.clear(entry.item, steps: steps, exit: true) }
        let cleared = studio.cues.map(\.karaokeRaw)
        #expect(choice.animation.lineTransition?.packExitTransition == nil && choice.animation.lineTransition?.hasEntryTransition == true)
        studio.step { KaraokeTransitionEditor(steps: steps).select(nil, exit: false) }
        #expect(changes == 6 && choice.animation.lineTransition == nil)
        for expected in [cleared, swapped, tuned, both, first, original] {
            studio.undo.undo()
            #expect(studio.cues.map(\.karaokeRaw) == expected && expected[1] == original[1])
        }
        #expect(!studio.undo.canUndo)
    }

    private struct EditorHost: View {
        @Binding var choice: KaraokeAnimationChoice
        let settle: @MainActor (KaraokeAnimationChoice) -> Void

        var body: some View {
            let steps = KaraokeChoiceSteps(choice: $choice, settle: settle)
            ScrollView { VStack { KaraokeTransitionEditor(steps: steps) } }
        }
    }

    @MainActor @Test(.onScreen) func hostedControls() async throws {
        let page = try Page(lines: 1, mode: .compact)
        defer { page.close() }
        let scratch = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let shelf = KaraokePackShelf(layout: .init(baseURL: scratch), bundledDirectory: Self.bundle)
        await shelf.refresh()
        let browser = page.model.subReviewTools.animations.gallery.effects
        var choice = KaraokeAnimationChoice(), edits = 0
        let steps = KaraokeChoiceSteps(choice: .init(get: { choice }, set: { choice = $0 })) { _ in edits += 1 }
        let first = try #require(await shelf.items(for: .transition).first { $0.groupTitle == "Action & Battle" })
        page.window.setContentSize(Self.compact)
        for exit in [false, true] {
            let popover = KaraokePackBrowserPopover(shelf: shelf, slot: .transition, isExit: exit) { item, side in
                browser.select(KaraokeEffectBrowser.packEntry(item), steps: steps, exit: side)
            }
            page.show(popover, size: Self.compact)
            let before = edits
            try await page.press(first.title) { edits == before + 1 }
            let selected = exit ? choice.animation.lineTransition?.packExitTransition : choice.animation.lineTransition?.packEntryTransition
            #expect(selected?.title == first.title)
            page.show(EditorHost(choice: .init(get: { choice }, set: { choice = $0 }), settle: steps.settle), size: Self.compact)
            let title = (exit ? "Leaves With " : "Enters With ") + first.title
            try await page.wait("Active pack transition") { !page.buttons("Pack Transitions…").isEmpty && page.describes(title) }
            for name in ["Pack Transitions…", "Clear"] {
                let rect = try #require(page.frames(name).first)
                #expect(rect.width > 0 && rect.minX >= 0 && rect.maxX <= Self.compact.width)
            }
            try await page.press("Clear") { edits == before + 2 && choice.animation.lineTransition == nil }
        }
        page.show(KaraokePackManagerSheet(shelf: shelf, recipes: []).sheetCanvas(), size: Self.compact)
        // The seventh manifest is below the fold in the manager's lazy stack.
        try await page.wait("Manager") { !page.buttons("Done").isEmpty && !shelf.isLoading }
        page.window.contentView?.layoutSubtreeIfNeeded()
        let scroll = try #require(page.views(NSScrollView.self, in: page.window.contentView).first)
        let document = try #require(scroll.documentView)
        try await page.wait("Transition count") {
            let bottom = document.isFlipped ? max(0, document.bounds.height - scroll.contentView.bounds.height) : 0
            scroll.contentView.scroll(to: NSPoint(x: 0, y: bottom))
            scroll.reflectScrolledClipView(scroll.contentView)
            return page.describes("Whole-Line Transitions Mega-Pack") && (page.describes("Transitions 1,416") || page.describes("Transitions 1416"))
        }
    }

    private func script(_ transition: KaraokeLineTransitionConfig, vertical: Bool) -> String {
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
        config.animation = KaraokeAnimation(choreography: .init(entrance: nil, transition: transition)).varied
        return KaraokeEngine.script(.init(lines: [line]), config: config)
    }

    @Test(arguments: KaraokePackTransition.Archetype.allCases, [false, true])
    func render(_ kind: KaraokePackTransition.Archetype, vertical: Bool) async throws {
        let item = try #require(Self.pack.get().transitions.first { $0.archetype == kind && $0.accent != .none })
        for exit in [false, true] {
            let line = KaraokeLineTransitionConfig(packEntryTransition: exit ? nil : item, packExitTransition: exit ? item : nil)
            let ass = script(line, vertical: vertical)
            #expect(ass == script(line, vertical: vertical))
            // The 350 ms leads surround the sung interval of 1.00–2.80 s.
            try await checkInk(ass, times: exit ? [1.9, 2.87, 2.96] : [0.84, 0.93, 1.9])
        }
    }

    private func checkInk(_ ass: String, times: [Double]) async throws {
        let events = ass.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
        try #require(!events.isEmpty && events.count <= KaraokeEventBudget.hardEventCeiling)
        #expect(events.allSatisfy { $0.contains(#/^Dialogue: \d+,\d+:\d\d:\d\d\.\d\d,\d+:\d\d:\d\d\.\d\d,/#) })
        let shape = Set(events.indices.filter { events[$0].contains(#"\p1}"#) })
        #expect(!shape.isEmpty)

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
