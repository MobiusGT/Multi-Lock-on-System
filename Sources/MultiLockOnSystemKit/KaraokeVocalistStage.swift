import CoreGraphics
import Foundation

// MARK: - 19j A song with vocalists

extension KaraokeVocalistCast {
    /// How a line comes in and goes out: as its first singer does. All parts of a line move together.
    func choreography(for line: ImportedKaraokeLine) -> KaraokeLineChoreography? {
        guard let own = assignments[line.id], !own.isEmpty else { return nil }
        return parts(of: line.id, line.karaoke).lazy.compactMap { look(of: $0.singers)?.style.animation.choreography }.first
    }

    /// The vocalist whose template draws a line. Only a line of one singer can have a template.
    func templateSinger(of line: ImportedKaraokeLine) -> KaraokeVocalistStyleProfile? {
        guard let own = assignments[line.id], !own.isEmpty, line.isTimed else { return nil }
        let parts = parts(of: line.id, line.karaoke)
        guard parts.count == 1, let profile = look(of: parts[0].singers), !profile.templates.isEmpty else { return nil }
        return profile
    }
}

extension ImportedKaraokeBlock {
    /// Whether somebody sings a line of the song.
    public var hasVocalists: Bool { cast.map { cast in lines.contains { cast.assignments[$0.id]?.isEmpty == false } } ?? false }
    /// 20e: whether one of them brings a scene.
    var hasScene: Bool { hasVocalists && cast?.profiles.contains { $0.style.animation.staged != nil } == true }

    /// 21i: whether a line of the song can draw particles, for the texts beside it.
    var hasParticles: Bool {
        lines.contains { choreography(for: $0.id)?.canDrawParticles == true } || hasVocalists && cast?.profiles.contains { profile in
            var animation = profile.style.animation
            let choreography = animation.choreography
            animation.choreography = nil
            return animation.drawsParticles() || choreography?.canDrawParticles == true
        } == true
    }

    /// Takes the vocalists out of the song. It then looks as it did before them.
    public mutating func removeVocalists() {
        // Singers that were only chosen changed no row yet, and nobody knows what else the song waits for.
        let wasDrawn = hasVocalists && (resting != nil || !castStyles.isEmpty), isStale = needsReapply && !wasDrawn
        cast = nil
        styles.removeAll { line in KaraokeScriptStyle(line: line).map { castStyles.contains($0.name) } == true }
        castStyles = []
        guard choreography == nil else { return }
        if resting != nil {
            wakeTemplate()
            needsReapply = isStale
        } else if templates.isEmpty, wasDrawn {
            effects = []
        } else {
            needsReapply = isStale
        }
    }

    /// Lines that were divided or typed anew keep their singers.
    mutating func keepSingers(_ old: [ImportedKaraokeLine]) {
        guard var cast, cast.assignments.contains(where: { !$0.value.syllables.isEmpty }) else { return }
        let before = Dictionary(old.map { ($0.id, $0) }) { first, _ in first }
        for line in lines where cast.assignments[line.id]?.syllables.isEmpty == false {
            guard let last = before[line.id], last.event.text != line.event.text else { continue }
            cast.follow(last.karaoke, line.karaoke, line: line.id)
        }
        self.cast = cast
    }

    /// Puts rows of the app in the place of those that a template made.
    mutating func takeDrawn(_ rows: [KaraokeScriptEvent], styles new: [String]) {
        if resting == nil { resting = .init(effects: effects, mutedLayers: mutedLayers) }
        for index in lines.indices where !lines[index].event.isKaraokeSource {
            lines[index].event.isComment = true
            lines[index].event.effect = "karaoke"
        }
        if !castStyles.isEmpty || !new.isEmpty {
            let made = castStyles
            styles.removeAll { line in KaraokeScriptStyle(line: line).map { made.contains($0.name) } == true }
            styles += new
            castStyles = new.compactMap { KaraokeScriptStyle(line: $0)?.name }
        }
        effects = moved(rows)
        (mutedLayers, needsReapply) = ([], false)
    }

