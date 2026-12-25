import Foundation
@testable import MultiLockOnSystemKit
import Testing

@Suite("19d-3b Karaoke Pipeline")
struct KaraokePipelineConfigurationTests {
    private static let payload = WorkerAlignKaraokeSyllablesPayload(audioPath: "/tmp/song.wav", startMs: 0, endMs: 2_000, text: "kimi no koe", model: .mmsKaraokeJapanese, language: "ja")

    private static func applied(_ change: (inout KaraokePipelineConfiguration) -> Void, cache: URL? = URL(filePath: "/tmp/stems", directoryHint: .isDirectory)) -> WorkerAlignKaraokeSyllablesPayload {
        var pipeline = KaraokePipelineConfiguration(), payload = payload
        change(&pipeline)
        pipeline.apply(to: &payload, vocalCacheDirectory: cache)
        return payload
    }

    @Test("Raw mix first, morae on, and no effect") func defaults() {
        let pipeline = KaraokePipelineConfiguration()
        #expect(pipeline.vocalIsolation == .rawMix && !pipeline.isolatesVocals && pipeline.activeDereverb == nil && !pipeline.activelyComparesRawAndDry)
        #expect(pipeline.splitsMorae && pipeline.aligner == .mmsKaraokeJapanese && !pipeline.showsDryStem && pipeline.defaultEffect == .none)
        #expect(pipeline.dryStemFileName == nil && KaraokeVocalIsolationModel.allCases.count == 6)
        #expect(KaraokeDereverbModel.bsRoformer.rawValue == "mobiusNT/dereverb-bs-roformer-mlx")
    }

