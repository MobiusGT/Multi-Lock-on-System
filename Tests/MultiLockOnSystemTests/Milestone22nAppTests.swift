import Foundation
@testable import MultiLockOnSystem
@testable import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI
import Testing

struct Milestone22nAppTests {
    private static let bundle = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Resources/karaoke_packs", directoryHint: .isDirectory)
    private static let packID = "mls.mega.trails"
    private static let pack = Result { try KaraokePackCodec.read(bundle.appending(path: "trail-mega-pack.mlspack")) }

    @MainActor @Test func shelfAndCustomizer() async throws {
        let studio = try Studio()
        defer { studio.close() }
        let shelf = KaraokePackShelf(layout: .init(baseURL: studio.folder), bundledDirectory: Self.bundle)
        let browser = KaraokeEffectBrowser()
        await browser.prepare()
        await shelf.refresh()
        let ids = Set(shelf.manifests.filter(\.isBundled).map(\.id))
        #expect(ids == [Self.packID, "mls.mega.movements", "mls.mega.guides", "mls.starter", "mls.bundled.handoff-mega-pack", "mls.bundled.sungfx-mega-pack", "mls.bundled.transition-mega-pack"])
        let all = await shelf.search("", in: .trail)
        let mega = Set(all.map(\.id).filter { $0.contains(":\(Self.packID):") })
        #expect(mega.count == 1_361)
        for (query, code) in [("r81", "r81"), ("r1444", "r1444"), ("fire force", "r81")] {
            let matches = await shelf.search(query, in: .trail)
            let item = try #require(matches.first { $0.id.hasSuffix(":trail:\(code)") })
            #expect(mega.contains(item.id))
            browser.search = query
            await browser.searchPacks(shelf)
            let hit = try #require(browser.results.first { $0.item.id == "pack." + item.id })
            let labels = [hit.item.title, hit.item.subtitle, hit.item.groupTitle, hit.matchedTag ?? ""]
            #expect(!labels.joined(separator: " ").localizedCaseInsensitiveContains("fire force"))
        }

        let hit = try #require(browser.results.first { $0.item.id.hasSuffix(":trail:r81") })
        studio.cues[1].cueLocks = .text
        let targets = Set(studio.cues.map(\.uid)), before = studio.cues.map(\.karaokeRaw)
        var choice = KaraokeAnimationChoice(), changes = 0
        let steps = KaraokeChoiceSteps(choice: .init(get: { choice }, set: { choice = $0 })) { _ in
            changes += 1
            studio.model.setKaraokeAnimation(choice.animation, fill: choice.fill, of: targets, undoManager: studio.undo)
        }
        studio.step { browser.select(hit.item, steps: steps) }
        #expect(changes == 1)
        for (i, cue) in studio.cues.enumerated() where i != 1 {
            #expect(cue.karaoke?.animation.guideMotion?.packTrail?.id == "r81")
        }
        #expect(studio.cues[1].karaokeRaw == before[1])
        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == before)
        #expect(!studio.undo.canUndo)

