import CoreGraphics
import Foundation

// MARK: - 19i A song that the app draws itself

extension ImportedKaraokeLine {
    /// Whether the line has syllables with a time. A translation has none.
    public var isTimed: Bool { event.text.contains("\\k") || event.text.contains("\\K") ? karaoke.syllables.contains { $0.durationCs > 0 } : false }
}

extension ImportedKaraokeBlock {
    /// What a line does: its own way, or the one of the song. Nil for a song that its template draws.
    public func choreography(for line: UUID) -> KaraokeLineChoreography? { choreography.map { lineChoreographyOverrides[line] ?? $0 } }

    /// Puts the rows of the template back in the place of those that the app drew.
    mutating func wakeTemplate() {
        guard let resting else { return }
        (effects, mutedLayers, self.resting) = (resting.effects, resting.mutedLayers, nil)
    }

    /// The song as its template draws it, without a choreography. Its rows are the ones from before.
    public mutating func removeChoreography() {
        let isStale = needsReapply && choreography == nil
        (choreography, lineChoreographyOverrides) = (nil, [:])
        if resting != nil {
            wakeTemplate()
            needsReapply = isStale
        } else if templates.isEmpty {
            // Nothing else could draw it.
            effects = []
        }
    }
}

extension ImportedKaraokeBlockEngine {
    /// The rows of a song in the styles of its script, with the choreography of the song and of single lines.
    @concurrent
    static func choreographed(_ block: ImportedKaraokeBlock) async throws -> Reapplied {
        let rows = choreographedRows(block)
        guard !rows.isEmpty else { throw ImportedKaraokeError.noEffect([]) }
        var block = block
        if block.resting == nil { block.resting = .init(effects: block.effects, mutedLayers: block.mutedLayers) }
        for index in block.lines.indices where !block.lines[index].event.isKaraokeSource {
            block.lines[index].event.isComment = true
            block.lines[index].event.effect = "karaoke"
        }
        (block.effects, block.mutedLayers, block.needsReapply) = (rows, [], false)
        return Reapplied(block: block, missingFonts: missingFonts(of: block), notes: [])
    }

    /// A line of the song with its place in the picture.
    private struct Staged {
        var line: ImportedKaraokeLine
        var karaoke: CueKaraoke
        var isTimed: Bool
        var look: KaraokeStyledLine
        /// Between its margins, with both rows when it has two: from the top to the bottom.
        var room: ClosedRange<Double>
    }

