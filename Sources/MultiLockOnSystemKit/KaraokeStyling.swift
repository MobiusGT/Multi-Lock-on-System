import Foundation

// MARK: - 19d Karaoke styles

/// How karaoke looks: the font, the color of what was sung and what comes next, the outline and an optional glow behind it.
/// Sizes are pixels of a 1080p video.
public struct KaraokeStyle: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var name: String
    public var fontName: String
    public var fontSize: Double
    public var isBold: Bool
    public var isItalic: Bool
    /// `PrimaryColour`: syllables that were sung, `#RRGGBB`.
    public var primaryHex: String
    /// `SecondaryColour`: syllables that come next.
    public var secondaryHex: String
    public var outlineHex: String
    /// Empty for no glow.
    public var glowHex: String
    public var outlineWidth: Double
    public var shadowDepth: Double
    /// How far the glow reaches.
    public var glowSize: Double
    /// 19d-2: nil for a style that does not move, so such a style is stored as it always was.
    private var animationStack: KaraokeAnimation?

    public var id: String { name }
    public var hasGlow: Bool { !glowHex.isEmpty && glowSize > 0 }

    /// 19d-2: how the line and its syllables move.
    public var animation: KaraokeAnimation {
        get { animationStack ?? .none }
        set { animationStack = newValue.isEmpty ? nil : newValue }
    }

    /// The same look with another animation.
    public func animated(_ animation: KaraokeAnimation) -> Self {
        var copy = self
        copy.animation = animation
        return copy
    }

    /// This style for a line that had another one. A style without an animation is only a look, so the line goes on moving as before.
    public func replacing(_ old: KaraokeStyle) -> Self { animation.isEmpty ? animated(old.animation) : self }

    public init(
        name: String = "Classic Fansub", fontName: String = "Arial", fontSize: Double = 52, isBold: Bool = false, isItalic: Bool = false,
        primaryHex: String = "#5EC8FF", secondaryHex: String = "#FFFFFF", outlineHex: String = "#141414", glowHex: String = "",
        outlineWidth: Double = 2.5, shadowDepth: Double = 1, glowSize: Double = 0, animation: KaraokeAnimation = .none
    ) {
        (self.name, self.fontName, self.fontSize, self.isBold, self.isItalic) = (name, fontName, fontSize, isBold, isItalic)
        (self.primaryHex, self.secondaryHex, self.outlineHex, self.glowHex) = (primaryHex, secondaryHex, outlineHex, glowHex)
        (self.outlineWidth, self.shadowDepth, self.glowSize) = (outlineWidth, shadowDepth, glowSize)
        self.animation = animation
    }

    /// A field that an older or newer version does not know keeps its usual value.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let usual = KaraokeStyle()
        func text(_ key: CodingKeys, _ fallback: String) -> String { (try? c.decodeIfPresent(String.self, forKey: key)) ?? fallback }
        func number(_ key: CodingKeys, _ fallback: Double) -> Double { (try? c.decodeIfPresent(Double.self, forKey: key)) ?? fallback }
        func flag(_ key: CodingKeys) -> Bool { (try? c.decodeIfPresent(Bool.self, forKey: key)) ?? false }
        self.init(
            name: text(.name, usual.name), fontName: text(.fontName, usual.fontName), fontSize: number(.fontSize, usual.fontSize),
            isBold: flag(.isBold), isItalic: flag(.isItalic), primaryHex: text(.primaryHex, usual.primaryHex),
            secondaryHex: text(.secondaryHex, usual.secondaryHex), outlineHex: text(.outlineHex, usual.outlineHex),
            glowHex: text(.glowHex, ""), outlineWidth: number(.outlineWidth, usual.outlineWidth),
            shadowDepth: number(.shadowDepth, usual.shadowDepth), glowSize: number(.glowSize, 0),
            animation: (try? c.decodeIfPresent(KaraokeAnimation.self, forKey: .animationStack)) ?? .none
        )
    }

    // MARK: Presets

    /// The styles that come with the app. The first one is the look of the Karaoke page.
    public static let presets: [KaraokeStyle] = [
        KaraokeStyle(),
        KaraokeStyle(
            name: "Neon Glow", isBold: true, primaryHex: "#FFFFFF", secondaryHex: "#B9C4D6", outlineHex: "#1B1035", glowHex: "#FF4FD8",
            outlineWidth: 2, shadowDepth: 0, glowSize: 6
        ),
        KaraokeStyle(
            name: "Soft Pastel", isItalic: true, primaryHex: "#FFB3D1", secondaryHex: "#FFFFFF", outlineHex: "#5A2A45", outlineWidth: 2.5, // grid: ok ASS outline width, not layout
            shadowDepth: 0
        ),
        KaraokeStyle(
            name: "Gold Stage", isBold: true, primaryHex: "#FFD75E", secondaryHex: "#FFFFFF", outlineHex: "#3A2500", glowHex: "#FF9A2E",
            outlineWidth: 3, shadowDepth: 1, glowSize: 4 // grid: ok ASS outline width, not layout
        ),
    ]

    /// The styles to choose from: those of the app, then the saved ones. A saved style with the name of another one replaces it.
    public static func choices(saved: [KaraokeStyle]) -> [KaraokeStyle] {
        let names = Set(saved.map(\.name))
        return presets.filter { !names.contains($0.name) } + saved
    }
}