    // MARK: Its place

    var canvas: CGSize { CGSize(width: resolution.playRes.x, height: resolution.playRes.y) }

    private func moved(_ rows: [KaraokeScriptEvent]) -> [KaraokeScriptEvent] {
        guard let placement else { return rows }
        return KaraokeRowMover(dx: placement.x, dy: placement.y, styles: styles, canvas: canvas).moved(rows)
    }

    /// Whether rows of the song are above each other, so there is a space between them to change.
    public var hasRows: Bool {
        cast?.hasLanes == true && hasVocalists || choreography?.hasLanes == true || lineChoreographyOverrides.values.contains(where: \.hasLanes)
            || cast?.profiles.contains { $0.style.animation.choreography?.hasLanes == true } == true && hasVocalists
    }

    /// Moves the song in the picture. Its rows go along at once, and only another space between them needs new ones.
    public mutating func place(_ new: KaraokeBlockPlacement) {
        let old = placement ?? .none, new = new.confined(to: canvas)
        guard new != old else { return }
        let reapply = needsReapply, mover = KaraokeRowMover(dx: new.x - old.x, dy: new.y - old.y, styles: styles, canvas: canvas)
        effects = mover.moved(effects)
        if var waiting = resting {
            waiting.effects = mover.moved(waiting.effects)
            resting = waiting
        }
        placement = new == .none ? nil : new
        needsReapply = reapply || (new.laneSpacing != old.laneSpacing && hasRows)
    }

    /// The box around the lyrics in the picture, in parts of its size from 0 to 1, for the handles in the preview.
    /// - Parameter times: Of the lines that count.
    public func lyricBox(_ times: ClosedRange<Int>) -> CGRect? {
        let styles = Dictionary(styles.compactMap { KaraokeScriptStyle(line: $0) }.map { ($0.name, $0) }) { first, _ in first }, canvas = canvas
        var box = CGRect.null
        for line in lines where line.endMs > times.lowerBound && line.startMs < times.upperBound {
            guard let style = styles[line.event.style] ?? styles["Default"] else { continue }
            let karaoke = line.karaoke
            var look = KaraokeStyledLine(style: style, leadTags: karaoke.leadTags ?? "", canvas: canvas)
            func margin(_ text: String, _ usual: Double) -> Double { Double(text).flatMap { $0 > 0 ? $0 : nil } ?? usual }
            look.margins = (margin(line.event.marginL, look.margins.left), margin(line.event.marginR, look.margins.right), margin(line.event.marginV, look.margins.vertical))
            box = box.union(look.layout(karaoke.syllables.map { KaraokeTimedText(text: $0.text, startCs: 0, endCs: 0) }).layout.box)
        }
        guard !box.isNull, canvas.width > 0, canvas.height > 0 else { return nil }
        let moved = box.offsetBy(dx: placement?.x ?? 0, dy: placement?.y ?? 0)
        return CGRect(x: moved.minX / canvas.width, y: moved.minY / canvas.height, width: moved.width / canvas.width, height: moved.height / canvas.height)
    }
}

extension ImportedKaraokeBlockEngine {
    /// The rows of a template at the place that the song was moved to.
    @concurrent
    static func placed(_ rows: [KaraokeScriptEvent], _ block: ImportedKaraokeBlock) async -> [KaraokeScriptEvent] {
        guard let placement = block.placement else { return rows }
        return KaraokeRowMover(dx: placement.x, dy: placement.y, styles: block.styles, canvas: block.canvas).moved(rows)
    }

