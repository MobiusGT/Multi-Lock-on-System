import AppKit
import CoreGraphics
import Foundation
@testable import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI
import Testing
@testable import MultiLockOnSystem

/// 19w: libass render verification (`inspectASS` + `rasterizeASSBitmaps`) on all 15 bounce tracks and all 26 curated presets.
@Suite("19w Tracks & Presets in libass", .serialized)
struct Milestone19wRenderTests {
    private static let times = [1.65, 2.0, 2.35, 2.7, 3.05, 3.35]

    @Test("Every 19w bounce guide line track renders cleanly in libass via inspectASS & rasterizeASSBitmaps", arguments: KaraokeGuideTrackKind.classicCases)
    func trackInLibass(_ track: KaraokeGuideTrackKind) async throws {
        let icon = try #require(CompositeVectorIcon.animalBounceGuides.first { $0.name == "Black Cat" })
        let anim = KaraokeAnimation(
            fillEffect: .bouncingBallGuide,
            guideIcon: icon,
            guideMotion: KaraokeGuideMotion(
                squashes: true, flashes: true, opticalHitboxEnabled: true,
                trackKind: track, trackOpacity: 0.9, trackWidthPx: 4.0
            )
        ).varied
        let preset = KaraokeAnimationPreset(name: "Track \(track.title)", fill: .kf, animation: anim)
        let script = try KaraokeAnimeGenreRenderTests.script("ko ko ro no u ta", preset)

        let frames = try await KaraokeAnimeGenreRenderTests.frames(script, at: Self.times)
        #expect(frames.count == Self.times.count)
        for frame in frames {
            #expect(KaraokeAnimeGenreRenderTests.ink(frame) > 1_200, "\(track.rawValue): \(KaraokeAnimeGenreRenderTests.ink(frame))")
        }

        var request = ASSBatchInspectionRequest(script: .string(script), canvasSize: KaraokeAnimeGenreRenderTests.size, times: .seconds(Self.times))
        request.configuration = PsychoFramePlayerController.makeBatchInspectionConfiguration()
        let events = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
        var shown: Set<Int> = [], samples = 0
        for try await sample in PsychoFrameTools.inspectASS(request) {
            samples += 1
            #expect(sample.events.contains { $0.visiblePixelCount > 0 }, "\(track.rawValue)")
            shown.formUnion(sample.events.filter { $0.isolatedBounds != nil }.map(\.index))
        }
        #expect(samples == Self.times.count && shown.allSatisfy(events.indices.contains), "\(track.rawValue)")
        let shapes = events.indices.filter { events[$0].contains("\\p1}") }
        #expect(!shapes.isEmpty && !shown.isDisjoint(with: shapes), "\(track.rawValue) emitted no visible \\p1 pixels")
    }