// MARK: The Karaoke page

extension KaraokeRenderConfig {
    var hasGlow: Bool { !glowColorHex.isEmpty && glowSize > 0 }

    /// Takes over a style. Its font is for Romaji and the translation, because Japanese needs one of its own. A style without an
    /// animation leaves the one of the page as it is.
    public mutating func apply(_ style: KaraokeStyle) {
        (highlightColorHex, baseColorHex, outlineColorHex) = (style.primaryHex, style.secondaryHex, style.outlineHex)
        (glowColorHex, glowSize) = (style.glowHex, style.glowSize)
        (outlineWidth, shadowDepth, isBold, isItalic) = (style.outlineWidth, style.shadowDepth, style.isBold, style.isItalic)
        (romajiFontName, romajiFontSize) = (style.fontName, style.fontSize)
        if !style.animation.isEmpty { animation = style.animation }
    }

    /// Whether the page looks exactly like a style.
    public func matches(_ style: KaraokeStyle) -> Bool {
        var styled = self
        styled.apply(style)
        return styled == self
    }

    /// What the page looks like, as a style of its own.
    public func style(named name: String) -> KaraokeStyle {
        KaraokeStyle(
            name: name, fontName: romajiFontName, fontSize: romajiFontSize, isBold: isBold, isItalic: isItalic, primaryHex: highlightColorHex,
            secondaryHex: baseColorHex, outlineHex: outlineColorHex, glowHex: glowColorHex, outlineWidth: outlineWidth,
            shadowDepth: shadowDepth, glowSize: glowSize, animation: animation
        )
    }
}

// MARK: - The karaoke of a line

/// The syllables of a line with their times and look. It belongs to one text: after an edit of that text it is out of date, and the
/// line shows and exports as a plain one again until it is timed anew.
public struct CueKaraoke: Codable, Equatable, Hashable, Sendable {
    public struct Syllable: Codable, Equatable, Hashable, Sendable {
        /// With the space or punctuation after it, so all syllables together are the text of the line.
        public var text: String
        /// Hundredths of a second, as `.ass` counts them.
        public var durationCs: Int
        /// 19d-3a: nil for the tag of the line. An imported line can mix them.
        public var tagStyle: KaraokeTagStyle?
        /// 19d-3a: what a template draws above the syllable, with the `!` or `<` of karaskel before it. Nil without any.
        public var furigana: String?
        /// 19d-3a: true for a syllable that is sung on the letters of the one before it, `#` in a script. Its text is empty.
        public var joinsLast: Bool?
        /// 19d-3a: other tags and notes between the letters. Nil without any.
        public var overrides: [Override]?

        /// The inside of a `{…}`, and the number of letters before it.
        public struct Override: Codable, Equatable, Hashable, Sendable {
            public var offset: Int
            public var tags: String