    /// A song with vocalists: the app draws most of its lines, a template of a vocalist the lines of this one, and the template of the
    /// song those that nobody has.
    @concurrent
    static func staged(_ block: ImportedKaraokeBlock, fonts: [SubtitleFontFile], video: KaraokeVideoShape, sound: KaraokeSoundEnvelope? = nil, limits: KaraokeLuaLimits) async throws -> Reapplied {
        guard let cast = block.cast else { throw ImportedKaraokeError.noTemplates }
        var elsewhere: Set<UUID> = [], runs: [(templates: [KaraokeScriptEvent], lines: [(id: UUID, event: KaraokeScriptEvent)])] = [], styles: [String: String] = [:]
        let known = Dictionary(block.styles.compactMap { KaraokeScriptStyle(line: $0) }.map { ($0.name, $0) }) { first, _ in first }, scale = Double(block.resolution.playRes.y) / 1080
        for profile in cast.profiles where !profile.templates.isEmpty {
            var lines: [(id: UUID, event: KaraokeScriptEvent)] = [], names: [String] = []
            for line in block.lines where cast.templateSinger(of: line)?.id == profile.id {
                let base = known[line.event.style], look = KaraokeSungLook(profile, alignment: base?.alignment ?? 2, song: block.name, scale: scale, known: Set(known.keys).subtracting(block.castStyles))
                var event = line.event
                event.style = look.styleName
                // The style of a vocalist has no place of its own, so the line says where it is.
                func margin(_ own: String, _ usual: Double?) -> String { (Int(own) ?? 0) > 0 ? own : String(max(1, Int(usual ?? 24))) }
                (event.marginL, event.marginR, event.marginV) = (margin(event.marginL, base?.margins.left), margin(event.marginR, base?.margins.right), margin(event.marginV, base?.margins.vertical))
                lines.append((line.id, event))
                elsewhere.insert(line.id)
                if !names.contains(look.styleName) { names.append(look.styleName) }
                for style in look.styles { styles[style.name] = style.line }
            }
            guard !lines.isEmpty else { continue }
            let once = profile.templates.filter { $0.isCodeOnce || $0.isForAllStyles }, own = profile.templates.filter { !$0.isCodeOnce && !$0.isForAllStyles }
            let templates = once + names.flatMap { name in
                own.map { template in
                    var template = template
                    template.style = name
                    return template
                }
            }
            runs.append((templates, lines))
        }
        if block.choreography == nil, !block.templates.isEmpty {
            let lines = block.lines.filter { cast.assignments[$0.id]?.isEmpty != false }
            if !lines.isEmpty {
                runs.append((block.templates, lines.map { ($0.id, $0.event) }))
                elsewhere.formUnion(lines.map(\.id))
            }
        }
        var drawn = drawnRows(block, elsewhere: elsewhere, sound: sound), missing: Set<String> = [], notes: [String] = []
        for style in drawn.styles { if let name = KaraokeScriptStyle(line: style)?.name { styles[name] = style } }
        for run in runs {
            try Task.checkCancellation()
            // A template counts from the margin, so that is where its row is.
            let lines = run.lines.map { line -> KaraokeScriptEvent in
                guard let away = drawn.away[line.id], away > 0 else { return line.event }
                var event = line.event
                event.marginV = String(Int(((Double(event.marginV) ?? 0) > 0 ? Double(event.marginV) ?? 0 : known[event.style]?.margins.vertical ?? 0) + away))
                return event
            }
            let output = try await KaraokeLuaRuntime.apply(
                .init(info: block.scriptInfo, styles: block.styles.filter { line in KaraokeScriptStyle(line: line).map { styles[$0.name] == nil } != false } + styles.sorted { $0.key < $1.key }.map(\.value),
                      templates: run.templates, lines: lines, video: video),
                fonts: fonts, limits: limits
            )
            drawn.rows += output.rows
            missing.formUnion(output.missingFonts)
            for note in output.notes where !notes.contains(note) { notes.append(note) }
        }
        guard !drawn.rows.isEmpty else { throw ImportedKaraokeError.noEffect(notes) }
        var block = block
        let made = styles.sorted { $0.key < $1.key }.map(\.value)
        block.takeDrawn(drawn.rows, styles: made + furiganaStyles(for: drawn.rows, in: block.styles.filter { line in KaraokeScriptStyle(line: line).map { styles[$0.name] == nil } != false } + made))
        return Reapplied(block: block, missingFonts: missing.union(missingFonts(of: block, fonts: fonts)).sorted(), notes: notes)
    }
}

