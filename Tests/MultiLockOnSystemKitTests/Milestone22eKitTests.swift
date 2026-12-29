import Foundation
@testable import MultiLockOnSystemKit
import Testing

@Suite("22e Vocal lanes")
struct Milestone22eKitTests {
    private static func line(
        _ index: Int, _ startMs: Int, _ endMs: Int, lane: String? = nil, translation: String = "", text: [String] = ["そ", "ら"], romaji: [String] = ["so", "ra"]
    ) -> KaraokeLine {
        KaraokeLine(
            index: index, startMs: startMs, endMs: endMs, text: text.joined(), romaji: romaji.joined(), translation: translation,
            syllables: zip(text, romaji).map { .init(text: $0, romaji: $1, durationCs: 50) }, vocalLane: lane
        )
    }

    private static func duet(_ lanes: [String?] = ["Vocalist A", "Vocalist B"]) -> KaraokeDocument {
        KaraokeDocument(lines: [
            line(0, 1_000, 4_000, lane: lanes[0], translation: "The sky"), line(1, 2_500, 6_000, lane: lanes[1], translation: "Your voice"),
            line(2, 8_000, 9_000, lane: lanes[1], translation: "Alone"),
        ])
    }

    // MARK: Files

    @Test("A line without a lane has none in its file, and older files are read")
    func storage() throws {
        let plain = Self.line(0, 0, 1_000), data = try JSONEncoder().encode(plain)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["vocalLane"] == nil && object["leadCs"] == nil)
        let read = try JSONDecoder().decode(KaraokeLine.self, from: data)
        #expect(read == plain && read.vocalLane == nil)

