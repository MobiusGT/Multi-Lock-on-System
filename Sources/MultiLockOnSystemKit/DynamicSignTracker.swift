import Foundation

/// A burned-in sign outside the Crop Zones, with a box that is active only while the sign is on screen.
public struct DynamicSign: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var text: String
    public var confidence: Double
    /// Tight box around the text. Its center places the exported sign.
    public var bounds: NormalizedRect
    /// `bounds` with room for outlines, cut off where a Crop Zone begins.
    public var cropRect: NormalizedRect
    /// First and last time the sign was on screen.
    public var startMs: Int
    public var endMs: Int
    /// What each sampled frame showed.
    public var readings: [TypesetBoxObservation]

    /// The sign as a cue whose zone is `cropRect`, so `SubtitleTimingRefiner` can find its exact frames.
    public func clusteredCue(stepMs: Int) -> ClusteredCue {
        ClusteredCue(
            id: id, zone: .top, startMs: startMs, endMs: endMs,
            startBracketLowMs: max(0, startMs - stepMs), endBracketHighMs: endMs + stepMs,
            representativeText: text, confidence: confidence, sampleTimestampsMs: readings.map(\.timestampMs),
            readings: readings.enumerated().map { index, reading in
                let box = reading.boundingBox
                return Stage1FrameSample(
                    frameIndex: index, timestampMs: reading.timestampMs, zone: .top, rawText: reading.text,
                    confidence: reading.confidence,
                    textBoxes: [NormalizedTextBox(
                        x: (box.x - cropRect.x) / cropRect.width, y: (box.y - cropRect.y) / cropRect.height,
                        width: box.width / cropRect.width, height: box.height / cropRect.height
                    )]
                )
            }
        )
    }
}

/// Finds signs, titles and notes that a subtitle group placed on the picture, without a zone drawn by hand.
///
/// Feed it the text boxes of evenly spaced full frames in order. A sign is text that stays in one place over several
/// frames and reads the same in them. Pans, flashes, film grain and line art fail one of those tests. Dialogue in the
/// Bottom and Top Zones, vertical text, Japanese production credits and corner logos are left out as well.
public struct DynamicSignTracker {
    private struct Track {
        var readings: [TypesetBoxObservation]
        var last: TypesetBoxObservation { readings[readings.count - 1] }
    }

    private static let heights = 0.012...0.3
    /// Share of a box that may reach into a zone or mask.
    private static let zoneOverlap = 0.1
    private static let similarText = 0.6
    /// Farthest a sign may seem to move between two samples because Vision read only a part of it.
    private static let reach = (x: 0.15, y: 0.06)
    /// How long text must stay before it counts as a sign.
    private static let persistenceMs = 700.0
    /// A corner logo stays this long, or comes back this often.
    private static let logoMs = 45_000
    private static let logoRepeats = 3
    private static let creditWords = [
        "企画", "製作", "制作", "監督", "脚本", "原作", "作画", "音楽", "演出", "協力", "提供", "主題歌", "作詞", "作曲", "編曲",
        "撮影", "編集", "美術", "録音", "声の出演", "絵コンテ", "キャラクターデザイン", "プロデューサー", "アニメーション",
    ]

    private let stepMs: Int
    private let zones: [NormalizedRect]
    private let masks: [NormalizedRect]
    private let filter: TypesetScriptFilter
    private let aspectRatio: Double
    private var active: [Track] = []
    private var found: [DynamicSign] = []

    /// - Parameters:
    ///   - stepMs: Time between two frames passed to `consume`.
    ///   - zones: Active Bottom and Top Zones. Text in them belongs to dialogue.
    ///   - aspectRatio: Display aspect ratio of the frames.
    public init(
        stepMs: Int, zones: [NormalizedRect], exclusionMasks: [NormalizedRect] = [],
        scriptFilter: TypesetScriptFilter = .latinOnly, aspectRatio: Double = 16.0 / 9.0
    ) {
        self.stepMs = max(1, stepMs)
        self.zones = zones
        masks = exclusionMasks
        filter = scriptFilter
        self.aspectRatio = aspectRatio.isFinite && aspectRatio > 0 ? aspectRatio : 16.0 / 9.0
    }