// MARK: - The look of a part of a line

/// The font, colors and effects of one vocalist, or of a style of the script.
struct KaraokeSungLook {
    var styleName: String
    /// Nil without a glow.
    var glowName: String?
    /// The styles that a script needs for it. Empty for a style that the script has.
    var styles: [KaraokeScriptStyle] = []
    var font: ScriptTextMeasurer.Style
    var alignment: Int
    var looks: [KaraokeLineAnimator.Look]
    var fill: KaraokeTagStyle
    var animation: KaraokeAnimation
    var tags: [String] = []

    /// - Parameter known: Names that a style of the script has already.
    init(_ profile: KaraokeVocalistStyleProfile, alignment: Int, song: String, scale: Double, known: Set<String>) {
        let style = profile.style, font = CueKaraokeStyles.font(style, scale), side = switch alignment {
        case 2: ""
        case 5: " Middle"
        case 8: " Top"
        default: " \(alignment)"
        }
        // With the name of the song, so the script can be taken apart into its songs again.
        let base = KaraokeEngine.fontField("\(song) \(profile.name.isEmpty ? "Vocalist" : profile.name)\(side)")
        var name = base, number = 2
        while known.contains(name) { (name, number) = ("\(base) \(number)", number + 1) }
        styleName = name
        let lines = CueKaraokeStyles.styleLines(style, name: name, scale: scale, margins: "24,24,24").compactMap { line -> KaraokeScriptStyle? in
            var style = KaraokeScriptStyle(line: line)
            style?.fields[18] = String(alignment)
            return style
        }
        styles = lines
        glowName = lines.count > 1 ? lines[1].name : nil
        self.font = .init(fontName: font.name, fontSize: Double(font.size), bold: style.isBold, italic: style.isItalic, scaleX: 100, scaleY: 100, spacing: 0)
        let outline = CueKaraokeStyles.pixels(style.outlineWidth, scale), glow = CueKaraokeStyles.pixels(style.glowSize, scale)
        looks = [.init(
            colors: KaraokeLineAnimator.colors(sung: style.primaryHex, next: style.secondaryHex, outline: style.outlineHex, glow: style.hasGlow ? style.glowHex : ""), outline: outline,
            shadow: CueKaraokeStyles.pixels(style.shadowDepth, scale), blur: 0, layer: glowName == nil ? 0 : 1
        )]
        if glowName != nil { looks.insert(.init(outline: outline + glow / 2, shadow: 0, blur: glow, layer: 0), at: 0) }
        (self.alignment, fill, animation) = (alignment, profile.fill, style.animation)
    }

    init(_ line: KaraokeStyledLine, name: String, fill: KaraokeTagStyle) {
        let style = line.style
        (styleName, font, alignment, self.fill, animation, tags) = (name, style.text, style.alignment, fill, .none, line.tags)
        looks = [.init(
            colors: KaraokeLineAnimator.colors(sung: style.primaryHex, next: style.secondaryHex, outline: style.outlineHex, glow: ""), outline: style.outline, shadow: style.shadow,
            blur: line.blur, layer: 0
        )]
    }