            public init(offset: Int, tags: String) { (self.offset, self.tags) = (offset, tags) }
        }

        public init(
            text: String, durationCs: Int, tagStyle: KaraokeTagStyle? = nil, furigana: String? = nil, joinsLast: Bool = false, overrides: [Override] = []
        ) {
            (self.text, self.durationCs, self.tagStyle, self.furigana) = (text, max(0, durationCs), tagStyle, furigana)
            (self.joinsLast, self.overrides) = (joinsLast ? true : nil, overrides.isEmpty ? nil : overrides)
        }
    }

    /// From the start of the line until the first syllable.
    public var leadCs: Int
    public var syllables: [Syllable]
    public var tagStyle: KaraokeTagStyle
    public var style: KaraokeStyle
    /// 19d-3a: the tags of an imported line before its first syllable. Nil without any.
    public var leadTags: String?
    /// 19k: how loud the line is, from its start, for an animation that follows it. Nil without one.
    public var sound: KaraokeSoundEnvelope?

    public init(leadCs: Int = 0, syllables: [Syllable], tagStyle: KaraokeTagStyle = .kf, style: KaraokeStyle = KaraokeStyle()) {
        (self.leadCs, self.syllables, self.tagStyle, self.style) = (max(0, leadCs), syllables, tagStyle, style)
    }

    /// Every syllable gets the same share of a line, for a first look or as a start for manual timing.
    public init?(evenly text: String, durationMs: Int, tagStyle: KaraokeTagStyle, style: KaraokeStyle) {
        let parts = KaraokeSyllabifier.split(text), total = max(0, durationMs) / 10
        guard !parts.isEmpty, total >= parts.count else { return nil }
        self.init(syllables: parts.indices.map {
            Syllable(text: parts[$0], durationCs: ($0 + 1) * total / parts.count - $0 * total / parts.count)
        }, tagStyle: tagStyle, style: style)
    }

    /// 19d-2: how the line and its syllables move.
    public var animation: KaraokeAnimation {
        get { style.animation }
        set { style.animation = newValue }
    }

    public var text: String { syllables.map(\.text).joined() }
    public var durationCs: Int { leadCs + syllables.reduce(0) { $0 + $1.durationCs } }

    /// Whether the times still belong to a text.
    public func fits(_ text: String) -> Bool { !syllables.isEmpty && self.text == text }

    // MARK: Storage

    /// Nil for an empty text and for anything that is not karaoke.
    public init?(rawValue: String) {
        guard !rawValue.isEmpty, let karaoke = try? JSONDecoder().decode(Self.self, from: Data(rawValue.utf8)), !karaoke.syllables.isEmpty
        else { return nil }
        self = karaoke
    }

    public var rawValue: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    // MARK: Changes of the line

    /// The same syllables at the same moments of the video, for a line that starts at another time. What no longer fits before the
    /// first syllable is taken from the syllables themselves.
    public func moved(startByMs delta: Int) -> Self {
        var copy = self, lead = leadCs - Int((Double(delta) / 10).rounded())
        for index in copy.syllables.indices where lead < 0 {
            let taken = min(copy.syllables[index].durationCs, -lead)
            copy.syllables[index].durationCs -= taken
            lead += taken
        }
        copy.leadCs = max(0, lead)
        copy.sound = sound?.from(delta)
        return copy
    }

    /// Both halves of a line that is split at a time after its start, each with its own syllables. A syllable belongs to the half
    /// that most of it is in. Nil when one of the halves would have none.
    public func split(atMs offset: Int) -> (first: CueKaraoke, second: CueKaraoke)? {
        let cut = max(0, offset) / 10
        var time = leadCs, count = 0
        for syllable in syllables {
            guard time + syllable.durationCs / 2 < cut else { break }
            time += syllable.durationCs
            count += 1
        }
        guard count > 0, count < syllables.count else { return nil }
        var first = self, second = self
        first.syllables = Array(syllables[..<count])
        first.syllables[count - 1].durationCs -= min(first.syllables[count - 1].durationCs, max(0, time - cut))
        second.syllables = Array(syllables[count...])
        // The line break or space at the cut belongs to neither half. An imported line can have syllables without text.
        while let last = first.syllables.lastIndex(where: { !$0.text.isEmpty }), first.syllables[last].text.last?.isWhitespace == true {
            first.syllables[last].text.removeLast()
        }
        while let next = second.syllables.firstIndex(where: { !$0.text.isEmpty }), second.syllables[next].text.first?.isWhitespace == true {
            second.syllables[next].text.removeFirst()
        }
        guard !first.text.isEmpty, !second.text.isEmpty else { return nil }
        second.leadTags = nil
        second.leadCs = 0
        second.sound = sound?.from(time * 10)
        return (first, second.moved(startByMs: (cut - time) * 10))
    }

