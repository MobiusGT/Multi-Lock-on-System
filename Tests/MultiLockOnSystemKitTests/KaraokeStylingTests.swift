import Foundation
@testable import MultiLockOnSystemKit
import Testing

@Suite("19d Karaoke styles and syllables")
struct KaraokeStylingTests {
    private static let glow = KaraokeStyle.presets[1]

    private static func karaoke(_ tag: KaraokeTagStyle = .kf, lead: Int = 0, style: KaraokeStyle = KaraokeStyle()) -> CueKaraoke {
        CueKaraoke(
            leadCs: lead, syllables: [.init(text: "ki", durationCs: 20), .init(text: "mi ", durationCs: 30), .init(text: "no", durationCs: 50)],
            tagStyle: tag, style: style
        )
    }

    private static func cue(_ karaoke: CueKaraoke?, text: String = "kimi no", start: Int = 1_000, end: Int = 2_000) -> ExportableSubtitleCue {
        ExportableSubtitleCue(index: 1, startMs: start, endMs: end, text: text, karaoke: karaoke)
    }

    private static func dialogue(_ script: String) -> [String] { script.split(separator: "\n").map(String.init).filter { $0.hasPrefix("Dialogue:") } }
    private static func styles(_ script: String) -> [String] { script.split(separator: "\n").map(String.init).filter { $0.hasPrefix("Style:") } }

    // MARK: Syllables

    @Test("A line is divided into what is sung in one go", arguments: [
        ("kimi no koe", ["ki", "mi ", "no ", "ko", "e"]),
        ("Matchi kitto shin'ya", ["Ma", "tchi ", "ki", "tto ", "shi", "n'", "ya"]),
        ("konnichiwa", ["ko", "n", "ni", "chi", "wa"]),
        ("ryuusei", ["ryu", "u", "se", "i"]),
        ("きっと、とおく", ["き", "っと、", "と", "お", "く"]),
        ("チャンスだー!", ["チャ", "ン", "ス", "だー!"]),
        ("君の「名前」", ["君", "の", "「名", "前」"]),
        ("Hold me tight,\ndon't let go", ["Hold ", "me ", "tight,\n", "don't ", "let ", "go"]),
        ("10 nen", ["10 ", "ne", "n"]),
        ("…kimi", ["…ki", "mi"]),
    ])
    func syllables(_ text: String, _ expected: [String]) {
        #expect(KaraokeSyllabifier.split(text) == expected)
        #expect(KaraokeSyllabifier.split(text).joined() == text)
    }

    @Test("A text without anything to sing has no syllables", arguments: ["", "  ", "…!?", "'"])
    func noSyllables(_ text: String) {
        #expect(KaraokeSyllabifier.split(text).isEmpty)
        #expect(CueKaraoke(evenly: text, durationMs: 2_000, tagStyle: .k, style: KaraokeStyle()) == nil)
    }

    @Test("Even shares fill the line to the last hundredth")
    func even() throws {
        let karaoke = try #require(CueKaraoke(evenly: "kimi no koe", durationMs: 1_990, tagStyle: .ko, style: KaraokeStyle()))
        #expect(karaoke.durationCs == 199)
        #expect(karaoke.syllables.allSatisfy { (39...40).contains($0.durationCs) })
        #expect(karaoke.fits("kimi no koe") && !karaoke.fits("kimi no koe!"))
    }

    // MARK: Changes of the line

    @Test("The syllables stay at the same moment when only the start of the line moves")
    func move() {
        let line = Self.karaoke(lead: 10)
        #expect(line.moved(startByMs: -100).leadCs == 20)
        #expect(line.moved(startByMs: 100).leadCs == 0)
        let late = line.moved(startByMs: 350)
        #expect(late.leadCs == 0 && late.syllables.map(\.durationCs) == [0, 25, 50])
    }

    @Test("Both halves of a split line keep the times of their syllables")
    func split() throws {
        // `no` starts after 60 hundredths.
        let halves = try #require(Self.karaoke(lead: 10).split(atMs: 550))
        #expect(halves.first.text == "kimi" && halves.second.text == "no")
        #expect(halves.first.durationCs == 55)
        #expect(halves.second.leadCs == 5 && halves.second.syllables.map(\.durationCs) == [50])
        let late = try #require(Self.karaoke(lead: 10).split(atMs: 700))
        #expect(late.second.leadCs == 0 && late.second.syllables.map(\.durationCs) == [40])
        #expect(Self.karaoke().split(atMs: 0) == nil && Self.karaoke().split(atMs: 5_000) == nil)
    }

