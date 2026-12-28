import Foundation
@testable import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI
import Testing
@testable import MultiLockOnSystem

@Suite("20f Two-Line Handoffs in libass", .serialized)
struct Milestone20fRenderTests {
    private static func handoffScript(
        _ mode: KaraokeLineHandoffMode, first: [String] = ["so", "ra ", "ni ", "ta"], second: [String] = ["ta", "ra ", "no ", "so"],
        sceneA: KaraokeLineScene? = nil, sceneB: KaraokeLineScene? = nil
    ) -> String {
        let transition = KaraokeLineTransitionConfig(handoff: mode, windowMs: 600)
        func cue(_ index: Int, _ startMs: Int, _ parts: [String], _ scene: KaraokeLineScene?) -> ExportableSubtitleCue {
            let anim = KaraokeAnimation(choreography: .init(entrance: nil, transition: transition), scene: scene).varied
            let karaoke = CueKaraoke(leadCs: 0, syllables: parts.map { .init(text: $0, durationCs: 45) }, tagStyle: .kf, style: KaraokeStyle().animated(anim))
            return ExportableSubtitleCue(index: index, startMs: startMs, endMs: startMs + parts.count * 450, text: karaoke.text, karaoke: karaoke)
        }
        let size = KaraokeAnimeGenreRenderTests.size
        return ASSExporter.render([cue(1, 1_000, first, sceneA), cue(2, 3_000, second, sceneB)], options: .init(videoWidth: size.width, videoHeight: size.height))
    }

    private static func only(_ script: String, _ keep: (Substring) -> Bool) -> String {
        script.split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.hasPrefix("Dialogue:") || keep($0) }.joined(separator: "\n")
    }

    @Test("All 22 handoffs render cleanly through libass inspectASS and rasterizeASSBitmaps", arguments: KaraokeLineHandoffMode.allCases.filter(\.isExtended))
    func handoffInLibass(_ mode: KaraokeLineHandoffMode) async throws {
        let script = Self.handoffScript(mode)
        let times = [2.85, 2.95, 3.05]
        let events = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
        #expect(events.count < KaraokeEventBudget.playbackWarningThreshold, "\(mode): \(events.count)")
        var request = ASSBatchInspectionRequest(script: .string(script), canvasSize: KaraokeAnimeGenreRenderTests.size, times: .seconds(times))
        request.configuration = PsychoFramePlayerController.makeBatchInspectionConfiguration()
        var visible = 0
        for try await sample in PsychoFrameTools.inspectASS(request) {
            if sample.events.contains(where: { $0.visiblePixelCount > 0 }) { visible += 1 }
        }
        #expect(visible == times.count, "\(mode): visible samples \(visible)/\(times.count)")
        let frames = try await KaraokeAnimeGenreRenderTests.frames(script, at: times)
        #expect(frames.count == times.count && frames.contains { KaraokeAnimeGenreRenderTests.ink($0) > 500 }, "\(mode): \(frames.map(KaraokeAnimeGenreRenderTests.ink))")
    }

    @Test("H19 Worldline Shift vector tube digits pass strict inspectASS(allowSystemFontFallback: false)")
    func worldlineStrictFontPortability() async throws {
        let arialURL = URL(fileURLWithPath: "/System/Library/Fonts/Supplemental/Arial.ttf")
        try #require(FileManager.default.fileExists(atPath: arialURL.path))
        let fontSources: [ASSFontSource] = [.data(name: "Arial.ttf", data: try Data(contentsOf: arialURL))]
        let transition = KaraokeLineTransitionConfig(handoff: .worldlineShift, windowMs: 600)
        func cue(_ index: Int, _ startMs: Int, _ parts: [String]) -> ExportableSubtitleCue {
            let anim = KaraokeAnimation(choreography: .init(entrance: nil, transition: transition)).varied
            let style = KaraokeStyle(fontName: "Arial").animated(anim)
            let karaoke = CueKaraoke(leadCs: 0, syllables: parts.map { .init(text: $0, durationCs: 45) }, tagStyle: .kf, style: style)
            return ExportableSubtitleCue(index: index, startMs: startMs, endMs: startMs + parts.count * 450, text: karaoke.text, karaoke: karaoke)
        }
        let size = KaraokeAnimeGenreRenderTests.size
        let script = ASSExporter.render([cue(1, 1_000, ["so", "ra ", "ni ", "ta"]), cue(2, 3_000, ["ta", "ra ", "no ", "so"])], options: .init(videoWidth: size.width, videoHeight: size.height))
        let events = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
        let shapes = Set(events.indices.filter { events[$0].contains("\\p1}") })
        #expect(shapes.count >= 12)
        let times = [2.92, 2.98, 3.04]
        let samples = try await RenderedSubtitleQCEngine.collectSamplesWithPsychoFrame(
            script: script, canvasWidth: size.width, canvasHeight: size.height,
            fontSources: fontSources, times: .seconds(times), allowSystemFontFallback: false
        )
        #expect(samples.count == times.count)
        for sample in samples {
            #expect(sample.fontDiagnostics.allSatisfy { !$0.isFallback && $0.missingCharacters.isEmpty }, "Unexpected fallback: \(sample.fontDiagnostics)")
            #expect(sample.events.contains { shapes.contains($0.eventIndex) && $0.visiblePixelCount > 0 }, "H19 \\p1 tube digits must render with zero system font fallback")
        }
    }

    @Test("All 12 curated Two-Line Handoffs showcase presets render with motion in libass", arguments: KaraokePresetCategory.twoLineHandoffs.presets)
    func presetCardInLibass(_ preset: KaraokeAnimationPreset) async throws {
        let sample = KaraokePreviewSample(preset), script = sample.script, times = KaraokePreviewSample.frameTimes
        let frames = try await KaraokeAnimeGenreRenderTests.frames(script, at: times)
        #expect(frames.count == times.count)
        #expect(Set(frames.map(\.rgbaData)).count >= 5, "\(preset.name) did not animate across frames")
        #expect(frames.contains { KaraokeAnimeGenreRenderTests.ink($0) > 1_200 }, "\(preset.name): \(frames.map(KaraokeAnimeGenreRenderTests.ink))")
    }

    @Test("Overlapping handoff + KaraokeLineScene crossfades cleanly in libass under 1,500 events")
    func handoffWithLineSceneInLibass() async throws {
        let script = Self.handoffScript(.twilightBodySwap, sceneA: .init(.citySkylineDusk), sceneB: .init(.starlitNightSky))
        let events = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
        #expect(events.count < KaraokeEventBudget.playbackWarningThreshold)
        let times = [2.2, 2.9, 3.0, 3.6]
        let frames = try await KaraokeAnimeGenreRenderTests.frames(script, at: times)
        #expect(frames.count == times.count && frames.allSatisfy { KaraokeAnimeGenreRenderTests.ink($0) > 2_000 })
        #expect(Set(frames.map(\.rgbaData)).count == times.count)
    }
}

