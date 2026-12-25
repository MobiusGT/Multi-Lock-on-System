import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("S-057 KaraokeEngine, CoreText Advance Metrics & ASS LayoutRes")
struct KaraokeEngineTests {
    // MARK: Fixtures

    private static let kana = ["あ", "い", "う", "え", "お", "か", "き", "く", "け", "こ", "さ", "し",
                               "す", "せ", "そ", "た", "ち", "つ", "て", "と", "な", "に", "ぬ", "ね"]
    private static let romaji = ["a", "i", "u", "e", "o", "ka", "ki", "ku", "ke", "ko", "sa", "shi",
                                 "su", "se", "so", "ta", "chi", "tsu", "te", "to", "na", "ni", "nu", "ne"]

    /// `君の声、きこえる` with ruby on 君 and 声, an attached comma, and durations (270 cs) that do not
    /// match the 300 cs event so `fittedDurations` must rescale them.
    private static func rubyLine(index: Int = 0, startMs: Int = 1_000, endMs: Int = 4_000) -> KaraokeLine {
        KaraokeLine(
            index: index,
            startMs: startMs,
            endMs: endMs,
            text: "君(きみ)の声(こえ)、きこえる",
            japanese: "君の声、きこえる",
            romaji: "kimi no koe, kikoeru",
            translation: "I can hear your voice",
            syllables: [
                KaraokeSyllable(text: "き", romaji: "ki", durationCs: 30, rubyIndex: 0),
                KaraokeSyllable(text: "み", romaji: "mi", durationCs: 30, rubyIndex: 0),
                KaraokeSyllable(text: "の", romaji: "no", durationCs: 30, spaceBefore: true),
                KaraokeSyllable(text: "こ", romaji: "ko", durationCs: 30, rubyIndex: 1, spaceBefore: true),
                KaraokeSyllable(text: "え", romaji: "e", durationCs: 30, rubyIndex: 1),
                KaraokeSyllable(text: "、", romaji: ",", moraCount: 0),
                KaraokeSyllable(text: "き", romaji: "ki", durationCs: 30, spaceBefore: true),
                KaraokeSyllable(text: "こ", romaji: "ko", durationCs: 30),
                KaraokeSyllable(text: "え", romaji: "e", durationCs: 30),
                KaraokeSyllable(text: "る", romaji: "ru", durationCs: 30),
            ],
            rubySpans: [
                KaraokeRubySpan(base: "君", reading: "きみ", firstSyllable: 0, syllableCount: 2),
                KaraokeRubySpan(base: "声", reading: "こえ", firstSyllable: 3, syllableCount: 2),
            ]
        )
    }

    /// 24 one-em kana (24 em > the 20 em 1080p column capacity), so vertical layouts split into two columns.
    private static func longLine(wordStartAt: Int? = nil, replacing: (index: Int, text: String)? = nil) -> KaraokeLine {
        let syllables = kana.indices.map { k in
            KaraokeSyllable(
                text: replacing?.index == k ? replacing!.text : kana[k],
                romaji: romaji[k],
                durationCs: 10,
                spaceBefore: k == wordStartAt
            )
        }
        return KaraokeLine(index: 0, startMs: 0, endMs: 2_400, text: syllables.map(\.text).joined(),
                           romaji: romaji.joined(separator: " "), syllables: syllables)
    }

    private static func config(_ layout: KaraokeLayoutMode = .classicFansub, _ tag: KaraokeTagStyle = .k,
                               height: Int = 1080) -> KaraokeRenderConfig {
        var config = KaraokeRenderConfig()
        config.layout = layout
        config.tagStyle = tag
        config.videoHeight = height
        config.videoWidth = height * 16 / 9
        return config
    }

