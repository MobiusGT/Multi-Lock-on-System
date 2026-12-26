import AppKit
import CoreGraphics
import Foundation
@testable import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI
import Testing
@testable import MultiLockOnSystem

/// 20i: libass render verification (`inspectASS` + `rasterizeASSBitmaps`) on all 16 curated Stylized Guides showcase presets and 12 representative Batch 2 guides.
@Suite("20i Bounce Guides Batch 2 & Stylized Showcase Presets in libass", .serialized)
struct Milestone20iRenderTests {
    private static let times = [1.65, 2.0, 2.35, 2.7, 3.05, 3.35]

    @Test("All 16 curated Stylized Guides showcase presets render cleanly in libass via inspectASS & rasterizeASSBitmaps", arguments: KaraokePresetCategory.stylizedGuides.presets)
    func showcasePresetsInLibass(_ preset: KaraokeAnimationPreset) async throws {
        let script = try KaraokeAnimeGenreRenderTests.script("ho shi no hi ka ri", preset)
        let events = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
        #expect(events.count < KaraokeEventBudget.playbackWarningThreshold, "\(preset.name): \(events.count)")

        let frames = try await KaraokeAnimeGenreRenderTests.frames(script, at: Self.times)
        #expect(frames.count == Self.times.count, "\(preset.name)")
        for frame in frames {
            #expect(KaraokeAnimeGenreRenderTests.ink(frame) > 1_200, "\(preset.name): \(KaraokeAnimeGenreRenderTests.ink(frame))")
        }

        var request = ASSBatchInspectionRequest(script: .string(script), canvasSize: KaraokeAnimeGenreRenderTests.size, times: .seconds(Self.times))
        request.configuration = PsychoFramePlayerController.makeBatchInspectionConfiguration()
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

    @Test("12 representative Batch 2 guides spanning all thematic and stylized domains rasterize crisply in libass via inspectASS & rasterizeASSBitmaps")
    func representativeGuidesInLibass() async throws {
        let picks = [
            "Violin", "Shogi Piece",
            "Caramel Pudding", "Dolphin",
            "Long Eastern Dragon", "Half-Scissor Blade",
            "Boar Mask", "Swirled Fruit",
            "Braided Cord", "Core Drill Pendant",
            "Black Notebook", "Red Motorcycle",
        ]
        for name in picks {
            let icon = try #require(CompositeVectorIcon.guidePackBatch2BounceGuides.first { $0.name == name })
            let canvas = VideoSize(width: CompositeVectorIcon.previewSide, height: CompositeVectorIcon.previewSide)
            let config = PsychoFramePlayerController.makeBatchInspectionConfiguration()

            let rasterReq = ASSBitmapRasterizationRequest(script: .string(icon.script), canvasSize: canvas, times: .seconds([0.5]), configuration: config)
            var frames: [ASSRasterizedBitmapFrame] = []
            for try await frame in PsychoFrameTools.rasterizeASSBitmaps(rasterReq) { frames.append(frame) }
            let frame = try #require(frames.first)
            #expect(KaraokeAnimeGenreRenderTests.ink(frame) > 3_000, "\(name) icon ink")

            var inspectReq = ASSBatchInspectionRequest(script: .string(icon.script), canvasSize: canvas, times: .seconds([0.5]))
            inspectReq.configuration = config
            var visibleCount = 0
            for try await sample in PsychoFrameTools.inspectASS(inspectReq) {
                visibleCount = sample.events.count { $0.visiblePixelCount > 0 }
            }
            #expect(visibleCount >= 3, "\(name) visible layers: \(visibleCount)")
        }
    }
}

@MainActor @Suite("20i 20-Group Icon Chooser, g91–g186 Search, Atomic Undo & Text Locks", .serialized)
struct Milestone20iAppTests {
    @Test("Icon chooser appends 3 Stylized groups (20 total), routes Batch 2 music/gaming/food/wildlife cleanly, and preserves 320 pt card height", .timeLimit(.minutes(1)))
    func iconChooserShowsAllBatch2GroupsAndPreservesHeight() async throws {
        #expect(LayoutMetric.karaokeCardsHeight == 320)
        #expect(KaraokeIconChooser.Group.allCases.count == 20)
        #expect(Array(KaraokeIconChooser.Group.allCases.suffix(3)) == [
            .stylizedGearMasks, .stylizedKeepsakesGadgets, .stylizedVehiclesCurios,
        ])

