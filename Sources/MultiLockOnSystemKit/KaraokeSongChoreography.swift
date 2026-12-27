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

    /// 19n: whether some of its lines are sung to other ones, such as Romaji to Japanese. Only such lines can do something against each other.
    public var hasPairedTracks: Bool {
        let spans = lines.filter(\.isTimed).map { KaraokeLinePlace.Span(startMs: $0.startMs, endMs: $0.endMs) }.sorted { ($0.startMs, $0.endMs) < ($1.startMs, $1.endMs) }
        return zip(spans, spans.dropFirst()).contains { KaraokeLinePlace.isPaired($0, $1) }
    }

    /// Puts the rows of the template back in the place of those that the app drew.
    mutating func wakeTemplate() {
        guard let resting else { return }
        (effects, mutedLayers, self.resting) = (resting.effects, resting.mutedLayers, nil)
    }

    /// The song as its template draws it, without a choreography. Its rows are the ones from before.
    public mutating func removeChoreography() {
        let isStale = needsReapply && choreography == nil
        (choreography, lineChoreographyOverrides) = (nil, [:])
        // 19j: the lines of the vocalists are still drawn by the app.
        guard !hasVocalists else { return }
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
    static func choreographed(_ block: ImportedKaraokeBlock, sound: KaraokeSoundEnvelope? = nil) async throws -> Reapplied {
        var block = block
        let drawn = drawnRows(block, sound: sound)
        guard !drawn.rows.isEmpty else { throw ImportedKaraokeError.noEffect([]) }
        block.takeDrawn(drawn.rows, styles: drawn.styles)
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
        // 19j
        /// Who sings it, for a line that somebody sings or that has readings above its letters.
        var sung: KaraokeSungLine?
        /// Its row among lines of the same moment.
        var lane = KaraokeLaneStaging.Place(lane: 0, group: -1)
        /// Whether a template draws it. It still keeps its place.
        var isElsewhere = false
        /// 19n: of its text, in pixels of the script.
        var length = 0.0
    }

    static func choreographedRows(_ block: ImportedKaraokeBlock) -> [KaraokeScriptEvent] { drawnRows(block).rows }

    /// - Parameters:
    ///   - elsewhere: 19j: lines that a template draws.
    ///   - sound: 19k: of the song, in times of the video, for vocalists whose effects follow it.
    /// - Returns: The rows, the styles that they need besides those of the script, and how far the lines of a template have to stay away
    ///   from the edge.
    static func drawnRows(_ block: ImportedKaraokeBlock, elsewhere: Set<UUID> = [], sound: KaraokeSoundEnvelope? = nil) -> (rows: [KaraokeScriptEvent], styles: [String], away: [UUID: Double]) {
        let resolution = block.resolution, canvas = CGSize(width: resolution.playRes.x, height: resolution.playRes.y)
        let styles = Dictionary(block.styles.compactMap { KaraokeScriptStyle(line: $0) }.map { ($0.name, $0) }) { first, _ in first }
        guard let fallback = styles["Default"] ?? KaraokeScriptStyle(line: "Style: Default,Arial,48,&H00FFFFFF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,2,1,2,16,16,24,1") else { return ([], [], [:]) }
        let cast = block.hasVocalists ? block.cast : nil, spacing = block.placement?.laneSpacing ?? 0, known = Set(styles.keys)
        /// From one row of a choreography to the other one.
        func step(_ look: KaraokeStyledLine) -> Double { CueKaraokeStyles.laneStep(look.fontSize) + spacing }
        func choreography(for line: ImportedKaraokeLine) -> KaraokeLineChoreography? { block.choreography(for: line.id) ?? cast?.choreography(for: line) }
        let order = block.lines.enumerated().filter { $0.element.endMs > $0.element.startMs }.sorted { ($0.element.startMs, $0.offset) < ($1.element.startMs, $1.offset) }.map(\.element)
        var staged = order.map { line -> Staged in
            let karaoke = line.karaoke, event = line.event
            var look = KaraokeStyledLine(style: styles[event.style] ?? styles[String(event.style.drop { $0 == "*" })] ?? fallback, leadTags: karaoke.leadTags ?? "", canvas: canvas)
            func margin(_ text: String, _ usual: Double) -> Double { Double(text).flatMap { $0 > 0 ? $0 : nil } ?? usual }
            look.margins = (margin(event.marginL, look.margins.left), margin(event.marginR, look.margins.right), margin(event.marginV, look.margins.vertical))
            look.layoutRes = resolution.layoutRes
            let hasRuby = karaoke.syllables.contains { $0.furigana != nil || $0.joinsLast == true }, isSung = cast?.assignments[line.id]?.isEmpty == false
            let sung = line.isTimed && (hasRuby || isSung) ? KaraokeSungLine(karaoke, line: line.id, base: look, baseStyle: event.style, cast: cast, song: block.name, known: known.subtracting(block.castStyles)) : nil
            return Staged(line: line, karaoke: karaoke, isTimed: line.isTimed, look: look, room: 0...0, sung: sung, isElsewhere: elsewhere.contains(line.id))
        }
        if let cast, cast.hasLanes { stageLanes(&staged, cast, spacing: spacing) }
        let tracks = Dictionary(uniqueKeysWithValues: Set(staged.map(\.line.event.style)).sorted().enumerated().map { ($0.element, $0.offset) })
        // Lines of the same moment that would be on top of each other get out of the way, in the order of the script.
        for place in staged.indices {
            let hasLanes = staged[place].isTimed && staged[place].lane.group < 0 && choreography(for: staged[place].line)?.hasLanes == true
            func room(_ look: KaraokeStyledLine) -> ClosedRange<Double> {
                let box = staged[place].sung?.box(at: look) ?? look.layout(staged[place].karaoke.syllables.map { KaraokeTimedText(text: $0.text, startCs: 0, endCs: 0) }).layout.box
                let step = hasLanes ? step(look) : 0
                guard !box.isNull else { return 0...0 }
                staged[place].length = box.width
                return look.alignment > 6 ? box.minY...(box.maxY + step) : (box.minY - step)...box.maxY
            }
            staged[place].room = room(staged[place].look)
            if staged[place].lane.group >= 0 { continue }
            // 19j: rows of vocalists come first, so a translation goes past all of them.
            let lanes = staged.filter { $0.lane.group >= 0 && $0.line.startMs < staged[place].line.endMs && $0.line.endMs > staged[place].line.startMs }
                .map { other in (other, true) }.sorted { ($0.0.look.away, $0.0.line.startMs) < ($1.0.look.away, $1.0.line.startMs) }
            for (other, isLane) in lanes + staged[..<place].suffix(8).filter({ $0.lane.group < 0 }).map({ ($0, false) })
            where (isLane || KaraokeLinePlace.isPaired(span(other), span(staged[place]))) && staged[place].look.position == nil {
                let own = staged[place].room, shared = min(own.upperBound, other.room.upperBound) - max(own.lowerBound, other.room.lowerBound)
                guard shared > 1 else { continue }
                staged[place].look.away += staged[place].look.alignment > 6 ? other.room.upperBound - own.lowerBound : own.upperBound - other.room.lowerBound
                staged[place].room = room(staged[place].look)
            }
        }
        func span(_ line: Staged) -> KaraokeLinePlace.Span {
            KaraokeLinePlace.Span(
                startMs: line.line.startMs / 10 * 10, endMs: line.line.endMs / 10 * 10, hasLanes: line.isTimed && line.lane.group < 0 && choreography(for: line.line)?.hasLanes == true,
                isSung: line.isTimed,
                // 19j: a row of a vocalist is a zone of its own, however high the rows below it are at this moment.
                zone: line.lane.group < 0 ? Int(line.look.margins.vertical + line.look.away) * 10 + line.look.alignment
                    : -(line.lane.lane * 1_000_000 + Int(line.look.margins.vertical) * 10 + line.look.alignment),
                // 19n: Romaji and Japanese have styles of their own.
                track: tracks[line.line.event.style] ?? 0, length: line.length,
                text: line.isTimed && choreography(for: line.line)?.transition?.handoffMode == .sharedLetters ? line.karaoke.syllables.map(\.text).joined() : "",
                choreography: line.isTimed ? choreography(for: line.line) : nil
            )
        }
        /// The time until something else is at the height of a line in a row of its own.
        func laneGaps(_ index: Int) -> (before: Int?, after: Int?) {
            let own = staged[index], times = spans[index]
            var gaps: (before: Int?, after: Int?)
            for other in staged.indices where other != index && min(staged[other].room.upperBound, own.room.upperBound) - max(staged[other].room.lowerBound, own.room.lowerBound) > 1 {
                if spans[other].endMs <= times.startMs { gaps.before = min(gaps.before ?? .max, times.startMs - spans[other].endMs) }
                if spans[other].startMs >= times.endMs { gaps.after = min(gaps.after ?? .max, spans[other].startMs - times.endMs) }
            }
            return gaps
        }
        let spans = staged.map(span)
        var places = KaraokeLinePlace.places(of: spans)
        /// The time around a line in a lane or on its own.
        func leadTimes(_ index: Int, at place: KaraokeLinePlace) -> (inMs: Int, outMs: Int) {
            let choreography = choreography(for: staged[index].line), isInLane = staged[index].lane.group >= 0, start = spans[index].startMs
            if isInLane, choreography == nil, let cast {
                // Each half of a gap belongs to one of the two lines of a row.
                return (min(KaraokeLineChoreography.clamped(cast.leadInMs, gapMs: place.gapBeforeMs), start) / 10 * 10, KaraokeLineChoreography.clamped(cast.leadOutMs, gapMs: place.gapAfterMs) / 10 * 10)
            }
            return choreography?.leads(at: place, startMs: start, usesLanes: !isInLane) ?? (0, 0)
        }
        // 20e: the scenes of vocalists, and the lines that are on screen with one.
        let isOnStage = staged.contains { !$0.isElsewhere && $0.sung?.staged != nil }
        if isOnStage {
            let plans = KaraokeScenePlan.plans(staged.indices.map { index in
                var place = places[index]
                if staged[index].lane.group >= 0 { (place.gapBeforeMs, place.gapAfterMs) = laneGaps(index) }
                let sungMs = spans[index].startMs..<spans[index].endMs, leads: (inMs: Int, outMs: Int) = staged[index].sung == nil ? (0, 0) : leadTimes(index, at: place)
                return .init(sungMs: sungMs, shownMs: sungMs.lowerBound - leads.inMs..<sungMs.upperBound + leads.outMs, staged: staged[index].isElsewhere ? nil : staged[index].sung?.staged)
            })
            for index in staged.indices { places[index].scene = plans[index] }
        }
        /// 21i: a line in a row of its own only knows the time until that row is needed again.
        func place(of index: Int) -> KaraokeLinePlace {
            var place = places[index]
            if staged[index].lane.group >= 0 { (place.gapBeforeMs, place.gapAfterMs) = laneGaps(index) }
            return place
        }
        // 21i: when one line of the song has particles, every line of it is above them.
        let isOverParticles = staged.indices.contains { index in
            guard !staged[index].isElsewhere, staged[index].isTimed else { return false }
            let choreography = choreography(for: staged[index].line)
            return staged[index].sung?.drawsParticles(choreography, at: place(of: index)) ?? (choreography?.drawsParticles(at: place(of: index)) == true)
        }
        let room = KaraokeLayerOrder.room(hasStage: isOnStage, hasParticles: isOverParticles)
        var extra: [String: String] = [:]
        let rows = staged.indices.flatMap { index -> [KaraokeScriptEvent] in
            guard !staged[index].isElsewhere else { return [] }
            let own = staged[index], event = own.line.event, startCs = spans[index].startMs / 10, endCs = max(startCs + 1, spans[index].endMs / 10)
            /// - Parameter isRaised: Whether the layer has room for the stage and the particles of the song already.
            func row(_ from: Int, _ to: Int, _ layer: Int, _ text: String, isRaised: Bool) -> KaraokeScriptEvent {
                KaraokeScriptEvent(
                    layer: event.layer + layer + (isRaised ? 0 : room), startMs: from * 10, endMs: to * 10, style: event.style, actor: event.actor, marginL: event.marginL, marginR: event.marginR, marginV: event.marginV,
                    effect: "fx", text: text
                )
            }
            var look = own.look, place = places[index], animation = KaraokeAnimation()
            let escape: (String) -> String = { $0.replacing("\n", with: "\\N").replacing("\u{A0}", with: "\\h") }
            if let sung = own.sung {
                let choreography = choreography(for: own.line), isInLane = own.lane.group >= 0
                if isInLane { (place.gapBeforeMs, place.gapAfterMs) = laneGaps(index) }
                let leads = leadTimes(index, at: place)
                let start = startCs - leads.inMs / 10, total = endCs + leads.outMs / 10 - start
                if !isInLane, choreography?.lane(at: place) == 1 { look.away += step(look) }
                for style in sung.styles { extra[style.name] = style.line }
                return sung.events(at: look, choreography: choreography, place: place, leadCs: leads.inMs / 10, durationCs: total, isFixed: isInLane || choreography?.hasLanes == true,
                                   isOverParticles: isOverParticles, sound: sound?.from(start * 10), escape: escape).map {
                    var row = row(start + $0.event.startCs, start + $0.event.endCs, $0.event.layer, $0.event.text, isRaised: isOverParticles || sung.staged != nil)
                    row.style = $0.style
                    if $0.style != event.style { (row.marginL, row.marginR, row.marginV) = (String(Int(look.margins.left)), String(Int(look.margins.right)), String(Int(look.margins.vertical))) }
                    return row
                }
            }
            if own.isTimed, let choreography = choreography(for: own.line) {
                let leads = choreography.leads(at: place, startMs: startCs * 10), start = startCs - leads.inMs / 10, total = endCs + leads.outMs / 10 - start
                animation.choreography = choreography
                if choreography.lane(at: place) == 1 { look.away += step(look) }
                let syllables = KaraokeTimedText.timeline(own.karaoke.syllables.map { ($0.text, $0.durationCs) }, leadCs: own.karaoke.leadCs + leads.inMs / 10, totalCs: total)
                return look.events(syllables, fill: own.karaoke.tagStyle, animation: animation, place: place, durationCs: total, isFixed: choreography.hasLanes, isOverParticles: isOverParticles, escape: escape)
                    .map { row(start + $0.startCs, start + $0.endCs, $0.layer, $0.text, isRaised: isOverParticles) }
            }
            // A translation follows the first line that is sung with it, or stays as it is.
            let text = own.karaoke.text
            // 19j: a translation can have the colors of a vocalist too, and one that has to make room gets a place of its own.
            let color = cast?.assignments[own.line.id].flatMap { cast?.look(of: $0.singers) }.map { "{\\1c\(ASSExporter.assColorCode(fromHex: $0.style.primaryHex) ?? "&HFFFFFF&")\\3c\(ASSExporter.assColorCode(fromHex: $0.style.outlineHex) ?? "&H000000&")}" } ?? ""
            let moved = cast != nil && look.away > 0 && look.position == nil ? "{\\pos(\(KaraokeLineAnimator.pixels(look.room.point.x)),\(KaraokeLineAnimator.pixels(look.room.point.y)))}" : ""
            guard let leader = staged.indices.first(where: { staged[$0].isTimed && KaraokeLinePlace.isPaired(spans[$0], spans[index]) }), !text.isEmpty,
                  let choreography = choreography(for: staged[leader].line)?.paired else { return [row(startCs, endCs, 0, moved + color + event.text, isRaised: false)] }
            place.index = places[leader].index
            let leads = choreography.leads(at: place, startMs: startCs * 10, usesLanes: false), start = startCs - leads.inMs / 10, total = endCs + leads.outMs / 10 - start
            animation.choreography = choreography
            return look.events(
                KaraokeStyledLine.words(text, durationCs: total), plainText: escape(text), fill: .k, animation: animation, place: place, durationCs: total, isFixed: false, isOverParticles: isOverParticles, escape: escape
            ).map { row(start + $0.startCs, start + $0.endCs, $0.layer, color + $0.text, isRaised: isOverParticles) }
        }
        return (rows, extra.sorted { $0.key < $1.key }.map(\.value), Dictionary(staged.filter(\.isElsewhere).map { ($0.line.id, $0.look.away) }) { first, _ in first })
    }

    /// 19j: gives lines that are sung at the same moment and at the same edge of the picture rows of their own.
    private static func stageLanes(_ staged: inout [Staged], _ cast: KaraokeVocalistCast, spacing: Double) {
        let timed = staged.indices.filter { staged[$0].isTimed && staged[$0].look.position == nil }
        for zone in Set(timed.map { staged[$0].look.zone }).sorted() {
            let own = timed.filter { staged[$0].look.zone == zone }
            let places = KaraokeLaneStaging.places(own.map { place in
                let line = staged[place].line, singers = cast.assignments[line.id]?.singers(ofSyllable: 0) ?? []
                return .init(startMs: line.startMs / 10 * 10, endMs: line.endMs / 10 * 10, singer: cast.profiles.firstIndex { singers.contains($0.id) } ?? cast.profiles.count)
            })
            for (group, members) in Dictionary(grouping: zip(own, places), by: { $0.1.group }) {
                var away = 0.0
                for lane in 0...(members.map(\.1.lane).max() ?? 0) {
                    let lines = members.filter { $0.1.lane == lane }.map(\.0)
                    for line in lines {
                        staged[line].lane = .init(lane: lane, group: group)
                        staged[line].look.away += away
                    }
                    // A row is as high as its highest line, and its lines may not come closer to each other than usual.
                    let heights = lines.map { line -> Double in
                        let look = staged[line].look, box = staged[line].sung?.box(at: look) ?? look.layout(staged[line].karaoke.syllables.map { KaraokeTimedText(text: $0.text, startCs: 0, endCs: 0) }).layout.box
                        guard !box.isNull else { return look.fontSize }
                        staged[line].room = box.minY...box.maxY
                        return max(look.fontSize, box.height)
                    }
                    away += max(0, (heights.max() ?? 0) + spacing)
                }
            }
        }
    }
}

private extension KaraokeStyledLine {
    /// Lines with the same one are at the same edge of the picture.
    var zone: Int { Int(margins.vertical) * 10 + alignment }
}