    // MARK: `.ass`

    /// `{\k12}{\kf20}ko{\kf31}no `: the text of the event. `\k`, `\kf` and `\ko` all count from the start of the line.
    func assText(leadCs lead: Int, escape: (String) -> String) -> String {
        (lead > 0 ? "{\\k\(lead)}" : "") + syllables.map { "{\(($0.tagStyle ?? tagStyle).tag)\($0.durationCs)}\(escape($0.text))" }.joined()
    }
}

// MARK: - Styles in `.ass`

/// The styles of the karaoke lines of one export. Lines with the same look share one.
struct CueKaraokeStyles {
    /// "Karaoke" in the name keeps the lines apart from dialogue when the file is opened again.
    static let prefix = "Karaoke "
    static let glowSuffix = " Glow"

    private(set) var lines: [String] = []
    private var names: [KaraokeStyle: String] = [:]
    let canvas: CGSize
    let marginLR: Int
    let marginV: Int

    init(_ cues: [ExportableSubtitleCue], playResX: Int, playResY: Int, marginLR: Int, marginV: Int) {
        (canvas, self.marginLR, self.marginV) = (CGSize(width: playResX, height: playResY), marginLR, marginV)
        var taken: Set<String> = []
        // How a line moves is written into its events, so it needs no style of its own.
        for style in cues.compactMap({ $0.shownKaraoke?.style.animated(.none) }) where names[style] == nil {
            let base = Self.prefix + (KaraokeEngine.fontField(style.name).isEmpty ? "Style" : KaraokeEngine.fontField(style.name))
            var name = base, number = 2
            while !taken.insert(name.lowercased()).inserted {
                name = "\(base) \(number)"
                number += 1
            }
            names[style] = name
            lines += Self.styleLines(style, name: name, scale: Double(playResY) / 1080, margins: "\(marginLR),\(marginLR),\(marginV)")
        }
    }

    func name(of style: KaraokeStyle) -> String { names[style.animated(.none)] ?? "Default" }

    static func pixels(_ value: Double, _ scale: Double) -> Double { max(0, value.isFinite ? min(value, 24) : 0) * scale }
    static func font(_ style: KaraokeStyle, _ scale: Double) -> (name: String, size: Int) {
        let name = KaraokeEngine.fontField(style.fontName)
        return (name.isEmpty ? "Arial" : name, max(8, Int(((style.fontSize.isFinite && style.fontSize > 0 ? min(style.fontSize, 400) : 52) * scale).rounded())))
    }

    static func styleLines(_ style: KaraokeStyle, name: String, scale: Double, margins: String) -> [String] {
        func color(_ hex: String, _ fallback: String) -> String { KaraokeEngine.styleColor(hex, fallback: fallback) }
        func pixels(_ value: Double) -> String { String(format: "%.1f", Self.pixels(value, scale)) }
        let (font, size) = font(style, scale)
        let face = "\(style.isBold ? -1 : 0),\(style.isItalic ? -1 : 0),0,0,100,100,0,0,1"
        // PrimaryColour fills what was sung; SecondaryColour shows it before that.
        var lines = [
            "Style: \(name),\(font),\(size),\(color(style.primaryHex, "&H00FFC85E")),\(color(style.secondaryHex, "&H00FFFFFF")),"
                + "\(color(style.outlineHex, "&H00141414")),&H80000000,\(face),\(pixels(style.outlineWidth)),\(pixels(style.shadowDepth)),2,\(margins),1",
        ]
        if style.hasGlow {
            let glow = color(style.glowHex, "&H00FFFFFF")
            lines.append("Style: \(name)\(glowSuffix),\(font),\(size),\(glow),\(glow),\(glow),&HFF000000,\(face),"
                + "\(pixels(style.outlineWidth + style.glowSize / 2)),0.0,2,\(margins),1")
        }
        return lines
    }