    @Test("What is stored comes back, and anything else is no karaoke")
    func storage() throws {
        let line = Self.karaoke(.ko, lead: 7, style: Self.glow)
        #expect(CueKaraoke(rawValue: line.rawValue) == line)
        #expect(["", "nope", "{}", #"{"leadCs":0,"syllables":[],"tagStyle":"k","style":{}}"#].allSatisfy { CueKaraoke(rawValue: $0) == nil })
        let style = try JSONDecoder().decode(KaraokeStyle.self, from: Data(##"{"name":"Mine","primaryHex":"#112233","later":1}"##.utf8))
        #expect(style == KaraokeStyle(name: "Mine", primaryHex: "#112233"))
    }

    @Test("A saved style replaces the one of the app with the same name")
    func choices() {
        let mine = KaraokeStyle(name: "Neon Glow", fontSize: 70), other = KaraokeStyle(name: "Other")
        let names = KaraokeStyle.choices(saved: [mine, other]).map(\.name)
        #expect(names == ["Classic Fansub", "Soft Pastel", "Gold Stage", "Neon Glow", "Other"])
        #expect(Set(KaraokeStyle.presets.map(\.name)).count == KaraokeStyle.presets.count)
    }

    // MARK: `.ass`

    @Test("Every tag counts from the start of the line", arguments: KaraokeTagStyle.allCases)
    func tags(_ tag: KaraokeTagStyle) {
        let script = ASSExporter.render([Self.cue(Self.karaoke(tag, lead: 12))]), name = "\\\(tag.rawValue)"
        #expect(Self.dialogue(script) == [
            "Dialogue: 0,0:00:01.00,0:00:02.00,Karaoke Classic Fansub,,0,0,0,,{\\k12}{\(name)20}ki{\(name)30}mi {\(name)50}no",
        ])
    }

    @Test("The style has the sung color first, then the next one, and scales with the video")
    func styleLine() {
        let style = KaraokeStyle(
            name: "My, Style", fontName: "Futura, Bold", fontSize: 60, isBold: true, isItalic: true, primaryHex: "#112233",
            secondaryHex: "#445566", outlineHex: "#778899", outlineWidth: 3, shadowDepth: 0
        )
        let options = SubtitleExportOptions(videoWidth: 1_280, videoHeight: 720)
        let line = Self.styles(ASSExporter.render([Self.cue(Self.karaoke(style: style))], options: options)).last
        #expect(line == "Style: Karaoke My  Style,Futura  Bold,40,&H00332211,&H00665544,&H00998877,&H80000000,-1,-1,0,0,100,100,0,0,1,2.0,0.0,2,43,43,24,1")
    }

    @Test("A glow is a blurred layer below the line with the same syllables")
    func glow() throws {
        let script = ASSExporter.render([Self.cue(Self.karaoke(style: Self.glow))]), lines = Self.dialogue(script)
        #expect(lines.count == 2)
        #expect(lines[0].hasPrefix("Dialogue: 0,0:00:01.00,0:00:02.00,Karaoke Neon Glow Glow,,0,0,0,,{\\blur6.0}{\\kf20}ki"))
        #expect(lines[1].hasPrefix("Dialogue: 1,0:00:01.00,0:00:02.00,Karaoke Neon Glow,,0,0,0,,{\\kf20}ki"))
        let glow = try #require(Self.styles(script).last)
        #expect(glow.contains(",&H00D84FFF,&H00D84FFF,&H00D84FFF,"))
        #expect(![#"\p"#, #"\clip"#, #"\move"#, #"\t("#].contains { script.contains($0) })
    }

    @Test("Lines with the same look share a style, and others with the same name get a number")
    func sharedStyles() {
        let other = KaraokeStyle(primaryHex: "#FF0000")
        let script = ASSExporter.render([
            Self.cue(Self.karaoke()), Self.cue(Self.karaoke(), start: 3_000, end: 4_000), Self.cue(Self.karaoke(style: other), start: 5_000, end: 6_000),
        ])
        #expect(Self.styles(script).filter { $0.contains("Karaoke") }.count == 2)
        #expect(Self.dialogue(script).map { $0.split(separator: ",")[3] } == ["Karaoke Classic Fansub", "Karaoke Classic Fansub", "Karaoke Classic Fansub 2"])
    }

    @Test("A line on frames that starts a moment earlier keeps its syllables in place")
    func frameTiming() {
        var cue = Self.cue(Self.karaoke(), start: 1_009, end: 2_002)
        cue.frameTiming = FrameTiming(start: .init(ms: 1_009, centiseconds: 98), end: nil)
        #expect(Self.dialogue(ASSExporter.render([cue]))[0].contains(",,{\\k3}{\\kf20}ki"))
    }