@MainActor @Suite("20f Handoff UI, Search, Undo & Locks", .serialized)
struct Milestone20fAppTests {
    private struct Bench {
        let studio: Studio, before: [String?], choice: Choice, steps: KaraokeChoiceSteps
        final class Choice { var now = KaraokeAnimationChoice(), settled = 0 }

        @MainActor init() throws {
            let studio = try Studio(), choice = Choice()
            studio.cues[1].cueLocks = .text
            let ids = Set(studio.cues.map(\.uid))
            (self.studio, self.choice, before) = (studio, choice, studio.cues.map(\.karaokeRaw))
            steps = KaraokeChoiceSteps(choice: .init(get: { choice.now }, set: { choice.now = $0 })) { _ in
                choice.settled += 1
                studio.model.setKaraokeAnimation(choice.now.animation, fill: choice.now.fill, of: ids, undoManager: studio.undo)
            }
        }
    }

    @Test("20c search finds and applies new handoffs in one atomic undo step while respecting CueLockFlags.text")
    func searchAndAtomicUndo() async throws {
        let bench = try Bench(), studio = bench.studio, browser = KaraokeEffectBrowser()
        defer { studio.close() }
        await browser.prepare()
        let handoffEntries = KaraokeEffectBrowser.entries.filter { $0.id.hasPrefix("handoff.") }
        #expect(handoffEntries.count == 24)
        #expect(handoffEntries.allSatisfy { $0.value.role == .transition })

        browser.search = "worldline"
        let hit = try #require(browser.results.first { $0.item.title == "Worldline Shift" })
        studio.step { browser.select(hit.item, steps: bench.steps) }
        #expect(!browser.isSearching && browser.isOpen(.part(.transition)))
        #expect(bench.choice.settled == 1)
        #expect(studio.cues[0].karaoke?.animation.lineTransition?.handoffMode == .worldlineShift)
        #expect(studio.cues[1].karaokeRaw == bench.before[1], "Text-locked cue must remain untouched")
        #expect(studio.cues[2].karaoke?.animation.lineTransition?.handoffMode == .worldlineShift)

        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == bench.before && !studio.undo.canUndo)
    }

    @Test("The handoff gallery exposes all groups and updates cleanly in Customizer", .timeLimit(.minutes(1)))
    func customizerHandoffEditor() async throws {
        let page = try Page(lines: 1, mode: .compact), model = page.model
        defer { page.close() }
        page.show(KaraokePage().background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: 880, height: 1_900))
        try await page.selectKaraoke(.style) { !page.buttons("Magical Girl").isEmpty }
        model.subReviewTools.animations.gallery.page = .customize
        try await page.press("Handoffs & Pairs") { !page.buttons("Purifying Arrow").isEmpty }
        #expect(KaraokeLineHandoffMode.Group.allCases.allSatisfy { page.describes($0.rawValue) })
        try await page.press("Purifying Arrow") { model.karaokeAnimationChoice.animation.lineTransition?.handoffMode == .purifyingArrow }
        try await page.press("Current Settings") { page.describes("Line Entry, Exit & Handoff Longest Gap") && page.describes("A rose-pink energy arrow fires across the gap and lights up the next line with petals.") }
        #expect(KaraokeEffectBrowser.Part.transition.used(in: model.karaokeAnimationChoice) == ["Purifying Arrow"])
    }
}