    /// The same look for the reading above its letters: smaller, and without the ball that jumps on the letters.
    func ruby(_ style: KaraokeScriptStyle) -> Self {
        var copy = self
        copy.styleName = style.name
        copy.glowName = nil
        copy.font.fontSize = (font.fontSize * KaraokeRubyLayout.scale * 10).rounded() / 10
        copy.looks = looks.suffix(1).map { look in
            KaraokeLineAnimator.Look(colors: look.colors, outline: look.outline * KaraokeRubyLayout.scale, shadow: look.shadow * KaraokeRubyLayout.scale, blur: look.blur, layer: look.layer)
        }
        copy.styles = [style]
        if copy.animation.hasGuide { copy.animation.setGuideEnabled(false) }
        return copy
    }
}

// MARK: - A line with parts

/// A line that one or more vocalists sing, with the readings above its letters.
struct KaraokeSungLine {
    private struct Entry {
        var text: String
        /// The syllable of the line that it shows. Nil for a sign in front of a part.
        var syllable: Int?
        var part: Int
    }

    private let parts: [KaraokeSungLook]
    private let rubyParts: [KaraokeSungLook]
    private let entries: [Entry]
    private let karaoke: CueKaraoke
    private let hasRuby: Bool

    var styles: [KaraokeScriptStyle] { parts.flatMap(\.styles) + (hasRuby ? rubyParts.flatMap(\.styles) : []) }

    init(_ karaoke: CueKaraoke, line: UUID, base: KaraokeStyledLine, baseStyle: String, cast: KaraokeVocalistCast?, song: String, known: Set<String>) {
        let sung = cast?.parts(of: line, karaoke) ?? [.init(syllables: 0..<karaoke.syllables.count, singers: [])], scale = base.canvas.height / 1080
        let looks = sung.map { part in
            cast?.look(of: part.singers).map { KaraokeSungLook($0, alignment: base.alignment, song: song, scale: scale, known: known) } ?? KaraokeSungLook(base, name: baseStyle, fill: karaoke.tagStyle)
        }
        parts = looks
        self.karaoke = karaoke
        hasRuby = karaoke.syllables.contains { $0.furigana?.isEmpty == false }
        rubyParts = looks.map { look in
            let style = look.styles.first ?? base.style
            var ruby = style.ruby
            if look.styles.isEmpty { ruby.name = look.styleName + KaraokeScriptStyle.furiganaSuffix }
            return look.ruby(ruby)
        }
        entries = sung.enumerated().flatMap { number, part in
            let sign = cast?.showsSymbols == true ? cast?.symbols(of: part.singers) ?? "" : ""
            var own = part.syllables.map { Entry(text: karaoke.syllables[$0].joinsLast == true ? "" : karaoke.syllables[$0].text, syllable: $0, part: number) }
            if !sign.isEmpty, let first = own.firstIndex(where: { !$0.text.allSatisfy(\.isWhitespace) }) { own.insert(Entry(text: sign, syllable: nil, part: number), at: first) }
            return own
        }
    }

    /// Letters and readings at their places.
    private struct Layout {
        var letters: KaraokeLineLayout
        var ruby: [(part: Int, piece: KaraokeLineLayout.Piece)] = []
        var box: CGRect
    }

    func box(at look: KaraokeStyledLine) -> CGRect { layout(at: look, times: Array(repeating: 0..<0, count: karaoke.syllables.count), hasLetters: false).box }

    /// - Parameter times: Of every syllable of the line, in hundredths of a second.
    private func layout(at look: KaraokeStyledLine, times: [Range<Int>], hasLetters: Bool, hasInk: Bool = false) -> Layout {
        /// Kanji are sung until the last of their syllables ends.
        func end(of syllable: Int) -> Int {
            var last = syllable
            while last + 1 < karaoke.syllables.count, karaoke.syllables[last + 1].joinsLast == true { last += 1 }
            return times[last].upperBound
        }
        let texts = entries.enumerated().map { number, entry -> KaraokeTimedText in
            guard let syllable = entry.syllable else {
                // A sign lights up with the word behind it.
                let start = entries[(number + 1)...].first { $0.syllable != nil }?.syllable.map { times[$0].lowerBound } ?? 0
                return KaraokeTimedText(text: entry.text, startCs: start, endCs: start)
            }
            return KaraokeTimedText(text: entry.text, startCs: times[syllable].lowerBound, endCs: entry.text.isEmpty ? times[syllable].lowerBound : end(of: syllable))
        }
        let (point, span) = look.room, configs = entries.map { look.config(parts[$0.part].font) }
        var layout = KaraokeLineLayout.horizontal(
            texts, config: configs.first ?? look.config(look.style.text), alignment: look.alignment, span: span, y: point.y, wraps: look.position == nil, hasLetters: hasLetters, hasInk: hasInk, configs: configs
        )
        guard hasRuby else { return Layout(letters: layout, box: layout.box) }
        return addRuby(to: &layout, look: look, times: times)
    }

