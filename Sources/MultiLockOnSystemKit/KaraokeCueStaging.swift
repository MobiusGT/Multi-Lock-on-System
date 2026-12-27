import CoreGraphics
import Foundation

// MARK: - 19i The lines of an export among each other

/// Where the lines with a choreography are in their song, and which lines without syllables come and go with one of them.
struct KaraokeCueStaging {
    struct Entry {
        var place: KaraokeLinePlace
        /// For a line without syllables that is shown beside a sung one, such as its translation. Nil for a sung line.
        var companion: KaraokeLineChoreography?
        /// Sung lines of the same moment and part of the picture, which this one has to stay clear of.
        var neighbors: [CueKaraoke] = []
    }

    /// By the place of the cue in the export.
    private(set) var entries: [Int: Entry] = [:]

    /// Nil when nothing has a choreography or a scene, so everything stays as it is.
    /// - Parameters:
    ///   - context: Cues that are not written, but whose time counts.
    ///   - songs: Their lines are drawn already, and a translation can come and go with them too.
    ///   - length: 19n: how long the text of a line is, for lines that push each other away.
    ///   - time: When a cue is on screen, in milliseconds.
    init?(
        _ cues: [ExportableSubtitleCue], context: [ExportableSubtitleCue] = [], songs: [ImportedKaraokeBlock] = [], length: (CueKaraoke) -> Double = { _ in 0 },
        time: (ExportableSubtitleCue) -> (startMs: Int, endMs: Int)
    ) {
        let everything = cues + context, numbers = everything.indices.filter { !everything[$0].isTypeset }, all = numbers.map { everything[$0] }
        // 19j: a vocalist can have a choreography too, and it counts here when a translation follows it.
        let sung = all.map(\.shownKaraoke), blocks = songs.filter { song in
            song.choreography != nil || song.hasVocalists && song.cast?.profiles.contains { $0.style.animation.choreography?.paired != nil } == true
        }
        // 20e: a line with a scene has to know of the lines beside it too.
        let isStaged = !blocks.isEmpty || sung.contains { $0?.animation.choreography != nil }, hasScenes = sung.contains { $0?.animation.staged != nil }
        guard isStaged || hasScenes else { return nil }
        // 19n: two texts that are sung together have styles of their own, and each hands over to the next one of its style.
        let tracks = Dictionary(uniqueKeysWithValues: Set(sung.compactMap { $0?.style.name }).sorted().enumerated().map { ($0.element, $0.offset) })
        let spans = zip(all, sung).map { cue, karaoke in
            let time = time(cue), choreography = karaoke?.animation.choreography
            return KaraokeLinePlace.Span(
                startMs: time.startMs, endMs: time.endMs, hasLanes: choreography?.hasLanes == true, isSung: karaoke != nil, zone: cue.zone == .top ? 1 : 0,
                track: karaoke.flatMap { tracks[$0.style.name] } ?? 0, length: choreography?.transition.map { $0.handoffMode != .none } == true ? karaoke.map(length) ?? 0 : 0,
                text: choreography?.transition?.handoffMode == .sharedLetters ? (karaoke?.syllables.map(\.text).joined() ?? "") : "",
                choreography: choreography
            )
        }
        var places = isStaged ? KaraokeLinePlace.places(of: spans) : spans.map { _ in .alone }
        if hasScenes {
            let plans = KaraokeScenePlan.plans(all.indices.map { line in
                let sungMs = spans[line].startMs..<spans[line].endMs, leads: (inMs: Int, outMs: Int) = sung[line]?.animation.choreography?.leads(at: places[line], startMs: sungMs.lowerBound) ?? (0, 0)
                return .init(sungMs: sungMs, shownMs: sungMs.lowerBound - leads.inMs..<sungMs.upperBound + leads.outMs, staged: sung[line]?.animation.staged)
            })
            for line in all.indices { places[line].scene = plans[line] }
        }
        // Who a line without syllables can follow, and the turn that it takes.
        var leaders = all.indices.compactMap { line in sung[line]?.animation.choreography?.paired.map { (span: spans[line], choreography: $0, index: places[line].index) } }
        for block in blocks {
            let lines = block.lines.filter(\.isTimed), own = lines.map { KaraokeLinePlace.Span(startMs: $0.startMs, endMs: $0.endMs) }
            for (line, (span, place)) in zip(lines, zip(own, KaraokeLinePlace.places(of: own))) {
                if let paired = (block.choreography(for: line.id) ?? block.cast?.choreography(for: line))?.paired { leaders.append((span, paired, place.index)) }
            }
        }
        for (line, number) in zip(all.indices, numbers) where number < cues.count {
            let beside = all.indices.filter { $0 != line && sung[$0]?.animation.choreography != nil && spans[$0].zone == spans[line].zone && KaraokeLinePlace.isPaired(spans[$0], spans[line]) }
            if sung[line] != nil {
                entries[number] = Entry(place: places[line], neighbors: beside.filter { $0 < line }.compactMap { sung[$0] })
            } else if all[line].songStyleName != nil, !all[line].isDualSpeaker, let leader = leaders.first(where: { KaraokeLinePlace.isPaired($0.span, spans[line]) }) {
                var place = places[line]
                place.index = leader.index
                entries[number] = Entry(place: place, companion: leader.choreography, neighbors: beside.compactMap { sung[$0] })
            }
        }
    }
}

