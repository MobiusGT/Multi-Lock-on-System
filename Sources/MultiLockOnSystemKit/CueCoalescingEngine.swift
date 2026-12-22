import Foundation

/// One cue as the coalescing engine sees it.
public struct CoalescingCue: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var startMs: Int
    public var endMs: Int
    public var zone: ZoneKind
    public var text: String
    public var confidence: Double
    /// False for cues that must stay as they are, such as locked, edited, approved or typeset cues.
    /// Nothing is combined with them or across them.
    public var canCombine: Bool

    public init(
        id: UUID = UUID(), startMs: Int, endMs: Int, zone: ZoneKind = .bottom, text: String,
        confidence: Double = 1, canCombine: Bool = true
    ) {
        self.id = id
        self.startMs = startMs
        self.endMs = endMs
        self.zone = zone
        self.text = text
        self.confidence = confidence
        self.canCombine = canCombine
    }
}

/// Consecutive cues that become one.
public struct CueCombination: Equatable, Sendable {
    /// Every combined cue in time order.
    public var ids: [UUID]
    public var startMs: Int
    public var endMs: Int
    public var text: String
    /// The cue that each joined line of `text` was read from. One line was shown repeatedly when there is only one.
    public var sourceIDs: [UUID]
}

/// Finds consecutive cues that show one subtitle: lines split by OCR noise, and karaoke that adds an entry for
/// every highlighted syllable.
public enum CueCoalescingEngine: Sendable {
    /// Largest pause between two parts of one subtitle.
    public static let maximumGapMs = 350
    /// Text at least this similar is the same line.
    public static let automaticSimilarity = 0.82
    /// Text at least this similar is worth a look.
    public static let advisorySimilarity = 0.65

    // MARK: - Finding cues to combine

    /// Cues that are safe to combine without asking.
    public static func automaticCombinations(in cues: [CoalescingCue]) -> [CueCombination] {
        combinations(in: cues) { chain in
            progressiveRuns(in: repeats(in: chain))
        }
    }

    /// Consecutive cues with borderline similarity that only a person can judge. Leaves out everything
    /// `automaticCombinations` returns.
    public static func nearDuplicates(in cues: [CoalescingCue]) -> [CueCombination] {
        let automatic = Set(automaticCombinations(in: cues).flatMap(\.ids))
        return combinations(in: cues) { chain in
            runs(in: chain) { run, next in
                !automatic.contains(next.id) && !automatic.contains(run[run.count - 1].id)
                    && isNearDuplicate(run[run.count - 1].text, next.text)
            }
        }
    }

    /// Everything worth offering in review: repeats that nobody has combined yet, and near-duplicates.
    public static func suggestions(in cues: [CoalescingCue]) -> [CueCombination] {
        (automaticCombinations(in: cues) + nearDuplicates(in: cues)).sorted { $0.startMs < $1.startMs }
    }

    /// Applies `automaticCombinations` to Stage 1 cues before their images are taken.
    public static func combined(_ cues: [ClusteredCue]) -> [ClusteredCue] {
        let found = automaticCombinations(in: cues.map {
            CoalescingCue(id: $0.id, startMs: $0.startMs, endMs: $0.endMs, zone: $0.zone, text: $0.representativeText, confidence: $0.confidence)
        })
        guard !found.isEmpty else { return cues }
        let byID = Dictionary(uniqueKeysWithValues: cues.map { ($0.id, $0) })
        let absorbed = Set(found.flatMap { $0.ids.dropFirst() })
        let starts = Dictionary(uniqueKeysWithValues: found.map { ($0.ids[0], $0) })
        return cues.filter { !absorbed.contains($0.id) }.map { cue in
            guard let combination = starts[cue.id], let source = byID[combination.sourceIDs[0]] else { return cue }
            let parts = combination.ids.compactMap { byID[$0] }
            var cue = cue
            cue.endMs = combination.endMs
            cue.endBracketHighMs = parts.map(\.endBracketHighMs).max() ?? cue.endBracketHighMs
            cue.representativeText = combination.text
            cue.confidence = source.confidence
            cue.sampleTimestampsMs = parts.flatMap(\.sampleTimestampsMs)
            cue.clippedEdges = parts.reduce(into: []) { $0.formUnion($1.clippedEdges) }
            // Only full readings may vote on the final text.
            cue.readings = parts.filter { isSameLine($0.representativeText, combination.text) }.flatMap(\.readings)
            cue.completeTextMs = source.completeTextMs ?? source.startMs..<max(source.startMs + 1, source.endMs)
            return cue
        }
    }