    private func addRuby(to layout: inout KaraokeLineLayout, look: KaraokeStyledLine, times: [Range<Int>]) -> Layout {
        /// The parts of the reading above a syllable, its own and those that are sung on its letters.
        func readings(of syllable: Int) -> [(syllable: Int, text: String)] {
            var all: [(Int, String)] = [], place = syllable
            repeat {
                if let text = karaoke.syllables[place].furigana.map({ KaraokeRubyFlow.split($0).text }), !text.isEmpty { all.append((place, text)) }
                place += 1
            } while place < karaoke.syllables.count && karaoke.syllables[place].joinsLast == true
            return all
        }
        var ruby: [(row: Int, part: Int, piece: KaraokeLineLayout.Piece)] = [], highest = 0.0
        for (number, row) in layout.rows.enumerated() {
            let own = layout.pieces.indices.filter { row.insetBy(dx: -1, dy: -1).contains(layout.pieces[$0].center) }
            guard let first = own.first else { continue }
            var cells: [KaraokeRubyLayout.Cell] = [], above: [[(syllable: Int, text: String, width: Double)]] = [], start = layout.pieces[first].center.x - layout.pieces[first].length / 2
            for (place, index) in own.enumerated() {
                let piece = layout.pieces[index], entry = entries[piece.syllable]
                // With the space up to the next one.
                let end = place + 1 < own.count ? layout.pieces[own[place + 1]].center.x - layout.pieces[own[place + 1]].length / 2 : piece.center.x + piece.length / 2
                let texts = entry.syllable.map(readings) ?? []
                let sizes = texts.isEmpty ? [] : RenderedWidthMeasureEngine.measureSyllables(texts.map(\.text), config: look.config(rubyParts[entry.part].font))
                highest = max(highest, sizes.map { $0.ascent + $0.descent }.max() ?? 0)
                above.append(zip(texts, sizes).map { ($0.syllable, $0.text, $1.glyphWidth) })
                let flow = entry.syllable.flatMap { karaoke.syllables[$0].furigana }.map { KaraokeRubyFlow.split($0).flow } ?? .joined
                cells.append(.init(width: end - start, ruby: sizes.map(\.glyphWidth), flow: flow))
                start = end
            }
            let (places, width) = KaraokeRubyLayout.places(cells), grown = width - Double(row.width)
            let left = Double(row.minX) - (look.alignment % 3 == 1 ? 0 : look.alignment % 3 == 2 ? grown / 2 : grown)
            for (place, index) in own.enumerated() {
                let piece = layout.pieces[index]
                layout.pieces[index].center.x = left + places[place].left + piece.length / 2
                for (text, x) in zip(above[place], places[place].ruby) {
                    ruby.append((number, entries[piece.syllable].part, .init(
                        text: text.text, startCs: times[text.syllable].lowerBound, endCs: times[text.syllable].upperBound, center: CGPoint(x: left + x + text.width / 2, y: 0), length: text.width
                    )))
                }
            }
            layout.rows[number] = CGRect(x: left, y: row.minY, width: width, height: row.height)
        }
        // Every row makes room for the readings above it.
        let count = layout.rows.count, old = layout.rows
        func shift(_ row: Int) -> Double {
            look.alignment > 6 ? Double(row + 1) * highest : look.alignment > 3 ? Double(row + 1) * highest - Double(count) * highest / 2 : -Double(count - 1 - row) * highest
        }
        for index in layout.pieces.indices {
            let center = layout.pieces[index].center
            if let row = old.firstIndex(where: { $0.minY - 0.5 <= center.y && center.y <= $0.maxY + 0.5 }) { layout.pieces[index].center.y += shift(row) }
        }
        for row in old.indices { layout.rows[row].origin.y += shift(row) }
        layout.box = layout.rows.reduce(.null) { $0.union($1) }
        let pieces = ruby.map { row, part, piece in
            var piece = piece
            piece.center.y = layout.rows[row].minY - highest / 2
            return (part: part, piece: piece)
        }
        let box = pieces.isEmpty ? layout.box : layout.box.union(CGRect(x: layout.box.minX, y: layout.box.minY - highest, width: 1, height: highest))
        return Layout(letters: layout, ruby: pieces, box: box)
    }