    /// The line, with its glow in a layer below it. Without an animation there is no drawing, clip or movement, so every player
    /// shows it.
    func events(
        _ karaoke: CueKaraoke, start: String, end: String, actor: String, tags: [String], leadCs: Int, playResY: Int, escape: (String) -> String
    ) -> [String] {
        let name = name(of: karaoke.style), text = karaoke.assText(leadCs: leadCs, escape: escape)
        func block(_ tags: [String]) -> String { tags.isEmpty ? "" : "{\(tags.joined())}" }
        let line = "\(start),\(end),\(name),\(actor),0,0,0,,\(block(tags))\(text)"
        guard karaoke.style.hasGlow else { return ["Dialogue: 0,\(line)"] }
        let blur = String(format: "\\blur%.1f", min(KaraokeAnimation.maxBlur, min(karaoke.style.glowSize, 24) * Double(playResY) / 1080))
        return ["Dialogue: 0,\(start),\(end),\(name)\(Self.glowSuffix),\(actor),0,0,0,,\(block(tags + [blur]))\(text)", "Dialogue: 1,\(line)"]
    }
    /// 19d-2: the same line with its effects, for the times that the event has in the file.
    /// - Parameters:
    ///   - isCentered: 19g: in the middle of the picture, for a sample.
    ///   - entry: 19i: where the line is among the others. A choreography takes some of the time around it.
    ///   - isOverParticles: 21i: whether anything of the file draws particles. Nil when only this line counts.
    func animatedEvents(
        _ karaoke: CueKaraoke, startCs: Int, endCs: Int, actor: String, isTop: Bool, isItalic: Bool, leadCs: Int, isCentered: Bool = false,
        entry: KaraokeCueStaging.Entry? = nil, isOverParticles: Bool? = nil, escape: (String) -> String
    ) -> [String] {
        let choreography = karaoke.animation.choreography, place = entry?.place ?? .alone
        let leads: (inMs: Int, outMs: Int) = choreography?.leads(at: place, startMs: startCs * 10) ?? (0, 0)
        let (startCs, endCs, leadCs) = (startCs - leads.inMs / 10, endCs + leads.outMs / 10, leadCs + leads.inMs / 10)
        let style = karaoke.style, scale = canvas.height / 1080, name = name(of: style), font = Self.font(style, scale), total = max(1, endCs - startCs)
        let syllables = KaraokeTimedText.timeline(karaoke.syllables.map { ($0.text, $0.durationCs) }, leadCs: leadCs, totalCs: total)
        let config = RenderedWidthMeasureConfig(
            fontName: font.name, fontSize: Double(font.size), bold: style.isBold, italic: style.isItalic || isItalic, playResX: Int(canvas.width),
            playResY: Int(canvas.height), marginL: marginLR, marginR: marginLR
        )
        // 19i: away from the edge, to the other row or past a line that is there already.
        let lane = choreography?.lane(at: place) == 1 ? Self.laneStep(Double(font.size)) : 0, away = choreography == nil ? 0 : lane + height(of: entry?.neighbors ?? [])
        let y = isCentered ? canvas.height / 2 : isTop ? Double(marginV) + away : canvas.height - Double(marginV) - away
        let layout = KaraokeLineLayout.horizontal(
            syllables, config: config, alignment: isCentered ? 5 : isTop ? 8 : 2, span: Double(marginLR)...max(Double(marginLR) + 1, canvas.width - Double(marginLR)), y: y,
            hasLetters: karaoke.animation.needsLetters, hasInk: karaoke.animation.needsInk
        )
        let outline = Self.pixels(style.outlineWidth, scale), hasGlow = style.hasGlow
        var looks = [KaraokeLineAnimator.Look(
            colors: KaraokeLineAnimator.colors(sung: style.primaryHex, next: style.secondaryHex, outline: style.outlineHex, glow: hasGlow ? style.glowHex : ""),
            outline: outline, shadow: Self.pixels(style.shadowDepth, scale), blur: 0, layer: hasGlow ? 1 : 0
        )]
        if hasGlow {
            looks.insert(.init(outline: outline + Self.pixels(style.glowSize, scale) / 2, shadow: 0, blur: Self.pixels(style.glowSize, scale), layer: 0), at: 0)
        }
        let splits = KaraokeLineAnimator.splits(karaoke.animation, layout)
        var animator = KaraokeLineAnimator(
            animation: karaoke.animation, fill: karaoke.tagStyle, durationCs: total, box: layout.box, canvas: canvas, fontSize: Double(font.size),
            tags: isItalic ? ["\\i1"] : [], alignment: isCentered ? "\\an5" : isTop ? "\\an8" : "", seed: KaraokeDice.seed(karaoke.text), splits: splits,
            place: place
        )
        animator.preventsAutoWrap = !isCentered && !layout.hasSoftWrap // The centered preset sample already uses WrapStyle 2.
        animator.sound = karaoke.sound?.from(-leads.inMs)
        animator.isOverParticles = isOverParticles
        let events = animator.events(
            syllables, layout: layout, anchor: .init(point: CGPoint(x: canvas.width / 2, y: y), isFixed: isCentered || away > 0 || choreography?.hasLanes == true), looks: looks, escape: escape
        )
        return zip(events, hasGlow ? [name + Self.glowSuffix, name] : [name]).flatMap { events, style in
            events.map { event in
                let start = ASSExporter.formatTimestamp((startCs + event.startCs) * 10), end = ASSExporter.formatTimestamp((startCs + event.endCs) * 10)
                return "Dialogue: \(event.layer),\(start),\(end),\(style),\(actor),0,0,0,,\(event.text)"
            }
        }
    }
}