    @Test("Settings come back as they were, and unknown values become the default") func storage() throws {
        var pipeline = KaraokePipelineConfiguration()
        (pipeline.vocalIsolation, pipeline.dereverb, pipeline.splitsMorae, pipeline.aligner) = (.leadAndBacking, .bsRoformer, false, .qwen3)
        (pipeline.comparesRawAndDry, pipeline.showsDryStem, pipeline.defaultEffect, pipeline.template) = (true, true, .template, .starburstPop)
        #expect(try JSONDecoder().decode(KaraokePipelineConfiguration.self, from: JSONEncoder().encode(pipeline)) == pipeline)
        let other = Data(#"{"vocalIsolation":"a-model-of-tomorrow","splitsMorae":false,"template":7}"#.utf8)
        let read = try JSONDecoder().decode(KaraokePipelineConfiguration.self, from: other)
        #expect(read.vocalIsolation == .rawMix && !read.splitsMorae && read.template == .sparkleTrail)
    }

    @Test("The worker gets only the steps that are on") func request() throws {
        let raw = Self.applied { ($0.dereverb, $0.comparesRawAndDry) = (.bsRoformer, true) }
        #expect(raw.vocalIsolationModel == nil && raw.dereverbModel == nil && raw.compareRawAndDry == nil && raw.vocalCacheDir == nil && raw.splitMorae == true)
        let dry = Self.applied { ($0.vocalIsolation, $0.dereverb, $0.comparesRawAndDry, $0.splitsMorae) = (.kimVocal2, .bsRoformer, true, false) }
        #expect(dry.vocalIsolationModel == KaraokeVocalIsolationModel.kimVocal2.repository && dry.dereverbModel == "mobiusNT/dereverb-bs-roformer-mlx")
        #expect(dry.compareRawAndDry == true && dry.vocalCacheDir == "/tmp/stems" && dry.splitMorae == false)
        #expect(Self.applied({ $0.vocalIsolation = .kimVocal2 }, cache: nil).vocalCacheDir == nil)

        // The whole way of the protocol, and a request of the version before.
        let line = try WorkerProtocol.encodeNDJSONLine(.alignKaraokeSyllables(dry, requestID: "r1"))
        #expect(try JSONDecoder().decode(WorkerRequest.self, from: line).alignKaraokeSyllables == dry)
        let sent = try #require((JSONSerialization.jsonObject(with: line) as? [String: Any])?["alignKaraokeSyllables"] as? [String: Any])
        #expect(sent["vocalCacheDir"] as? String == "/tmp/stems" && sent["compareRawAndDry"] as? Bool == true && sent["splitMorae"] as? Bool == false)
        let old = try JSONEncoder().encode(Self.payload), keys = try #require(JSONSerialization.jsonObject(with: old) as? [String: Any]).keys
        #expect(Set(keys).isDisjoint(with: ["vocalIsolationModel", "dereverbModel", "splitMorae", "compareRawAndDry", "vocalCacheDir"]))
        #expect(try JSONDecoder().decode(WorkerAlignKaraokeSyllablesPayload.self, from: old) == Self.payload)
    }

    @Test("Each choice of models has a stem of its own") func stems() {
        var pipeline = KaraokePipelineConfiguration(), names: Set<String> = []
        for model in KaraokeVocalIsolationModel.allCases where model != .rawMix {
            for dereverb in [nil, KaraokeDereverbModel.bsRoformer] {
                (pipeline.vocalIsolation, pipeline.dereverb) = (model, dereverb)
                if let name = pipeline.dryStemFileName { names.insert(name) }
            }
        }
        #expect(names.count == 10 && names.allSatisfy { $0.hasSuffix(".wav") && !$0.contains("/") })
    }

    @Test("The Japanese aligner is for Japanese only") func aligner() {
        var pipeline = KaraokePipelineConfiguration()
        #expect(pipeline.aligner(for: "kimi no koe", language: "ja") == .mmsKaraokeJapanese && pipeline.aligner(for: "Hold me", language: "en") == .qwen3)
        pipeline.aligner = .qwen3
        #expect(pipeline.aligner(for: "kimi no koe", language: "ja") == .qwen3)
    }

    @Test("Macrons are one mora with their letter, and words can stay whole", arguments: [
        ("tōkyō", ["tō", "kyō"], ["tōkyō"]), ("kimi no koe", ["ki", "mi ", "no ", "ko", "e"], ["kimi ", "no ", "koe"]),
        ("yūyake", ["yū", "ya", "ke"], ["yūyake"]), ("きみの", ["き", "み", "の"], ["き", "み", "の"]),
    ])
    func morae(text: String, split: [String], whole: [String]) {
        #expect(KaraokeSyllabifier.split(text) == split && KaraokeSyllabifier.split(text, splitsMorae: false) == whole)
        // `o` with a combining macron is the same letter.
        let decomposed = text.decomposedStringWithCanonicalMapping
        #expect(KaraokeSyllabifier.split(decomposed).joined() == decomposed && KaraokeSyllabifier.split(decomposed).count == split.count)
    }
}

@Suite("19d-3b Syllables by hand")
struct KaraokeSyllableEditingTests {
    private static let line = CueKaraoke(leadCs: 10, syllables: [.init(text: "ki", durationCs: 20), .init(text: "mi ", durationCs: 30), .init(text: "no", durationCs: 40)])

    @Test("A divider moves only the two syllables beside it", arguments: [
        (0, 5, 5, [25, 30, 40]), (0, -20, 0, [30, 30, 40]), (0, 90, 29, [1, 30, 40]), (1, 40, 10, [30, 20, 40]), (1, 0, 10, [1, 49, 40]),
        (1, 999, 10, [49, 1, 40]), (2, 70, 10, [20, 40, 30]), (3, 95, 10, [20, 30, 35]), (3, 500, 10, [20, 30, 60]), (3, 0, 10, [20, 30, 1]),
    ])
    func move(index: Int, time: Int, lead: Int, durations: [Int]) {
        let moved = Self.line.movingBoundary(index, toCs: time, totalCs: 120)
        #expect(moved.leadCs == lead && moved.syllables.map(\.durationCs) == durations && moved.text == Self.line.text)
        let old = Self.line.boundaries, new = moved.boundaries
        #expect(old.indices.allSatisfy { $0 == index || old[$0] == new[$0] }, "No other divider moves")
        #expect(moved.fits("kimi no") && Self.line.boundaries == [10, 30, 60, 100])
    }

