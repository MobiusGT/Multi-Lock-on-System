import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("Honorifics export and local episode discovery")
struct HonorificsExportTests {
    private func cue(_ text: String, _ index: Int = 1) -> HonorificsExportCue {
        .init(.init(index: index, startMs: 100, endMs: 900, text: text))
    }

    @Test("Stage 2.5 uses Unicode scalar ranges and rejects stale annotations")
    func stage25() throws {
        let prefix = "👩🏽‍🚀 日本 e\u{301} 🏳️‍🌈 "
        let retained = prefix + "Rin-boyo, Rin-boyo and Mai-san!"
        let start = prefix.unicodeScalars.count
        let span = WorkerHonorificSpan(
            start: start, end: start + 8, name: "Rin", suffix: "boyo", canonicalSuffix: "boyo",
            tier: "custom", action: "strip", source: "custom", glossaryName: true
        )
        var stale = span
        stale.start = -1
        var overflow = span
        overflow.end = .max
        var wrongName = span
        wrongName.start += 10
        wrongName.end += 10
        wrongName.name = "Ken"
        let segment = WorkerStage25SegmentOutput(
            id: "s1", startMs: 100, endMs: 900, language: "jpn", text: "日本",
            englishTranslation: prefix + "Rin, Rin-boyo and Mai!",
            englishWithHonorifics: retained, honorificSpans: [span, stale, overflow, wrongName]
        )
        let decoded = try JSONDecoder().decode(WorkerStage25SegmentOutput.self, from: JSONEncoder().encode(segment))
        let input = HonorificsExportCue(
            cue(decoded.englishTranslation).cue, id: decoded.id,
            englishWithHonorifics: decoded.englishWithHonorifics, honorificSpans: decoded.honorificSpans
        )
        let result = try HonorificsExportEngine().analyze([input])
        #expect(result.detectedCount == 2)
        #expect(result.affectedCueIDs == ["s1"])
        #expect(result.tracks.map { $0.cues.first?.text } == [segment.englishTranslation, retained])
        let override = HonorificsExportEngine(customHonorifics: [.init(suffix: "boyo", action: .keep)])
        let changed = try override.analyze([input])
        #expect(changed.tracks.first?.cues.first?.text == prefix + "Rin-boyo, Rin-boyo and Mai!")
    }

    @Test("Tier 1 only strips attached suffixes", arguments: [
        "san", "kun", "chan", "sama", "dono", "senpai", "sempai", "kouhai", "kohai", "sensei", "shi", "jou", "jo", "han", "don",
    ])
    func standard(_ suffix: String) throws {
        let engine = HonorificsExportEngine(glossary: [.init(term: "mio")])
        let text = "Mai-\(suffix), Émile \(suffix), mio \(suffix), unknown-\(suffix)!"
        let analysis = try engine.analyze([cue(text)])
        #expect(analysis.detectedCount == 3)
        #expect(analysis.tracks.first?.cues.first?.text == "Mai, Émile, mio, unknown-\(suffix)!")
        #expect(analysis.tracks.last?.cues.first?.text == text)
    }

