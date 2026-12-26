import Foundation

// MARK: - 19z Which line an event of a script belongs to

/// Counts the events of a rendered script by the line that they draw.
///
/// A script does not say which line an event is from. The style, the actor and the row settle it first, and only then the time.
/// What several lines could still own goes to the one with the most room, so a line is over the limit only when it surely is.
struct KaraokeBudgetLedger {
    struct Line {
        /// Nil for a line whose events can have any style.
        var style: String?
        /// Whether events of a style that no line has can be from it.
        var takesOtherStyles: Bool
        var actor: String
        var startMs: Int
        var endMs: Int
    }

    struct Entry: Hashable {
        var line: Int
        var style: String
    }

    private(set) var counts: [Entry: Int] = [:]
    /// Events that are from none of the lines.
    private(set) var strays: [KaraokeScriptEvent] = []
    private let lineCount: Int

    /// For every line the events of all its styles.
    var totals: [Int] {
        counts.reduce(into: Array(repeating: 0, count: lineCount)) { $0[$1.key.line] += $1.value }
    }

    /// - Parameters:
    ///   - lines: In the order of the script, so the first of two rows is the first of two lines.
    ///   - reachMs: How far from its line an event may be. Nil when each event is from one of the lines.
    init(_ events: [KaraokeScriptEvent], lines: [Line], reachMs: Int?) {
        lineCount = lines.count
        let finder = OwnerFinder(lines, reachMs: reachMs)
        var known: [Moment: [Int]] = [:], shared: [Shared: [KaraokeScriptEvent]] = [:], keys: [String: String] = [:]
        for event in events {
            if Task.isCancelled { return }
            let moment = Moment(style: event.style, actor: event.actor, ms: (event.startMs + event.endMs) / 2)
            let owners = known[moment] ?? finder.owners(of: moment)
            known[moment] = owners
            let style = keys[event.style] ?? Self.styleKey(event.style)
            keys[event.style] = style
            switch owners.count {
            case 0: strays.append(event)
            case 1: counts[Entry(line: owners[0], style: style), default: 0] += 1
            default: shared[Shared(owners: owners, style: style), default: []].append(event)
            }
        }
        let order = shared.keys.sorted { a, b in
            a.owners == b.owners ? a.style < b.style : a.owners.lexicographicallyPrecedes(b.owners)
        }
        for key in order {
            share(shared[key] ?? [], among: key)
        }
    }

    /// The style without what the exporter adds for a glow or furigana, in small letters.
    static func styleKey(_ style: String) -> String {
        var key = style.lowercased()
        for suffix in [CueKaraokeStyles.glowSuffix.lowercased(), KaraokeScriptStyle.furiganaSuffix] where key.hasSuffix(suffix) {
            key.removeLast(suffix.count)
        }
        return key
    }

    // MARK: Lines that share the screen

    private struct Shared: Hashable {
        var owners: [Int]
        var style: String
    }

    private mutating func share(_ events: [KaraokeScriptEvent], among key: Shared) {
        let rows = Self.rows(of: events)
        var open = 0
        for event in events {
            guard rows.count == key.owners.count, let y = Self.height(of: event) else { open += 1; continue }
            let row = rows.indices.min { abs(rows[$0] - y) < abs(rows[$1] - y) } ?? 0
            counts[Entry(line: key.owners[row], style: key.style), default: 0] += 1
        }
        // One after the other to the line with the fewest.
        var loads = key.owners.map { counts[Entry(line: $0, style: key.style)] ?? 0 }
        for _ in 0..<open {
            loads[loads.indices.min { loads[$0] < loads[$1] } ?? 0] += 1
        }
        for (owner, load) in zip(key.owners, loads) where load > 0 { counts[Entry(line: owner, style: key.style)] = load }
    }

    /// The heights that the text stands at, in the order of the script. A height that only a few letters pass is no row.
    private static func rows(of events: [KaraokeScriptEvent]) -> [Double] {
        var heights: [Double] = [], uses: [Double: Int] = [:]
        for event in events where !event.text.contains(#/\\p[1-9]/#) {
            guard let y = height(of: event)?.rounded() else { continue }
            if uses[y] == nil { heights.append(y) }
            uses[y, default: 0] += 1
        }
        let total = uses.values.reduce(0, +)
        return heights.filter { (uses[$0] ?? 0) * 10 >= total }
    }

    /// Where an event ends up. Nil for one without a place of its own.
    private static func height(of event: KaraokeScriptEvent) -> Double? {
        if let match = event.text.firstMatch(of: #/\\pos\(\s*[-\d.]+\s*,\s*([-\d.]+)/#) { return Double(match.output.1) }
        if let match = event.text.firstMatch(of: #/\\move\(\s*[-\d.]+\s*,\s*[-\d.]+\s*,\s*[-\d.]+\s*,\s*([-\d.]+)/#) { return Double(match.output.1) }
        return Double(event.marginV).flatMap { $0 > 0 ? -$0 : nil }
    }

    // MARK: One event

    private struct Moment: Hashable {
        var style: String
        var actor: String
        var ms: Int
    }

    private struct OwnerFinder {
        let lines: [Line]
        let styles: [String?]
        let keys: [String?]
        let reachMs: Int

        init(_ lines: [Line], reachMs: Int?) {
            self.lines = lines
            (styles, keys) = (lines.map { $0.style?.lowercased() }, lines.map { $0.style.map(Self.stem) })
            self.reachMs = reachMs ?? .max
        }

        /// `Karaoke Lead 2` is the second look with the name `Karaoke Lead`.
        private static func stem(_ style: String) -> String {
            styleKey(style).replacing(#/\s\d+$/#, with: "")
        }

        private func distance(_ ms: Int, _ line: Line) -> Int {
            ms < line.startMs ? line.startMs - ms : max(0, ms - line.endMs)
        }

        func owners(of moment: Moment) -> [Int] {
            let near = lines.indices.filter { distance(moment.ms, lines[$0]) <= reachMs }
            guard !near.isEmpty else { return [] }
            let style = styleKey(moment.style), stem = Self.stem(moment.style)
            let tiers: [(Int) -> Bool] = [
                { styles[$0] == style }, { keys[$0] == stem }, { lines[$0].takesOtherStyles && styles[$0] != nil }, { lines[$0].takesOtherStyles },
            ]
            guard var owners = tiers.lazy.map({ near.filter($0) }).first(where: { !$0.isEmpty }) else { return [] }
            let sameActor = owners.filter { lines[$0].actor == moment.actor }
            if !sameActor.isEmpty { owners = sameActor }

            let showing = owners.filter { distance(moment.ms, lines[$0]) == 0 }
            guard showing.isEmpty else { return showing }
            // Between two lines it is the end of one or the beginning of the other.
            let before = owners.filter { lines[$0].endMs < moment.ms }, after = owners.filter { lines[$0].startMs > moment.ms }
            let lastEnd = before.map { lines[$0].endMs }.max(), nextStart = after.map { lines[$0].startMs }.min()
            return before.filter { lines[$0].endMs == lastEnd } + after.filter { lines[$0].startMs == nextStart }
        }
    }
}