    @Test("The divider next to the pointer, and only if it is close") func near() {
        #expect(Self.line.boundary(nearCs: 31.5, reach: 2) == 1 && Self.line.boundary(nearCs: 45, reach: 5) == nil && Self.line.boundary(nearCs: 99, reach: 2) == 3)
        #expect(Self.line.span(of: 1) == 30..<60 && Self.line.span(of: 3) == nil && Self.line.range(ofBoundary: 9, totalCs: 120) == nil)
        #expect(Self.line.movingBoundary(9, toCs: 5, totalCs: 120) == Self.line)
    }

    @Test("Syllables without time stay without time") func empty() {
        let line = CueKaraoke(syllables: [.init(text: "", durationCs: 0), .init(text: "ne", durationCs: 20), .init(text: "ko", durationCs: 20)])
        #expect(line.movingBoundary(1, toCs: 15, totalCs: 40).syllables.map(\.durationCs) == [15, 5, 20])
        #expect(line.movingBoundary(1, toCs: -9, totalCs: 40) == line)
    }

    @Test("Split and Merge keep the text and the time, and undo each other") func splitAndMerge() throws {
        var line = CueKaraoke(leadCs: 4, syllables: [.init(text: "kimi ", durationCs: 30), .init(text: "no", durationCs: 10)])
        let split = try #require(line.splittingSyllable(0))
        #expect(split.syllables.map(\.text) == ["ki", "mi ", "no"] && split.syllables.map(\.durationCs) == [15, 15, 10] && split.leadCs == 4)
        #expect(split.mergingSyllable(0) == line)
        #expect(line.mergingSyllable(1) == nil && line.splittingSyllable(5) == nil && split.splittingSyllable(2)?.syllables.map(\.text) == ["ki", "mi ", "n", "o"])
        #expect(CueKaraoke(syllables: [.init(text: "a ", durationCs: 30)]).splittingSyllable(0) == nil, "One letter")
        #expect(CueKaraoke(syllables: [.init(text: "kimi", durationCs: 1)]).splittingSyllable(0) == nil, "No time for two")
        // Tags stay in front of their letters.
        line.syllables[0].overrides = [.init(offset: 0, tags: "\\i1"), .init(offset: 3, tags: "\\i0")]
        let tagged = try #require(line.splittingSyllable(0))
        #expect(tagged.syllables[0].overrides == [.init(offset: 0, tags: "\\i1")] && tagged.syllables[1].overrides == [.init(offset: 1, tags: "\\i0")])
        #expect(tagged.mergingSyllable(0) == line)
    }

    @Test("Any row of drags, splits and merges keeps the words, the place of the line and the tags of a script") func anyOrder() throws {
        var random = SystemRandomNumberGenerator()
        for source in KaraokeFixture.romaji + [KaraokeFixture.kanji] {
            let start = try #require(ImportedKaraokeBlockEngine.collapse(KaraokeFixture.script(events: [source])).blocks.first?.lines.first)
            let total = (start.endMs - start.startMs) / 10
            for _ in 0..<60 {
                var line = start
                for _ in 0..<6 {
                    let old = line.karaoke, index = Int.random(in: 0...old.syllables.count, using: &random)
                    let new = switch Int.random(in: 0..<4, using: &random) {
                    case 0: old.splittingSyllable(index) ?? old
                    case 1: old.mergingSyllable(index) ?? old
                    default: old.movingBoundary(index, toCs: .random(in: -20...total + 20, using: &random), totalCs: total)
                    }
                    line.setSyllables(new)
                    #expect(line.text == start.text && (line.startMs, line.endMs) == (start.startMs, start.endMs))
                    #expect(line.karaoke.durationCs <= max(total, start.karaoke.durationCs) && line.karaoke.syllables.allSatisfy { $0.durationCs >= 0 })
                }
            }
            var other = start
            other.setSyllables(CueKaraoke(syllables: [.init(text: "Another text", durationCs: 10)]))
            #expect(other == start)
        }
    }
}

@Suite("19d-3b Songs in the app")
struct KaraokeSongBlockTests {
    private static func song(_ section: SongSection = .op) throws -> ImportedKaraokeBlock {
        try #require(ImportedKaraokeBlockEngine.collapse(KaraokeFixture.complex).blocks.first { $0.section == section })
    }