        browser.search = "fire force"
        await browser.searchPacks(shelf)
        #expect(browser.results.contains { $0.id == hit.id })
        await shelf.setEnabled(false, for: Self.packID)
        #expect(!browser.results.contains { $0.id == hit.id })
        await browser.searchPacks(shelf)
        #expect(!browser.results.contains { $0.id.contains(":\(Self.packID):") })
        let remaining = await shelf.search("", in: .trail)
        #expect(Set(remaining.map(\.id)) == Set(all.map(\.id)).subtracting(mega))
        #expect(remaining.count == 3 && remaining.contains { $0.item.title == "Reef Braid" })
        #expect(shelf.message == nil)
    }

    private static let size = VideoSize(width: 1_280, height: 720)

    private func script(_ trail: KaraokePackTrail, vertical: Bool) -> String {
        let words = vertical ? ["ら", "み", "そ", "ら"] : ["La", "mi", "so", "ra"]
        let line = KaraokeLine(index: 0, startMs: 1_000, endMs: 4_000, text: words.joined(), romaji: "",
            syllables: words.map { KaraokeSyllable(text: $0, romaji: "", durationCs: 60) }, leadCs: 20)
        var config = KaraokeRenderConfig()
        config.layout = vertical ? .verticalRight : .classicFansub
        config.videoWidth = Self.size.width
        config.videoHeight = Self.size.height
        config.showTranslation = false
        config.showRomaji = false
        config.showRuby = false
        config.japaneseFontName = vertical ? "HiraginoSans-W3" : "Arial"
        config.glowColorHex = "#FF00FF"
        config.glowSize = 6
        var animation = KaraokeAnimation()
        animation.setGuidePackTrail(trail)
        config.animation = animation
        return KaraokeEngine.script(.init(lines: [line]), config: config)
    }

    private struct Event {
        let line: Substring
        var layer: Int { Int(line.dropFirst("Dialogue: ".count).prefix { $0 != "," }) ?? -1 }
        var drawing: Bool { line.contains(#"\p1}"#) }

        // The ball's actual, quantized ASS legs are the reference, independent of the trail generator.
        func guidePosition(_ time: Double, vertical: Bool) -> Double? {
            func seconds(_ value: Substring) -> Double {
                value.split(separator: ":").reduce(0.0) { $0 * 60 + (Double($1) ?? 0) }
            }
            let fields = line.split(separator: ",", maxSplits: 3)
            let start = seconds(fields[1]), end = seconds(fields[2])
            guard start <= time, time < end, let move = line.firstMatch(of: /\\move\(([^)]+)\)/) else { return nil }
            let values = move.output.1.split(separator: ",").compactMap { Double($0) }
            guard values.count == 4 else { return nil }
            let i = vertical ? 1 : 0
            return values[i] + (values[i + 2] - values[i]) * (time - start) / (end - start)
        }
    }

    // Bound simultaneous private font libraries and RGBA buffers on the test host.
    @Test(.serialized, arguments: KaraokePackTrail.RenderStyle.allCases, [false, true])
    func libass(style: KaraokePackTrail.RenderStyle, vertical: Bool) async throws {
        let trails = try Self.pack.get().trails
        // Include a continuous sequence of stamps with a separate particle burst.
        let trail = try #require(trails.first { $0.renderStyle == style && (style != .stampTrail || $0.id == "r683") })
        let ass = script(trail, vertical: vertical)
        let lines = ass.split(separator: "\n", omittingEmptySubsequences: false)
        let events = lines.filter { $0.hasPrefix("Dialogue:") }.map(Event.init)
        try #require(!events.isEmpty && events.count <= KaraokeEventBudget.hardEventCeiling)
        let shapes = events.filter(\.drawing), letters = events.filter { !$0.drawing }
        let guide = try #require(shapes.map(\.layer).max())
        let wake = shapes.filter { $0.layer != guide }
        try #require(!wake.isEmpty)
        let particles = KaraokeLayerOrder.particles
        if trail.drawsParticles {
            let loose = wake.filter { trail.loose || !$0.line.contains(#"\clip("#) }
            #expect(!loose.isEmpty && loose.allSatisfy { $0.layer == particles })
            #expect(letters.contains { $0.line.contains("Karaoke-Japanese-Glow,") })
            #expect(letters.allSatisfy { $0.layer > particles })
        }

        let font = URL(filePath: vertical ? "/System/Library/Fonts/ヒラギノ角ゴシック W3.ttc" : "/System/Library/Fonts/Supplemental/Arial.ttf")
        let fonts: [ASSFontSource] = [.data(name: font.lastPathComponent, data: try Data(contentsOf: font))]
        let config = PsychoFramePlayerController.makeBatchInspectionConfiguration()
        let times = [1.34, 1.52, 1.74, 1.82, 2.12, 2.42, 2.72, 3.02]
        let inspection = ASSBatchInspectionRequest(script: .string(ass), canvasSize: Self.size, times: .seconds(times),
            fonts: fonts, allowSystemFontFallback: false, configuration: config)
        var visible = Set<Int>(), samples = 0
        for try await sample in PsychoFrameTools.inspectASS(inspection) {
            let diagnostics = sample.fontDiagnostics.filter { $0.confidence == .authoritativeLibass }
            #expect(diagnostics.allSatisfy { !$0.isFallback && $0.missingCharacters.isEmpty })
            visible.formUnion(sample.events.filter { $0.visiblePixelCount > 0 }.map(\.index))
            samples += 1
        }
        #expect(samples == times.count)
        let ink = visible.map { events[$0] }
        #expect(ink.contains { !$0.drawing && !$0.line.contains("-Glow,") })
        #expect(ink.contains { $0.drawing && $0.layer == guide })
        #expect(ink.contains { $0.drawing && $0.layer != guide })
        if trail.drawsParticles {
            #expect(ink.contains { $0.line.contains("Karaoke-Japanese-Glow,") })
            #expect(ink.contains { $0.drawing && $0.layer == particles })
        }
        if trail.landingBurst {
            #expect(ink.contains { $0.layer == particles && !$0.line.contains(#"\clip("#) })
        }

        let full = ASSBitmapRasterizationRequest(script: .string(ass), canvasSize: Self.size, fonts: fonts,
            times: .seconds(times), cropToTightBounds: true, allowSystemFontFallback: false, configuration: config)
        var frames = 0
        for try await frame in PsychoFrameTools.rasterizeASSBitmaps(full) {
            #expect(!frame.isEmpty, "Missing frame at \(frame.timestamp)")
            frames += 1
        }
        #expect(frames == times.count)

        // Isolate the trail. Neither the ball nor text ink can satisfy the pixel checks.
        let isolated = lines.filter { line in
            guard line.hasPrefix("Dialogue:") else { return true }
            let event = Event(line: line)
            return event.drawing && event.layer != guide
        }.joined(separator: "\n")
        let request = ASSBitmapRasterizationRequest(script: .string(isolated), canvasSize: Self.size, fonts: fonts,
            times: .seconds(times), cropToTightBounds: true, allowSystemFontFallback: false, configuration: config)
        var rendered = 0, checked = 0
        for try await frame in PsychoFrameTools.rasterizeASSBitmaps(request) {
            if !frame.isEmpty { rendered += 1 }
            guard frame.timestamp < 1.8 else { continue }
            checked += 1
            if style == .landingMarkers {
                #expect(frame.isEmpty, "Marker visible before contact")
                continue
            }
            try #require(!frame.isEmpty, "\(trail.id) at \(frame.timestamp)")
            let ball = try #require(shapes.lazy.filter { $0.layer == guide }
                .compactMap { $0.guidePosition(frame.timestamp, vertical: vertical) }.first)
            // Tight bounds end one pixel beyond the last nontransparent pixel.
            let edge = vertical ? frame.placementRect.maxY : frame.placementRect.maxX
            #expect(edge <= ceil(ball), "\(trail.id) at \(frame.timestamp), edge \(edge) guide \(ball)")
        }
        #expect(checked == 3 && rendered >= 2)
    }
}
