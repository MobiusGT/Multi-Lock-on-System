import Foundation
@testable import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI
import Testing
@testable import MultiLockOnSystem

@Suite("20e Line scenes in libass", .serialized)
struct Milestone20eRenderTests {
    /// Eight syllables, the last one held, from 1 s to 4.5 s.
    private static func script(_ animation: KaraokeAnimation, zone: ZoneKind = .bottom) -> String {
        let sung = [("so", 20), ("ra ", 20), ("ni ", 25), ("hi", 20), ("bi", 25), ("ku ", 30), ("u", 20), ("ta", 90)]
        let karaoke = CueKaraoke(leadCs: 50, syllables: sung.map { .init(text: $0.0, durationCs: $0.1) }, tagStyle: .kf, style: KaraokeStyle().animated(animation))
        let size = KaraokeAnimeGenreRenderTests.size
        return ASSExporter.render([ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 4_500, zone: zone, text: karaoke.text, karaoke: karaoke)], options: .init(videoWidth: size.width, videoHeight: size.height))
    }

    /// A script with only some of its events.
    private static func only(_ script: String, _ keep: (Substring) -> Bool) -> String {
        script.split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.hasPrefix("Dialogue:") || keep($0) }.joined(separator: "\n")
    }

    @Test("All 12 scenes draw below the text in libass, and move while the line is sung", arguments: KaraokeLineSceneKind.allCases)
    func scene(_ kind: KaraokeLineSceneKind) async throws {
        let script = Self.script(KaraokeAnimation(scene: .init(kind, foregroundEnabled: true))), times = [1.2, 1.7, 2.1, 2.6, 3.2, 3.8]
        let events = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }, shapes = Set(events.indices.filter { events[$0].contains("\\p1}") })
        #expect((12...300).contains(shapes.count) && events.count < KaraokeEventBudget.playbackWarningThreshold, "\(kind): \(shapes.count)")
        var request = ASSBatchInspectionRequest(script: .string(script), canvasSize: KaraokeAnimeGenreRenderTests.size, times: .seconds(times)), seen = 0
        request.configuration = PsychoFramePlayerController.makeBatchInspectionConfiguration()
        for try await sample in PsychoFrameTools.inspectASS(request) where sample.events.contains(where: { shapes.contains($0.index) && $0.visiblePixelCount > 0 }) { seen += 1 }
        let frames = try await KaraokeAnimeGenreRenderTests.frames(Self.only(script) { $0.contains("\\p1}") }, at: times)
        #expect(seen == times.count && frames.count == times.count && frames.allSatisfy { KaraokeAnimeGenreRenderTests.ink($0) > 300 }, "\(kind): \(frames.map(KaraokeAnimeGenreRenderTests.ink))")
        #expect(Set(frames.map(\.rgbaData)).count == times.count, "\(kind) stands still")
    }

    @Test("Foreground accents never paint on the box of the text", arguments: KaraokeLineSceneKind.allCases.filter(\.hasForeground), [ZoneKind.bottom, .top])
    func foreground(_ kind: KaraokeLineSceneKind, _ zone: ZoneKind) async throws {
        let script = Self.script(KaraokeAnimation(scene: .init(kind, density: 1.5, foregroundEnabled: true)), zone: zone), times = [1.5, 2.0, 2.5, 3.0, 3.5, 4.0]
        func layer(_ line: Substring) -> Int { Int(line.dropFirst("Dialogue: ".count).prefix { $0 != "," }) ?? 0 }
        let top = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") && !$0.contains("\\p1}") }.map(layer).max() ?? 0
        let texts = try await KaraokeAnimeGenreRenderTests.frames(Self.only(script) { !$0.contains("\\p1}") }, at: times)
        let accents = try await KaraokeAnimeGenreRenderTests.frames(Self.only(script) { layer($0) > top }, at: times)
        #expect(accents.contains { !$0.isEmpty }, "\(kind)")
        for (text, accent) in zip(texts, accents) where !accent.isEmpty {
            try #require(!text.isEmpty)
            let box = text.placementRect, place = accent.placementRect
            let covered = accent.rgbaData.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                (0..<accent.height).reduce(0) { sum, y in
                    sum + (0..<accent.width).count { x in raw[y * accent.bytesPerRow + x * 4 + 3] > 0 && box.contains(CGPoint(x: place.minX + Double(x), y: place.minY + Double(y))) }
                }
            }
            #expect(covered == 0, "\(kind) \(zone): \(covered) pixels")
        }
    }

    @Test("All eight preset cards draw their scene and move", arguments: KaraokePresetCategory.lineScenes.presets)
    func card(_ preset: KaraokeAnimationPreset) async throws {
        let sample = KaraokePreviewSample(preset), script = sample.script, times = KaraokePreviewSample.frameTimes
        let frames = try await KaraokeAnimeGenreRenderTests.frames(script, at: times)
        #expect(Set(frames.map(\.rgbaData)).count >= 6, "\(preset.name): \(Set(frames.map(\.rgbaData)).count) pictures")
        #expect(frames.contains { KaraokeAnimeGenreRenderTests.ink($0) > 2_000 }, "\(preset.name): \(frames.map(KaraokeAnimeGenreRenderTests.ink))")
    }
}