    /// Takes every text box of the next frame, those inside the zones included.
    public mutating func consume(timestampMs: Int, boxes: [TypesetBoxObservation]) {
        retire(before: timestampMs - stepMs * 5 / 2)
        var free = Set(active.indices)
        for text in texts(in: boxes, timestampMs: timestampMs) {
            let match = free.compactMap { index in score(active[index], text).map { (index, $0) } }
                .max { ($0.1, $1.0) < ($1.1, $0.0) }?.0
            if let match {
                active[match].readings.append(text)
                free.remove(match)
            } else {
                active.append(Track(readings: [text]))
            }
        }
    }

    /// Returns all signs in time order.
    public mutating func finish() -> [DynamicSign] {
        retire(before: .max)
        let logos = found.filter { sign in
            isInCorner(sign.bounds) && (sign.endMs - sign.startMs >= Self.logoMs || found.count {
                Self.distance($0.bounds, sign.bounds) < 0.03
                    && CueClusterer.textSimilarity($0.text, sign.text) >= Self.similarText
            } >= Self.logoRepeats)
        }.map(\.id)
        return found.filter { !logos.contains($0.id) }.sorted { ($0.startMs, $0.bounds.y) < ($1.startMs, $1.bounds.y) }
    }

    // MARK: - One frame

    /// Joins the pieces of each text on screen and leaves out everything that cannot be a sign.
    private func texts(in boxes: [TypesetBoxObservation], timestampMs: Int) -> [TypesetBoxObservation] {
        let sized = boxes.filter { Self.heights.contains($0.boundingBox.height) }
        // Lines above a zone still belong to dialogue when they continue a line inside it.
        var dialogue = sized.filter { box in zones.contains { Self.share(of: box.boundingBox, inside: $0) > Self.zoneOverlap } }
        var others = sized.filter { box in !dialogue.contains(box) }
        while let index = others.firstIndex(where: { box in
            dialogue.contains { isNextLine($0.boundingBox, box.boundingBox) || isSameLine($0.boundingBox, box.boundingBox) }
        }) { dialogue.append(others.remove(at: index)) }

        var blocks: [[TypesetBoxObservation]] = []
        for box in others where !isMasked(box.boundingBox) {
            let near = blocks.indices.filter { index in
                blocks[index].contains { isNextLine($0.boundingBox, box.boundingBox) || isSameLine($0.boundingBox, box.boundingBox) }
            }
            let joined = near.flatMap { blocks[$0] } + [box]
            for index in near.reversed() { blocks.remove(at: index) }
            blocks.append(joined)
        }
        return blocks.compactMap { block in
            let lines = Self.lines(of: block)
            let text = lines.map { $0.map(\.text).joined(separator: " ") }.joined(separator: "\n")
            guard isReadable(text), !block.contains(where: isVertical) else { return nil }
            return TypesetBoxObservation(
                timestampMs: timestampMs, text: text,
                confidence: block.reduce(0) { $0 + $1.confidence } / Double(block.count),
                boundingBox: block.dropFirst().reduce(block[0].boundingBox) { Self.union($0, $1.boundingBox) }
            )
        }
    }

    private func isReadable(_ text: String) -> Bool {
        guard TypesetSweepFilter.passesScriptFilter(text, filter: filter), !SubtitleNoiseFilter.isNoise(text),
              SubtitleNoiseFilter.letterCount(text) >= 2 else { return false }
        return !Self.isCredit(text, filter: filter)
    }

    /// True for Japanese production credits. They run in stacks or name a role, and a few Latin letters beside them
    /// do not make a translated sign.
    public static func isCredit(_ text: String, filter: TypesetScriptFilter) -> Bool {
        let japanese = text.unicodeScalars.count(where: SubtitleNoiseFilter.isCJK)
        guard japanese > 0 else { return false }
        let latin = text.unicodeScalars.count { $0.isASCII && $0.properties.isAlphabetic }
        return text.split(separator: "\n").count >= 3 || creditWords.contains { text.contains($0) }
            || (filter == .latinOnly && latin <= japanese)
    }

    /// Columns of kanji and kana are taller than they are wide.
    private func isVertical(_ box: TypesetBoxObservation) -> Bool {
        SubtitleNoiseFilter.letterCount(box.text) >= 2
            && box.boundingBox.height > 1.2 * box.boundingBox.width * aspectRatio
    }

