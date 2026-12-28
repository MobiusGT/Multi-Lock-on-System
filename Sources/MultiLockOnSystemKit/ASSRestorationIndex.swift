import Foundation

/// Per-import limits include unsuccessful lookups and companion/animation searches.
/// The caller discards all tentative matches on exhaustion.
struct ASSRestorationBudget {
    struct Exhausted: Error {}
    private var visits = 0
    private var scores = 0
    private var comparisons = 0

    mutating func visit() throws {
        visits += 1
        if visits & 255 == 0 { try Task.checkCancellation() }
        guard visits <= 1_000_000 else { throw Exhausted() }
    }

    mutating func score() throws {
        scores += 1
        guard scores <= 100_000 else { throw Exhausted() }
    }

    mutating func compare() throws {
        comparisons += 1
        if comparisons & 255 == 0 { try Task.checkCancellation() }
        guard comparisons <= 6_000_000 else { throw Exhausted() }
    }
}

struct ASSRestorationIndex {
    typealias Event = ASSReviewMetadata.Event
    private struct Bucket: Hashable {
        let style: String
        let second: Int
    }

    private var exact: [Event: [Int]] = [:]
    private var cursors: [Event: Int] = [:]
    private var starts: [Bucket: [Int]] = [:]
    private var ends: [Bucket: [Int]] = [:]
    private var intervals: [Int] = []
    private var maxEnd: [Int] = []
    private var leaves = 1
    private var keys: [Event] = []

    init(_ events: [KaraokeScriptEvent], budget: inout ASSRestorationBudget) throws {
        for (i, event) in events.enumerated() {
            try budget.visit()
            let key = Event(event)
            keys.append(key)
            exact[key, default: []].append(i)
        }
    }

    mutating func claim(_ events: [Event], budget: inout ASSRestorationBudget) throws -> [Int]? {
        var reserved: [Event: Int] = [:]
        var indices: [Int] = []
        for key in events {
            try budget.visit()
            let offset = reserved[key] ?? cursors[key] ?? 0
            guard let queue = exact[key], offset < queue.count else { return nil }
            indices.append(queue[offset])
            reserved[key] = offset + 1
        }
        for (key, offset) in reserved { cursors[key] = offset }
        return indices
    }

    func hasRemaining(_ events: [Event], budget: inout ASSRestorationBudget) throws -> Bool {
        for key in events {
            try budget.visit()
            if (cursors[key] ?? 0) < (exact[key]?.count ?? 0) { return true }
        }
        return false
    }

    /// A segment tree over start order prunes whole subtrees ending before the query.
    mutating func buildIntervals(excluding claimed: Set<Int>, budget: inout ASSRestorationBudget) throws {
        for (i, key) in keys.enumerated() where !claimed.contains(i) {
            try budget.visit()
            let style = key.style.folding(options: .caseInsensitive, locale: nil)
            starts[Bucket(style: style, second: key.startMs / 1000), default: []].append(i)
            ends[Bucket(style: style, second: key.endMs / 1000), default: []].append(i)
            intervals.append(i)
        }
        try intervals.sort {
            try budget.compare()
            return keys[$0].startMs < keys[$1].startMs
        }
        while leaves < intervals.count { leaves *= 2 }
        maxEnd = Array(repeating: -1, count: 2 * leaves)
        for (i, index) in intervals.enumerated() {
            try budget.visit()
            maxEnd[leaves + i] = keys[index].endMs
        }
        for i in (1..<leaves).reversed() {
            try budget.visit()
            maxEnd[i] = max(maxEnd[i * 2], maxEnd[i * 2 + 1])
        }
    }

    func overlaps(_ start: Int, _ end: Int, budget: inout ASSRestorationBudget) throws -> Set<Int> {
        var result = Set<Int>()
        func query(_ node: Int, _ low: Int, _ high: Int) throws {
            try budget.visit()
            guard low < intervals.count, maxEnd[node] > start, keys[intervals[low]].startMs < end else { return }
            if high - low == 1 {
                result.insert(intervals[low])
            } else {
                let mid = (low + high) / 2
                try query(node * 2, low, mid)
                try query(node * 2 + 1, mid, high)
            }
        }
        try query(1, 0, leaves)
        return result
    }

    func candidates(_ expected: Event, budget: inout ASSRestorationBudget) throws -> Set<Int> {
        var result = try overlaps(expected.startMs, expected.endMs, budget: &budget)
        let style = expected.style.folding(options: .caseInsensitive, locale: nil)
        for (table, time) in [(starts, expected.startMs), (ends, expected.endMs)] {
            for second in (time - 5000) / 1000...(time + 5000) / 1000 {
                for id in table[Bucket(style: style, second: second)] ?? [] {
                    try budget.visit()
                    let key = keys[id]
                    if abs(key.startMs - expected.startMs) <= 5000 || abs(key.endMs - expected.endMs) <= 5000 {
                        result.insert(id)
                    }
                }
            }
        }
        return result
    }

    func companion(for event: KaraokeScriptEvent, claimed: Set<Int>, budget: inout ASSRestorationBudget) throws -> Int? {
        for second in (event.startMs - 20) / 1000...(event.startMs + 20) / 1000 {
            for id in starts[Bucket(style: "secondary", second: second)] ?? [] {
                try budget.visit()
                if !claimed.contains(id), abs(keys[id].startMs - event.startMs) <= 20,
                   abs(keys[id].endMs - event.endMs) <= 20 { return id }
            }
        }
        return nil
    }
}
