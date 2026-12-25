import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("19q Where a guide and a letter touch")
struct KaraokeOpticalHitboxTests {
    private static let config = RenderedWidthMeasureConfig(fontName: "Arial", fontSize: 72)

    private func icon(_ layers: (drawing: String, opacity: Double)...) throws -> CompositeVectorIcon {
        try #require(CompositeVectorIcon(name: "Test", layers: layers.compactMap { .init(drawing: $0.drawing, colorHex: "#FF0000", opacity: $0.opacity) }))
    }

    private func reach(_ text: String, vertical: Bool = false) -> Double? {
        KaraokeOpticalHitbox.reaches(RenderedWidthMeasureEngine.measureSyllables([text], config: Self.config), config: Self.config, isVertical: vertical)[0]
    }

    // MARK: The guide

    @Test("The box is around the paint of all layers, and not around the canvas") func bounds() throws {
        let two = try #require(KaraokeOpticalHitbox(icon(("m -20 -50 l 20 -50 20 10 -20 10", 1), ("m -5 0 l 40 0 40 50 -5 50", 0.4))))
        #expect(two.bounds == CGRect(x: -20, y: -50, width: 60, height: 100))
        // The points that pull this curve down are at 80, and its lowest painted point is at three quarters of that.
        let curve = try #require(KaraokeOpticalHitbox(icon(("m -50 0 b -50 80 50 80 50 0", 1))))
        #expect(abs(curve.bounds.maxY - 60) < 1.5 && abs(curve.bottomInkExtentY() - curve.bounds.maxY) < 0.001, "\(curve.bounds)")
    }

    @Test("A layer that nobody can see does not count") func invisible() throws {
        var shown = try icon(("m -20 -20 l 20 -20 20 20 -20 20", 1), ("m -90 -90 l 90 -90 90 90 -90 90", 1))
        // A color that can be seen through entirely, which only a color of a part can have.
        shown = shown.painted(["Layer 2": ASSColor(red: 0, green: 0, blue: 0, alpha: 0xFF)])
        #expect(shown.layers[1].opacity == 0 && KaraokeOpticalHitbox(shown)?.bounds == CGRect(x: -20, y: -20, width: 40, height: 40))
        #expect(KaraokeOpticalHitbox(shown.painted(["Layer 1": ASSColor(red: 0, green: 0, blue: 0, alpha: 0xFF)])) == nil)
    }

    @Test("The lowest point follows the turn and the size of the landing", arguments: [
        (0.0, 1.0, 50.0), (90, 1, 20), (-90, 1, 20), (180, 1, 50), (360, 1, 50), (45, 1, 70 / 2.0.squareRoot()), (0, 0.5, 25), (90, 0.5, 20), (30, 1, 20 * 0.5 + 50 * 0.75.squareRoot()),
    ]) func turned(_ angle: Double, _ scaleY: Double, _ expected: Double) throws {
        let bar = try #require(KaraokeOpticalHitbox(icon(("m -20 -50 l 20 -50 20 50 -20 50", 1))))
        #expect(abs(bar.bottomInkExtentY(at: angle, scaleY: scaleY) - expected) < 0.001)
    }

    @Test("A wedge that points to one side is lower on that side when it turns, as a player turns it") func direction() throws {
        // \frz goes against the clock, so its right end goes up and its left end down.
        let wedge = try #require(KaraokeOpticalHitbox(icon(("m -10 -10 l 80 0 -10 10", 1))))
        #expect(wedge.bottomInkExtentY(at: -90) > 79 && wedge.bottomInkExtentY(at: 90) < 11)
    }

    // MARK: The letters

