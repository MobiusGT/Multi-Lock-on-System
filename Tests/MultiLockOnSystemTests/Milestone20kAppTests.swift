import Foundation
@testable import MultiLockOnSystemKit
import PsychoFrame
import Testing
@testable import MultiLockOnSystem

@Suite("20k Stylized Sung FX in libass", .serialized)
struct Milestone20kRenderTests {
    typealias Render = Milestone20jRenderTests
    typealias Kind = KaraokeSungFXKind
    static let kinds = Array(Kind.allCases.dropFirst(60))

    /// Inspect the actual exported line with a single supplied font. Also rasterize without the lyric so a missing
    /// drawing cannot pass just because the base karaoke track remains visible.
    private func check(_ script: String, _ name: String) async throws {
        let (count, shapes) = Render.events(script)
        #expect(count < 1_500 && !shapes.isEmpty, "\(name) has \(count) events")
        let samples = try await Render.strict(script)
        #expect(samples.count == 8 && samples.allSatisfy { $0.fontDiagnostics.allSatisfy { !$0.isFallback && $0.missingCharacters.isEmpty } }, "\(name)")
        #expect(samples.contains { $0.events.contains { shapes.contains($0.eventIndex) && $0.visiblePixelCount > 0 } }, "\(name)")
        let times = [1.55, 1.65, 1.85, 2.3, 2.9, 3.2, 3.6, 4.0]
        let frames = try await KaraokeAnimeGenreRenderTests.frames(script, at: times)
        #expect(Set(frames.map(\.rgbaData)).count >= 3, "\(name)")
        let art = try await KaraokeAnimeGenreRenderTests.frames(Render.onlyShapes(script), at: times)
        #expect(art.contains { KaraokeAnimeGenreRenderTests.ink($0) > 40 }, "\(name)")
    }

    @Test("Rows and columns render with no fallback font for any new drawing", arguments: kinds)
    func render(_ kind: Kind) async throws {
        let animation = KaraokeAnimation(sungFX: [.init(kind)])
        try await check(Render.row(animation), kind.title)
        // Japanese letters use their own font. Inspect just the paths against the one supplied font.
        let column = Render.column(animation)
        let art = Render.onlyShapes(column).replacing(/(?m)^Style: ([^,]*),[^,]*,/) { "Style: \($0.output.1),Arial," }
        let samples = try await Render.strict(art)
        #expect(samples.allSatisfy { $0.fontDiagnostics.allSatisfy { !$0.isFallback && $0.missingCharacters.isEmpty } })
        #expect(samples.contains { $0.events.contains { $0.visiblePixelCount > 0 } }, "\(kind)")
        let frames = try await KaraokeAnimeGenreRenderTests.frames(column, at: [1.55, 2.35, 3.35, 3.9])
        #expect(Set(frames.map(\.rgbaData)).count > 1)
    }

    @Test("Counters, ticks and handwriting add no text", arguments: [Kind.wantedPoster, .percentToExplosion, .ninePointStrike, .threePanelVote, .glowingTubeDigits, .fortySeconds, .countingDownBySeven])
    func paths(_ kind: Kind) {
        let script = Render.row(KaraokeAnimation(sungFX: [.init(kind)]), .k)
        let rows = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
        for row in rows {
            let content = row.split(separator: ",", maxSplits: 9, omittingEmptySubsequences: false)[9]
            #expect(!content.contains("\\fn"))
            guard !content.contains("\\p1}") else { continue }
            let letters = content.replacing(#/\{[^}]*\}/#, with: "")
            #expect(Set(letters).isSubset(of: Set("soranihikari ")))
        }
    }

    @Test("Showcases draw under the warning limit and their preview cards move", arguments: KaraokePresetCategory.stylizedSungFX.presets)
    func preset(_ preset: KaraokeAnimationPreset) async throws {
        try await check(Render.row(preset.animation, preset.fill ?? .kf), preset.name)
        let frames = try await KaraokeAnimeGenreRenderTests.frames(KaraokePreviewSample(preset).script, at: KaraokePreviewSample.frameTimes)
        #expect(Set(frames.map(\.rgbaData)).count >= 6 && frames.contains { KaraokeAnimeGenreRenderTests.ink($0) > 1_000 }, "\(preset.name)")
    }
}

@MainActor @Suite("20k Searchable Sung FX chooser", .serialized)
struct Milestone20kAppTests {
    @Test("The four new genres, effect numbers and query shortcuts use the same popover")
    func chooser() {
        typealias Chooser = KaraokeSungFXChooser
        #expect(Chooser.entries.count == 128 && Chooser.GenreFilter.allCases.count == 12)
        for genre in KaraokeSungFXKind.Family.allCases.suffix(4) {
            #expect(Chooser.filtered(query: "", genre: .genre(genre)) == genre.kinds)
            for kind in genre.kinds {
                let query = "e\(kind.number)"
                #expect(Chooser.filtered(query: query, genre: .all).first == kind, "\(query)")
                let aliases = KaraokeSearchAliases.families.first { $0.triggers.first == query }?.triggers.dropFirst() ?? []
                #expect(!aliases.isEmpty && aliases.allSatisfy { (1...2).contains(KaraokeSearchEngine.tokens($0).count) })
                for alias in aliases {
                    #expect(Chooser.filtered(query: alias, genre: .all).contains(kind), "\(alias) → \(kind.title)")
                }
            }
        }
    }

    @Test("Both paths keep locked text and take a single undo step", arguments: [KaraokeSungFXKind.stillPatternFabric, .threePanelVote])
    func undo(_ kind: KaraokeSungFXKind) throws {
        let bench = try Milestone20jAppTests.Bench(), studio = bench.studio
        defer { studio.close() }
        studio.step { KaraokeSungFXBar(steps: bench.steps).toggle(kind) }
        #expect(bench.choice.settled == 1 && studio.cues[0].karaoke?.animation.sungFX == [.init(kind)])
        #expect(studio.cues[1].karaokeRaw == bench.before[1] && studio.cues[2].karaoke?.animation.sungFX == [.init(kind)])
        studio.undo.undo()
        #expect(studio.cues.map(\.karaokeRaw) == bench.before && !studio.undo.canUndo)
    }
}