extension CueKaraokeStyles {
    /// From one row to the other one.
    static func laneStep(_ fontSize: Double) -> Double { (fontSize * 1.25).rounded() } // grid: ok a part of the font size in the script

    /// How much of the picture sung lines take, with both of their rows when they have two.
    func height(of lines: [CueKaraoke]) -> Double {
        lines.reduce(0) { height, karaoke in
            let font = Self.font(karaoke.style, canvas.height / 1080), syllables = karaoke.syllables.map { KaraokeTimedText(text: $0.text, startCs: 0, endCs: 0) }
            let config = RenderedWidthMeasureConfig(
                fontName: font.name, fontSize: Double(font.size), bold: karaoke.style.isBold, italic: karaoke.style.isItalic, playResX: Int(canvas.width), playResY: Int(canvas.height)
            )
            let span = Double(marginLR)...max(Double(marginLR) + 1, canvas.width - Double(marginLR)), layout = KaraokeLineLayout.horizontal(syllables, config: config, alignment: 2, span: span, y: 0)
            return height + layout.box.height + (karaoke.animation.choreography?.hasLanes == true ? Self.laneStep(Double(font.size)) : 0)
        }
    }

    /// 19n: the length of its text in one row, in pixels of the script.
    func length(of karaoke: CueKaraoke) -> Double {
        let font = Self.font(karaoke.style, canvas.height / 1080)
        let config = RenderedWidthMeasureConfig(
            fontName: font.name, fontSize: Double(font.size), bold: karaoke.style.isBold, italic: karaoke.style.isItalic, playResX: Int(canvas.width), playResY: Int(canvas.height)
        )
        return min(canvas.width - 2 * Double(marginLR), RenderedWidthMeasureEngine.measureSyllables(karaoke.syllables.map(\.text), config: config).reduce(0) { $0 + $1.advance })
    }

    /// A line without syllables, in the look of its own style, that comes and goes with a sung one.
    /// - Parameters:
    ///   - styleLine: That of its style in the script.
    ///   - tags: Those that it has anyway.
    ///   - isOverParticles: 21i: whether anything of the file draws particles.
    func companionEvents(
        _ choreography: KaraokeLineChoreography, _ entry: KaraokeCueStaging.Entry, text: String, styleLine: String, tags: [String], startCs: Int, endCs: Int, actor: String,
        isOverParticles: Bool = false, escape: (String) -> String
    ) -> [String]? {
        guard let style = KaraokeScriptStyle(line: styleLine), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let leads = choreography.leads(at: entry.place, startMs: startCs * 10, usesLanes: false), start = startCs - leads.inMs / 10, total = max(1, endCs + leads.outMs / 10 - start)
        var line = KaraokeStyledLine(style: style, leadTags: tags.isEmpty ? "" : "{\(tags.joined())}", canvas: canvas), animation = KaraokeAnimation()
        line.away = height(of: entry.neighbors)
        animation.choreography = choreography
        return line.events(
            KaraokeStyledLine.words(text, durationCs: total), plainText: escape(text), fill: .k, animation: animation, place: entry.place, durationCs: total, isFixed: false,
            isOverParticles: isOverParticles, escape: escape
        ).map { event in
            let from = ASSExporter.formatTimestamp((start + event.startCs) * 10), to = ASSExporter.formatTimestamp((start + event.endCs) * 10)
            return "Dialogue: \(event.layer),\(from),\(to),\(style.name),\(actor),0,0,0,,\(event.text)"
        }
    }
}