    @Test("A line has the locks of the same line of the app") func locks() throws {
        let song = try Self.song(), first = song.lines[0], text = first.text
        func locks(_ text: String, _ start: Int, _ locks: CueLockFlags = .timing) -> [UUID: CueLockFlags] {
            song.locks(from: [.init(text: text, startMs: start, endMs: first.endMs, locks: locks)])
        }
        #expect(locks(text, first.startMs + 40) == [first.id: .timing] && locks("  " + text.replacing(" ", with: "\n"), first.startMs, .text) == [first.id: .text])
        #expect(locks(text, first.startMs + 60).isEmpty && locks(text + "!", first.startMs).isEmpty && locks(text, first.startMs, []).isEmpty)
        #expect(song.shows(text: text, startMs: first.startMs, endMs: first.endMs) && !song.shows(text: "Soup.", startMs: first.startMs, endMs: first.endMs))
    }

    @Test("The label counts lines, rows and layers") func summary() throws {
        let song = try Self.song(), summary = ImportedKaraokeSummary(song)
        #expect(summary.label == "3 lines · 2 fx rows · 2 layers" && summary.layers == song.layers && summary.swatches == song.swatches)
        var many = song
        many.lines = []
        many.effects = Array(repeating: song.effects[0], count: 3_218)
        #expect(ImportedKaraokeSummary(many).label == "No lyrics · 3,218 fx rows · 1 layer")
        #expect(ImportedKaraokeBlockEngine.otherSizes([song, song]).isEmpty)
        var small = song
        small.scriptInfo = ["PlayResX: 640", "PlayResY: 360"]
        #expect(ImportedKaraokeBlockEngine.otherSizes([song, small]) == [small])
    }

    @Test("Romaji and kanji that are sung together are one row") func pairs() throws {
        let groups = try Self.song().pairedLines
        #expect(groups.map { $0.map(\.event.style) } == [["OP Romaji", "OP Kanji"], ["OP Romaji"]])
    }

    @Test("An excerpt has only the rows of its time, and the same lyrics") func excerpt() throws {
        let song = try Self.song(), cut = song.excerpt(10_450...10_700)
        #expect(cut.effects == [song.effects[1]] && cut.lines == song.lines && cut.templates.isEmpty && cut.id == song.id)
    }

    @Test("A song goes to another episode as a copy, at its lyrics and with an offset") func carry() async throws {
        let song = try await ImportedKaraokeBlockEngine.reapply(Self.song()).block
        let theme = try #require(SeasonThemeTemplateEngine.theme(of: song, episodeID: UUID(), episodeTitle: "Episode 1"))
        #expect(theme.lines.first?.relativeStart == 0 && theme.lines.count == 3 && SeasonThemeTemplateEngine.start(of: song) == 10_000)
        // The other episode has the same lyrics 80 s later, as cues of the app.
        let cues = song.lines.filter { $0.event.style == "OP Romaji" }.map {
            SeasonThemeCue(id: UUID(), startMs: $0.startMs + 80_000, endMs: $0.endMs + 80_000, text: $0.text)
        }
        let anchor = try #require(SeasonThemeTemplateEngine.anchor(of: theme, in: cues, durationMs: 1_400_000))
        #expect(anchor.startMs == 90_000)
        let copy = SeasonThemeTemplateEngine.carried(song, toStartMs: anchor.startMs, offsetMs: -30)
        #expect(copy.id != song.id && copy.lines[0].startMs == 89_970 && copy.lines[0].id != song.lines[0].id && !copy.needsReapply)
        #expect(copy.effects.count == song.effects.count && zip(copy.effects, song.effects).allSatisfy { $0.startMs == $1.startMs + 79_970 && $0.text == $1.text })
        #expect(copy.templates == song.templates && copy.styles == song.styles && copy.name == song.name)
        #expect(SeasonThemeTemplateEngine.carried(song, toStartMs: 0).startMs == 0, "Not to before the start of the video")
        var bare = song
        bare.lines = []
        #expect(SeasonThemeTemplateEngine.theme(of: bare, episodeID: UUID(), episodeTitle: "") == nil)
    }
}