    static func choreographedRows(_ block: ImportedKaraokeBlock) -> [KaraokeScriptEvent] {
        let resolution = block.resolution, canvas = CGSize(width: resolution.playRes.x, height: resolution.playRes.y)
        let styles = Dictionary(block.styles.compactMap { KaraokeScriptStyle(line: $0) }.map { ($0.name, $0) }) { first, _ in first }
        guard let fallback = styles["Default"] ?? KaraokeScriptStyle(line: "Style: Default,Arial,48,&H00FFFFFF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,2,1,2,16,16,24,1") else { return [] }
        let order = block.lines.enumerated().filter { $0.element.endMs > $0.element.startMs }.sorted { ($0.element.startMs, $0.offset) < ($1.element.startMs, $1.offset) }.map(\.element)
        var staged = order.map { line -> Staged in
            let karaoke = line.karaoke, event = line.event
            var look = KaraokeStyledLine(style: styles[event.style] ?? styles[String(event.style.drop { $0 == "*" })] ?? fallback, leadTags: karaoke.leadTags ?? "", canvas: canvas)
            func margin(_ text: String, _ usual: Double) -> Double { Double(text).flatMap { $0 > 0 ? $0 : nil } ?? usual }
            look.margins = (margin(event.marginL, look.margins.left), margin(event.marginR, look.margins.right), margin(event.marginV, look.margins.vertical))
            look.layoutRes = resolution.layoutRes
            return Staged(line: line, karaoke: karaoke, isTimed: line.isTimed, look: look, room: 0...0)
        }
        // Lines of the same moment that would be on top of each other get out of the way, in the order of the script.
        for place in staged.indices {
            let hasLanes = staged[place].isTimed && block.choreography(for: staged[place].line.id)?.hasLanes == true
            func room(_ look: KaraokeStyledLine) -> ClosedRange<Double> {
                let box = look.layout(staged[place].karaoke.syllables.map { KaraokeTimedText(text: $0.text, startCs: 0, endCs: 0) }).layout.box, step = hasLanes ? CueKaraokeStyles.laneStep(look.fontSize) : 0
                guard !box.isNull else { return 0...0 }
                return look.alignment > 6 ? box.minY...(box.maxY + step) : (box.minY - step)...box.maxY
            }
            staged[place].room = room(staged[place].look)
            for other in staged[..<place].suffix(8) where KaraokeLinePlace.isPaired(span(other), span(staged[place])) && staged[place].look.position == nil {
                let own = staged[place].room, shared = min(own.upperBound, other.room.upperBound) - max(own.lowerBound, other.room.lowerBound)
                guard shared > 1 else { continue }
                staged[place].look.away += staged[place].look.alignment > 6 ? other.room.upperBound - own.lowerBound : own.upperBound - other.room.lowerBound
                staged[place].room = room(staged[place].look)
            }
        }
        func span(_ line: Staged) -> KaraokeLinePlace.Span {
            KaraokeLinePlace.Span(
                startMs: line.line.startMs / 10 * 10, endMs: line.line.endMs / 10 * 10, hasLanes: line.isTimed && block.choreography(for: line.line.id)?.hasLanes == true, isSung: line.isTimed,
                zone: Int(line.look.margins.vertical + line.look.away) * 10 + line.look.alignment
            )
        }
        let spans = staged.map(span), places = KaraokeLinePlace.places(of: spans)
        return staged.indices.flatMap { index -> [KaraokeScriptEvent] in
            let own = staged[index], event = own.line.event, startCs = spans[index].startMs / 10, endCs = max(startCs + 1, spans[index].endMs / 10)
            func row(_ from: Int, _ to: Int, _ layer: Int, _ text: String) -> KaraokeScriptEvent {
                KaraokeScriptEvent(
                    layer: event.layer + layer, startMs: from * 10, endMs: to * 10, style: event.style, actor: event.actor, marginL: event.marginL, marginR: event.marginR, marginV: event.marginV,
                    effect: "fx", text: text
                )
            }
            var look = own.look, place = places[index], animation = KaraokeAnimation()
            let escape: (String) -> String = { $0.replacing("\n", with: "\\N").replacing("\u{A0}", with: "\\h") }
            if own.isTimed, let choreography = block.choreography(for: own.line.id) {
                let leads = choreography.leads(at: place, startMs: startCs * 10), start = startCs - leads.inMs / 10, total = endCs + leads.outMs / 10 - start
                animation.choreography = choreography
                if choreography.lane(at: place) == 1 { look.away += CueKaraokeStyles.laneStep(look.fontSize) }
                let syllables = KaraokeTimedText.timeline(own.karaoke.syllables.map { ($0.text, $0.durationCs) }, leadCs: own.karaoke.leadCs + leads.inMs / 10, totalCs: total)
                return look.events(syllables, fill: own.karaoke.tagStyle, animation: animation, place: place, durationCs: total, isFixed: choreography.hasLanes, escape: escape)
                    .map { row(start + $0.startCs, start + $0.endCs, $0.layer, $0.text) }
            }
            // A translation follows the first line that is sung with it, or stays as it is.
            let text = own.karaoke.text
            guard let leader = staged.indices.first(where: { staged[$0].isTimed && KaraokeLinePlace.isPaired(spans[$0], spans[index]) }), !text.isEmpty,
                  let choreography = block.choreography(for: staged[leader].line.id)?.paired else { return [row(startCs, endCs, 0, event.text)] }
            place.index = places[leader].index
            let leads = choreography.leads(at: place, startMs: startCs * 10, usesLanes: false), start = startCs - leads.inMs / 10, total = endCs + leads.outMs / 10 - start
            animation.choreography = choreography
            return look.events(
                KaraokeStyledLine.words(text, durationCs: total), plainText: escape(text), fill: .k, animation: animation, place: place, durationCs: total, isFixed: false, escape: escape
            ).map { row(start + $0.startCs, start + $0.endCs, $0.layer, $0.text) }
        }
    }
}