    private static func tags(_ text: String) -> [(tag: String, cs: Int)] {
        text.matches(of: #/\{\\(k[fo]?)(\d+)\}/#).map { (String($0.output.1), Int($0.output.2) ?? -1) }
    }

    private static func positions(_ text: String) -> [(x: Int, y: Int)] {
        text.matches(of: #/\\pos\((-?\d+),(-?\d+)\)/#).map { (Int($0.output.1) ?? -1, Int($0.output.2) ?? -1) }
    }

    private static func visibleText(_ text: String) -> String {
        text.replacing(#/\{[^}]*\}/#, with: "")
    }

    private static func styleFields(_ render: KaraokeRender, _ name: String) -> [String] {
        let line = render.styleLines.first { $0.hasPrefix("Style: \(name),") } ?? ""
        return line.dropFirst("Style: ".count).components(separatedBy: ",")
    }

    private static func expectLayoutResFollowsPlayRes(
        _ script: String, width: Int, height: Int, sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let lines = script.components(separatedBy: "\n")
        let index = lines.firstIndex(of: "PlayResX: \(width)")
        let stylesIndex = lines.firstIndex(of: "[V4+ Styles]")
        #expect(index != nil, "Missing PlayResX: \(width)", sourceLocation: sourceLocation)
        guard let index, let stylesIndex else { return }
        #expect(index < stylesIndex, "PlayRes must sit inside [Script Info]", sourceLocation: sourceLocation)
        #expect(
            Array(lines[index..<min(lines.count, index + 4)])
                == ["PlayResX: \(width)", "PlayResY: \(height)", "LayoutResX: \(width)", "LayoutResY: \(height)"],
            sourceLocation: sourceLocation
        )
        #expect(lines.filter { $0.hasPrefix("LayoutResX:") }.count == 1, sourceLocation: sourceLocation)
        #expect(lines.filter { $0.hasPrefix("LayoutResY:") }.count == 1, sourceLocation: sourceLocation)
    }

    // MARK: Core Text advance metrics

    @Test("Core Text measures Hiragino Sans and Arial against the libass win cell within sane bounds")
    func measuredAdvanceRatiosOnInstalledFonts() {
        let japanese = KaraokeEngine.measuredJapaneseAdvanceRatio(fontName: "Hiragino Sans", fontSize: 60)
        let latin = KaraokeEngine.measuredLatinAdvanceRatio(fontName: "Arial", fontSize: 52)
        print("KaraokeEngineTests measured ratios: Hiragino Sans = \(japanese), Arial = \(latin)")

        // A real measurement, not the silent fallback, and close to the documented estimates.
        #expect(japanese != KaraokeEngine.fallbackJapaneseAdvanceRatio)
        #expect(latin != KaraokeEngine.fallbackLatinAdvanceRatio)
        #expect((0.76...0.86).contains(japanese))
        #expect((0.85...0.95).contains(latin))
        #expect(abs(japanese - KaraokeEngine.fallbackJapaneseAdvanceRatio) < 0.03)
        #expect(abs(latin - KaraokeEngine.fallbackLatinAdvanceRatio) < 0.03)

        // A vertical `@` prefix and the requested size do not change the ratio.
        #expect(KaraokeEngine.measuredJapaneseAdvanceRatio(fontName: "@Hiragino Sans", fontSize: 60) == japanese)
        #expect(abs(KaraokeEngine.measuredJapaneseAdvanceRatio(fontName: "Hiragino Sans", fontSize: 30) - japanese) < 0.01)
        #expect(abs(KaraokeEngine.measuredLatinAdvanceRatio(fontName: "Arial", fontSize: 100) - latin) < 0.01)
    }

    @Test("Unknown, blank and non-finite requests fall back to 0.81 / 0.9")
    func measuredAdvanceRatioFallbacks() {
        for name in ["Definitely Not A Font 9F2C", "", "   ", "@@"] {
            #expect(KaraokeEngine.measuredJapaneseAdvanceRatio(fontName: name, fontSize: 60) == 0.81)
            #expect(KaraokeEngine.measuredLatinAdvanceRatio(fontName: name, fontSize: 52) == 0.9)
        }
        #expect(KaraokeEngine.fallbackJapaneseAdvanceRatio == KaraokeRenderConfig().japaneseAdvanceRatio)
        #expect(KaraokeEngine.fallbackLatinAdvanceRatio == KaraokeRenderConfig().latinAdvanceRatio)
        // Arial has no kana, so the Japanese sample cannot be measured and falls back.
        #expect(KaraokeEngine.measuredJapaneseAdvanceRatio(fontName: "Arial", fontSize: 60) == 0.81)
        // Non-finite sizes still measure at a default optical size.
        #expect(KaraokeEngine.measuredLatinAdvanceRatio(fontName: "Arial", fontSize: .nan) != 0.9)
    }

    @Test("applyMeasuredAdvanceRatios replaces estimates for installed fonts and keeps them otherwise")
    func applyMeasuredAdvanceRatios() {
        var installed = KaraokeRenderConfig()
        installed.applyMeasuredAdvanceRatios()
        #expect(installed.japaneseAdvanceRatio
            == KaraokeEngine.measuredJapaneseAdvanceRatio(fontName: "Hiragino Sans", fontSize: installed.japaneseFontSize))
        #expect(installed.latinAdvanceRatio
            == KaraokeEngine.measuredLatinAdvanceRatio(fontName: "Arial", fontSize: installed.romajiFontSize))
        #expect(installed.japaneseAdvanceRatio != 0.81)
        #expect(installed.latinAdvanceRatio != 0.9)

        var missing = KaraokeRenderConfig()
        missing.japaneseFontName = "Missing JP Face 7A1B"
        missing.romajiFontName = "Missing Latin Face 7A1B"
        missing.japaneseAdvanceRatio = 1.1
        missing.latinAdvanceRatio = 0.6
        missing.applyMeasuredAdvanceRatios()
        #expect(missing.japaneseAdvanceRatio == 0.81)
        #expect(missing.latinAdvanceRatio == 0.9)
    }

