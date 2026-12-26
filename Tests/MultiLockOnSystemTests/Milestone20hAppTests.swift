import AppKit
import CoreGraphics
import Foundation
@testable import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI
import Testing
@testable import MultiLockOnSystem

/// 20h: libass render verification (`inspectASS` + `rasterizeASSBitmaps`) on all 12 curated Guide Packs showcase presets and 12 representative guides (2 per theme).
@Suite("20h Bounce Guides Batch 1 & Showcase Presets in libass", .serialized)
struct Milestone20hRenderTests {
    private static let times = [1.65, 2.0, 2.35, 2.7, 3.05, 3.35]

    @Test("All 12 curated Guide Packs showcase presets render cleanly in libass via inspectASS & rasterizeASSBitmaps", arguments: KaraokePresetCategory.guidePacks.presets)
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

    @Test("12 representative Batch 1 guides (2 per theme) rasterize crisply in libass via inspectASS & rasterizeASSBitmaps")
    func representativeGuidesInLibass() async throws {
        let picks = [
            "Sheathed Katana", "Samurai Helmet",
            "Drill Cone", "Star Fighter",
            "Mirror Compact", "Witch Hat",
            "Bat", "One-Eyed Umbrella",
            "School Satchel", "Watermelon Slice",
            "Basketball", "Drift Car",
        ]
        for name in picks {
            let icon = try #require(CompositeVectorIcon.guidePackBatch1BounceGuides.first { $0.name == name })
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

@MainActor @Suite("20h Scalable Icon Chooser, g1–g90 Search, Atomic Undo & Text Locks", .serialized)
struct Milestone20hAppTests {
    @Test("Icon chooser appends all 6 new groups (17 total), renders every pack and preserves 320 pt card height", .timeLimit(.minutes(1)))
    func iconChooserShowsAll6NewPacksAndPreservesHeight() async throws {
        #expect(LayoutMetric.karaokeCardsHeight == 320)
        #expect(KaraokeIconChooser.Group.allCases.count == 17)
        #expect(Array(KaraokeIconChooser.Group.allCases.suffix(6)) == [
            .warriors, .mecha, .magical, .yokaiGothic, .schoolSummer, .sportsTravel,
        ])

        let page = try Page(lines: 1, mode: .compact)
        defer { page.close() }
        var picked: [String] = []
        let checks: [(KaraokeIconChooser.Group, String, String)] = [
            (.warriors, "Warriors", "Sheathed Katana"),
            (.mecha, "Mecha", "Drill Cone"),
            (.magical, "Magical Girl", "Mirror Compact"),
            (.yokaiGothic, "Yokai & Gothic", "One-Eyed Umbrella"),
            (.schoolSummer, "School & Summer", "Watermelon Slice"),
            (.sportsTravel, "Sports & Travel", "Drift Car"),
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
        #expect(picked == ["Sheathed Katana", "Drill Cone", "Mirror Compact", "One-Eyed Umbrella", "Watermelon Slice", "Drift Car"])
    }

    @Test("Icon chooser inline search hits g1–g90 aliases and mood terms across groups and clears back cleanly", .timeLimit(.minutes(1)))
    func iconChooserSearchG1ToG90() async throws {
        let page = try Page(lines: 1, mode: .compact), shelf = KaraokeIconShelf()
        defer { page.close() }
        var chosen = ""
        page.show(
            KaraokeIconChooser(shelf: shelf, current: nil, undoManager: nil, initialGroup: .warriors) { chosen = $0.name }.background(Surface.sheet),
            size: CGSize(width: 400, height: 440)
        )
        let field = try await page.field("")
        for (query, title) in [
            ("g1", "Sheathed Katana"),
            ("g16", "Drill Cone"),
            ("g29", "Mirror Compact"),
            ("g51", "One-Eyed Umbrella"),
            ("g68", "Marble Soda"),
            ("g85", "Drift Car"),
            ("randoseru", "School Satchel"),
        ] {
            field.stringValue = query
            NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
            try await page.press(title) { chosen == title }
        }
        try await page.press("Clear Search") { !page.buttons("Sheathed Katana").isEmpty }
        #expect(page.buttons("Drift Car").isEmpty)
    }

    @Test("20h guide preset and per-part color override apply in atomic ⌘Z steps and respect CueLockFlags.text")
    func atomicUndoAndCueLocks() throws {
        let studio = try Studio(), model = studio.model, all = Set(studio.cues.map(\.uid)), before = studio.cues.map(\.karaokeRaw)
        defer { studio.close() }
        studio.cues[1].cueLocks = .text

        let showcase = try #require(KaraokePresetCategory.guidePacks.presets.first)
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