extension ExportableSubtitleCue {
    /// The karaoke that the line shows. A sign, a line of two speakers and a text that was edited since are plain.
    var shownKaraoke: CueKaraoke? {
        guard let karaoke, !isTypeset, !isDualSpeaker, karaoke.fits(text) else { return nil }
        return karaoke
    }
}

// MARK: - Syllables

/// Divides a line into what is sung in one go: a mora of kana or Romaji, a kanji, a Hangul block, or a word of another language.
/// Spaces and punctuation stay with the syllable before them, so nothing of the line is lost.
public enum KaraokeSyllabifier {
    /// - Parameter splitsMorae: Off keeps each word of Romaji in one piece. Kana and kanji have no words, so they are divided anyway.
    /// Splits Latin words word by word: Romaji words into morae, English words whole.
    public static func split(_ text: String, splitsMorae: Bool = true) -> [String] {
        // Pre-scan Latin words in order so word-by-word Romaji vs English classification can use local context.
        var latinWords: [String] = []
        var scanWord = ""
        for character in text {
            if isLatin(character) {
                scanWord.append(character)
            } else {
                if scanWord.contains(where: { $0.isLetter || $0.isNumber }) { latinWords.append(scanWord) }
                scanWord = ""
            }
        }
        if scanWord.contains(where: { $0.isLetter || $0.isNumber }) { latinWords.append(scanWord) }
        let moraePerWord: [[String]?] = splitsMorae ? wordMorae(in: latinWords) : Array(repeating: nil, count: latinWords.count)
        var latinCursor = 0

        var parts: [String] = [], word = "", opening = ""
        func add(_ part: String) {
            parts.append(opening + part)
            opening = ""
        }
        func attach(_ mark: String) {
            if parts.isEmpty || !opening.isEmpty { opening += mark } else { parts[parts.count - 1] += mark }
        }
        func endWord() {
            defer { word = "" }
            guard word.contains(where: { $0.isLetter || $0.isNumber }) else { return attach(word) }
            let splitParts = moraePerWord.indices.contains(latinCursor) ? moraePerWord[latinCursor] : nil
            latinCursor += 1
            for part in splitParts ?? [word] { add(part) }
        }
        var joinsNext = false
        for character in text {
            if isLatin(character) {
                word.append(character)
                continue
            }
            endWord()
            if isSung(character) {
                if joinsNext || extendsLast.contains(character), !parts.isEmpty, opening.isEmpty, parts.last?.last.map(isSung) == true {
                    parts[parts.count - 1].append(character)
                } else {
                    add(String(character))
                }
                joinsNext = character == "っ" || character == "ッ"
            } else {
                joinsNext = false
                // Before the first syllable, or a bracket that opens the next one.
                if opensNext.contains(character) { opening.append(character) } else { attach(String(character)) }
            }
        }
        endWord()
        if !parts.isEmpty { parts[parts.count - 1] += opening }
        return parts
    }