    @Test("A line at the top and in italics keeps those tags, and its text cannot open a tag")
    func otherTags() {
        let karaoke = CueKaraoke(syllables: [.init(text: "{a}\n", durationCs: 10), .init(text: "b", durationCs: 10)], tagStyle: .k)
        let cue = ExportableSubtitleCue(index: 1, startMs: 0, endMs: 1_000, zone: .top, text: "{a}\nb", isItalic: true, karaoke: karaoke)
        #expect(Self.dialogue(ASSExporter.render([cue]))[0].hasSuffix(#",,{\an8\i1}{\k10}\{a\}\N{\k10}b"#))
    }

    @Test("Without karaoke that belongs to the text, the export is the same to the last byte")
    func plain() {
        let plain = ASSExporter.render([Self.cue(nil)])
        #expect(!plain.contains("Karaoke") && !plain.contains(#"{\k"#))
        // The text was edited after the syllables were timed.
        #expect(ASSExporter.render([Self.cue(Self.karaoke(), text: "kimi to")]) == ASSExporter.render([Self.cue(nil, text: "kimi to")]))
        var sign = Self.cue(Self.karaoke()), plainSign = Self.cue(nil)
        (sign.isSign, sign.isTypeset, plainSign.isSign, plainSign.isTypeset) = (true, true, true, true)
        #expect(ASSExporter.render([sign]) == ASSExporter.render([plainSign]))
        var tagged = Self.cue(nil)
        tagged.song = SongTag(section: .op)
        var timed = tagged
        timed.karaoke = Self.karaoke()
        #expect(ASSExporter.render([tagged]).contains("Style: Opening Translation,") && !ASSExporter.render([timed]).contains("Style: Opening Translation,"))
        #expect(ASSExporter.render([tagged, timed]).contains("Style: Opening Translation,"))
    }

    @Test("`.srt` and `.vtt` have only the text")
    func otherFormats() {
        let timed = [Self.cue(Self.karaoke(style: Self.glow))], plain = [Self.cue(nil)]
        #expect(SRTExporter.render(timed) == SRTExporter.render(plain))
        #expect(VTTExporter.render(timed) == VTTExporter.render(plain))
    }

    // MARK: The Karaoke page

    private static let document = KaraokeDocument(lines: [
        KaraokeLine(index: 0, startMs: 0, endMs: 1_000, text: "君", romaji: "kimi", syllables: [
            KaraokeSyllable(text: "き", romaji: "ki", durationCs: 50, rubyIndex: 0), KaraokeSyllable(text: "み", romaji: "mi", durationCs: 50, rubyIndex: 0),
        ], rubySpans: [KaraokeRubySpan(base: "君", reading: "きみ", firstSyllable: 0, syllableCount: 2)]),
    ])

    @Test("The usual style is the look that the page always had")
    func usualLook() {
        var config = KaraokeRenderConfig()
        #expect(config.matches(KaraokeStyle()))
        let before = KaraokeEngine.script(Self.document)
        config.apply(KaraokeStyle())
        #expect(KaraokeEngine.script(Self.document, config: config) == before)
        #expect(before.contains("&H80000000,0,0,0,0,100,100,0,0,1,2.5,1.0,8,") && !before.contains("Glow"))
        #expect(config.style(named: "Classic Fansub") == KaraokeStyle())
    }

    @Test("A style with a glow puts it below every sung line of the page")
    func pageGlow() {
        var config = KaraokeRenderConfig()
        config.tagStyle = .ko
        config.apply(Self.glow)
        #expect(config.matches(Self.glow) && !config.matches(KaraokeStyle()))
        let rendered = KaraokeEngine.render(Self.document, config: config)
        let glows = rendered.events.filter { $0.style.hasSuffix(KaraokeEngine.glowSuffix) }
        #expect(Set(glows.map(\.style)) == ["Karaoke-Romaji-Glow", "Karaoke-Japanese-Glow", "Karaoke-Ruby-Glow"])
        #expect(glows.allSatisfy { $0.layer == 0 && $0.rawText.hasPrefix(#"{\blur6.0}"#) })
        #expect(rendered.styleLines.count == 7)
        #expect(rendered.events.contains { $0.style == "Karaoke-Romaji" && $0.rawText == #"{\ko50}ki{\ko50}mi"# })
        #expect(!KaraokeEngine.script(Self.document, config: config).contains(#"\clip"#))
    }

    @Test("Settings from before 1.3.0 still open")
    func oldSettings() throws {
        let config = try JSONDecoder().decode(KaraokeRenderConfig.self, from: Data(##"{"tagStyle":"kf","highlightColorHex":"#FF0000"}"##.utf8))
        #expect(config.tagStyle == .kf && config.highlightColorHex == "#FF0000" && config.outlineWidth == 2.5 && config.glowColorHex.isEmpty)
    }
}
