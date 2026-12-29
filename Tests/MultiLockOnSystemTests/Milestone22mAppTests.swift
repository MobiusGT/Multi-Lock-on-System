import Foundation
@testable import MultiLockOnSystem
@testable import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI
import Testing

struct Milestone22mAppTests {
    private static let bundle = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Resources/karaoke_packs", directoryHint: .isDirectory)
    private static let packID = "mls.mega.movements"
    private static let pack = Result { try KaraokePackCodec.read(bundle.appending(path: "movement-mega-pack.mlspack")) }

    @MainActor @Test func shelfAndCustomizer() async throws {
        let studio = try Studio()
        defer { studio.close() }
        let shelf = KaraokePackShelf(layout: .init(baseURL: studio.folder), bundledDirectory: Self.bundle)
        let browser = KaraokeEffectBrowser()
        await browser.prepare()
        await shelf.refresh()
        let ids = Set(shelf.manifests.filter(\.isBundled).map(\.id))
        #expect(ids.isSuperset(of: [Self.packID, "mls.starter"]))
        let opened = ContinuousClock.now
        let all = await shelf.search("", in: .movement)
        print("22m unfiltered shelf including decode \(opened.duration(to: .now))")
        let mega = Set(all.map(\.id).filter { $0.contains(":\(Self.packID):") })
        #expect(mega.count == 1_376)
        for (query, code) in [("m33", "m33"), ("m1412", "m1412"), ("monogatri", "m33"), ("monogatari", "m33")] {
            let matches = await shelf.search(query, in: .movement)
            let item = try #require(matches.first { $0.id.hasSuffix(":movement:\(code)") })
            let start = ContinuousClock.now
            browser.search = query
            await browser.searchPacks(shelf)
            print("22m Customize \(query) \(start.duration(to: .now))")
            let hit = try #require(browser.results.first { $0.item.id == "pack." + item.id })
            let labels = [hit.item.title, hit.item.subtitle, hit.item.groupTitle, hit.matchedTag ?? ""]
            #expect(!labels.joined().localizedCaseInsensitiveContains("monogatari"))
        }

        let hit = try #require(browser.results.first { $0.item.id.hasSuffix(":movement:m33") })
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
            #expect(cue.karaoke?.animation.guideMotion?.packMovement?.id == "m33")
        }
        #expect(studio.cues[1].karaokeRaw == before[1])
        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == before)
        #expect(!studio.undo.canUndo)

        browser.search = "monogatari"
        await browser.searchPacks(shelf)
        #expect(browser.results.contains { $0.id == hit.id })
        await shelf.setEnabled(false, for: Self.packID)
        #expect(!browser.results.contains { $0.id == hit.id })
        await browser.searchPacks(shelf)
        #expect(!browser.results.contains { $0.id == hit.id })
        let remaining = await shelf.search("", in: .movement)
        #expect(Set(remaining.map(\.id)) == Set(all.map(\.id)).subtracting(mega))
        #expect(remaining.contains { $0.item.title == "Skipping Stone" })
        #expect(shelf.message == nil)
    }

    private static let size = VideoSize(width: 1_280, height: 720)

    private func script(_ movement: KaraokePackMovement, vertical: Bool) -> String {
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
        animation.setGuidePackMovement(movement)
        config.animation = animation
        return KaraokeEngine.script(.init(lines: [line]), config: config)
    }

    // Bound simultaneous private font libraries and RGBA buffers on the test host.
    @Test(.serialized, arguments: KaraokePackMovement.CurveProfile.allCases, [false, true])
    func libass(profile: KaraokePackMovement.CurveProfile, vertical: Bool) async throws {
        let moves = try Self.pack.get().movements
        // Exercise the actual curve evaluator, without a signature's waypoint overrides.
        let move = try #require(moves.first { $0.curveProfile == profile && $0.keyframes == nil })
        let ass = script(move, vertical: vertical)
        let lines = ass.split(separator: "\n", omittingEmptySubsequences: false)
        let events = lines.filter { $0.hasPrefix("Dialogue:") }
        try #require(!events.isEmpty && events.count <= KaraokeEventBudget.hardEventCeiling)
        func drawing(_ line: Substring) -> Bool { line.contains(#"\p1}"#) }
        func layer(_ line: Substring) -> Int { Int(line.dropFirst("Dialogue: ".count).prefix { $0 != "," }) ?? -1 }
        let shapes = events.filter(drawing)
        let guide = try #require(shapes.map(layer).max())
        let particles = KaraokeLayerOrder.particles
        if [.landingSparks, .dustPuff].contains(move.propAccent) {
            let props = shapes.filter { layer($0) != guide }
            #expect(!props.isEmpty && props.allSatisfy { layer($0) == particles })
            let letters = events.filter { !drawing($0) }
            #expect(letters.contains { $0.contains("Karaoke-Japanese-Glow,") })
            #expect(letters.allSatisfy { layer($0) > particles })
        }

        let font = URL(filePath: vertical ? "/System/Library/Fonts/ヒラギノ角ゴシック W3.ttc" : "/System/Library/Fonts/Supplemental/Arial.ttf")
        let fonts: [ASSFontSource] = [.data(name: font.lastPathComponent, data: try Data(contentsOf: font))]
        let config = PsychoFramePlayerController.makeBatchInspectionConfiguration()
        let times = [1.27, 1.48, 1.73, 1.82, 2.42]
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
        #expect(visible.contains { !drawing(events[$0]) })
        #expect(visible.contains { drawing(events[$0]) && layer(events[$0]) == guide })
        if move.drawsParticles {
            #expect(visible.contains { drawing(events[$0]) && layer(events[$0]) == particles })
        }

        // Isolate the guide so glow, lyrics and accent drawings cannot mask a blank render.
        let isolated = lines.filter { !$0.hasPrefix("Dialogue:") || (drawing($0) && layer($0) == guide) }.joined(separator: "\n")
        for source in [ass, isolated] {
            let request = ASSBitmapRasterizationRequest(script: .string(source), canvasSize: Self.size, fonts: fonts,
                times: .seconds(times), cropToTightBounds: true, allowSystemFontFallback: false, configuration: config)
            var ink = 0
            for try await frame in PsychoFrameTools.rasterizeASSBitmaps(request) {
                if !frame.isEmpty { ink += 1 }
            }
            // A blink can intentionally disappear between contacts.
            #expect(ink >= (source == ass ? times.count : 2), "\(move.id)")
        }
    }
}