    /// Word-by-word Romaji morae classifier shared by `split(_:splitsMorae:)` and `KaraokeLine.splittingRomaji`.
    /// Romaji words split into morae; English words stay whole (`nil`).
    static func wordMorae(in words: [String]) -> [[String]?] {
        let rawMorae = words.map(morae(of:))
        let lowers = words.map { $0.lowercased() }
        // Whether the line has at least one unmistakable multi-mora or non-English Romaji word.
        let hasClearRomaji = words.indices.contains { idx in
            guard rawMorae[idx] != nil else { return false }
            let lower = lowers[idx]
            return !unambiguousEnglishWords.contains(lower)
                && !ambiguousEnglishWords.contains(lower)
                && !shortSharedEnglishWords.contains(lower)
        }
        let isDefinitelyEnglish: [Bool] = words.indices.map { idx in
            let lower = lowers[idx]
            if rawMorae[idx] == nil { return words[idx].contains(where: \.isLetter) }
            return unambiguousEnglishWords.contains(lower)
        }
        let hasLowercaseWord = words.contains { word in
            word.contains(where: \.isLowercase)
        }
        return words.indices.map { idx in
            guard let parts = rawMorae[idx], parts.count > 1 else { return nil }
            let lower = lowers[idx]
            if unambiguousEnglishWords.contains(lower) { return nil }
            if ambiguousEnglishWords.contains(lower) {
                if !hasClearRomaji { return nil }
                let word = words[idx]
                let isAllCapsInMixedLine = hasLowercaseWord && word == word.uppercased() && word != lower
                let leftEnglish = idx > 0 && isDefinitelyEnglish[idx - 1]
                let rightEnglish = idx + 1 < words.count && isDefinitelyEnglish[idx + 1]
                if isAllCapsInMixedLine || leftEnglish || rightEnglish { return nil }
            }
            return parts
        }
    }

    /// Common English words (with >= 2 phonotactic morae) that must never be split as Japanese Romaji.
    /// Deliberately excludes words that are also common Japanese Romaji (kept in `ambiguousEnglishWords`).
    private static let unambiguousEnglishWords: Set<String> = [
        "an", "in", "on", "one", "see", "too", "home", "some", "hope", "note", "sure", "more", "here",
        "time", "fire", "game", "fade", "made", "save", "wave", "have", "move", "give", "live", "done",
        "gone", "none", "wake", "shake", "bite", "side", "ride", "wide", "hide", "fine", "shine", "wine",
        "bone", "tone", "zone", "nose", "rose", "base", "use", "page", "rage", "huge", "hero", "zero",
        "open", "even", "into", "onto", "upon", "been", "seen", "soon", "moon", "noon", "rain", "pain",
        "main", "gain", "win", "sin", "human", "woman", "seven", "heaven", "again", "begin", "before",
        "beside", "inside", "outside", "reason", "season", "vision", "motion", "emotion", "nation",
        "pure", "wire", "tire", "hire", "shore", "share", "bare", "fare", "rare", "cute", "mute",
        "rude", "dude", "tune", "june", "size", "gaze", "maze", "pose", "safe", "wife", "tea", "sea",
        "die", "tie", "pie", "bee", "fee", "gonna", "wanna", "gotta",
        "gate", "date", "fate", "rate", "fake", "mode", "node", "dive", "five", "tube", "rope",
        "fuse", "muse", "sage", "wage", "fame", "dime", "haze", "daze", "pine", "nine", "vine",
        "tide", "jade", "wade", "kite", "site", "vote", "dune", "vase",
    ]

