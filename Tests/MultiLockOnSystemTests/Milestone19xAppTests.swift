import AppKit
import CoreGraphics
import Foundation
@testable import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI
import Testing
@testable import MultiLockOnSystem

/// 19x: libass render verification (`inspectASS` + `rasterizeASSBitmaps`) on all 32 curated presets and representative guides from all 4 categories.
@Suite("19x Thematic Presets & Guides in libass", .serialized)
struct Milestone19xRenderTests {
    private static let times = [1.65, 2.0, 2.35, 2.7, 3.05, 3.35]

    @Test("All 32 new 19x curated presets render cleanly in libass via inspectASS & rasterizeASSBitmaps", arguments: KaraokePresetCategory.themedPacks)
    func presetsInLibass(_ category: KaraokePresetCategory) async throws {
        for preset in category.presets {
            let script = try KaraokeAnimeGenreRenderTests.script("ho shi no hi ka ri", preset)
            let frames = try await KaraokeAnimeGenreRenderTests.frames(script, at: Self.times)
            #expect(frames.count == Self.times.count, "\(preset.name)")
            for frame in frames {
                #expect(KaraokeAnimeGenreRenderTests.ink(frame) > 1_200, "\(preset.name): \(KaraokeAnimeGenreRenderTests.ink(frame))")
            }

            var request = ASSBatchInspectionRequest(script: .string(script), canvasSize: KaraokeAnimeGenreRenderTests.size, times: .seconds(Self.times))
            request.configuration = PsychoFramePlayerController.makeBatchInspectionConfiguration()
            let events = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
            var shown: Set<Int> = [], samples = 0
            for try await sample in PsychoFrameTools.inspectASS(request) {
                samples += 1
                #expect(sample.events.contains { $0.visiblePixelCount > 0 }, "\(preset.name)")
                shown.formUnion(sample.events.filter { $0.isolatedBounds != nil }.map(\.index))
            }
            #expect(samples == Self.times.count && shown.allSatisfy(events.indices.contains), "\(preset.name)")
            let shapes = events.indices.filter { events[$0].contains("\\p1}") }
            #expect(!shapes.isEmpty && !shown.isDisjoint(with: shapes), "\(preset.name) shapes not visible")
        }
    }

    @Test("Representative guides from all 4 new thematic categories rasterize crisply in libass")
    func representativeGuidesInLibass() async throws {
        let picks = [
            "Electric Guitar Pick", "Grand Piano Key", "Spinning Vinyl Record", "Taiko Drum",
            "Hanabi Firework Shell", "Daruma Doll", "Beckoning Cat (Maneki-neko)", "Torii Crest",
            "Crescent Moon", "Ringed Saturn", "Retro UFO Saucer", "Crystal Star Compass",
            "20-Sided Die (D20)", "Pixel Broadsword", "Red-Dragon Mahjong Tile", "Spinning Gold Coin",
        ]
        for name in picks {
            let icon = try #require(CompositeVectorIcon.thematicBounceGuides.first { $0.name == name })
            let request = ASSBitmapRasterizationRequest(
                script: .string(icon.script),
                canvasSize: VideoSize(width: CompositeVectorIcon.previewSide, height: CompositeVectorIcon.previewSide),
                times: .seconds([0.5]),
                configuration: PsychoFramePlayerController.makeBatchInspectionConfiguration()
            )
            var frames: [ASSRasterizedBitmapFrame] = []
            for try await frame in PsychoFrameTools.rasterizeASSBitmaps(request) { frames.append(frame) }
            let frame = try #require(frames.first)
            #expect(KaraokeAnimeGenreRenderTests.ink(frame) > 3_000, "\(name) icon ink")
        }
    }
}

@MainActor @Suite("19x Thematic Guides, FX, Filter Menus, Chooser, Undo & Locks", .serialized)
struct Milestone19xAppTests {
    @MainActor @Observable fileprivate final class Chosen {
        var choice = KaraokeAnimationChoice()
        @ObservationIgnored var settled = 0
        var steps: KaraokeChoiceSteps { KaraokeChoiceSteps(choice: Bindable(self).choice) { _ in self.settled += 1 } }
    }