    // MARK: \k / \kf timing

    @Test("fittedDurations keeps exact sums, rescales by duration or mora, and leaves punctuation at zero")
    func fittedDurations() {
        let timed = [KaraokeSyllable(text: "あ", romaji: "a", durationCs: 40),
                     KaraokeSyllable(text: "、", romaji: ",", moraCount: 0),
                     KaraokeSyllable(text: "い", romaji: "i", durationCs: 60)]
        #expect(KaraokeEngine.fittedDurations(timed, totalCs: 100) == [40, 0, 60])
        #expect(KaraokeEngine.fittedDurations(timed, totalCs: 150) == [60, 0, 90])

        let untimed = [KaraokeSyllable(text: "きゃ", romaji: "kya"),
                       KaraokeSyllable(text: "っと", romaji: "tto", moraCount: 2)]
        let byMora = KaraokeEngine.fittedDurations(untimed, totalCs: 301)
        #expect(byMora.reduce(0, +) == 301)
        #expect(byMora == [100, 201])
        #expect(KaraokeEngine.fittedDurations([], totalCs: 50).isEmpty)
        #expect(KaraokeEngine.centiseconds(1_005) == 101)
        #expect(KaraokeEngine.centiseconds(-20) == 0)
    }

    @Test("Romaji and Japanese \\k / \\kf sums match each event exactly", arguments: KaraokeTagStyle.allCases)
    func karaokeSumsMatchEvents(tag: KaraokeTagStyle) {
        let document = KaraokeDocument(lines: [Self.rubyLine(), Self.rubyLine(index: 1, startMs: 4_003, endMs: 7_337)])
        let render = KaraokeEngine.render(document, config: Self.config(.classicFansub, tag))

        for style in [KaraokeEngine.romajiStyle, KaraokeEngine.japaneseStyle] {
            let events = render.events.filter { $0.style == style }
            #expect(events.count == 2)
            for event in events {
                let expected = KaraokeEngine.centiseconds(event.endMs) - KaraokeEngine.centiseconds(event.startMs)
                let found = Self.tags(event.rawText)
                #expect(!found.isEmpty)
                #expect(found.allSatisfy { $0.tag == tag.rawValue })
                #expect(found.reduce(0) { $0 + $1.cs } == expected, "\(style) \(event.rawText)")
            }
        }
        // Ruby readings start after a leading delay and never run past their event.
        for event in render.events where event.style == KaraokeEngine.rubyStyle {
            let total = KaraokeEngine.centiseconds(event.endMs) - KaraokeEngine.centiseconds(event.startMs)
            let found = Self.tags(event.rawText)
            #expect(found.allSatisfy { $0.tag == tag.rawValue })
            #expect(found.reduce(0) { $0 + $1.cs } <= total)
        }
        // The attached comma renders inside the preceding block rather than as its own timed block.
        let romaji = render.events.first { $0.style == KaraokeEngine.romajiStyle }?.rawText ?? ""
        #expect(Self.visibleText(romaji) == "kimi no koe, kikoeru")
        #expect(Self.tags(romaji).count == 9)
    }