        var full = Self.line(3, 0, 1_000, lane: " Vocalist A\n", translation: "Sky")
        (full.leadCs, full.anchorScore, full.timingSource, full.stanza) = (12, 0.5, .aligned, 2)
        full.rubySpans = [.init(base: "空", reading: "そら", firstSyllable: 0, syllableCount: 2)]
        #expect(full.vocalLane == "Vocalist A")
        #expect(try JSONDecoder().decode(KaraokeLine.self, from: JSONEncoder().encode(full)) == full)
    }

    @Test("An empty lane is none, however it comes in", arguments: ["", "  ", "\n"])
    func emptyLane(_ lane: String) throws {
        #expect(Self.line(0, 0, 1_000, lane: lane).vocalLane == nil)
        var line = Self.line(0, 0, 1_000, lane: "Harmony")
        line.vocalLane = lane
        #expect(line == Self.line(0, 0, 1_000))
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(line)) as? [String: Any])
        object["vocalLane"] = lane
        #expect(try JSONDecoder().decode(KaraokeLine.self, from: JSONSerialization.data(withJSONObject: object)).vocalLane == nil)
    }

    @Test("The worker gets a lane only when there is one")
    func workerLine() throws {
        var line = WorkerKaraokeAlignmentLine(id: "0", startMs: 0, endMs: 1_000, text: "sora", syllables: ["so", "ra"])
        func keys() throws -> Set<String> { Set(try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(line)) as? [String: Any]).keys) }
        #expect(try keys() == ["id", "startMs", "endMs", "text", "syllables"])
        line.lane = "Vocalist B"
        #expect(try keys().contains("lane") && JSONDecoder().decode(WorkerKaraokeAlignmentLine.self, from: JSONEncoder().encode(line)) == line)
    }

    // MARK: Overlaps

    private static func span(_ id: Int, _ startMs: Int, _ endMs: Int, _ lane: String? = nil) -> KaraokeTimedSpan<Int> {
        .init(id: id, startMs: startMs, endMs: endMs, orderIndex: id, lane: lane)
    }

    @Test("Only lines of two different singers may overlap")
    func overlaps() {
        func found(_ first: String?, _ second: String?) -> Set<Int> {
            KaraokeTimingReviewEngine.overlappingIDs(in: [Self.span(0, 0, 2_000, first), Self.span(1, 1_000, 3_000, second)])
        }
        #expect(found("Vocalist A", "Vocalist B").isEmpty)
        #expect(found("Vocalist A", " Vocalist A ") == [0, 1])
        #expect(found(nil, nil) == [0, 1] && found("", "  ") == [0, 1])
        #expect(found("Vocalist A", nil) == [0, 1], "Nobody said who sings the other one")
    }

    @Test("A long line of one singer hides no overlap of another one")
    func hiddenOverlap() {
        let spans = [
            Self.span(0, 0, 10_000, "Vocalist A"), Self.span(1, 1_000, 3_000, "Vocalist B"), Self.span(2, 2_000, 4_000, "Vocalist B"),
            Self.span(3, 5_000, 6_000, "Harmony"), Self.span(4, 6_000, 7_000, "Harmony"), Self.span(5, 9_000, 11_000, "Vocalist A"),
        ]
        #expect(KaraokeTimingReviewEngine.overlappingIDs(in: spans) == [0, 1, 2, 5])
    }

    // MARK: Rows

    @Test("Each singer keeps a row while they sing together, and is on the usual one alone")
    func rows() {
        #expect(KaraokeEngine.duetRows(Self.duet().lines) == [0, 1, 0])
        #expect(KaraokeEngine.duetRows(Self.duet([nil, nil]).lines) == [0, 0, 0])
        #expect(KaraokeEngine.duetRows(Self.duet(["Vocalist A", nil]).lines) == [0, 0, 0])
        // The first singer of the song is on the usual row, also when the other one starts.
        let song = [
            Self.line(0, 0, 1_000, lane: "Vocalist A"), Self.line(1, 5_000, 8_000, lane: "Vocalist B"), Self.line(2, 6_000, 9_000, lane: "Vocalist A"),
            Self.line(3, 8_500, 9_500, lane: "Harmony"), Self.line(4, 9_500, 10_000, lane: "Vocalist B"),
        ]
        #expect(KaraokeEngine.duetRows(song) == [0, 1, 0, 2, 0])
    }

    private static func configs() -> [KaraokeRenderConfig] {
        var all: [KaraokeRenderConfig] = []
        for layout in KaraokeLayoutMode.allCases {
            for animation in [KaraokeAnimation.none, .init(fillEffect: .bouncingBallGuide), .init(choreography: .init()), .init(choreography: .init(staging: .dualRowStaging))] {
                var config = KaraokeRenderConfig()
                (config.layout, config.animation, config.showTranslation) = (layout, animation, true)
                all.append(config)
            }
        }
        return all
    }

    @Test("A song with one lane is written byte for byte as before")
    func oneLane() {
        for config in Self.configs() {
            let plain = KaraokeEngine.script(Self.duet([nil, nil]), config: config)
            for lanes in [["Vocalist A", "Vocalist A"], ["Vocalist A", nil], ["", " "]] {
                #expect(KaraokeEngine.script(Self.duet(lanes), config: config) == plain)
            }
        }
        // Two singers who never sing at once need no second row either.
        let turns = [Self.line(0, 0, 1_000), Self.line(1, 1_000, 2_000)]
        var named = turns
        (named[0].vocalLane, named[1].vocalLane) = ("Vocalist A", "Vocalist B")
        #expect(KaraokeEngine.script(.init(lines: named)) == KaraokeEngine.script(.init(lines: turns)))
    }

    @Test("A duet has a row for each singer, and the first one stays where it was")
    func separation() throws {
        var config = KaraokeRenderConfig()
        config.showTranslation = true
        let m = KaraokeEngine.Metrics(config), before = KaraokeEngine.render(Self.duet([nil, nil]), config: config), duet = KaraokeEngine.render(Self.duet(), config: config)
        func texts(_ render: KaraokeRender, _ style: String) -> [ASSNonDialogueEvent] { render.events.filter { $0.style == style } }
        func bottom(_ event: ASSNonDialogueEvent) throws -> Int { try #require(Int(event.rawText.firstMatch(of: /\\pos\(\d+,(\d+)\)/)?.1 ?? "")) }

        let romaji = texts(duet, KaraokeEngine.romajiStyle)
        #expect(romaji.map(\.marginV) == ["0", String(m.marginY + Int(CueKaraokeStyles.laneStep(Double(m.romajiSize)))), "0"])
        let japanese = try texts(duet, KaraokeEngine.japaneseStyle).map(bottom)
        #expect(japanese[0] == japanese[2] && japanese[0] - japanese[1] >= m.japaneseSize + 2 * Int(m.outline))
        // Translations are one above the other too, and the Japanese text is above both.
        let translations = texts(duet, KaraokeEngine.translationStyle).map(\.marginV)
        #expect(translations == ["0", String(m.marginY + m.translationSize + m.gap), "0"])
        #expect(japanese[0] <= m.height - m.marginY - 2 * m.translationSize)
        #expect(texts(before, KaraokeEngine.romajiStyle).map(\.rawText) == romaji.map(\.rawText))
        #expect(duet.styleLines == before.styleLines && duet.events.count == before.events.count)
    }

    @Test("The two rows of a choreography go first")
    func choreographyWins() {
        var config = KaraokeRenderConfig()
        config.animation = KaraokeAnimation(choreography: .init(staging: .dualRowStaging))
        #expect(KaraokeEngine.script(Self.duet(), config: config) == KaraokeEngine.script(Self.duet([nil, nil]), config: config))
    }

    @Test("Columns of two singers are beside each other and clear of the other texts", arguments: [KaraokeLayoutMode.verticalLeft, .verticalRight])
    func columns(_ layout: KaraokeLayoutMode) throws {
        var config = KaraokeRenderConfig()
        config.layout = layout
        let m = KaraokeEngine.Metrics(config), render = KaraokeEngine.render(Self.duet(), config: config)
        let x = render.events.filter { $0.style == KaraokeEngine.japaneseStyle }.compactMap { $0.rawText.firstMatch(of: /\\pos\((\d+),/).flatMap { Int($0.1) } }
        try #require(x.count == 3)
        #expect(x[0] == x[2] && (layout == .verticalLeft ? x[1] - x[0] : x[0] - x[1]) >= m.japaneseSize)
        let romaji = try #require(render.events.first { $0.style == KaraokeEngine.romajiStyle })
        let (left, right) = (try #require(Int(romaji.marginL)), m.width - (try #require(Int(romaji.marginR))))
        #expect(layout == .verticalLeft ? left > x[1] + m.japaneseSize / 2 : right < x[1] - m.japaneseSize / 2)
    }

    @Test("Another line of the song never hands over to one on the second row")
    func handoff() throws {
        var config = KaraokeRenderConfig()
        var choreography = KaraokeLineChoreography()
        choreography.transition = .init(handoff: try #require(KaraokeLineHandoffMode.allCases.first { $0 != .none }))
        config.animation = KaraokeAnimation(choreography: choreography)
        let lines = [Self.line(0, 1_000, 3_000, lane: "Vocalist A"), Self.line(1, 2_000, 5_000, lane: "Vocalist B"), Self.line(2, 5_000, 7_000, lane: "Vocalist A")]
        let end = KaraokeEngine.render(.init(lines: lines), config: config).events.filter { $0.startMs < 5_000 && $0.style == KaraokeEngine.romajiStyle }.map(\.endMs).max()
        #expect(try #require(end) <= 5_000)
    }
}