    @Test("Non-Latin glossary names and ASS line boundaries preserve attached titles")
    func unicodeNames() throws {
        let engine = HonorificsExportEngine(
            customHonorifics: [.init(suffix: "dono", action: .replaceWith, replacement: "Lord")],
            glossary: [.init(term: "田中")]
        )
        let input = cue(#"Sensei! 田中-sensei!\NHiro-dono, Onii-chan."#)
        let result = try engine.analyze([input])
        #expect(result.tracks.first?.cues.first?.text == #"Sensei! 田中!\NLord Hiro, Onii-chan."#)
        #expect(result.tracks.last?.cues.first?.text == #"Sensei! 田中-sensei!\NLord Hiro, Onii-chan."#)
    }

    @Test("Standalone words, compounds, overrides and nonstandard tiers cannot trigger a pair")
    func protection() throws {
        let text = #"Waka! Sensei! Senpai! Wait, Senpai! Onii-chan, Nee-san, Ojou-sama. Re-run, Ex-kun, I don't. {\t(1,2,} Mai-san)}Rin-paisen, Ken-waka."#
        let engine = HonorificsExportEngine(policy: .keep)
        let noise = ExportableSubtitleCue(index: 2, startMs: 0, endMs: 800, text: "Ken-san", isNoise: true)
        let result = try engine.analyze([cue(text), .init(noise), cue("  ", 3)])
        #expect(!result.hasHonorificVariants)
        #expect(result.affectedCueIDs.isEmpty)
        #expect(result.detectedCount == 2)
        #expect(result.tracks.map(\.title) == ["English"])
        #expect(result.tracks.first?.isDefault == true)
        #expect(result.tracks.first?.cues.map(\.text) == [text])
    }

    @Test("Per-show rules apply once to both speakers and replacements are shared")
    func customRules() throws {
        let engine = HonorificsExportEngine(customHonorifics: [
            .init(suffix: "-Dono", action: .replaceWith, replacement: " Lord "),
            .init(suffix: "chan", action: .keep), .init(suffix: "waka", action: .strip),
            .init(suffix: "boyo", action: .strip),
        ])
        var cue = cue("Hiro-dono, Mai-chan, Waka!").cue
        cue.isDualSpeaker = true
        cue.secondaryText = "Rin-waka and Ken-boyo."
        cue.hasLowTimingConfidence = true
        let result = try engine.analyze([.init(cue)])
        #expect(result.tracks.map { $0.cues.first?.secondaryText } == ["Rin and Ken.", cue.secondaryText])
        let scripts = try result.renderASS()
        #expect(scripts.count == 2)
        for (_, script) in scripts {
            #expect(script.contains("Lord Hiro, Mai-chan, Waka!"))
            #expect(script.contains("[TIMING]"))
            #expect(script.contains("Secondary,Speaker2"))
        }
        let same = try engine.analyze([self.cue("Hiro-dono, Mai-chan")])
        #expect(!same.hasHonorificVariants)
        #expect(same.tracks.first?.cues.first?.text == "Lord Hiro, Mai-chan")
    }

    @Test("Default routing and paired ASS metadata", arguments: HonorificsPolicy.allCases)
    func routing(_ policy: HonorificsPolicy) throws {
        let result = try HonorificsExportEngine(policy: policy).analyze([cue("Hi, Ken-san!")])
        #expect(result.hasHonorificVariants)
        #expect(result.recommendedDefaultTrack == (policy == .keep ? .enm : .eng))
        #expect(result.tracks.map(\.isDefault) == [policy != .keep, policy == .keep])
        #expect(result.tracks.map(\.languageCode) == ["eng", "enm"])
        #expect(result.tracks.map(\.ietf) == ["en", "enm"])
        #expect(result.tracks.map(\.title) == ["English (No Honorifics)", "English (Honorifics)"])
        #expect(result.tracks.map { $0.sidecarFilename(stem: " Ep/01 ") } == ["Ep_01.eng.ass", "Ep_01.enm.ass"])
        let scripts = try result.renderASS(options: .init(assStyle: .init(globalTimingOffsetMs: 250)))
        #expect(scripts.first?.script.contains("Hi, Ken!") == true)
        #expect(scripts.last?.script.contains("Hi, Ken-san!") == true)
        #expect(scripts.allSatisfy { $0.script.contains("0:00:00.35,0:00:01.15") })
    }

    @Test("Discovery aggregates by episode and excludes all lexicon aliases and English compounds")
    func discovery() throws {
        let engine = HonorificsExportEngine(
            customHonorifics: [.init(suffix: "-custom", action: .keep)],
            glossary: [.init(term: "Goku"), .init(term: "Monkey D", readingOrAlias: "Luffy", category: "Character"),
                       .init(term: "Earth", category: "Place")]
        )
        struct Lexicon: Decodable {
            struct Tier: Decodable {
                struct Entry: Decodable { let suffix: String; let aliases: [String] }
                let entries: [Entry]
            }
            struct Rules: Decodable { let excludeEnglishCompounds: [String] }
            let tiers: [String: Tier]
            let autoDiscoveryRules: Rules
        }
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appending(path: "docs/reference/honorifics-lexicon.json"))
        let lexicon = try JSONDecoder().decode(Lexicon.self, from: data)
        let known = lexicon.tiers.values.flatMap(\.entries).flatMap { [$0.suffix] + $0.aliases }
        let excluded = known + lexicon.autoDiscoveryRules.excludeEnglishCompounds + ["custom", "a", "abcdefghijklm", "Boyo", "boyo2"]
        let ignored = excluded.map { "Goku-\($0) Luffy-\($0)" }.joined(separator: ", ")
        let cues = [
            cue("Goku-boyo! Luffy-sanji. Goku-single. {Goku-boyo} Earth-xyz.", 1),
            cue("Luffy-boyo, Goku-boyo! Luffy-sanji. Earth-xyz. Luffy-like.", 2),
            cue(ignored, 3),
        ]
        let found = try engine.discoverUnknownHonorifics(cues)
        #expect(found.map(\.suffix) == ["boyo", "sanji"])
        #expect(found.map(\.count) == [3, 2])
        #expect(found.first?.examples == ["Goku-boyo", "Luffy-boyo"])
        #expect(found.first?.sampleCueIDs == ["1", "2"])
        #expect(try engine.discoverUnknownHonorifics([cues[0]]).isEmpty)
        var combined = cue("First line\nGoku-boyo").cue
        combined.isDualSpeaker = true
        combined.secondaryText = "Goku-boyo"
        #expect(try engine.discoverUnknownHonorifics([.init(combined)]).isEmpty)
    }
}
