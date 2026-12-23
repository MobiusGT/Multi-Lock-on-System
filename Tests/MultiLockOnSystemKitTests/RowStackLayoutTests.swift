import CoreGraphics
import Testing
@testable import MultiLockOnSystemKit

@Suite("18h Rows of a long list")
struct RowStackLayoutTests {
    private let stack = RowStackLayout(heights: [100, 50, 80, 20], margin: 10, spacing: 5)

    @Test("Rows are one below the other, with a gap between them and a margin on top")
    func places() {
        #expect((0..<4).map { stack.top(of: $0) } == [10, 115, 170, 255])
        #expect(stack.bottom(of: 1) == 165 && stack.end == 275)
        #expect(RowStackLayout(heights: [], margin: 10, spacing: 5).end == 10)
    }

    @Test("A row that turns out to be taller moves the ones below it, and none above")
    func measures() {
        var stack = stack
        stack.setHeight(70, of: 1)
        #expect((0..<4).map { stack.top(of: $0) } == [10, 115, 190, 275] && stack.end == 295)
        stack.setHeight(50, of: 1)
        #expect(stack == self.stack)
        stack.setHeight(1, of: 3)
        #expect(stack.end == 256 && stack.top(of: 3) == 255)
    }

    @Test("Only rows with a part between two heights are in sight", arguments: [
        (0, 10, 0..<0), (0, 11, 0..<1), (10, 170, 0..<2), (109, 116, 0..<2), (110, 115, 1..<1), (111, 171, 1..<3), (274, 900, 3..<4),
        (275, 900, 4..<4), (-50, 900, 0..<4), (120, 130, 1..<2),
    ] as [(CGFloat, CGFloat, Range<Int>)])
    func finds(top: CGFloat, bottom: CGFloat, rows: Range<Int>) {
        #expect(stack.rows(from: top, to: bottom) == rows)
    }

    @Test("The rows in sight are the ones that a search through all of them finds")
    func matchesPlainSearch() {
        var heights: [CGFloat] = []
        for row in 0..<500 { heights.append(CGFloat(40 + (row * 37) % 90)) }
        let stack = RowStackLayout(heights: heights, margin: 12, spacing: 8)
        for top in stride(from: CGFloat(0), to: stack.end, by: 311) {
            let plain = heights.indices.filter { stack.bottom(of: $0) > top && stack.top(of: $0) < top + 600 }
            #expect(Array(stack.rows(from: top, to: top + 600)) == plain)
        }
    }
}