    @Test("Short letters are lower than tall ones, capitals and kanji") func letters() throws {
        let short = try ["a", "e", "o", "na", "su"].map { try #require(reach($0)) }, tall = try ["h", "d", "b", "k", "ha", "H", "A", "私", "歌"].map { try #require(reach($0)) }
        let (high, low) = (try #require(short.max()), try #require(tall.min()))
        #expect(low - high > 0.1 * Self.config.fontSize, "\(short), \(tall)")
        // An x-height is about half of the size of the letters, and a stem about three quarters.
        let t = try #require(reach("t")), ko = try #require(reach("こ")), kanji = try #require(reach("私"))
        #expect(t > high && ko < kanji)
        #expect(short.allSatisfy { $0 > 0 }, "Above the middle of the text")
    }

    @Test("Only the ink counts: spaces at the sides change nothing, and a syllable without a letter has none") func ink() throws {
        #expect(reach(" a ") == reach("a") && reach("ta,") == reach("ta"))
        for text in ["", " ", "\u{3000}", "...", "、", "。", "!?", "—", "「", "・"] { #expect(reach(text) == nil, "\(text)") }
        #expect(reach("a", vertical: true) != nil && reach("こ", vertical: true) != nil)
    }

    @Test("A syllable without a letter is on the way between its neighbors") func smooth() {
        #expect(KaraokeOpticalHitbox.smooth([10, nil, nil, 40], usual: 5) == [10, 20, 30, 40])
        #expect(KaraokeOpticalHitbox.smooth([nil, 12, nil], usual: 5) == [12, 12, 12] && KaraokeOpticalHitbox.smooth([nil, nil], usual: 5) == [5, 5] && KaraokeOpticalHitbox.smooth([], usual: 5) == [])
    }

    // MARK: Both on a line

    /// Where the guide is as each syllable starts, in pixels from the top.
    private func landings(_ syllables: [String], _ motion: KaraokeGuideMotion?, icon: CompositeVectorIcon? = nil, height: Int = 1_080) throws -> [Double] {
        let style = KaraokeStyle(fontName: "Arial").animated(KaraokeAnimation(fillEffect: .bouncingBallGuide, guideIcon: icon, guideMotion: motion))
        let karaoke = CueKaraoke(leadCs: 60, syllables: syllables.map { .init(text: $0, durationCs: 28) }, tagStyle: .kf, style: style)
        let shapes = Song.events(karaoke, width: height * 16 / 9, height: height).filter(\.isShape)
        for event in shapes { #expect(Song.problems(event, end: 400) == [] && PlayerRules.problems(event) == [], "\(event)") }
        return try syllables.indices.map { place in
            let event = try #require(shapes.first { $0.start == 160 + 28 * place }, "\(syllables[place])")
            return try #require((event.numbers("move") + event.numbers("pos")).first)[1]
        }
    }

    @Test("The guide goes down to short letters and stays above tall ones, by exactly what their ink differs", arguments: [nil, CompositeVectorIcon.catPaw])
    func delta(_ icon: CompositeVectorIcon?) throws {
        let syllables = ["a ", "ha ", "e ", "de ", "o ", "私"], places = try landings(syllables, .init(), icon: icon)
        #expect(places[1] < places[0] - 5 && places[3] < places[2] - 5 && places[5] < places[4] - 5, "\(places)")
        // From the baseline, which all of them share. The middle of a text is another one for another font.
        let font = RenderedWidthMeasureConfig(fontName: "Arial", fontSize: KaraokeStyle().fontSize)
        let tops = try syllables.map { syllable in
            let sizes = RenderedWidthMeasureEngine.measureSyllables([syllable], config: font)
            return try #require(KaraokeOpticalHitbox.reaches(sizes, config: font)[0]) + (sizes[0].ascent - sizes[0].descent) / 2
        }
        // A script has tenths of a pixel.
        for (place, top) in zip(places, tops) { #expect(abs((place - places[0]) + (top - tops[0])) < 0.11, "\(places), \(tops)") }
        // Without the option all of one font are at one height, as before.
        let off = try landings(syllables, .plain, icon: icon), before = try landings(syllables, nil, icon: icon)
        #expect(Set(off.dropLast()).count == 1 && off == before)
    }

    @Test("Punctuation and spaces keep the height of the arc", arguments: ["...", "、", "?", "—"]) func punctuation(_ mark: String) throws {
        let places = try landings(["ha", mark, "a ", "ka"], .init()), between = min(places[0], places[2])...max(places[0], places[2])
        #expect(between.contains(places[1]) && abs(places[1] - (places[0] + places[2]) / 2) < 0.11, "\(places)")
        let end = try landings(["ha", "a", mark], .init())
        #expect(end[2] == end[1], "\(end)")
    }

    @Test("The gap is in pixels of a 720p video at every size, and never over its limits") func offset() throws {
        let line = ["a ", "ha"]
        for height in [720, 1_080, 2_160] {
            let plain = try landings(line, .init(), height: height), unit = Double(height) / 720
            for (offset, pixels) in [(4.0, 4.0), (-4, -4), (100, 8), (-100, -4), (.nan, 0)] {
                let moved = try landings(line, .init(contactOffsetPx: offset), height: height)
                #expect(zip(plain, moved).allSatisfy { abs($0 - $1 - pixels * unit) < 0.11 }, "\(height): \(offset)")
            }
        }
    }

    @Test("An icon lands with its paint, so a flat one comes as close as a tall one") func paint() throws {
        let flat = try icon(("m -100 -20 l 100 -20 100 20 -100 20", 1)), tall = try icon(("m -100 -100 l 100 -100 100 100 -100 100", 1))
        let one = try landings(["a"], .init(), icon: flat)[0], other = try landings(["a"], .init(), icon: tall)[0]
        // 80 units of paint less below the middle, and 100 units are 10 pixels of a 720p video.
        #expect(abs(one - other - 8 * 1.5) < 0.11, "\(one), \(other)")
    }

    @Test("Every layout of the page has a guide that lands on the letters, also beside a column", arguments: KaraokeLayoutMode.allCases) func layouts(_ layout: KaraokeLayoutMode) throws {
        let document = KaraokeDocument(lines: [KaraokeLine(index: 0, startMs: 0, endMs: 1_200, text: "一の木", romaji: "ichi no ki", translation: "", syllables: [
            KaraokeSyllable(text: "一", romaji: "i", durationCs: 40), KaraokeSyllable(text: "の", romaji: "no", durationCs: 40), KaraokeSyllable(text: "木", romaji: "ki", durationCs: 40),
        ])])
        func shapes(_ motion: KaraokeGuideMotion?) -> [ScriptEvent] {
            var config = KaraokeRenderConfig()
            (config.layout, config.tagStyle, config.animation) = (layout, .kf, KaraokeAnimation(fillEffect: .bouncingBallGuide, guideMotion: motion))
            return KaraokeEngine.render(document, config: config).events.filter { $0.rawText.contains("\\p1") }.map { ScriptEvent("Dialogue: 0,0:00:00.00,0:00:01.00,\($0.style),,0,0,0,,\($0.rawText)") }
        }
        let new = shapes(.init()), before = shapes(.plain)
        #expect(!new.isEmpty && new.count == before.count && new != before && before == shapes(nil))
        #expect(new.allSatisfy { !$0.numbers("move").isEmpty && !$0.text.contains("nan") })
    }

    // MARK: Files of before

    @Test("A file without the option has the guide of before, and a new one keeps all of it") func storage() throws {
        func read(_ json: String) throws -> KaraokeGuideMotion { try JSONDecoder().decode(KaraokeGuideMotion.self, from: Data(json.utf8)) }
        #expect(try read("{}") == .plain && read("{\"pushesDown\": true}") == .init(pushesDown: true, opticalHitboxEnabled: false))
        #expect(KaraokeGuideMotion().opticalHitboxEnabled && !KaraokeGuideMotion().isEmpty && KaraokeGuideMotion.plain.isEmpty)
        let new = KaraokeGuideMotion(spins: true, contactOffsetPx: -2.5, guidePartColorOverrides: ["Ring": ASSColor(red: 1, green: 2, blue: 3)])
        #expect(try JSONDecoder().decode(KaraokeGuideMotion.self, from: JSONEncoder().encode(new)) == new)
        #expect(try read("{\"opticalHitboxEnabled\": true, \"contactOffsetPx\": 400}").contactOffsetPx == 8 && read("{\"contactOffsetPx\": \"wide\"}") == .plain)
        // What does not have it does not mention it, so the file of an older preset is the same one.
        let older = String(decoding: try JSONEncoder().encode(KaraokeGuideMotion(spins: true, opticalHitboxEnabled: false)), as: UTF8.self)
        #expect(!older.contains("optical") && !older.contains("contact") && !older.contains("Color"))
    }

    // MARK: Pictures

    @Test("A small subject in a large transparent picture gives the icon that the subject alone gives", arguments: [(40, 700), (900, 60)])
    func trims(_ left: Int, _ top: Int) throws {
        func picture(_ side: Int, _ x: Int, _ y: Int) -> Data {
            let context = TestPicture.context(side, side)
            context.setFillColor(TestPicture.color("#E03030"))
            context.fillEllipse(in: CGRect(x: x, y: y, width: 180, height: 180))
            context.setFillColor(TestPicture.color("#2040E0"))
            context.fill(CGRect(x: x + 60, y: y + 60, width: 60, height: 60))
            return TestPicture.data(context)
        }
        func icon(_ data: Data) throws -> (CompositeVectorIcon, KaraokeImageVectorImporter.Source) {
            let source = try KaraokeImageVectorImporter.source(from: data, name: "Dot")
            return (try KaraokeImageVectorImporter.icon(from: source, options: .init(mode: .smooth)).icon, source)
        }
        let (alone, _) = try icon(picture(180, 0, 0)), (padded, source) = try icon(picture(1_800, left, top))
        #expect(!source.isOpaque && source.width == 1_800 && max(source.picture.width, source.picture.height) > 150, "Read again at a useful size: \(source.picture.width)")
        for icon in [alone, padded] {
            let box = try #require(KaraokeOpticalHitbox(icon)).bounds
            #expect((190...201).contains(box.width) && (190...201).contains(box.height) && abs(box.midX) <= 1.5 && abs(box.midY) <= 1.5, "\(box)")
        }
        #expect(padded.colors.count == 2 && abs(padded.vertexCount - alone.vertexCount) <= 24, "\(padded.vertexCount), \(alone.vertexCount)")
    }
}
