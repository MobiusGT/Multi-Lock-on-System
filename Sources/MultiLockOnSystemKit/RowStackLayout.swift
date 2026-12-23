import CoreGraphics

/// 18h: where the rows of a long list are, one below the other. Only the rows that were shown have a measured height. The others
/// count with an estimate until they are.
public struct RowStackLayout: Equatable, Sendable {
    public private(set) var heights: [CGFloat]
    /// The top edge of every row.
    private var tops: [CGFloat]
    /// Above the first row.
    public let margin: CGFloat
    public let spacing: CGFloat

    public init(heights: [CGFloat] = [], margin: CGFloat = 0, spacing: CGFloat = 0) {
        self.heights = heights
        self.margin = margin
        self.spacing = spacing
        tops = Array(repeating: margin, count: heights.count)
        place(from: 0)
    }

    /// The bottom edge of the last row.
    public var end: CGFloat { heights.isEmpty ? margin : bottom(of: heights.count - 1) }

    public func top(of row: Int) -> CGFloat { tops[row] }
    public func bottom(of row: Int) -> CGFloat { tops[row] + heights[row] }

    public mutating func setHeight(_ height: CGFloat, of row: Int) {
        guard heights[row] != height else { return }
        heights[row] = height
        place(from: row + 1)
    }

    /// The rows with a part between two heights. Empty when there is none, as in the space between two rows.
    public func rows(from top: CGFloat, to bottom: CGFloat) -> Range<Int> {
        let first = place { self.bottom(of: $0) > top }
        return first..<max(first, place { tops[$0] >= bottom })
    }

    /// The first row for which something is true that stays true for every row after it.
    private func place(where isTrue: (Int) -> Bool) -> Int {
        var low = 0, high = heights.count
        while low < high {
            let middle = (low + high) / 2
            if isTrue(middle) { high = middle } else { low = middle + 1 }
        }
        return low
    }

    private mutating func place(from row: Int) {
        for next in max(1, row)..<max(1, row, heights.count) { tops[next] = tops[next - 1] + heights[next - 1] + spacing }
    }
}