    private struct Host<Row: View>: View {
        let chosen: Chosen
        @ViewBuilder let row: (KaraokeChoiceSteps) -> Row

        var body: some View {
            let _ = chosen.choice
            row(chosen.steps).padding(Space.lg).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Surface.sheet)
        }
    }

    @MainActor @Observable fileprivate final class FilterBox {
        var filter: KaraokeGallery.Filter = .all
    }

    private struct FilterHost: View {
        @Bindable var box: FilterBox
        var body: some View {
            KaraokeFilterPills(filter: $box.filter)
                .padding(Space.lg)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Surface.sheet)
        }
    }

    private func menuLabels(of page: Page) -> Set<String> {
        _ = page.buttons("Themed Packs")
        func walk(_ node: NSObject) -> [String] {
            _ = node.ask("accessibilityRole")
            let names = ["accessibilityLabel", "accessibilityTitle"]
                .compactMap { node.ask($0) }
                .compactMap { $0 as? String ?? ($0 as? NSAttributedString)?.string }
            return names + (node.ask("accessibilityChildren") as? [NSObject] ?? []).flatMap(walk)
        }
        return Set(page.window.contentView.map(walk) ?? [])
    }

    @Test("Filter bar groups 19t iconic categories into Iconic VFX menu and 19x categories into Themed Packs menu", .timeLimit(.minutes(1)))
    func filterBarGroupsIconicAndThemedPacks() async throws {
        // Structural check: none of the 4 19t or 4 19x categories leak as loose top-level pills
        for cat in KaraokePresetCategory.iconic + KaraokePresetCategory.themedPacks {
            #expect(!KaraokeFilterPills.pills.contains(.category(cat)), "\(cat.title) should live inside a compact dropdown menu")
        }
        #expect(KaraokeFilterPills.iconic.count == 4)
        #expect(KaraokeFilterPills.themedPacks.count == 4)

        let page = try Page(lines: 1, mode: .compact), box = FilterBox()
        defer { page.close() }
        page.show(FilterHost(box: box).environment(page.model), size: CGSize(width: 720, height: 180))
        try await page.wait("Compact filter menus") {
            let labels = self.menuLabels(of: page)
            return labels.contains("Themed Packs") && labels.contains("Iconic VFX") && labels.contains("Food & Animals") && labels.contains("Anime Genres")
        }
        // Loose 19t/19x category titles do not crowd top-level bar while filter is .all
        #expect(page.buttons("Mecha & Cyber Fields").isEmpty)
        #expect(page.buttons("Music & Instruments").isEmpty)

        // Selecting a category updates the corresponding compact menu title
        box.filter = .category(.musicAndInstruments)
        try await page.wait("Active Themed Packs menu") {
            self.menuLabels(of: page).contains("Themed Packs, Music & Instruments")
        }
        box.filter = .category(.mechaFields)
        try await page.wait("Active Iconic VFX menu") {
            self.menuLabels(of: page).contains("Iconic VFX, Mecha & Cyber Fields")
        }
    }

    @Test("Icon chooser exposes all 4 thematic guide categories and preserves LayoutMetric.karaokeCardsHeight", .timeLimit(.minutes(1)))
    func iconChooserShowsThematicCategoriesAndPreservesHeight() async throws {
        #expect(LayoutMetric.karaokeCardsHeight == 320)

        let page = try Page(lines: 1, mode: .compact)
        defer { page.close() }
        var picked: [String] = []
        let checks: [(KaraokeIconChooser.Group, KaraokeThematicGuideTheme, String)] = [
            (.music, .music, "Electric Guitar Pick"),
            (.matsuri, .matsuri, "Hanabi Firework Shell"),
            (.spaceWeather, .spaceWeather, "Crescent Moon"),
            (.gaming, .gaming, "20-Sided Die (D20)"),
        ]
        for (group, theme, sampleIcon) in checks {
            page.show(
                KaraokeIconChooser(shelf: KaraokeIconShelf(), current: nil, undoManager: nil, initialGroup: group) { picked.append($0.name) }.background(Surface.sheet),
                size: CGSize(width: 440, height: 520)
            )
            try await page.wait("\(theme.title) section") {
                page.describes(theme.title) && !page.buttons(sampleIcon).isEmpty
            }
            let expected = picked + [sampleIcon]
            try await page.press(sampleIcon) { picked == expected }
        }
        #expect(picked == ["Electric Guitar Pick", "Hanabi Firework Shell", "Crescent Moon", "20-Sided Die (D20)"])
    }

    @Test("Thematic FX row toggles atomically, enables variation, and expands intensity/density controls", .timeLimit(.minutes(1)))
    func thematicFXRowControls() async throws {
        let page = try Page(lines: 1, mode: .compact), chosen = Chosen()
        defer { page.close() }
        page.show(Host(chosen: chosen) { KaraokeThematicFXRow(kind: .pianoKeyPress, steps: $0) }.environment(page.model), size: CGSize(width: 640, height: 220))
        try await page.wait("Thematic FX toggle") { !page.buttons(KaraokeThematicFXKind.pianoKeyPress.title, role: .checkBox).isEmpty }
        let box = try #require(page.buttons(KaraokeThematicFXKind.pianoKeyPress.title, role: .checkBox).first)
        _ = box.perform(NSSelectorFromString("accessibilityPerformPress"))
        #expect(chosen.settled == 1)
        #expect(chosen.choice.animation[thematic: .pianoKeyPress] != nil)
        #expect(chosen.choice.animation.variation != nil)
        try await page.wait("Thematic FX sliders") { page.describes("\(KaraokeThematicFXKind.pianoKeyPress.title) Intensity") }
    }

    @Test("19x animation applies in one atomic ⌘Z undo step and respects CueLockFlags.text")
    func atomicUndoAndCueLocks() throws {
        let studio = try Studio(), model = studio.model, all = Set(studio.cues.map(\.uid)), before = studio.cues.map(\.karaokeRaw)
        defer { studio.close() }
        studio.cues[1].cueLocks = .text

        let hanabi = try #require(CompositeVectorIcon.matsuriBounceGuides.first { $0.name == "Hanabi Firework Shell" })
        var anim = KaraokeAnimation(
            fillEffect: .bouncingBallGuide,
            guideIcon: hanabi,
            guideMotion: KaraokeGuideMotion(squashes: true, opticalHitboxEnabled: true, trackKind: .stardustSparkleCrumbs),
            thematicFX: [KaraokeThematicFX(.multiRingHanabiFireworkBurst)]
        ).varied

        studio.step { model.setKaraokeAnimation(anim, fill: .kf, of: all, undoManager: studio.undo) }
        #expect(studio.cues[0].karaoke?.animation == anim)
        #expect(studio.cues[1].karaokeRaw == before[1], "Locked cue must stay untouched")

        anim[thematic: .pianoKeyPress] = KaraokeThematicFX(.pianoKeyPress, intensity: 1.2)
        studio.step { model.setKaraokeAnimation(anim, fill: .kf, of: all, undoManager: studio.undo) }
        #expect(studio.cues[0].karaoke?.animation[thematic: .pianoKeyPress] != nil)

        studio.undo.undo()
        #expect(studio.cues[0].karaoke?.animation[thematic: .pianoKeyPress] == nil)
        #expect(studio.cues[0].karaoke?.animation[thematic: .multiRingHanabiFireworkBurst] != nil)
        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == before && !studio.undo.canUndo)
    }

    @Test("KaraokeEffectBrowser search finds all 16 thematic FX and expands their categories")
    func effectBrowserSearch() {
        let browser = KaraokeEffectBrowser()
        for kind in KaraokeThematicFXKind.activeCases {
            browser.search = kind.title
            #expect(browser.parts.contains(.thematic), "Search failed for \(kind.title)")
        }
        browser.search = ""
        var choice = KaraokeAnimationChoice()
        choice.animation = KaraokeAnimation(thematicFX: [KaraokeThematicFX(.auroraCurtainShimmer)])
        browser.set(.part(.thematic), isOpen: true, for: choice)
        #expect(browser.isOpen(.group(.thematic(.spaceWeather))))
    }
}
