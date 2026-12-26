import Foundation
@testable import MultiLockOnSystemKit
import Testing
@testable import MultiLockOnSystem

@Suite("20m Stylized transitions in libass", .serialized)
struct Milestone20mRenderTests {
    typealias Render = Milestone20jRenderTests
    typealias Kind = KaraokeWholeLineTransition

    @Test("Entry and exit are visible in both orientations with the font of the track alone", arguments: Array(Kind.allCases[86..<127]))
    func draw(_ kind: Kind) async throws {
        let animation = KaraokeAnimation(choreography: .init(leadInMs: 600, leadOutMs: 600, transition: .init(entry: kind, exit: kind, durationMs: 600)))
        try await Milestone20lRenderTests.check(Render.row(animation), kind.title)
        let column = Render.column(animation)
        #expect(column == Render.column(animation))
        try await Milestone20lRenderTests.check(column, kind.title, column: true)
    }

    @Test("Showcases pass single-font inspection and their cards animate", arguments: KaraokePresetCategory.stylizedTransitions.presets)
    func show(_ preset: KaraokeAnimationPreset) async throws {
        try await Milestone20lRenderTests.check(Render.row(preset.animation, preset.fill ?? .kf), preset.name)
        let frames = try await KaraokeAnimeGenreRenderTests.frames(KaraokePreviewSample(preset).script, at: KaraokePreviewSample.frameTimes)
        #expect(Set(frames.map(\.rgbaData)).count >= 5, "\(preset.name)")
    }
}

@MainActor @Suite("20m Stylized transitions in the chooser", .serialized)
struct Milestone20mAppTests {
    typealias Chooser = KaraokeTransitionChooser
    typealias Kind = KaraokeWholeLineTransition

    @Test("The chooser has the four new groups, with a help text for each side")
    func groups() {
        #expect(Chooser.GenreFilter.allCases.suffix(4).map(\.title) == ["Title Cards & Cinema", "Doors & Worlds", "Cards & Action", "Stage & Flourish"])
        for kind in Kind.allCases[86...] {
            let texts = [false, true].map { kind.help(isExit: $0) }
            #expect(Set(texts).count == 2 && texts.allSatisfy { !$0.isEmpty }, "\(kind)")
        }
    }

    @Test("Entry and exit protect locked text and undo in a single step", arguments: [false, true], [Kind.truthGate, .pleaseStandBy])
    func undo(_ exit: Bool, _ kind: Kind) async throws {
        let bench = try Milestone20jAppTests.Bench(), studio = bench.studio
        defer { studio.close() }
        if kind == .truthGate {
            let browser = KaraokeEffectBrowser()
            await browser.prepare()
            browser.search = "t74"
            let item = try #require(browser.results.first { $0.item.id == "transition.truthGate" }?.item)
            #expect(item.value.role == .transition)
            studio.step { browser.select(item, steps: bench.steps, exit: exit) }
        } else {
            let editor = KaraokeTransitionEditor(steps: bench.steps)
            studio.step { editor.select(kind, exit: exit) }
        }
        #expect(bench.choice.settled == 1 && studio.cues[1].karaokeRaw == bench.before[1])
        for i in [0, 2] {
            let config = try #require(studio.cues[i].karaoke?.animation.lineTransition)
            #expect(config.entryTransition == (exit ? nil : kind) && config.exitTransition == (exit ? kind : nil))
        }
        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == bench.before && !studio.undo.canUndo)
    }
}