    /// Words valid in both English and Japanese Romaji (e.g. `you` = よう, `are` = あれ, `tame` = ため).
    /// Stay whole in English phrases or beside English neighbors, and split into morae in Romaji context.
    private static let ambiguousEnglishWords: Set<String> = [
        "you", "are", "make", "take", "same", "name", "tame", "mate", "hate", "dare", "sore", "sake",
        "ware", "hare", "run", "sun", "fun", "man", "men", "ten", "son",
    ]

    /// Single-mora words common in English so pure English lines (`You are here to see me`) aren't
    /// mistaken for having clear Romaji context.
    private static let shortSharedEnglishWords: Set<String> = [
        "a", "i", "be", "do", "go", "he", "me", "no", "so", "to", "we", "she",
    ]

    private static let extendsLast: Set<Character> = Set("ぁぃぅぇぉゃゅょゎァィゥェォャュョヮー")
    private static let opensNext: Set<Character> = Set("「『（【〈《“(")

    /// An apostrophe belongs to its word: `n'` and `don't`. So do the digits of a number.
    private static func isLatin(_ character: Character) -> Bool {
        character == "'" || character == "’" || ((character.isLetter || character.isNumber) && character.unicodeScalars.allSatisfy {
            // 19d-3b: a macron can also be a character of its own behind the letter.
            $0.value < 0x250 || $0 == "\u{304}" || $0 == "\u{302}"
        })
    }

    /// 19d-3b: a long vowel is one mora with its macron, so `tōkyō` is `tō` and `kyō`. Lyrics from other places have them, although the
    /// app itself writes none.
    private static func withoutMacron(_ letter: Character) -> Character {
        switch letter {
        case "ā", "â", "a\u{304}": "a"
        case "ī", "î", "i\u{304}": "i"
        case "ū", "û", "u\u{304}": "u"
        case "ē", "ê", "e\u{304}": "e"
        case "ō", "ô", "o\u{304}": "o"
        default: letter
        }
    }

    private static func isSung(_ character: Character) -> Bool { character.isLetter || character.isNumber || character == "ー" || character == "々" }

    private static let onsets: [String] = [
        "ky", "gy", "sh", "ch", "ts", "ny", "hy", "by", "py", "my", "ry", "dy", "ty",
        "k", "g", "s", "z", "j", "t", "d", "n", "h", "b", "p", "f", "m", "y", "r", "w", "v",
    ]

    /// `kimi` as `ki`, `mi`; `kitto` as `ki`, `tto`; `shin'ya` as `shi`, `n'`, `ya`. Nil for a word that is no Hepburn Romaji.
    static func morae(of word: String) -> [String]? {
        let letters = Array(word), plain = letters.map { withoutMacron(Character($0.lowercased())) }
        guard letters.contains(where: \.isLetter) else { return nil }
        var parts: [String] = [], place = 0
        while place < letters.count {
            var next = place
            // A doubled consonant, or `tch`.
            if next + 1 < plain.count, "kstpgdbzjcf".contains(plain[next]), plain[next + 1] == plain[next] || (plain[next] == "t" && plain[next + 1] == "c") {
                next += 1
            }
            if let onset = onsets.first(where: { plain[next...].starts(with: $0) }) { next += onset.count }
            if next < plain.count, "aiueo".contains(plain[next]) {
                next += 1
            } else if plain[place] == "n" {
                // `n` at the end of a syllable, also before a vowel with an apostrophe.
                next = place + 1
                if next < plain.count, plain[next] == "'" || plain[next] == "’" { next += 1 }
            } else {
                return nil
            }
            parts.append(String(letters[place..<next]))
            place = next
        }
        return parts
    }
}