        let page = try Page(lines: 1, mode: .compact)
        defer { page.close() }
        var picked: [String] = []
        let checks: [(KaraokeIconChooser.Group, String, String)] = [
            (.music, "Music & Stage", "Violin"),
            (.gaming, "Tabletop Games", "Shogi Piece"),
            (.food, "Food Treats", "Caramel Pudding"),
            (.animals, "Aquatic & Wildlife", "Dolphin"),
            (.stylizedGearMasks, "Stylized Blades & Battle", "Half-Scissor Blade"),
            (.stylizedKeepsakesGadgets, "Stylized Keepsakes", "Braided Cord"),
            (.stylizedVehiclesCurios, "Stylized Vehicles", "Red Motorcycle"),
        ]
        for (group, sectionTitle, sampleIcon) in checks {
            page.show(
                KaraokeIconChooser(shelf: KaraokeIconShelf(), current: nil, undoManager: nil, initialGroup: group) { picked.append($0.name) }.background(Surface.sheet),
                size: CGSize(width: 440, height: 520)
            )
            try await page.wait("\(sectionTitle) section") {
                page.describes(sectionTitle) && !page.buttons(sampleIcon).isEmpty
            }
            let expected = picked + [sampleIcon]
            try await page.press(sampleIcon) { picked == expected }
        }
        #expect(picked == ["Violin", "Shogi Piece", "Caramel Pudding", "Dolphin", "Half-Scissor Blade", "Braided Cord", "Red Motorcycle"])
    }

    @Test("Icon chooser inline search hits g91–g186 aliases and shorthand terms across groups and clears back cleanly", .timeLimit(.minutes(1)))
    func iconChooserSearchG91ToG186() async throws {
        let page = try Page(lines: 1, mode: .compact), shelf = KaraokeIconShelf()
        defer { page.close() }
        var chosen = ""
        page.show(
            KaraokeIconChooser(shelf: shelf, current: nil, undoManager: nil, initialGroup: .stylizedGearMasks) { chosen = $0.name }.background(Surface.sheet),
            size: CGSize(width: 400, height: 440)
        )
        let field = try await page.field("")
        for (query, title) in [
            ("g92", "Violin"),
            ("g104", "Caramel Pudding"),
            ("g131", "Reverse-Blade Sword"),
            ("g155", "Braided Cord"),
            ("g164", "Phone Microwave"),
            ("g178", "Tofu Delivery Coupe"),
            ("g186", "Little Pine Cone"),
            ("hanafuda", "Flower Card"),
            ("kumihimo", "Braided Cord"),
            ("ae86", "Tofu Delivery Coupe"),
        ] {
            field.stringValue = query
            NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
            try await page.press(title) { chosen == title }
        }
        try await page.press("Clear Search") { !page.buttons("Reverse-Blade Sword").isEmpty }
        #expect(page.buttons("Tofu Delivery Coupe").isEmpty)
    }

    @Test("20i stylized guide preset and per-part color override apply in atomic ⌘Z steps and respect CueLockFlags.text")
    func atomicUndoAndCueLocks() throws {
        let studio = try Studio(), model = studio.model, all = Set(studio.cues.map(\.uid)), before = studio.cues.map(\.karaokeRaw)
        defer { studio.close() }
        studio.cues[1].cueLocks = .text

        let showcase = try #require(KaraokePresetCategory.stylizedGuides.presets.first { !$0.animation.needsSound })
        var anim = showcase.animation
        studio.step { model.setKaraokeAnimation(anim, fill: .kf, of: all, undoManager: studio.undo) }
        #expect(studio.cues[0].karaoke?.animation == anim)
        #expect(studio.cues[1].karaokeRaw == before[1], "Locked cue must stay untouched")

        let part = try #require(anim.guideIcon?.parts.dropFirst().first?.label)
        anim.setGuideColor("#14A8F0", ofPart: part)
        studio.step { model.setKaraokeAnimation(anim, fill: .kf, of: all, undoManager: studio.undo) }
        #expect(studio.cues[0].karaoke?.animation.paintedGuide?.parts.first(where: { $0.label == part })?.colorHex == "#14A8F0")

        studio.undo.undo()
        #expect(studio.cues[0].karaoke?.animation.guideMotion?.guidePartColorOverrides.isEmpty == true)
        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == before && !studio.undo.canUndo)
    }
}
