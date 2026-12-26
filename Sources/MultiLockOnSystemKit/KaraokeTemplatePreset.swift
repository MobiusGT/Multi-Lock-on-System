import Foundation

// MARK: - 19d-3a Effects that come with the app

/// Karaoke templates for lines that have none. They are the same `code` and `template` lines that Aegisub has, so an exported script
/// can be opened and applied there too. Sizes are pixels of a 1080p video.
public enum KaraokeTemplatePreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case sparkleTrail, heartsAndPetals, starburstPop, characterSpinIn

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .sparkleTrail: "Sparkle Trail"
        case .heartsAndPetals: "Hearts and Petals"
        case .starburstPop: "Starburst Pop"
        case .characterSpinIn: "Character Spin-In"
        }
    }

    /// The template lines for some styles. `primaryHex` fills what was sung, and `accentHex` is for the shapes. The next syllables have
    /// the secondary color of their style.
    public func templates(styles: [String], primaryHex: String, accentHex: String) -> [KaraokeScriptEvent] {
        let primary = ASSExporter.assColorCode(fromHex: primaryHex) ?? "&HFFFFFF&", accent = ASSExporter.assColorCode(fromHex: accentHex) ?? "&HFFFFFF&"
        // The colors are in a line of each style, so two songs of a script can have their own.
        let colors = #"primary, accent, following = "\#(primary)", "\#(accent)", _G.color_from_style(line.styleref.color2); "#
            + "px, sx, sy = meta.res_y / 1080, line.styleref.scale_x / 100, line.styleref.scale_y / 100; math.randomseed(line.i)"
        let sung = #"fxgroup.sung, fxgroup.untimed = syl.text_spacestripped ~= "", syl.text_spacestripped ~= "" and syl.duration <= 0"#
        func event(_ effect: String, _ text: String, _ style: String, layer: Int = 0) -> KaraokeScriptEvent {
            KaraokeScriptEvent(isComment: true, layer: layer, startMs: 0, endMs: 0, style: style, effect: effect, text: text)
        }
        return code.map { event("code once", $0, styles.first ?? "Default") } + styles.flatMap { style in
            [event("code line", colors, style), event("code syl", sung, style)] + rows.map { event($0.effect, $0.text, style, layer: $0.layer) }
                + [event("template furi notext", Self.text(Self.place), style, layer: 1)]
        }
    }

    private static let place = #"\an5\pos($center,$middle)"#

    /// A syllable that fills while it is sung. One row for the whole line, so nothing flickers between two rows.
    private static func text(_ tags: String) -> String {
        #"{\#(tags)\1c!primary!\2c!following!\fad(200,200)}{\k!$start/10!\kf$kdur}!syl.text_spacestripped!"#
    }

    // Shapes are in a box that begins at 0, because players don't agree on what is left of it.
    private static let star = "m 10 0 b 11 7 13 9 20 10 b 13 11 11 13 10 20 b 9 13 7 11 0 10 b 7 9 9 7 10 0"
    private static let heart = "m 10 18 b 4 13 0 10 0 6 b 0 2 3 0 5 0 b 8 0 10 2 10 4 b 10 2 12 0 15 0 b 17 0 20 2 20 6 b 20 10 16 13 10 18"
    private static let petal = "m 10 0 b 16 5 17 13 10 20 b 3 13 4 5 10 0"
    private static let burst = "m 10 0 l 12 7 l 20 7 l 14 12 l 16 20 l 10 15 l 4 20 l 6 12 l 0 7 l 8 7"
    private static let diamond = "m 5 0 l 10 8 l 5 16 l 0 8"

    /// Every name is used by one effect only, because all songs of a script share them.
    private var code: [String] {
        /// A shape that moves, turns and fades: `at` and `life` in milliseconds, `size` in percent of the box above.
        let shape = #"function shape(drawing, color, x, y, to_x, to_y, size, turn, life) "#
            + #"return string.format("{\\an5\\move(%.1f,%.1f,%.1f,%.1f)\\bord0\\shad0\\blur0.6\\1c%s\\fscx%d\\fscy%d\\frz%d\\fad(60,%d)"#
            + #"\\t(\\frz%d\\fscx%d\\fscy%d)\\p1}%s", x, y, to_x, to_y, color, size, size, turn, life / 2, turn + 90, size / 4, size / 4, drawing) end"#
        let random = "function between(low, high) return low + math.random() * (high - low) end"
        switch self {
        case .sparkleTrail:
            // 19g: 12 to 26 pixels of a 720p video. Smaller ones were only dots there. `px` counts pixels of 1080p.
            return [random, shape, #"sparkle_star = "\#(Self.star)""#, "function sparkle() "
                + "local at, life = (j - 1) / maxj, between(350, 600); "
                + "local x, y = line.left + syl.left + at * syl.width, line.middle + between(-0.45, 0.45) * line.height; "
                + #"retime("presyl", at * syl.duration, at * syl.duration + life); "#
                + "return shape(sparkle_star, accent, x, y, x + between(-14, 14) * px, y + between(4, 26) * px, between(90, 195) * px, between(0, 90), life) end"]
        case .heartsAndPetals:
            return [random, shape, #"petal_shapes = {"\#(Self.heart)", "\#(Self.petal)"}"#, "function float() "
                + "local at, life = between(0, 0.8) * syl.duration, between(900, 1500); "
                + "local x, y = line.left + syl.left + between(0, 1) * syl.width, line.middle - between(0, 0.3) * line.height; "
                + #"retime("presyl", at, at + life); "#
                + "return shape(petal_shapes[j % 2 + 1], j % 2 == 0 and accent or primary, x, y, x + between(-40, 40) * px, y - between(60, 120) * px, "
                + "between(70, 130) * px, between(-40, 40), life) end"]
        case .starburstPop:
            return [random, shape, #"burst_star = "\#(Self.burst)""#, "function burst() "
                + "local angle, reach = (j - 1 + between(-0.2, 0.2)) / maxj * 2 * math.pi, between(0.7, 1) * (syl.width / 2 + 60 * px); "
                + "local x, y = line.left + syl.center, line.middle; "
                + #"retime("presyl", 0, 500); "#
                + "return shape(burst_star, accent, x, y, x + math.cos(angle) * reach, y + math.sin(angle) * reach * 0.7, between(60, 110) * px, between(0, 70), 500) end",
            ]
        case .characterSpinIn:
            return [random, shape, #"diamond = "\#(Self.diamond)""#,
                "function delay() return math.floor(math.min(300, line.duration / 4) * math.min(1, math.max(0, syl.left) / math.max(1, line.width))) end",
                #"function spin() local late = delay(); retime("line", late, 0); local at = math.max(0, syl.start_time - late); "#
                    + #"return string.format("{\\an5\\pos(%.1f,%d)\\1c%s\\fad(80,200)\\frz-180\\fscx0\\fscy0\\t(0,350,0.6,\\frz0\\fscx%d\\fscy%d)"#
                    + #"\\t(%d,%d,\\1c%s)}%s", line.left + syl.center, line.middle, following, sx * 100, sy * 100, at, at + 80, primary, syl.text_spacestripped) end"#,
                #"function flash() local late, x, y = delay() + 250, line.left + syl.center, line.middle - 0.35 * line.height; retime("preline", late, late + 400); "#
                    + "return shape(diamond, accent, x, y, x, y - 18 * px, between(80, 130) * px, 0, 400) end"]
        }
    }

    private var rows: [(effect: String, text: String, layer: Int)] {
        let pulse = #"\t($start,$mid,\fscx!sx*108!\fscy!sy*108!)\t($mid,$end,\fscx!sx*100!\fscy!sy*100!)"#
        let pop = #"\t($start,!$start+50!,\fscx!sx*128!\fscy!sy*128!)\t(!$start+50!,!$start+260!,\fscx!sx*100!\fscy!sy*100!)"#
        return switch self {
        case .sparkleTrail:
            [("template syl notext fxgroup sung", Self.text(Self.place + pulse), 1),
             ("template syl noblank notext loop 4", "!maxloop(math.min(14, math.max(4, math.ceil(syl.width / px / 16))))!!sparkle()!", 2)]
        case .heartsAndPetals:
            [("template syl notext fxgroup sung", Self.text(Self.place + pulse), 1), ("template syl noblank notext loop 4", "!float()!", 2)]
        case .starburstPop:
            [("template syl notext fxgroup sung", Self.text(Self.place + pop), 1), ("template syl noblank notext loop 8", "!burst()!", 0)]
        case .characterSpinIn:
            [("template syl char noblank notext", "!spin()!", 1), ("template syl notext fxgroup untimed", Self.text(Self.place), 1),
             ("template syl char noblank notext", "!flash()!", 2)]
        }
    }
}