@MainActor @Suite("20e Line Scene slot and search", .serialized)
struct Milestone20eAppTests {
    /// Lines of a song whose second one has locked text.
    private struct Bench {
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

    @Test("The picker and the search each set a scene in one step, and leave locked text alone", arguments: [true, false])
    func undo(_ useSearch: Bool) async throws {
        let bench = try Bench(), studio = bench.studio, browser = KaraokeEffectBrowser()
        defer { studio.close() }
        if useSearch {
            await browser.prepare()
            let entries = KaraokeEffectBrowser.entries.filter { $0.id.hasPrefix("scene.") }
            #expect(entries.count == 12)
            browser.search = "skylne"
            let hit = try #require(browser.results.first { $0.item.title == "City Skyline Dusk" })
            studio.step { browser.select(hit.item, steps: bench.steps) }
            #expect(!browser.isSearching && browser.isOpen(.part(.scene)))
        } else {
            let row = KaraokeLineSceneRow(steps: bench.steps)
            #expect(row.selection.wrappedValue == nil && !row.foreground.wrappedValue)
            studio.step { row.selection.wrappedValue = .citySkylineDusk }
        }
        let applied = try #require(studio.cues[0].karaoke?.animation)
        #expect(bench.choice.settled == 1 && applied.scene == KaraokeLineScene(.citySkylineDusk) && applied.beats[.pop] != nil)
        #expect(studio.cues[1].karaokeRaw == bench.before[1] && studio.cues[2].karaoke?.animation.scene != nil)
        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == bench.before && !studio.undo.canUndo)
    }

    @Test("Foreground Accents is one step, another scene keeps the amounts, and None takes the scene away") func options() throws {
        let bench = try Bench(), studio = bench.studio, row = KaraokeLineSceneRow(steps: bench.steps)
        defer { studio.close() }
        studio.step { row.selection.wrappedValue = .festivalLanternCanopy }
        let lanterns = studio.cues.map(\.karaokeRaw)
        studio.step { row.foreground.wrappedValue = true }
        #expect(studio.cues[0].karaoke?.animation.scene?.foregroundEnabled == true && bench.choice.settled == 2)
        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == lanterns)
        bench.choice.now.animation.scene?.density = 0.6
        studio.step { row.selection.wrappedValue = .oceanSwellHorizon }
        #expect(studio.cues[0].karaoke?.animation.scene?.kind == .oceanSwellHorizon && studio.cues[0].karaoke?.animation.scene?.density == 0.6)
        studio.step { row.selection.wrappedValue = nil }
        #expect(studio.cues[0].karaoke?.animation.scene == nil && studio.cues[0].karaoke?.animation.beats[.pop] != nil)
        #expect(studio.cues[1].karaokeRaw == bench.before[1])
    }

    @Test("The Customizer has a gallery for scenes, with accents only where there are some", .timeLimit(.minutes(1))) func row() async throws {
        let page = try Page(lines: 1, mode: .compact), model = page.model
        defer { page.close() }
        page.show(KaraokePage().background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: 880, height: 1_900))
        try await page.selectKaraoke(.style) { !page.buttons("Magical Girl").isEmpty }
        model.subReviewTools.animations.gallery.page = .customize
        try await page.press("Line Scene") { !page.buttons(KaraokeLineSceneKind.amberBarrierGrid.title).isEmpty }
        #expect(!page.describes("Line Scene Density") && page.buttons("Foreground Accents", role: .checkBox).isEmpty)
        try await page.press(KaraokeLineSceneKind.amberBarrierGrid.title) { model.karaokeAnimationChoice.animation.scene?.kind == .amberBarrierGrid }
        try await page.press("Current Settings") { page.describes("Line Scene Intensity") && page.describes("Line Scene Density") }
        #expect(page.buttons("Foreground Accents", role: .checkBox).isEmpty)
        model.karaokeAnimationChoice.animation.setScene(.citySkylineDusk)
        try await page.wait("Its accents") { !page.buttons("Foreground Accents", role: .checkBox).isEmpty }
        _ = try #require(page.buttons("Foreground Accents", role: .checkBox).first).perform(NSSelectorFromString("accessibilityPerformPress"))
        try await page.wait("They are on") { model.karaokeRenderConfig.animation.scene?.foregroundEnabled == true }
        #expect(page.window.undoManager?.undoActionName == "Karaoke Animation")
        for _ in 0..<3 { try await page.settle() }
        KaraokeLibraryUITests.shoot(page.window.contentView, "line-scene")
        page.window.undoManager?.undo()
        #expect(model.karaokeRenderConfig.animation.scene?.foregroundEnabled == false)
    }
}