    /// 20e: a line has one scene, that of the first of its vocalists who has one.
    var staged: KaraokeStagedScene? { parts.lazy.compactMap(\.animation.staged).first }

    /// 21i: whether one of its vocalists has particles.
    func drawsParticles(_ choreography: KaraokeLineChoreography?, at place: KaraokeLinePlace) -> Bool {
        choreography?.drawsParticles(at: place) == true || parts.contains { part in
            var animation = part.animation
            animation.choreography = nil
            return animation.drawsParticles()
        }
    }

    /// Everything that the line shows, with the style of each row. All parts together stay within the limit of a line.
    /// - Parameter isOverParticles: 21i: whether anything of the song draws particles.
    func events(
        at look: KaraokeStyledLine, choreography: KaraokeLineChoreography?, place: KaraokeLinePlace, leadCs: Int, durationCs: Int, isFixed: Bool,
        isOverParticles: Bool, sound: KaraokeSoundEnvelope? = nil, escape: (String) -> String
    ) -> [(style: String, event: KaraokeAnimatedEvent)] {
        let timeline = KaraokeTimedText.timeline(karaoke.syllables.map { ($0.text, $0.durationCs) }, leadCs: karaoke.leadCs + leadCs, totalCs: durationCs).map { $0.startCs..<$0.endCs }
        func moving(_ part: KaraokeSungLook) -> KaraokeAnimation {
            var animation = part.animation
            animation.choreography = choreography
            return animation
        }
        let layout = layout(at: look, times: timeline, hasLetters: parts.contains { moving($0).needsLetters }, hasInk: parts.contains(where: \.animation.needsInk))
        /// - Parameter limits: Of all events, and of the shapes among them.
        func draw(_ part: KaraokeSungLook, _ pieces: [KaraokeLineLayout.Piece], isWhole: Bool, isFirst: Bool = false, limits: (all: Int, shapes: Int)) -> [(style: String, event: KaraokeAnimatedEvent)] {
            guard !pieces.isEmpty else { return [] }
            let rows: [CGRect] = isWhole ? layout.letters.rows : pieces.chunked { abs($0.center.y - $1.center.y) < 1 }.map { row in
                row.reduce(CGRect.null) { $0.union(CGRect(x: $1.center.x - $1.length / 2, y: $1.center.y - part.font.fontSize / 2, width: $1.length, height: part.font.fontSize)) }
            }
            var own = KaraokeLineLayout()
            (own.pieces, own.rows, own.box) = (pieces, rows, rows.reduce(.null) { $0.union($1) })
            let animation = moving(part), texts = pieces.map { KaraokeTimedText(text: $0.space + $0.text, startCs: $0.startCs, endCs: $0.endCs) }
            var animator = KaraokeLineAnimator(
                animation: animation, fill: part.fill, durationCs: durationCs, box: own.box, canvas: look.canvas, fontSize: part.font.fontSize, tags: part.tags,
                alignment: isWhole ? (part.alignment == look.alignment ? "" : "\\an\(look.alignment)") : "\\an5", seed: KaraokeDice.seed(texts.map(\.text).joined()), particleLimit: limits.shapes,
                eventLimit: limits.all, splits: isWhole ? KaraokeLineAnimator.splits(animation, own) : true, place: place
            )
            animator.preventsAutoWrap = !animation.isEmpty && !layout.letters.hasSoftWrap
            (animator.fontScale, animator.fontSpacing) = (CGSize(width: part.font.scaleX / 100, height: part.font.scaleY / 100), part.font.spacing)
            animator.sound = sound
            // 19n: all parts of a line go around its middle, and one of them has its frame.
            (animator.wholeBox, animator.drawsFrame) = (layout.letters.box, isFirst)
            (animator.drawsScene, animator.isOnStage, animator.isOverParticles) = (false, staged != nil, isOverParticles)
            let anchor = isWhole ? look.room.point : CGPoint(x: own.box.midX, y: own.box.midY)
            // The whole line as the player lays it out itself, with every syllable of it.
            let sung = isWhole ? zip(entries, times(of: layout.letters, timeline)).map { KaraokeTimedText(text: $0.text, startCs: $1.lowerBound, endCs: $1.upperBound) } : texts
            let events = animator.events(sung, layout: own, anchor: .init(point: anchor, isFixed: !isWhole || isFixed || look.position != nil || look.away > 0), looks: part.looks, escape: escape)
            return zip(events, part.glowName.map { [$0, part.styleName] } ?? [part.styleName]).flatMap { events, style in events.map { (style, $0) } }
        }
        let limit = KaraokeAnimation.maxEventsPerLine, rubyLimit = hasRuby ? limit / 4 : 0
        var rows: [(style: String, event: KaraokeAnimatedEvent)] = []
        for number in rubyParts.indices where hasRuby {
            let own = layout.ruby.filter { $0.part == number }.map(\.piece)
            rows += draw(rubyParts[number], own, isWhole: false, limits: (rubyLimit * own.count / max(1, layout.ruby.count), 0))
        }
        let left = limit - rows.count, pieces = layout.letters.pieces, isWhole = parts.count == 1 && !hasRuby
        for number in parts.indices {
            let own = isWhole ? pieces : pieces.filter { entries[$0.syllable].part == number }
            let room = max(1, left * own.count / max(1, pieces.count))
            rows += draw(parts[number], own, isWhole: isWhole, isFirst: number == 0, limits: (room, room))
        }
        guard let staged, let style = parts.first?.styleName else { return rows }
        // 20e: once for all parts and readings, from what they leave.
        let stage = KaraokeSceneStage(
            staged, pieces: pieces, box: layout.letters.box, texts: [layout.box], canvas: look.canvas, fontSize: parts[0].font.fontSize, durationMs: durationCs * 10, isVertical: false, plan: place.scene
        )
        let above = (parts + rubyParts).flatMap(\.looks).map(\.layer).max() ?? 0, drawn = stage.events(limit: KaraokeEventBudget.sceneRoom(staged, beside: rows.count), top: above + 3 + KaraokeLayerOrder.room(hasStage: true, hasParticles: isOverParticles))
        return drawn.below.map { (style, $0) } + rows + drawn.above.map { (style, $0) }
    }

    /// The times of all entries, also of those that show no letters.
    private func times(of layout: KaraokeLineLayout, _ times: [Range<Int>]) -> [Range<Int>] {
        let shown = Dictionary(layout.pieces.map { ($0.syllable, $0.startCs..<$0.endCs) }) { first, _ in first }
        return entries.enumerated().map { number, entry in shown[number] ?? entry.syllable.map { times[$0] } ?? 0..<0 }
    }
}
