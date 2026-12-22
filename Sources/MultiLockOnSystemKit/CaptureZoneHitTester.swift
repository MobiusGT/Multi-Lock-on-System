import CoreGraphics

/// Resolves one pointer position to a Crop Zone, Exclusion Mask or corner handle on the video canvas.
///
/// The overlay routes all pointer input through this one test, so a zone can only react inside its own box
/// and handle pads and can never cover another zone.
public enum CaptureZoneHitTester: Sendable {
    public enum Part: Equatable, Hashable, Sendable {
        case body
        case corner(ResizeCorner)
    }

    public struct Hit: Equatable, Sendable {
        public var index: Int
        public var part: Part

        public init(index: Int, part: Part) {
            self.index = index
            self.part = part
        }
    }

    /// - Parameters:
    ///   - frames: Boxes in canvas points, in drawing order (last is on top).
    ///   - selected: Index whose handles are always visible, so their full pads count.
    ///   - handleSize: Side length of the square pad around each corner.
    public static func hit(at point: CGPoint, frames: [CGRect], selected: Int?, handleSize: CGFloat) -> Hit? {
        if let selected, frames.indices.contains(selected),
           let corner = corner(at: point, of: frames[selected], handleSize: handleSize) {
            return Hit(index: selected, part: .corner(corner))
        }
        // The smallest box wins where boxes overlap. The larger one stays reachable around it.
        var match: Int?
        for index in frames.indices where frames[index].contains(point) {
            if let current = match, area(frames[current]) < area(frames[index]) { continue }
            match = index
        }
        guard let match else { return nil }
        // Other handles appear on hover, so they only count inside their own box.
        if let corner = corner(at: point, of: frames[match], handleSize: handleSize) {
            return Hit(index: match, part: .corner(corner))
        }
        return Hit(index: match, part: .body)
    }

    /// Moves or resizes `start`, the rectangle at mouse-down, by the pointer's total travel on a fixed canvas.
    public static func rect(from start: NormalizedRect, part: Part, translation: CGSize, canvas: CGSize) -> NormalizedRect {
        let dx = Double(translation.width) / Double(max(1, canvas.width))
        let dy = Double(translation.height) / Double(max(1, canvas.height))
        return switch part {
        case .body: start.moved(dx: dx, dy: dy)
        case .corner(let corner): start.resized(corner: corner, dx: dx, dy: dy)
        }
    }

    private static func corner(at point: CGPoint, of frame: CGRect, handleSize: CGFloat) -> ResizeCorner? {
        let positions: [(ResizeCorner, CGPoint)] = [
            (.topLeft, CGPoint(x: frame.minX, y: frame.minY)),
            (.topRight, CGPoint(x: frame.maxX, y: frame.minY)),
            (.bottomLeft, CGPoint(x: frame.minX, y: frame.maxY)),
            (.bottomRight, CGPoint(x: frame.maxX, y: frame.maxY)),
        ]
        // Pads of a very small box overlap, so take the nearest corner.
        return positions
            .filter { abs(point.x - $0.1.x) <= handleSize / 2 && abs(point.y - $0.1.y) <= handleSize / 2 }
            .min { distance(point, $0.1) < distance(point, $1.1) }?.0
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }

    private static func area(_ rect: CGRect) -> CGFloat {
        rect.width * rect.height
    }
}