    private func isMasked(_ box: NormalizedRect) -> Bool {
        masks.contains { Self.share(of: box, inside: $0) > Self.zoneOverlap }
    }

    private func isSameLine(_ a: NormalizedRect, _ b: NormalizedRect) -> Bool {
        let gap = (max(a.x, b.x) - min(a.maxX, b.maxX)) * aspectRatio
        return abs(Self.midY(a) - Self.midY(b)) < 0.5 * min(a.height, b.height) && gap <= 1.2 * max(a.height, b.height)
    }

    private func isNextLine(_ a: NormalizedRect, _ b: NormalizedRect) -> Bool {
        let gap = max(a.y, b.y) - min(a.maxY, b.maxY), shared = min(a.maxX, b.maxX) - max(a.x, b.x)
        let small = min(a.height, b.height)
        return gap <= 0.8 * small && max(a.height, b.height) <= 1.7 * small && shared >= 0.4 * min(a.width, b.width)
    }

    private static func lines(of block: [TypesetBoxObservation]) -> [[TypesetBoxObservation]] {
        var lines: [[TypesetBoxObservation]] = []
        for box in block.sorted(by: { midY($0.boundingBox) < midY($1.boundingBox) }) {
            if let last = lines.last?.first,
               abs(midY(last.boundingBox) - midY(box.boundingBox)) < 0.5 * min(last.boundingBox.height, box.boundingBox.height) {
                lines[lines.count - 1].append(box)
            } else {
                lines.append([box])
            }
        }
        return lines.map { $0.sorted { $0.boundingBox.x < $1.boundingBox.x } }
    }

    // MARK: - Tracks

    /// How well a text continues a track, or nil when it is another text. Text that moves a little still matches,
    /// so a slow pan makes one track, which then fails as a whole.
    private func score(_ track: Track, _ next: TypesetBoxObservation) -> Double? {
        let previous = track.last, a = previous.boundingBox, b = next.boundingBox
        let similarity = CueClusterer.textSimilarity(previous.text, next.text)
        let overlap = TypesetSweepClusterer.intersectionOverUnion(a, b)
        let isNear = abs(Self.midX(a) - Self.midX(b)) <= Self.reach.x && abs(Self.midY(a) - Self.midY(b)) <= Self.reach.y
        guard (isNear && similarity >= Self.similarText) || (overlap >= 0.6 && similarity >= 0.35) else { return nil }
        return similarity + overlap
    }

    private mutating func retire(before time: Int) {
        let ended = active.filter { $0.last.timestampMs < time }
        active.removeAll { $0.last.timestampMs < time }
        for track in ended { found += Self.split(track.readings).compactMap(sign) }
    }

    /// A sign can change in place, such as "Room 03" to "Room 04". One misread number is not a change.
    private static func split(_ readings: [TypesetBoxObservation]) -> [[TypesetBoxObservation]] {
        let numbers = readings.map { $0.text.filter(\.isNumber) }
        func common(_ range: Range<Int>) -> String? {
            let groups = Dictionary(grouping: range, by: { numbers[$0] })
            guard range.count >= 2, let most = groups.max(by: { $0.value.count < $1.value.count }),
                  most.value.count * 5 >= range.count * 4 else { return nil }
            return most.key
        }
        for cut in readings.indices where cut >= 2 && numbers[cut] != numbers[cut - 1] {
            if let before = common(0..<cut), let after = common(cut..<min(cut + 3, readings.count)), before != after {
                return [Array(readings[..<cut])] + split(Array(readings[cut...]))
            }
        }
        return [readings]
    }

