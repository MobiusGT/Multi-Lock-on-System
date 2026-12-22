import Testing
@testable import MultiLockOnSystemKit

@Suite("17c Honorifics source match")
struct HonorificsSourceMatchEngineTests {
    private let engine = HonorificsSourceMatchEngine()

    @Test("A source that writes honorifics matches enm and names what it found", arguments: [
        "Tanaka-san, wait!", "Good morning, Akari-chan.", "RIN-SAMA IS HERE", "Kakashi-sensei\\Nis late.",
        "Yuki\u{2011}kun's bag", "Leave it to Miku-tan!", "Oda-dono…", "Haruka–senpai?", "Onii-chan, help!", "K-san did it.",
    ])
    func honorifics(line: String) throws {
        let match = try #require(engine.match(lines: ["Nothing here.", line], source: .hardsub))
        #expect(match.track == .enm)
        #expect(match.honorificCount == 1)
        #expect(match.lineCount == 2)
        #expect(match.examples.count == 1)
    }

    @Test("Ordinary English never looks like an honorific", arguments: [
        "I'd kill for a sandwich.", "Change the channel.", "That makes no sense.", "Use your common-sense.",
        "She got a sun-tan.", "The black-and-tan won.", "S-Sensei!", "S-san Francisco?", "He lives in San Diego.",
        "Tokyo–San Francisco, nonstop.", "Sensei, look!", "My chan-nel is live.", "A Toucan-sandwich stand",
        "Jackie Chan is great.", "He is my ex-sensei.", "Well-tanned skin",
    ])
    func falsePositives(line: String) throws {
        let match = try #require(engine.match(lines: [line], source: .hardsub))
        #expect(match == HonorificsSourceMatch(track: .eng, honorificCount: 0, lineCount: 1, examples: []))
    }

    @Test("One count covers the whole episode, with up to three different examples")
    func countsAndExamples() throws {
        let lines = ["Akari-san and Rin-chan", "Akari-san?", "", "♪", "Sora-kun, Mio-sama!", "Bye."]
        let match = try #require(engine.match(lines: lines, source: .bitmap))
        #expect(match == HonorificsSourceMatch(
            track: .enm, honorificCount: 5, lineCount: 4, examples: ["Akari-san", "Rin-chan", "Sora-kun"]
        ))
    }

    @Test("A show's own honorific rules count too")
    func customSuffix() {
        let lines = ["Thank you, Lulu-hakase."]
        #expect(engine.match(lines: lines, source: .bitmap)?.track == .eng)
        #expect(HonorificsSourceMatchEngine(customSuffixes: ["Hakase"]).match(lines: lines, source: .bitmap)?.track == .enm)
    }

    @Test("Only hardsub and bitmap sources with readable text get a match")
    func sources() {
        let lines = ["Tanaka-san"]
        #expect(engine.match(lines: lines, source: .text) == nil)
        #expect(engine.match(lines: ["", " … "], source: .hardsub) == nil)
        #expect(engine.match(lines: [], source: .bitmap) == nil)

        typealias Source = HonorificsSourceMatchEngine.Source
        #expect(Source(kind: .burnedInVideo, path: "/a/Episode 01.mkv") == .hardsub)
        for kind in [InputSourceKind.pgsSup, .vobSubPair, .vobIfoSingle, .dvdVideoTS, .mkvEmbeddedBitmap, .bdmvDisc] {
            #expect(Source(kind: kind, path: "/a/Episode 01.sup") == .bitmap)
        }
        for name in ["Episode.srt", "Episode.ASS", "Episode.vtt"] {
            #expect(Source(kind: .burnedInVideo, path: "/a/\(name)") == .text)
        }
    }
}
