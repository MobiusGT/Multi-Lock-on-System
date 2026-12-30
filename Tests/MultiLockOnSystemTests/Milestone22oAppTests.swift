import Foundation
@testable import MultiLockOnSystem
@testable import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI
import Testing

struct Milestone22oAppTests {
    private static let bundle = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Resources/karaoke_packs", directoryHint: .isDirectory)
    private static let packID = "mls.mega.guides"
    private static let pack = Result { try KaraokePackCodec.read(bundle.appending(path: "guide-mega-pack.mlspack")) }
    private static let compact = CGSize(width: 880, height: 560)

    @MainActor @Test func shelfAndCustomizer() async throws {
        let studio = try Studio()
        defer { studio.close() }
        let shelf = KaraokePackShelf(layout: .init(baseURL: studio.folder), bundledDirectory: Self.bundle)
        let browser = KaraokeEffectBrowser()
        await browser.prepare()
        await shelf.refresh()
        let ids = Set(shelf.manifests.filter(\.isBundled).map(\.id))
        #expect(ids == [Self.packID, "mls.mega.movements", "mls.mega.trails", "mls.starter", "mls.bundled.handoff-mega-pack", "mls.bundled.sungfx-mega-pack", "mls.bundled.transition-mega-pack"])
        let all = await shelf.items(for: .guide)
        #expect(all.count == 1_441)
        for (query, code) in [("g1631", "g1631"), ("soul eater", "g188"), ("haibane", "g187")] {
            let matches = await shelf.search(query, in: .guide)
            let item = try #require(matches.first { $0.id.hasSuffix(":guide:" + code) })
            browser.search = query
            await browser.searchPacks(shelf)
            let hit = try #require(browser.results.first { $0.item.id == "pack." + item.id })
            let labels = [hit.item.title, hit.item.subtitle, hit.item.groupTitle, hit.matchedTag ?? ""]
            #expect(!labels.joined().localizedCaseInsensitiveContains(query))
            #expect(hit.item.keywords.isEmpty)
        }
        let hit = try #require(browser.results.first { $0.id.hasSuffix(":guide:g187") })
        studio.cues[1].cueLocks = .text
        let targets = Set(studio.cues.map(\.uid)), before = studio.cues.map(\.karaokeRaw)
        var choice = KaraokeAnimationChoice(), changes = 0
        let steps = KaraokeChoiceSteps(choice: .init(get: { choice }, set: { choice = $0 })) { _ in
            changes += 1
            studio.model.setKaraokeAnimation(choice.animation, fill: choice.fill, of: targets, undoManager: studio.undo)
        }
        studio.step { browser.select(hit.item, steps: steps) }
        let icon = try #require(choice.animation.guideIcon)
        #expect(icon.name == "Wire-Held Halo" && choice.animation.hasGuide)
        #expect(browser.selectedTab == .currentSettings && changes == 1)
        let applied = studio.cues.map(\.karaokeRaw)
        #expect(applied[1] == before[1])
        for (index, cue) in studio.cues.enumerated() where index != 1 {
            #expect(cue.karaoke?.animation.guideIcon == icon)
        }
        let part = try #require(icon.parts.first)
        studio.step { steps.change { $0.animation.setGuideColor("#0A0B0C", ofPart: part.label) } }
        #expect(changes == 2 && choice.animation.paintedGuide?.parts.first?.colorHex == "#0A0B0C")
        #expect(studio.cues[1].karaokeRaw == before[1])
        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == applied)
        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == before && !studio.undo.canUndo)

        browser.search = "haibane"
        await browser.searchPacks(shelf)
        #expect(browser.results.contains { $0.id == hit.id })
        await shelf.setEnabled(false, for: Self.packID)
        #expect(!browser.results.contains { $0.id == hit.id })
        await browser.searchPacks(shelf)
        #expect(!browser.results.contains { $0.id.contains(":guide:") })
        #expect(await shelf.items(for: .guide).isEmpty)
        #expect(await shelf.search("", in: .guide).isEmpty)
        #expect(shelf.message == nil)
    }

    @MainActor @Test(.onScreen) func hostedControls() async throws {
        let page = try Page(lines: 1, mode: .compact)
        defer { page.close() }
        let animations = page.model.subReviewTools.animations
        let browser = animations.gallery.effects
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let shelf = KaraokePackShelf(layout: .init(baseURL: root), bundledDirectory: Self.bundle)
        await shelf.refresh()
        var choice = KaraokeAnimationChoice(), settled = 0
        let binding = Binding(get: { choice }, set: { choice = $0 })
        let steps = KaraokeChoiceSteps(choice: binding) { _ in settled += 1 }
        let popover = KaraokePackBrowserPopover(shelf: shelf, slot: .guide) { item in
            browser.select(KaraokeEffectBrowser.packEntry(item), steps: steps)
        }
        page.window.setContentSize(Self.compact)
        page.show(popover, size: Self.compact)
        let first = try #require(await shelf.items(for: .guide).first { $0.themeBucket == .action })
        try await page.wait("First guide thumbnail") { !page.buttons(first.title).isEmpty }
        try await page.press(first.title) { settled == 1 && choice.animation.hasGuide }
        let icon = try #require(choice.animation.guideIcon)
        #expect(icon.name == first.title && browser.selectedTab == .currentSettings)
        animations.gallery.page = .customize
        let view = KaraokeAnimationLibraryView(choice: binding, name: .constant(""), inPage: true) { _ in settled += 1 }
        page.show(ScrollView { view }, size: Self.compact)
        try await page.wait("Guide swatches") {
            !page.buttons("Pack Guides…").isEmpty && icon.parts.allSatisfy { page.describes($0.label) }
        }
        page.window.contentView?.layoutSubtreeIfNeeded()
        let scroll = try #require(page.views(NSScrollView.self, in: page.window.contentView).first)
        #expect((scroll.documentView?.frame.width ?? 0) <= Self.compact.width)
        let buttons = try ["Choose Icon…", "Pack Guides…", "Import…"].map { try #require(page.frames($0).first) }
        #expect(buttons.allSatisfy { $0.width > 0 && $0.minX >= 0 && $0.maxX <= Self.compact.width })
        #expect(!buttons[0].intersects(buttons[1]) && !buttons[1].intersects(buttons[2]))

        page.show(KaraokePackManagerSheet(shelf: shelf, recipes: []).sheetCanvas(), size: Self.compact)
        try await page.wait("Guide pack summary") {
            page.describes("Bounce Guide Mega-Pack") && (page.describes("Guides 1,441") || page.describes("Guides 1441"))
        }
        let frames = try ["Import .mlspack…", "Export Custom Recipes as .mlspack…", "Done"].map { try #require(page.frames($0).first) }
        #expect(frames.allSatisfy { $0.minX >= 0 && $0.maxX <= Self.compact.width })
        #expect(frames[0].maxX <= frames[1].minX && frames[1].maxX <= frames[2].minX)
    }

    // A flat top and a straight right edge give an unambiguous landing plane.
    private func script(_ icon: CompositeVectorIcon, vertical: Bool) -> String {
        let word = vertical ? "口" : "T"
        let line = KaraokeLine(index: 0, startMs: 1_000, endMs: 3_000, text: word, romaji: "",
            syllables: [KaraokeSyllable(text: word, romaji: "", durationCs: 150)], leadCs: 50)
        var config = KaraokeRenderConfig()
        config.layout = vertical ? .verticalRight : .classicFansub
        config.videoWidth = 1_280
        config.videoHeight = 720
        config.showRomaji = false
        config.showTranslation = false
        config.showRuby = false
        config.japaneseFontName = vertical ? "HiraginoSans-W3" : "Arial"
        config.japaneseFontSize = 90
        config.shadowDepth = 0
        config.safeAreaFraction = 0.15
        config.animation.setGuideEnabled(true)
        config.animation.setGuideIcon(icon)
        return KaraokeEngine.script(.init(lines: [line]), config: config)
    }

    // Halo, ribbon, hat, goggles, bowl, camera, guitar, car, wolf, spear,
    // flower, fishing rod, robot, badge, prosthetic arm and book.
    private static let sample = [187, 195, 198, 199, 203, 212, 214, 220, 226, 236, 262, 274, 303, 409, 516, 553]

    @Test(.serialized, arguments: Self.sample, [false, true])
    func libass(code: Int, vertical: Bool) async throws {
        let guides = try Self.pack.get().guides
        let guide = try #require(guides.first { $0.id == "g\(code)" })
        let ass = script(guide.icon, vertical: vertical)
        let lines = ass.split(separator: "\n", omittingEmptySubsequences: false)
        let events = lines.filter { $0.hasPrefix("Dialogue:") }
        try #require(!events.isEmpty && events.count <= KaraokeEventBudget.hardEventCeiling)
        let font = URL(filePath: vertical ? "/System/Library/Fonts/ヒラギノ角ゴシック W3.ttc" : "/System/Library/Fonts/Supplemental/Arial.ttf")
        let fonts: [ASSFontSource] = [.data(name: font.lastPathComponent, data: try Data(contentsOf: font))]
        let config = PsychoFramePlayerController.makeBatchInspectionConfiguration()
        let size = VideoSize(width: 1_280, height: 720)
        let inspection = ASSBatchInspectionRequest(script: .string(ass), canvasSize: size, times: .seconds([1.5]),
            fonts: fonts, allowSystemFontFallback: false, configuration: config)
        var visible = Set<Int>()
        for try await sample in PsychoFrameTools.inspectASS(inspection) {
            let diagnostics = sample.fontDiagnostics.filter { $0.confidence == .authoritativeLibass }
            #expect(diagnostics.allSatisfy { !$0.isFallback && $0.missingCharacters.isEmpty })
            visible.formUnion(sample.events.filter { $0.visiblePixelCount > 0 }.map(\.index))
        }
        #expect(visible.contains { events[$0].contains(#"\p1}"#) })
        #expect(visible.contains { !events[$0].contains(#"\p1}"#) })

        // Rasterize each side independently so a large glyph cannot hide a missing guide.
        func ink(drawing: Bool) async throws -> CGRect {
            let isolated = lines.filter { !$0.hasPrefix("Dialogue:") || $0.contains(#"\p1}"#) == drawing }.joined(separator: "\n")
            let request = ASSBitmapRasterizationRequest(script: .string(isolated), canvasSize: size, fonts: fonts,
                times: .seconds([1.5]), cropToTightBounds: true, allowSystemFontFallback: false, configuration: config)
            var bounds = CGRect.null
            for try await frame in PsychoFrameTools.rasterizeASSBitmaps(request) {
                try #require(!frame.isEmpty && KaraokeAnimeGenreRenderTests.ink(frame) > 0)
                bounds = frame.placementRect
            }
            try #require(!bounds.isEmpty)
            return bounds
        }
        let shape = try await ink(drawing: true), glyph = try await ink(drawing: false)
        let gap = vertical ? shape.minX - glyph.maxX : glyph.minY - shape.maxY
        let aligned = vertical ? glyph.minY...glyph.maxY ~= shape.midY : glyph.minX...glyph.maxX ~= shape.midX
        #expect(aligned && (-2...1).contains(gap), "\(guide.id) gap \(gap), icon \(shape), text \(glyph)")
    }
}
