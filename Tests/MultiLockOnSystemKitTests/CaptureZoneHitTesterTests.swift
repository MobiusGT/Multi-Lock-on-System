import CoreGraphics
import Testing
@testable import MultiLockOnSystemKit

@Suite("Capture zone hit testing")
struct CaptureZoneHitTesterTests {
    private let canvas = CGSize(width: 800, height: 450)

    private func frame(_ rect: NormalizedRect) -> CGRect {
        CGRect(x: rect.x * canvas.width, y: rect.y * canvas.height,
               width: rect.width * canvas.width, height: rect.height * canvas.height)
    }

    private func hit(_ x: CGFloat, _ y: CGFloat, _ frames: [CGRect], selected: Int? = nil) -> CaptureZoneHitTester.Hit? {
        CaptureZoneHitTester.hit(at: CGPoint(x: x, y: y), frames: frames, selected: selected, handleSize: 16)
    }

    @Test("An enabled Top Zone never takes input meant for the Bottom Zone", arguments: [0, 1])
    func topZoneLeavesBottomZoneReachable(selected: Int) {
        let frames = [frame(.defaultBottomZone), frame(.defaultTopZone)]
        #expect(hit(frames[0].midX, frames[0].midY, frames, selected: selected) == .init(index: 0, part: .body))
        #expect(hit(frames[1].midX, frames[1].midY, frames, selected: selected) == .init(index: 1, part: .body))
        #expect(hit(frames[0].minX + 2, frames[0].minY + 2, frames, selected: selected) == .init(index: 0, part: .corner(.topLeft)))
        #expect(hit(400, 200, frames, selected: selected) == nil, "Empty canvas stays free for the frame stage")
    }

    @Test("Selected handles win over a box behind them and unselected pads stay inside their box")
    func handlePriority() {
        let frames = [CGRect(x: 0, y: 0, width: 400, height: 300), CGRect(x: 100, y: 100, width: 100, height: 60)]
        #expect(hit(95, 95, frames, selected: 1) == .init(index: 1, part: .corner(.topLeft)))
        #expect(hit(95, 95, frames, selected: 0) == .init(index: 0, part: .body))
        #expect(hit(104, 104, frames, selected: 0) == .init(index: 1, part: .corner(.topLeft)))
    }

    @Test("A small box stays reachable inside a larger one in either drawing order")
    func smallestBoxWins() {
        let large = CGRect(x: 0, y: 0, width: 400, height: 300)
        let small = CGRect(x: 100, y: 100, width: 100, height: 60)
        #expect(hit(150, 130, [large, small], selected: 0)?.index == 1)
        #expect(hit(150, 130, [small, large], selected: 1)?.index == 0)
    }

    @Test("Corner pads of a tiny box resolve to the nearest corner")
    func tinyBox() {
        let frames = [CGRect(x: 100, y: 100, width: 16, height: 16)]
        #expect(hit(101, 101, frames, selected: 0)?.part == .corner(.topLeft))
        #expect(hit(115, 115, frames, selected: 0)?.part == .corner(.bottomRight))
    }

    @Test("Every drag step is measured from the mouse-down rectangle, so steps never add up")
    func dragUsesStartSnapshot() {
        let start = NormalizedRect(x: 0.2, y: 0.2, width: 0.4, height: 0.4)
        let part = CaptureZoneHitTester.Part.corner(.bottomRight)
        for step in stride(from: 0, through: 80, by: 1) {
            let rect = CaptureZoneHitTester.rect(
                from: start, part: part, translation: CGSize(width: Double(step), height: Double(step) / 2), canvas: canvas
            )
            #expect(abs(rect.maxX - (0.6 + Double(step) / 800)) < 1e-9)
            #expect(abs(rect.maxY - (0.6 + Double(step) / 900)) < 1e-9)
            #expect(rect.x == start.x && rect.y == start.y, "The opposite corner stays anchored")
        }
        let collapsed = CaptureZoneHitTester.rect(from: start, part: part, translation: CGSize(width: -900, height: -900), canvas: canvas)
        #expect(abs(collapsed.width - NormalizedRect.minimumDimension) < 1e-9)
        #expect(abs(collapsed.height - NormalizedRect.minimumDimension) < 1e-9)
        let moved = CaptureZoneHitTester.rect(from: start, part: .body, translation: CGSize(width: 9000, height: 0), canvas: canvas)
        #expect(abs(moved.maxX - 1) < 1e-9)
        #expect(abs(moved.width - start.width) < 1e-9)
    }
}
