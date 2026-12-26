import Foundation
@testable import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI
import Testing
@testable import MultiLockOnSystem

@Suite("20d Guide movements in libass", .serialized)
struct Milestone20dRenderTests {
    @Test("All 32 movements draw visible guide pixels", arguments: KaraokeGuideMovement.activeCases)
    func movement(_ movement: KaraokeGuideMovement) async throws {
        let animation = KaraokeAnimation(fillEffect: .bouncingBallGuide, guideIcon: .catPaw, guideMotion: .init(movement: movement))
        try await render(.init(name: movement.title, fill: .kf, animation: animation))
    }

    @Test("All 16 showcase cards render in libass", arguments: KaraokePresetCategory.guideMovements.presets.map(\.name))
    func preset(_ name: String) async throws {
        let preset = try #require(KaraokePresetCategory.guideMovements.presets.first { $0.name == name })
        try await render(preset)
    }

    private func render(_ preset: KaraokeAnimationPreset) async throws {
        let script = KaraokePreviewSample(preset).script, times = KaraokePreviewSample.frameTimes
        let lines = script.split(separator: "\n", omittingEmptySubsequences: false)
        let events = lines.filter { $0.hasPrefix("Dialogue:") }
        let drawings = Set(events.indices.filter { events[$0].contains("\\p1}") })
        try #require(!drawings.isEmpty && events.count <= KaraokeEventBudget.hardEventCeiling)
        let size = KaraokeAnimeGenreRenderTests.size
        var request = ASSBatchInspectionRequest(script: .string(script), canvasSize: size, times: .seconds(times))
        request.configuration = PsychoFramePlayerController.makeBatchInspectionConfiguration()
        var visible = 0, samples = 0
        for try await sample in PsychoFrameTools.inspectASS(request) {
            samples += 1
            if sample.events.contains(where: { drawings.contains($0.index) && $0.visiblePixelCount > 0 }) { visible += 1 }
        }
        #expect(samples == times.count && visible >= 2, "\(preset.name) inspection")
        let frames = try await KaraokeAnimeGenreRenderTests.frames(script, at: times)
        #expect(frames.count == times.count && frames.contains { !$0.isEmpty })
        // Rasterize just the vector layers as well. The lettering must not hide a missing guide.
        let shapes = lines.filter { !$0.hasPrefix("Dialogue:") || $0.contains("\\p1}") }.joined(separator: "\n")
        let guides = try await KaraokeAnimeGenreRenderTests.frames(shapes, at: times)
        #expect(guides.count == times.count && guides.count { KaraokeAnimeGenreRenderTests.ink($0) > 8 } >= 2, "\(preset.name) bitmaps")
    }
}

@MainActor @Suite("20d Guide Movement picker and search", .serialized)
struct Milestone20dAppTests {
    @Test("Picker and search settle once, preserve other options and leave locked text alone", arguments: [true, false])
    func undo(_ useSearch: Bool) async throws {
        let studio = try Studio(), browser = KaraokeEffectBrowser()
        defer { studio.close() }
        studio.cues[1].cueLocks = .text
        let ids = Set(studio.cues.map(\.uid)), before = studio.cues.map(\.karaokeRaw)
        var choice = KaraokeAnimationChoice(), settled = 0
        choice.animation.setGuideIcon(.catPaw)
        choice.animation.setGuideTrack(.glowingCometRibbon)
        choice.animation.setBounceImpact(.heartPop)
        let steps = KaraokeChoiceSteps(choice: .init(get: { choice }, set: { choice = $0 })) { _ in
            settled += 1
            studio.model.setKaraokeAnimation(choice.animation, fill: choice.fill, of: ids, undoManager: studio.undo)
        }
        if useSearch {
            await browser.prepare()
            let entries = KaraokeEffectBrowser.entries.filter { $0.id.hasPrefix("movement.") }
            #expect(entries.count == 32 && entries.allSatisfy { $0.value.role == .guide })
            browser.search = "skatebord"
            let hit = try #require(browser.results.first { $0.item.title == "Skateboard" })
            studio.step { browser.select(hit.item, steps: steps) }
            #expect(!browser.isSearching && browser.isOpen(.group(.fill(.guides))))
        } else {
            choice.selectFill(.bouncingBallGuide)
            let row = KaraokeGuideMovementRow(steps: steps)
            #expect(row.selection.wrappedValue == .classicHop)
            studio.step { row.selection.wrappedValue = .skateboard }
        }
        let applied = try #require(studio.cues[0].karaoke?.animation)
        #expect(settled == 1 && applied.fillEffect == .bouncingBallGuide && applied.guideMotion?.movement == .skateboard)
        #expect(applied.guideMotion?.trackKind == .glowingCometRibbon && applied.guideMotion?.impact.kind == .heartPop)
        #expect(applied.guideIcon == .catPaw && studio.cues[1].karaokeRaw == before[1])
        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == before && !studio.undo.canUndo)
    }
}