    /// Why selected cues cannot become one.
    public enum CombineIssue: Equatable, Sendable {
        /// They are in different zones, or another cue lies between them.
        case apart
        case locked
    }

    /// Checks that `ids` are unlocked cues that follow each other in one zone. `cues` holds the whole episode.
    public static func issue(combining ids: Set<UUID>, in cues: [CoalescingCue]) -> CombineIssue? {
        let selected = cues.filter { ids.contains($0.id) }
        guard selected.count == ids.count, let zone = selected.first?.zone else { return .apart }
        let inZone = inOrder(cues.filter { $0.zone == zone }).map(\.id)
        guard let first = inZone.firstIndex(where: ids.contains), let last = inZone.lastIndex(where: ids.contains),
              inZone[first...last].allSatisfy(ids.contains), last - first + 1 == ids.count else { return .apart }
        return selected.allSatisfy(\.canCombine) ? nil : .locked
    }

    /// The cue that follows `id` in its zone.
    public static func next(after id: UUID, in cues: [CoalescingCue]) -> UUID? {
        guard let zone = cues.first(where: { $0.id == id })?.zone else { return nil }
        return inOrder(cues.filter { $0.zone == zone }).drop { $0.id != id }.dropFirst().first?.id
    }

    /// Combines cues that the user selected. Near-identical text is kept once, noise is dropped, and distinct lines
    /// are joined.
    public static func combine(_ cues: [CoalescingCue]) -> CueCombination? {
        guard cues.count > 1 else { return nil }
        let ordered = inOrder(cues)
        let readable = ordered.filter { !SubtitleNoiseFilter.isNoise($0.text) }
        let filled = readable.isEmpty ? ordered.filter { !$0.text.isEmpty } : readable
        let lines = progressiveRuns(in: repeats(in: filled)).map(cleanest).reduce(into: [CoalescingCue]()) { lines, next in
            // A person picked these cues, so one partial reading of a line is enough.
            if let last = lines.last, isFragment(last.text, next.text) {
                if next.text.count > last.text.count { lines[lines.count - 1] = next }
            } else {
                lines.append(next)
            }
        }
        return CueCombination(
            ids: ordered.map(\.id), startMs: ordered[0].startMs, endMs: ordered.map(\.endMs).max() ?? ordered[0].endMs,
            text: lines.map(\.text).joined(separator: "\n"),
            sourceIDs: lines.isEmpty ? [ordered[0].id] : lines.map(\.id)
        )
    }

    /// Splits `cues` into stretches of touching cues in one zone, groups each stretch and keeps groups of two or more.
    private static func combinations(
        in cues: [CoalescingCue], group: ([CoalescingCue]) -> [[CoalescingCue]]
    ) -> [CueCombination] {
        var found: [CueCombination] = []
        for zone in Set(cues.map(\.zone)) {
            let ordered = inOrder(cues.filter { $0.zone == zone && $0.endMs >= $0.startMs })
            let chains = runs(in: ordered) { run, next in
                next.canCombine && run[0].canCombine
                    && next.startMs - (run.map(\.endMs).max() ?? 0) <= maximumGapMs
            }
            for run in chains.flatMap(group) where run.count > 1 {
                let source = cleanest(run)
                found.append(CueCombination(
                    ids: run.map(\.id), startMs: run[0].startMs, endMs: run.map(\.endMs).max() ?? run[0].endMs,
                    text: source.text, sourceIDs: [source.id]
                ))
            }
        }
        return found.sorted { $0.startMs < $1.startMs }
    }

    private static func inOrder(_ cues: [CoalescingCue]) -> [CoalescingCue] {
        cues.sorted { ($0.startMs, $0.endMs) < ($1.startMs, $1.endMs) }
    }

    private static func runs(
        in cues: [CoalescingCue], joins: ([CoalescingCue], CoalescingCue) -> Bool
    ) -> [[CoalescingCue]] {
        cues.reduce(into: []) { runs, cue in
            if let last = runs.last, joins(last, cue) { runs[runs.count - 1].append(cue) } else { runs.append([cue]) }
        }
    }