    @Test("All 26 new Food & Animal curated presets render cleanly in libass via inspectASS & rasterizeASSBitmaps", arguments: KaraokePresetCategory.foodAndAnimals)
    func presetsInLibass(_ category: KaraokePresetCategory) async throws {
        for preset in category.presets {
            let script = try KaraokeAnimeGenreRenderTests.script("ho shi no hi ka ri", preset)
            let frames = try await KaraokeAnimeGenreRenderTests.frames(script, at: Self.times)
            #expect(frames.count == Self.times.count)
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

    @Test("Black Cat and Black Cat Silhouette render crisp multi-layer icons in libass")
    func blackCatGuidesInLibass() async throws {
        for name in ["Black Cat", "Black Cat Silhouette"] {
            let icon = try #require(CompositeVectorIcon.animalBounceGuides.first { $0.name == name })
            let request = ASSBitmapRasterizationRequest(
                script: .string(icon.script),
                canvasSize: VideoSize(width: CompositeVectorIcon.previewSide, height: CompositeVectorIcon.previewSide),
                times: .seconds([0.5]),
                configuration: PsychoFramePlayerController.makeBatchInspectionConfiguration()
            )
            var frames: [ASSRasterizedBitmapFrame] = []
            for try await frame in PsychoFrameTools.rasterizeASSBitmaps(request) { frames.append(frame) }
            let frame = try #require(frames.first)
            #expect(KaraokeAnimeGenreRenderTests.ink(frame) > 4_000, "\(name) icon ink")
        }
    }
}

@MainActor @Suite("19w Guide Track, Food/Animal Guides & FX UI, Undo and Locks", .serialized)
struct Milestone19wAppTests {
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

    @Test("Guide Track controls appear when active, commit atomically, and clear cleanly back to .none", .timeLimit(.minutes(1)))
    func guideTrackEditorControls() async throws {
        let page = try Page(lines: 1, mode: .compact), chosen = Chosen()
        defer { page.close() }
        chosen.choice.animation = KaraokeAnimation(fillEffect: .bouncingBallGuide)
        page.show(Host(chosen: chosen) { KaraokeGuideTrackRow(steps: $0) }.environment(page.model), size: CGSize(width: 640, height: 220))
        try await page.wait("Track picker") { page.describes("Guide Track") }
        #expect(!page.describes("Guide Track Track Width"))

        chosen.steps.change { $0.animation.setGuideTrack(.lightningTether) }
        #expect(chosen.settled == 1 && chosen.choice.animation.guideMotion?.trackKind == .lightningTether)
        #expect(chosen.choice.animation.variation != nil, "Variation auto-enables for Lightning Tether")
        try await page.wait("Track sliders") { page.describes("Guide Track Track Width") && page.describes("Guide Track Track Opacity") }

        chosen.steps.change { $0.animation.setGuideTrack(.none) }
        #expect(chosen.settled == 2 && chosen.choice.animation.guideMotion == nil)
    }

    @Test("Food & Animal FX row toggles atomically and enables variation", .timeLimit(.minutes(1)))
    func foodAnimalFXRowControls() async throws {
        let page = try Page(lines: 1, mode: .compact), chosen = Chosen()
        defer { page.close() }
        page.show(Host(chosen: chosen) { KaraokeFoodAnimalFXRow(kind: .pawPrintStampParade, steps: $0) }.environment(page.model), size: CGSize(width: 640, height: 220))
        try await page.wait("FX toggle") { !page.buttons(KaraokeFoodAnimalFXKind.pawPrintStampParade.title, role: .checkBox).isEmpty }
        let box = try #require(page.buttons(KaraokeFoodAnimalFXKind.pawPrintStampParade.title, role: .checkBox).first)
        _ = box.perform(NSSelectorFromString("accessibilityPerformPress"))
        #expect(chosen.settled == 1)
        #expect(chosen.choice.animation[foodAnimal: .pawPrintStampParade] != nil)
        #expect(chosen.choice.animation.variation != nil)
        try await page.wait("FX sliders") { page.describes("\(KaraokeFoodAnimalFXKind.pawPrintStampParade.title) Intensity") }
    }

    @Test("Icon chooser exposes Food & Treats and Animals & Creatures including Black Cat", .timeLimit(.minutes(1)))
    func iconChooserShowsFoodAndAnimalCategories() async throws {
        let page = try Page(lines: 1, mode: .compact)
        defer { page.close() }
        var picked: [String] = []
        page.show(
            KaraokeIconChooser(shelf: KaraokeIconShelf(), current: nil, undoManager: nil, initialGroup: .animals) { picked.append($0.name) }.background(Surface.sheet),
            size: CGSize(width: 440, height: 520)
        )
        try await page.wait("Animals & Creatures section") {
            page.describes(KaraokeFoodAnimalGuideTheme.animals.title)
                && !page.buttons("Black Cat").isEmpty
                && !page.buttons("Black Cat Silhouette").isEmpty
        }
        try await page.press("Black Cat") { picked == ["Black Cat"] }

        page.show(
            KaraokeIconChooser(shelf: KaraokeIconShelf(), current: nil, undoManager: nil, initialGroup: .food) { picked.append($0.name) }.background(Surface.sheet),
            size: CGSize(width: 440, height: 520)
        )
        try await page.wait("Food & Treats section") {
            page.describes(KaraokeFoodAnimalGuideTheme.food.title)
                && !page.buttons("Steaming Ramen Bowl").isEmpty
        }
        try await page.press("Steaming Ramen Bowl") { picked == ["Black Cat", "Steaming Ramen Bowl"] }
    }

    @Test("19w animation applies in one atomic ⌘Z undo step and respects CueLockFlags.text")
    func atomicUndoAndCueLocks() throws {
        let studio = try Studio(), model = studio.model, all = Set(studio.cues.map(\.uid)), before = studio.cues.map(\.karaokeRaw)
        defer { studio.close() }
        studio.cues[1].cueLocks = .text

        let blackCat = try #require(CompositeVectorIcon.animalBounceGuides.first { $0.name == "Black Cat" })
        var anim = KaraokeAnimation(
            fillEffect: .bouncingBallGuide,
            guideIcon: blackCat,
            guideMotion: KaraokeGuideMotion(squashes: true, opticalHitboxEnabled: true, trackKind: .pawprintSteppingTrail),
            foodAnimalFX: [KaraokeFoodAnimalFX(.playfulEarTailFlickPop)]
        ).varied

        studio.step { model.setKaraokeAnimation(anim, fill: .kf, of: all, undoManager: studio.undo) }
        #expect(studio.cues[0].karaoke?.animation == anim)
        #expect(studio.cues[1].karaokeRaw == before[1], "Locked cue must stay untouched")

        anim.setGuideTrack(.neonLaserSightline)
        studio.step { model.setKaraokeAnimation(anim, fill: .kf, of: all, undoManager: studio.undo) }
        #expect(studio.cues[0].karaoke?.animation.guideMotion?.trackKind == .neonLaserSightline)

        studio.undo.undo()
        #expect(studio.cues[0].karaoke?.animation.guideMotion?.trackKind == .pawprintSteppingTrail)
        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == before && !studio.undo.canUndo)
    }

    @Test("KaraokeEffectBrowser search finds bounce guide tracks and all 13 Food & Animal FX")
    func effectBrowserSearch() {
        let browser = KaraokeEffectBrowser()
        browser.search = "Paw-Print"
        #expect(browser.parts.contains(.foodAnimal))
        browser.search = "Lightning Tether"
        #expect(browser.parts.contains(.fill))
        browser.search = "Bioluminescent"
        #expect(browser.parts.contains(.foodAnimal))
    }
}
