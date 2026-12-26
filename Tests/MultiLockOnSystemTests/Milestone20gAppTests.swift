import Foundation
@testable import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI
import Testing
@testable import MultiLockOnSystem

@Suite("20g Bounce Guide Trails in libass", .serialized)
struct Milestone20gRenderTests {
    private static let times = [1.65, 2.15, 2.65, 3.15]

    @Test("All 80 new bounce guide trails render visible \\p1 pixels in libass under 1,500 events", arguments: KaraokeGuideTrackKind.extendedCases)
    func trailInLibass(_ track: KaraokeGuideTrackKind) async throws {
        let icon = try #require(CompositeVectorIcon.animalBounceGuides.first { $0.name == "Black Cat" })
        let anim = KaraokeAnimation(
            fillEffect: .bouncingBallGuide,
            guideIcon: icon,
            guideMotion: KaraokeGuideMotion(
                squashes: true, opticalHitboxEnabled: true,
                trackKind: track, trackOpacity: 0.90, trackWidthPx: 4.0
            )
        ).varied
        let preset = KaraokeAnimationPreset(name: "Trail \(track.title)", fill: .kf, animation: anim)
        let script = try KaraokeAnimeGenreRenderTests.script("ko ko ro no u ta", preset)
        let events = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
        #expect(events.count < KaraokeEventBudget.playbackWarningThreshold, "\(track.rawValue): \(events.count)")

        // Inspect all events in libass and verify layer-1 trail \p1 shapes render visible pixels.
        let trailIndices = Set(events.indices.filter { events[$0].hasPrefix("Dialogue: 1,") && events[$0].contains("\\p1}") })
        #expect(!trailIndices.isEmpty, "\(track.rawValue) has no layer-1 \\p1 events")
        var request = ASSBatchInspectionRequest(script: .string(script), canvasSize: KaraokeAnimeGenreRenderTests.size, times: .seconds(Self.times))
        request.configuration = PsychoFramePlayerController.makeBatchInspectionConfiguration()
        var visibleTrail = false
        for try await sample in PsychoFrameTools.inspectASS(request) {
            if sample.events.contains(where: { trailIndices.contains($0.index) && $0.visiblePixelCount > 0 }) {
                visibleTrail = true
            }
        }
        #expect(visibleTrail, "\(track.rawValue) emitted zero visible layer-1 pixels in libass")

        // Rasterize trail-only vector layer to confirm visible bitmap ink.
        let trailOnlyScript = script.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.hasPrefix("Dialogue:") || ($0.hasPrefix("Dialogue: 1,") && $0.contains("\\p1}")) }
            .joined(separator: "\n")
        let frames = try await KaraokeAnimeGenreRenderTests.frames(trailOnlyScript, at: Self.times)
        #expect(frames.count == Self.times.count)
        #expect(frames.contains { KaraokeAnimeGenreRenderTests.ink($0) > 10 }, "\(track.rawValue) rasterized empty trail layer")
    }

    @Test("R24 Falling Kana, R34 Binary Stream and R80 Notebook Scrawl pass strict inspectASS(allowSystemFontFallback: false)", arguments: [KaraokeGuideTrackKind.fallingKana, .binaryStream, .notebookScrawl])
    func vectorGlyphTrailsStrictFontPortability(_ track: KaraokeGuideTrackKind) async throws {
        let arialURL = URL(fileURLWithPath: "/System/Library/Fonts/Supplemental/Arial.ttf")
        try #require(FileManager.default.fileExists(atPath: arialURL.path))
        let fontSources: [ASSFontSource] = [.data(name: "Arial.ttf", data: try Data(contentsOf: arialURL))]
        let anim = KaraokeAnimation(
            fillEffect: .bouncingBallGuide,
            guideMotion: KaraokeGuideMotion(opticalHitboxEnabled: true, trackKind: track, trackOpacity: 0.92, trackWidthPx: 4.5)
        ).varied
        let style = KaraokeStyle(fontName: "Arial").animated(anim)
        let karaoke = CueKaraoke(
            leadCs: 0,
            syllables: ["so", "ra ", "ni ", "hi", "ka", "ri"].map { .init(text: $0, durationCs: 40) },
            tagStyle: .kf, style: style
        )
        let cue = ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 3_400, text: karaoke.text, karaoke: karaoke)
        let size = KaraokeAnimeGenreRenderTests.size
        let script = ASSExporter.render([cue], options: .init(videoWidth: size.width, videoHeight: size.height))
        let events = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
        let trailShapes = Set(events.indices.filter { events[$0].hasPrefix("Dialogue: 1,") && events[$0].contains("\\p1}") })
        #expect(trailShapes.count >= 6, "\(track.rawValue) expected vector strokes on layer 1")

        let sampleTimes = [1.55, 2.05, 2.55]
        let samples = try await RenderedSubtitleQCEngine.collectSamplesWithPsychoFrame(
            script: script, canvasWidth: size.width, canvasHeight: size.height,
            fontSources: fontSources, times: .seconds(sampleTimes), allowSystemFontFallback: false
        )
        #expect(samples.count == sampleTimes.count)
        for sample in samples {
            #expect(sample.fontDiagnostics.allSatisfy { !$0.isFallback && $0.missingCharacters.isEmpty }, "\(track.rawValue) fallback: \(sample.fontDiagnostics)")
            #expect(sample.events.contains { trailShapes.contains($0.eventIndex) && $0.visiblePixelCount > 0 }, "\(track.rawValue) must render visible \\p1 strokes without font fallback")
        }
    }

    @Test("All 16 curated Guide Trails showcase presets animate cleanly in libass under 1,500 events", arguments: KaraokePresetCategory.guideTrails.presets)
    func showcasePresetInLibass(_ preset: KaraokeAnimationPreset) async throws {
        let sample = KaraokePreviewSample(preset), script = sample.script, times = KaraokePreviewSample.frameTimes
        let events = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
        #expect(events.count < KaraokeEventBudget.playbackWarningThreshold, "\(preset.name): \(events.count)")
        let frames = try await KaraokeAnimeGenreRenderTests.frames(script, at: times)
        #expect(frames.count == times.count)
        #expect(Set(frames.map(\.rgbaData)).count >= 5, "\(preset.name) did not animate across preview frames")
        #expect(frames.contains { KaraokeAnimeGenreRenderTests.ink($0) > 1_000 }, "\(preset.name): \(frames.map(KaraokeAnimeGenreRenderTests.ink))")
    }
}