    // MARK: Layouts

    @Test("Classic Fansub puts Romaji in the top lane and Japanese plus ruby in the bottom lane")
    func classicFansubLanes() {
        let render = KaraokeEngine.render(KaraokeDocument(lines: [Self.rubyLine()]), config: Self.config())
        #expect(render.playResX == 1920)
        #expect(render.playResY == 1080)

        let romajiStyle = Self.styleFields(render, KaraokeEngine.romajiStyle)
        let japaneseStyle = Self.styleFields(render, KaraokeEngine.japaneseStyle)
        #expect(romajiStyle.count == 23)
        #expect(romajiStyle[1] == "Arial")
        #expect(romajiStyle[18] == "8")  // Alignment: top center
        #expect(japaneseStyle[1] == "Hiragino Sans")
        #expect(japaneseStyle[18] == "2")
        #expect(!render.styleLines.joined().contains("@"))
        #expect(!render.events.contains { $0.rawText.contains("\\frz") })

        let romaji = render.events.filter { $0.style == KaraokeEngine.romajiStyle }
        #expect(romaji.count == 1)
        #expect(Self.positions(romaji[0].rawText).isEmpty)  // flows in the style's top lane

        let japanese = render.events.filter { $0.style == KaraokeEngine.japaneseStyle }
        #expect(japanese.count == 1)
        #expect(japanese[0].rawText.hasPrefix("{\\an2\\pos(960,"))
        #expect(Self.visibleText(japanese[0].rawText) == "君の声、きこえる")
        let base = Self.positions(japanese[0].rawText).first
        #expect(base.map { $0.y > 540 && $0.y <= 1080 - 54 } == true)

        let ruby = render.events.filter { $0.style == KaraokeEngine.rubyStyle }
        #expect(ruby.map { Self.visibleText($0.rawText) } == ["きみ", "こえ"])
        for event in ruby {
            guard let point = Self.positions(event.rawText).first, let base else {
                Issue.record("Missing \\pos in \(event.rawText)")
                continue
            }
            #expect(point.y < base.y)  // ruby sits above its base
        }
        #expect(render.events.contains { $0.style == KaraokeEngine.translationStyle && $0.rawText == "I can hear your voice" })
    }