extension ImportedKaraokeBlock {
    /// Gives the song one of the effects of the app in place of its own. `ImportedKaraokeBlockEngine.reapply` makes it.
    public mutating func setTemplates(_ preset: KaraokeTemplatePreset, primaryHex: String, accentHex: String) {
        var styles: [String] = []
        for line in lines where !styles.contains(line.event.style) { styles.append(line.event.style) }
        templates = preset.templates(styles: styles, primaryHex: primaryHex, accentHex: accentHex)
    }

    /// A song of the lines that were timed in the app. Nil when none of them shows karaoke.
    /// - Parameter options: Of the export that the song is for, because its size and margins are the ones of the effect.
    public init?(
        cues: [ExportableSubtitleCue], preset: KaraokeTemplatePreset, primaryHex: String, accentHex: String, name: String = "", section: SongSection = .none,
        options: SubtitleExportOptions = SubtitleExportOptions()
    ) {
        let cues = cues.filter { $0.shownKaraoke != nil && !$0.isNoise }.sorted { $0.startMs < $1.startMs }
        guard !cues.isEmpty else { return nil }
        let frame = ASSExporter.frame(options)
        let looks = CueKaraokeStyles(cues, playResX: frame.playResX, playResY: frame.playResY, marginLR: frame.marginLR, marginV: frame.marginV)
        // The glow is a line of its own in the usual export. An effect has its shapes instead.
        var styles = looks.lines.compactMap { KaraokeScriptStyle(line: $0) }.filter { !$0.name.hasSuffix(CueKaraokeStyles.glowSuffix) }
        let lines = cues.compactMap { cue -> ImportedKaraokeLine? in
            guard var karaoke = cue.shownKaraoke else { return nil }
            var style = looks.name(of: karaoke.style)
            if cue.zone == .top {
                let bottom = style
                style += " Top"
                if !styles.contains(where: { $0.name == style }), var top = styles.first(where: { $0.name == bottom }) {
                    top.name = style
                    top.fields[18] = "8"
                    styles.append(top)
                }
            }
            let start = cue.frameTiming?.assStartMs(at: cue.startMs) ?? cue.startMs, end = cue.frameTiming?.assEndMs(at: cue.endMs) ?? cue.endMs
            karaoke.leadCs = max(0, karaoke.leadCs + (cue.startMs - start + 5) / 10)
            // Karaskel puts all syllables in one row.
            for index in karaoke.syllables.indices { karaoke.syllables[index].text = karaoke.syllables[index].text.components(separatedBy: .newlines).joined(separator: " ") }
            let actor = cue.speakerLabel.components(separatedBy: CharacterSet(charactersIn: ",").union(.newlines)).joined(separator: " ")
            return ImportedKaraokeLine(event: KaraokeScriptEvent(
                isComment: true, startMs: start, endMs: end, style: style, actor: actor, effect: "karaoke", text: karaoke.sourceText
            ), sourceCueID: cue.cueID)
        }
        self.init(
            name: name.isEmpty ? preset.title : name, section: section,
            scriptInfo: [
                "ScriptType: v4.00+", "WrapStyle: 0", "ScaledBorderAndShadow: yes", "YCbCr Matrix: TV.709", "PlayResX: \(frame.playResX)",
                "PlayResY: \(frame.playResY)", "LayoutResX: \(frame.playResX)", "LayoutResY: \(frame.playResY)",
            ],
            styles: styles.map(\.line), lines: lines, needsReapply: true
        )
        setTemplates(preset, primaryHex: primaryHex, accentHex: accentHex)
    }
}