@MainActor @Suite("20g Searchable Trail Picker, Fuzzy Search, Atomic Undo & Text Locks", .serialized)
struct Milestone20gAppTests {
    @Test("Searchable trail chooser filters all 95 tracks by category, fuzzy typos and r1–r80 shorthands")
    func trailChooserFiltering() {
        #expect(KaraokeGuideTrackChooser.entries.count == 95)
        #expect(KaraokeGuideTrackChooser.filtered(query: "", category: .all).count == 95)
        for cat in KaraokeGuideTrackCategory.allCases {
            let list = KaraokeGuideTrackChooser.filtered(query: "", category: .category(cat))
            #expect(list == cat.tracks && !list.isEmpty, "\(cat.title)")
        }
        #expect(KaraokeGuideTrackChooser.filtered(query: "shimenawa", category: .all).contains(.sacredRopePaperStreamers))
        #expect(KaraokeGuideTrackChooser.filtered(query: "r53", category: .all).contains(.overclockedAfterimages))
        #expect(KaraokeGuideTrackChooser.filtered(query: "r80", category: .all).contains(.notebookScrawl))
        #expect(KaraokeGuideTrackChooser.filtered(query: "afterimage", category: .all).contains(.afterimages))
        #expect(KaraokeGuideTrackChooser.filtered(query: "zzzxxyyy", category: .all).isEmpty)
    }

    @Test("Grouped picker and 20c effect search commit in one atomic undo step while preserving options and CueLockFlags.text", arguments: [true, false])
    func atomicUndoAndTextLocks(_ useEffectSearch: Bool) async throws {
        let studio = try Studio(), browser = KaraokeEffectBrowser()
        defer { studio.close() }
        studio.cues[1].cueLocks = .text
        let ids = Set(studio.cues.map(\.uid)), before = studio.cues.map(\.karaokeRaw)
        var choice = KaraokeAnimationChoice(), settled = 0
        choice.selectFill(.bouncingBallGuide)
        choice.animation.setGuideIcon(.catPaw)
        choice.animation.setGuide(\.movement, .skateboard)
        choice.animation.setBounceImpact(.starburstSparks)
        let steps = KaraokeChoiceSteps(choice: .init(get: { choice }, set: { choice = $0 })) { _ in
            settled += 1
            studio.model.setKaraokeAnimation(choice.animation, fill: choice.fill, of: ids, undoManager: studio.undo)
        }

        if useEffectSearch {
            await browser.prepare()
            let trackEntries = KaraokeEffectBrowser.entries.filter { $0.id.hasPrefix("track.") }
            #expect(trackEntries.count == 95 && trackEntries.allSatisfy { $0.value.role == .tracks })
            browser.search = "r45"
            let hit = try #require(browser.results.first { $0.item.id == "track.splittingComet" })
            studio.step { browser.select(hit.item, steps: steps) }
            #expect(!browser.isSearching && browser.isOpen(.group(.fill(.guides))))
        } else {
            let row = KaraokeGuideTrackRow(steps: steps)
            #expect(row.selection.wrappedValue == .none)
            studio.step { row.selection.wrappedValue = .splittingComet }
        }

        let applied = try #require(studio.cues[0].karaoke?.animation)
        #expect(settled == 1 && applied.fillEffect == .bouncingBallGuide)
        #expect(applied.guideMotion?.trackKind == .splittingComet)
        #expect(applied.guideMotion?.movement == .skateboard)
        #expect(applied.guideMotion?.impact.kind == .starburstSparks)
        #expect(applied.guideIcon == .catPaw)
        #expect(studio.cues[1].karaokeRaw == before[1], "CueLockFlags.text must protect locked cue")

        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == before && !studio.undo.canUndo)
    }
}