    /// The sign a track shows, or nil when it did not stay, stand still or read the same for long enough.
    private func sign(_ readings: [TypesetBoxObservation]) -> DynamicSign? {
        let required = max(2, Int((Self.persistenceMs / Double(stepMs)).rounded(.up)) + 1)
        guard readings.count >= required, let first = readings.first, let last = readings.last else { return nil }
        let samples = (last.timestampMs - first.timestampMs) / stepMs + 1
        guard readings.count * 2 > samples else { return nil }

        let text = CueCoalescingEngine.cleanestText(readings.map { ($0.text, max(0.05, $0.confidence)) })
        let alike = readings.filter { CueClusterer.textSimilarity($0.text, text) >= Self.similarText }
        guard alike.count * 2 > readings.count, alike.count >= 2 else { return nil }
        // Vision may miss the first or last word, so one edge that stays put is enough.
        let boxes = alike.map(\.boundingBox), limit = max(0.01, 0.35 * Self.median(boxes.map(\.height)))
        let edges: [(NormalizedRect) -> Double] = [\.x, Self.midX, \.maxX]
        guard edges.contains(where: { Self.isSteady(boxes.map($0), limit / aspectRatio) }),
              Self.isSteady(boxes.map(Self.midY), limit) else { return nil }

        // The box of the complete text, without the odd reading that took in some artwork.
        let complete = readings.filter { CueClusterer.textSimilarity($0.text, text) >= 0.85 }.map(\.boundingBox)
        let measured = complete.isEmpty ? boxes : complete
        let left = Self.median(measured.map(\.x)), top = Self.median(measured.map(\.y))
        let bounds = NormalizedRect(
            x: left, y: top, width: Self.median(measured.map(\.maxX)) - left, height: Self.median(measured.map(\.maxY)) - top
        ).clamped(minimum: 0.01)
        return DynamicSign(
            id: UUID(), text: text, confidence: min(1, alike.reduce(0) { $0 + $1.confidence } / Double(alike.count)),
            bounds: bounds, cropRect: cropRect(around: bounds, lines: text.split(separator: "\n").count),
            startMs: first.timestampMs, endMs: last.timestampMs, readings: readings
        )
    }

    /// Most positions stay near the middle one, and the end is where the start was.
    private static func isSteady(_ values: [Double], _ limit: Double) -> Bool {
        let middle = median(values), part = max(1, values.count / 3)
        return values.count { abs($0 - middle) <= limit } * 5 >= values.count * 4
            && abs(median(Array(values.prefix(part))) - median(Array(values.suffix(part)))) <= limit
    }

    private func cropRect(around box: NormalizedRect, lines: Int) -> NormalizedRect {
        let line = box.height / Double(max(1, lines)), padY = max(0.012, 0.45 * line), padX = max(0.012, 0.7 * line / aspectRatio)
        var top = max(0, box.y - padY), bottom = min(1, box.maxY + padY)
        for zone in zones where zone.x < box.maxX && box.x < zone.maxX {
            if zone.y >= Self.midY(box) { bottom = min(bottom, max(box.maxY, zone.y)) }
            if zone.maxY <= Self.midY(box) { top = max(top, min(box.y, zone.maxY)) }
        }
        let left = max(0, box.x - padX)
        return NormalizedRect(x: left, y: top, width: min(1, box.maxX + padX) - left, height: bottom - top).clamped(minimum: 0.02)
    }

    private func isInCorner(_ box: NormalizedRect) -> Bool {
        let x = Self.midX(box), y = Self.midY(box)
        return (x < 0.24 || x > 0.76) && (y < 0.2 || y > 0.8)
    }

    // MARK: - Geometry

    private static func midX(_ box: NormalizedRect) -> Double { box.x + box.width / 2 }
    private static func midY(_ box: NormalizedRect) -> Double { box.y + box.height / 2 }

    private static func distance(_ a: NormalizedRect, _ b: NormalizedRect) -> Double {
        max(abs(midX(a) - midX(b)), abs(midY(a) - midY(b)))
    }

    static func share(of box: NormalizedRect, inside zone: NormalizedRect) -> Double {
        let width = min(box.maxX, zone.maxX) - max(box.x, zone.x), height = min(box.maxY, zone.maxY) - max(box.y, zone.y)
        guard width > 0, height > 0, box.width > 0, box.height > 0 else { return 0 }
        return width * height / (box.width * box.height)
    }

    private static func union(_ a: NormalizedRect, _ b: NormalizedRect) -> NormalizedRect {
        let x = min(a.x, b.x), y = min(a.y, b.y)
        return NormalizedRect(x: x, y: y, width: max(a.maxX, b.maxX) - x, height: max(a.maxY, b.maxY) - y)
    }

    private static func median(_ values: [Double]) -> Double {
        values.isEmpty ? 0 : values.sorted()[values.count / 2]
    }
}