    /// Groups consecutive cues that show the same line.
    private static func repeats(in cues: [CoalescingCue]) -> [[CoalescingCue]] {
        runs(in: cues) { run, next in run.contains { isSameLine($0.text, next.text) } }
    }

    /// Joins lines that appear or fade syllable by syllable. Three or more entries must show growing or shrinking
    /// parts of the same line. Two could be real dialogue, such as "Wait" and "Wait for me!".
    private static func progressiveRuns(in lines: [[CoalescingCue]]) -> [[CoalescingCue]] {
        var result: [[CoalescingCue]] = []
        var index = 0
        while index < lines.count {
            var end = index, longest = cleanest(lines[index]).text
            while end + 1 < lines.count {
                let next = cleanest(lines[end + 1]).text
                guard isFragment(longest, next, ratio: 0) else { break }
                if next.count > longest.count { longest = next }
                end += 1
            }
            // Joining two lines needs a third step.
            if end - index >= 2 {
                result.append(Array(lines[index...end].joined()))
                index = end + 1
            } else {
                result.append(lines[index])
                index += 1
            }
        }
        return result
    }

    // MARK: - Comparing text

    /// True when two texts are readings of one line.
    public static func isSameLine(_ first: String, _ second: String) -> Bool {
        let a = comparable(first), b = comparable(second)
        guard a != b else { return !a.isEmpty || (first == second && !first.isEmpty) }
        return CueClusterer.textSimilarity(a, b) >= automaticSimilarity && !changesMeaning(a, b)
    }

    /// True when two texts might be readings of one line.
    public static func isNearDuplicate(_ first: String, _ second: String) -> Bool {
        let a = comparable(first), b = comparable(second)
        // One different letter in a very short line is a different word.
        guard min(a.count, b.count) >= 5, a != b, !changesMeaning(a, b) else { return false }
        return CueClusterer.textSimilarity(a, b) >= advisorySimilarity
    }

    /// True when the shorter text is the start, the end or the middle of the longer one and is not a sentence of
    /// its own.
    static func isFragment(_ first: String, _ second: String, ratio: Double = 0.5) -> Bool {
        let (short, long) = first.count <= second.count ? (first, second) : (second, first)
        let part = comparable(short), whole = comparable(long)
        guard !part.isEmpty, Double(part.count) >= ratio * Double(whole.count) else { return false }
        guard part.count < 3 ? whole.hasPrefix(part) || whole.hasSuffix(part) : whole.contains(part) else { return false }
        return part == whole || short.trimmingCharacters(in: .whitespacesAndNewlines).last.map { !".!?…".contains($0) } == true
    }

    private static func comparable(_ text: String) -> String {
        CueClusterer.normalizeForComparison(SubtitleNoiseFilter.withoutStrayLetter(SubtitleNoiseFilter.sanitized(text)))
    }

    /// True when the only differences are numbers, labels or small words that a scriptwriter would change on purpose,
    /// so "Unit 01" and "Unit 02", "Plan A" and "Plan B" or "Is he here?" and "Is she here?" stay apart.
    static func changesMeaning(_ first: String, _ second: String) -> Bool {
        let a = comparable(first).split(separator: " ").map(String.init)
        let b = comparable(second).split(separator: " ").map(String.init)
        func numbers(_ words: [String]) -> [String] { words.filter { $0.allSatisfy(\.isNumber) } }
        if numbers(a) != numbers(b) { return true }
        let changes = b.difference(from: a)
        func words(_ changes: [CollectionDifference<String>.Change]) -> [String] {
            changes.map { change in
                switch change {
                case .insert(_, let word, _), .remove(_, let word, _): word
                }
            }
        }
        let added = words(changes.insertions), removed = words(changes.removals)
        guard !changes.isEmpty else { return false }
        // OCR may read a word as a label ("look" as "1ook"), but it rarely turns one label into another.
        if added.contains(where: isLabel), removed.contains(where: isLabel) { return true }
        return (added + removed).allSatisfy(decisiveWords.contains)
    }