    @Test("Vertical layouts use one @ font (never @@), \\frz-90 columns and the chosen edge",
          arguments: [KaraokeLayoutMode.verticalLeft, .verticalRight])
    func verticalFontsAndRotation(layout: KaraokeLayoutMode) {
        var config = Self.config(layout)
        config.japaneseFontName = "@Hiragino Sans"
        let render = KaraokeEngine.render(KaraokeDocument(lines: [Self.rubyLine()]), config: config)

        #expect(Self.styleFields(render, KaraokeEngine.japaneseStyle)[1] == "@Hiragino Sans")
        #expect(Self.styleFields(render, KaraokeEngine.rubyStyle)[1] == "@Hiragino Sans")
        #expect(Self.styleFields(render, KaraokeEngine.romajiStyle)[1] == "Arial")
        #expect(!render.styleLines.joined().contains("@@"))

        let japanese = render.events.filter { $0.style == KaraokeEngine.japaneseStyle }
        #expect(!japanese.isEmpty)
        for event in japanese {
            #expect(event.rawText.hasPrefix("{\\an4\\pos("))
            #expect(event.rawText.contains("\\frz-90"))
            #expect(Self.visibleText(event.rawText).contains("︑"))  // 、 maps to its vertical form
            let x = Self.positions(event.rawText).first?.x ?? -1
            #expect(layout == .verticalRight ? x > 960 : (0..<960).contains(x))
        }
        for event in render.events where event.style == KaraokeEngine.rubyStyle {
            #expect(event.rawText.hasPrefix("{\\an5\\pos("))
            #expect(event.rawText.contains("\\frz-90"))
        }

        #expect(KaraokeEngine.verticalFontName("Hiragino Sans") == "@Hiragino Sans")
        #expect(KaraokeEngine.verticalFontName("@@ Hiragino Sans") == "@Hiragino Sans")
        #expect(KaraokeEngine.verticalFontName("@") == "@Hiragino Sans")
        #expect(KaraokeEngine.verticalForms("「A-1」…") == "﹁Ａ︲１﹂︙")
    }

    @Test("Vertical columns break at a nearby word start and carry the first column's sweep as a delay")
    func verticalColumnsPreferWordStarts() {
        let render = KaraokeEngine.render(KaraokeDocument(lines: [Self.longLine(wordStartAt: 14)]),
                                          config: Self.config(.verticalRight))
        let columns = render.events.filter { $0.style == KaraokeEngine.japaneseStyle }
        #expect(columns.count == 2)
        guard columns.count == 2 else { return }
        #expect(Self.visibleText(columns[0].rawText) == Self.kana[..<14].joined())
        #expect(Self.visibleText(columns[1].rawText) == Self.kana[14...].joined())

        let first = Self.tags(columns[0].rawText)
        let second = Self.tags(columns[1].rawText)
        #expect(first.reduce(0) { $0 + $1.cs } == 140)
        #expect(second.first?.cs == 140)  // leading delay = column 1 sweep
        #expect(second.reduce(0) { $0 + $1.cs } == 240)
        // Columns read right to left.
        let x0 = Self.positions(columns[0].rawText).first?.x ?? 0
        let x1 = Self.positions(columns[1].rawText).first?.x ?? 0
        #expect(x1 < x0)
    }

    @Test("Kinsoku: a column never starts with ー, small kana, iteration marks or closing punctuation")
    func verticalColumnsRespectKinsoku() {
        for mark in ["ー", "ょ", "々", "」", "。"] {
            let render = KaraokeEngine.render(KaraokeDocument(lines: [Self.longLine(replacing: (12, mark))]),
                                              config: Self.config(.verticalLeft))
            let columns = render.events.filter { $0.style == KaraokeEngine.japaneseStyle }.map { Self.visibleText($0.rawText) }
            #expect(columns.count == 2)
            let vertical = KaraokeEngine.verticalForms(mark)
            #expect(columns.dropFirst().allSatisfy { !$0.hasPrefix(vertical) }, "\(mark): \(columns)")
            #expect(columns.joined() == KaraokeEngine.verticalForms(Self.longLine(replacing: (12, mark)).text))
        }
    }

    @Test("Every \\pos stays inside the title-safe area",
          arguments: KaraokeLayoutMode.allCases, [1080, 720])
    func positionsStayInsideSafeArea(layout: KaraokeLayoutMode, height: Int) {
        let config = Self.config(layout, height: height)
        let document = KaraokeDocument(lines: [Self.rubyLine(), Self.longLine(wordStartAt: 14)])
        let render = KaraokeEngine.render(document, config: config)
        let width = height * 16 / 9
        let marginX = Int((Double(width) * 0.05).rounded())
        let marginY = Int((Double(height) * 0.05).rounded())

        let points = render.events.flatMap { Self.positions($0.rawText) }
        #expect(points.count >= 3)
        for point in points {
            #expect((marginX...(width - marginX)).contains(point.x), "x \(point.x) at \(width)x\(height)")
            #expect((marginY...(height - marginY)).contains(point.y), "y \(point.y) at \(width)x\(height)")
        }
    }

