import Foundation
@testable import MultiLockOnSystemKit
import PsychoFrame
import Testing
@testable import MultiLockOnSystem

@Suite("20l Line transitions in libass", .serialized)
struct Milestone20lRenderTests {
    typealias Render = Milestone20jRenderTests
    typealias Libass = KaraokeAnimeGenreRenderTests
    typealias Kind = KaraokeWholeLineTransition

    /// Use the actual decorated interval rather than assuming the cue has a particular lead.
    static func check(_ script: String, _ name: String, column: Bool = false) async throws {
        let (count, shapes) = Render.events(script)
        #expect(count < 1_500 && !shapes.isEmpty, "\(name)")
        func seconds(_ stamp: Substring) -> Double {
            stamp.split(separator: ":").reduce(0.0) { $0 * 60 + (Double($1) ?? 0) }
        }
        let events = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
        let spans = events.indices.filter { shapes.contains($0) }.map {
            let parts = events[$0].split(separator: ",", maxSplits: 3)
            return (seconds(parts[1]), seconds(parts[2]))
        }
        let start = try #require(spans.map(\.0).min()), end = try #require(spans.map(\.1).max())
        let middle = (start + end) / 2
        let entry = try #require(spans.filter { $0.1 < middle }.map(\.1).max())
        let exit = try #require(spans.filter { $0.0 > middle }.map(\.0).min())
        let steps = [0.13, 0.37, 0.61, 0.85]
        let times = steps.map { start + $0 * (entry - start) } + [middle] + steps.map { exit + $0 * (end - exit) }
        // The Japanese column is also rasterized intact. Isolate its paths for the one-font inspection.
        let inspected = column ? Render.onlyShapes(script).replacing(/(?m)^Style: ([^,]*),[^,]*,/) { "Style: \($0.output.1),Arial," } : script
        let font = try Data(contentsOf: URL(filePath: "/System/Library/Fonts/Supplemental/Arial.ttf"))
        let samples = try await RenderedSubtitleQCEngine.collectSamplesWithPsychoFrame(
            script: inspected, canvasWidth: 1280, canvasHeight: 720, fontSources: [.data(name: "Arial.ttf", data: font)],
            times: .seconds(times), allowSystemFontFallback: false
        )
        #expect(samples.count == times.count && samples.allSatisfy { $0.fontDiagnostics.allSatisfy { !$0.isFallback && $0.missingCharacters.isEmpty } }, "\(name)")
        for side in [samples.prefix(4), samples.suffix(4)] {
            #expect(side.contains { $0.events.contains { (column || shapes.contains($0.eventIndex)) && $0.visiblePixelCount > 0 } }, "\(name) \(column) \(times)")
        }
        let frames = try await Libass.frames(script, at: times)
        #expect(frames.count == times.count && Set(frames.map(\.rgbaData)).count >= 3, "\(name)")
        #expect(Libass.ink(frames[4]) > 100, "\(name)")
    }

    @Test("Entry and exit are visible in both orientations", arguments: Array(Kind.allCases[26..<86]))
    func draw(_ kind: Kind) async throws {
        let animation = KaraokeAnimation(choreography: .init(leadInMs: 600, leadOutMs: 600, transition: .init(entry: kind, exit: kind, durationMs: 600)))
        try await Self.check(Render.row(animation), kind.title)
        let column = Render.column(animation)
        #expect(column == Render.column(animation))
        try await Self.check(column, kind.title, column: true)
    }

    @Test("Showcases pass single-font inspection and their cards animate", arguments: KaraokePresetCategory.transitionPack.presets)
    func show(_ preset: KaraokeAnimationPreset) async throws {
        try await Self.check(Render.row(preset.animation, preset.fill ?? .kf), preset.name)
        let frames = try await Libass.frames(KaraokePreviewSample(preset).script, at: KaraokePreviewSample.frameTimes)
        #expect(Set(frames.map(\.rgbaData)).count >= 5, "\(preset.name)")
    }
}

@MainActor @Suite("20l Transition chooser", .serialized)
struct Milestone20lAppTests {
    typealias Chooser = KaraokeTransitionChooser

    @Test("The chooser groups all 127 transitions and ranks T numbers and shorthand")
    func picker() throws {
        #expect(Chooser.entries.count == 127 && Chooser.GenreFilter.allCases.count == 17)
        for genre in KaraokeWholeLineTransition.Group.allCases {
            #expect(Chooser.filtered(query: "", genre: .genre(genre)) == genre.kinds)
            for kind in genre.kinds {
                guard let number = kind.number else { continue }
                let query = "t\(number)"
                #expect(Chooser.filtered(query: query, genre: .all).first == kind, "\(query)")
                let family = try #require(KaraokeSearchAliases.families.first { $0.triggers.first == query })
                #expect(family.triggers.count > 1)
                for alias in family.triggers.dropFirst() {
                    #expect((1...2).contains(KaraokeSearchEngine.tokens(alias).count))
                    #expect(Chooser.filtered(query: alias, genre: .all).contains(kind), "\(alias)")
                }
            }
        }
        #expect(Chooser.filtered(query: "windshild", genre: .all).contains(.windshieldWiper))
    }

    @Test("Entry and exit protect locked text and undo in a single step", arguments: [false, true], [false, true])
    func undo(_ exit: Bool, _ search: Bool) async throws {
        let bench = try Milestone20jAppTests.Bench(), studio = bench.studio
        defer { studio.close() }
        if search {
            let browser = KaraokeEffectBrowser()
            await browser.prepare()
            browser.search = "t40"
            let item = try #require(browser.results.first { $0.item.id == "transition.wakingEyes" }?.item)
            #expect(item.value.role == .transition)
            studio.step { browser.select(item, steps: bench.steps, exit: exit) }
        } else {
            let editor = KaraokeTransitionEditor(steps: bench.steps)
            studio.step { editor.select(.wakingEyes, exit: exit) }
        }
        #expect(bench.choice.settled == 1 && studio.cues[1].karaokeRaw == bench.before[1])
        for i in [0, 2] {
            let config = try #require(studio.cues[i].karaoke?.animation.lineTransition)
            #expect(config.entryTransition == (exit ? nil : .wakingEyes) && config.exitTransition == (exit ? .wakingEyes : nil))
        }
        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == bench.before && !studio.undo.canUndo)
    }
}