    /// "A", "B2" or "3rd".
    private static func isLabel(_ word: String) -> Bool {
        word.count == 1 || word.first?.isNumber == true || (word.count <= 3 && word.contains(where: \.isNumber))
    }

    private static let decisiveWords: Set<String> = Set("""
        i me my mine you your yours he him his she her hers it its we us our ours they them their theirs who whom
        no not never none can cant cannot could couldnt will wont would wouldnt do dont does doesnt did didnt is isnt are arent
        was wasnt were werent has hasnt have havent had hadnt must mustnt should shouldnt yes
        left right up down on off in out over under before after with without more less first second third last next
        one two three four five six seven eight nine ten this that these those here there now then a an the
        mr mrs ms miss sir maam man men woman women boy girl boys girls brother sister father mother
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    // MARK: - Choosing text

    /// The reading that most of the others support, weighted by how long each was on screen and how sure OCR was.
    /// A line that is written out step by step keeps its full text.
    public static func cleanestText(_ readings: [(text: String, weight: Double)]) -> String {
        readings.isEmpty ? "" : readings[cleanestIndex(readings)].text
    }

    private static func cleanest(_ cues: [CoalescingCue]) -> CoalescingCue {
        cues[cleanestIndex(cues.map { ($0.text, max(1, Double($0.endMs - $0.startMs)) * max(0.05, $0.confidence)) })]
    }

    /// Different texts that take part in choosing the best one.
    private static let maximumCandidates = 24

    private static func cleanestIndex(_ readings: [(text: String, weight: Double)]) -> Int {
        var weights: [String: Double] = [:], order: [String] = []
        for reading in readings {
            if weights[reading.text] == nil { order.append(reading.text) }
            weights[reading.text, default: 0] += reading.weight
        }
        guard order.count > 1 else { return 0 }
        let best: String
        if isProgressive(order) {
            best = order.max { $0.count < $1.count } ?? order[0]
        } else {
            // Every text is compared with every other. A line that stays up for a minute has hundreds of readings.
            if order.count > maximumCandidates {
                let heaviest = order.indices.sorted { (weights[order[$1]] ?? 0, $0) < (weights[order[$0]] ?? 0, $1) }
                order = heaviest.prefix(maximumCandidates).sorted().map { order[$0] }
            }
            func support(_ text: String) -> Double {
                let similarity = order.reduce(0.0) { sum, other in
                    let match = text == other ? 1 : exactSimilarity(text, other)
                    return sum + match * match * (weights[other] ?? 0)
                }
                if SubtitleNoiseFilter.isNoise(text) { return similarity * 0.01 }
                let isClean = SubtitleNoiseFilter.sanitized(text) == text && SubtitleNoiseFilter.withoutStrayLetter(text) == text
                let clean = isClean ? similarity : similarity * 0.5
                return clean * pow(0.8, Double(min(3, SubtitleNoiseFilter.misreadWordCount(text))))
            }
            let scores = order.map(support)
            best = order[scores.indices.max { (scores[$0], order[$0].count) < (scores[$1], order[$1].count) } ?? 0]
        }
        // Prefer the longest showing of that text.
        return readings.indices.filter { readings[$0].text == best }.max { readings[$0].weight < readings[$1].weight } ?? 0
    }

    /// True when at least three texts each continue the one before, or each lose a part of it.
    private static func isProgressive(_ texts: [String]) -> Bool {
        let parts = texts.map(comparable).reduce(into: [String]()) { if $0.last != $1 { $0.append($1) } }
        guard parts.count >= 3 else { return false }
        return zip(parts, parts.dropFirst()).allSatisfy { $1.hasPrefix($0) } || zip(parts, parts.dropFirst()).allSatisfy { $0.hasSuffix($1) }
    }

    /// Edit similarity that also counts letter case and punctuation.
    private static func exactSimilarity(_ first: String, _ second: String) -> Double {
        let a = Array(first), b = Array(second)
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var previous = Array(0...b.count), current = previous
        for i in a.indices {
            current[0] = i + 1
            for j in b.indices {
                current[j + 1] = min(previous[j + 1] + 1, current[j] + 1, previous[j] + (a[i] == b[j] ? 0 : 1))
            }
            swap(&previous, &current)
        }
        return 1 - Double(previous[b.count]) / Double(max(a.count, b.count))
    }
}