    // MARK: Script, merge package and ASSExporter LayoutRes

    @Test("KaraokeEngine.script writes LayoutRes right after PlayRes and one Dialogue per event")
    func standaloneScriptHeader() {
        let document = KaraokeDocument(lines: [Self.rubyLine()])
        let config = Self.config(.verticalRight, height: 720)
        let script = KaraokeEngine.script(document, config: config)
        let render = KaraokeEngine.render(document, config: config)

        Self.expectLayoutResFollowsPlayRes(script, width: 1280, height: 720)
        #expect(script.contains("Style: Karaoke-Japanese,@Hiragino Sans,40,"))
        #expect(script.components(separatedBy: "\n").filter { $0.hasPrefix("Dialogue: ") }.count == render.events.count)
        #expect(script.hasSuffix("\n"))
    }

    @Test("mergePackage mirrors render output for extraASSBundles")
    func mergePackageMatchesRender() {
        let document = KaraokeDocument(lines: [Self.rubyLine()])
        let package = KaraokeEngine.mergePackage(document, config: Self.config())
        let render = KaraokeEngine.render(document, config: Self.config())
        #expect(package.playResX == 1920)
        #expect(package.playResY == 1080)
        #expect(package.rawStyleLines == render.styleLines)
        #expect(package.events == render.events)
        #expect(!package.isEmpty)
    }

    @Test("ASSExporter emits LayoutResX/Y right after PlayResX/Y on standard exports",
          arguments: [1080, 720])
    func assExporterLayoutResStandard(height: Int) {
        let size = (width: height * 16 / 9, height: height)
        let cues = [ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 3_000, text: "Hold position.")]
        let standard = ASSExporter.render(cues, options: SubtitleExportOptions(videoWidth: size.width, videoHeight: size.height))
        Self.expectLayoutResFollowsPlayRes(standard, width: size.width, height: size.height)

        let draft = ASSExporter.render(cues, options: SubtitleExportOptions(
            videoWidth: size.width, videoHeight: size.height, isAIDraft: true))
        #expect(draft.contains("; DRAFT:"))
        Self.expectLayoutResFollowsPlayRes(draft, width: size.width, height: size.height)
    }

    @Test("ASSExporter keeps one LayoutRes pair after PlayRes when merging a karaoke bundle")
    func assExporterLayoutResWithKaraokeBundle() {
        let cues = [ExportableSubtitleCue(index: 1, startMs: 10_000, endMs: 12_000, text: "Hold position.")]
        let document = KaraokeDocument(lines: [Self.rubyLine()])
        let package = KaraokeEngine.mergePackage(document, config: Self.config())
        let merged = ASSExporter.render(cues, options: SubtitleExportOptions(extraASSBundles: [package]))

        Self.expectLayoutResFollowsPlayRes(merged, width: 1920, height: 1080)
        let lines = merged.components(separatedBy: "\n")
        for style in [KaraokeEngine.romajiStyle, KaraokeEngine.japaneseStyle, KaraokeEngine.rubyStyle, KaraokeEngine.translationStyle] {
            #expect(lines.contains { $0.hasPrefix("Style: \(style),") }, "missing \(style)")
        }
        let dialogue = lines.filter { $0.hasPrefix("Dialogue: ") }
        #expect(dialogue.count == 1 + package.events.count)
        #expect(dialogue.contains { $0.contains(",Karaoke-Japanese,") && $0.contains("\\pos(960,") })
        #expect(dialogue.contains { $0.contains(",Default,") && $0.hasSuffix("Hold position.") })
    }
}
