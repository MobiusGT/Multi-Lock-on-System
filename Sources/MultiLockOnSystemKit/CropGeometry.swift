import CoreGraphics
import Foundation

/// Edge of a Crop Zone that a detected text bounding box can touch or clip against.
public enum CropEdge: String, CaseIterable, Hashable, Codable, Sendable {
    case top
    case bottom
    case left
    case right
}

/// Top-left normalized bounding box (`0.0...1.0`) of a text observation inside a cropped frame.
public struct NormalizedTextBox: Equatable, Hashable, Codable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public var maxX: Double { x + width }
    public var maxY: Double { y + height }

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    /// Converts an Apple Vision `VNRecognizedTextObservation.boundingBox` (bottom-left origin)
    /// into top-left normalized coordinates (`0.0...1.0`).
    public static func fromVisionBoundingBox(_ rect: CGRect) -> NormalizedTextBox {
        let clampedX = min(max(0.0, Double(rect.origin.x)), 1.0)
        let clampedW = min(max(0.0, Double(rect.size.width)), 1.0 - clampedX)
        let clampedH = min(max(0.0, Double(rect.size.height)), 1.0)
        let topY = min(max(0.0, 1.0 - (Double(rect.origin.y) + clampedH)), 1.0 - clampedH)
        return NormalizedTextBox(x: clampedX, y: topY, width: clampedW, height: clampedH)
    }
}

/// Result of Stage 1 edge-proximity inspection on a cropped cue frame.
public struct EdgeClipReport: Equatable, Sendable {
    public var touchedEdges: Set<CropEdge>

    public var isClipped: Bool { !touchedEdges.isEmpty }

    public var orderedEdgeNames: [String] {
        CropEdge.allCases.filter { touchedEdges.contains($0) }.map(\.rawValue)
    }

    public init(touchedEdges: Set<CropEdge> = []) {
        self.touchedEdges = touchedEdges
    }
}

/// Inspects detected OCR bounding boxes inside a cropped frame to flag text touching or clipping
/// against crop boundaries while ignoring edges where text merely abuts a red Exclusion Mask.
public enum EdgeClipDetector: Sendable {
    public static let defaultMargin: Double = 0.025

    public static func detectClippedEdges(
        textBoxes: [NormalizedTextBox],
        activeZone: NormalizedRect,
        exclusionMasks: [NormalizedRect],
        margin: Double = EdgeClipDetector.defaultMargin
    ) -> EdgeClipReport {
        guard !textBoxes.isEmpty else { return EdgeClipReport() }
        let safeMargin = min(max(0.005, margin), 0.15)
        let zone = activeZone.clamped()

        // Project exclusion masks into crop-local normalized coordinates (0.0...1.0 inside activeZone).
        let localMasks: [NormalizedTextBox] = exclusionMasks.compactMap { mask in
            let m = mask.clamped()
            let interLeft = max(zone.x, m.x)
            let interRight = min(zone.maxX, m.maxX)
            let interTop = max(zone.y, m.y)
            let interBottom = min(zone.maxY, m.maxY)
            guard interRight > interLeft, interBottom > interTop else { return nil }
            return NormalizedTextBox(
                x: (interLeft - zone.x) / zone.width,
                y: (interTop - zone.y) / zone.height,
                width: (interRight - interLeft) / zone.width,
                height: (interBottom - interTop) / zone.height
            )
        }

        var clipped: Set<CropEdge> = []

        for box in textBoxes {
            guard box.width > 0.002, box.height > 0.002 else { continue }

            // Only flag an edge if the crop zone can still expand in that direction (not already
            // flush against the video boundary) AND the text box is not merely abutting a mask on that edge.
            if box.y <= safeMargin, zone.y > 0.002 {
                if !abutsMask(box: box, edge: .top, localMasks: localMasks, margin: safeMargin) {
                    clipped.insert(.top)
                }
            }
            if box.maxY >= 1.0 - safeMargin, zone.maxY < 0.998 {
                if !abutsMask(box: box, edge: .bottom, localMasks: localMasks, margin: safeMargin) {
                    clipped.insert(.bottom)
                }
            }
            if box.x <= safeMargin, zone.x > 0.002 {
                if !abutsMask(box: box, edge: .left, localMasks: localMasks, margin: safeMargin) {
                    clipped.insert(.left)
                }
            }
            if box.maxX >= 1.0 - safeMargin, zone.maxX < 0.998 {
                if !abutsMask(box: box, edge: .right, localMasks: localMasks, margin: safeMargin) {
                    clipped.insert(.right)
                }
            }
        }

        return EdgeClipReport(touchedEdges: clipped)
    }

    private static func abutsMask(
        box: NormalizedTextBox,
        edge: CropEdge,
        localMasks: [NormalizedTextBox],
        margin: Double
    ) -> Bool {
        let tolerance = margin * 2.0
        for mask in localMasks {
            switch edge {
            case .top:
                let overlapsHorizontally = min(box.maxX, mask.maxX) > max(box.x, mask.x) - tolerance
                let maskAtTopEdge = mask.y <= tolerance && box.y <= mask.maxY + tolerance
                if overlapsHorizontally && maskAtTopEdge { return true }
            case .bottom:
                let overlapsHorizontally = min(box.maxX, mask.maxX) > max(box.x, mask.x) - tolerance
                let maskAtBottomEdge = mask.maxY >= 1.0 - tolerance && box.maxY >= mask.y - tolerance
                if overlapsHorizontally && maskAtBottomEdge { return true }
            case .left:
                let overlapsVertically = min(box.maxY, mask.maxY) > max(box.y, mask.y) - tolerance
                let maskAtLeftEdge = mask.x <= tolerance && box.x <= mask.maxX + tolerance
                if overlapsVertically && maskAtLeftEdge { return true }
            case .right:
                let overlapsVertically = min(box.maxY, mask.maxY) > max(box.y, mask.y) - tolerance
                let maskAtRightEdge = mask.maxX >= 1.0 - tolerance && box.maxX >= mask.x - tolerance
                if overlapsVertically && maskAtRightEdge { return true }
            }
        }
        return false
    }
}

/// Corner handle identifier for pointer-driven resizing.
public enum ResizeCorner: String, CaseIterable, Sendable {
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight
}

/// Include Zone kind (`bottom` default, optional `top` for `\an8`).
public enum ZoneKind: String, CaseIterable, Codable, Sendable {
    case bottom
    case top

    public var title: String {
        switch self {
        case .bottom: "Bottom"
        case .top: "Top (\\an8)"
        }
    }
}

/// Resolution-independent rectangle in top-left normalized coordinates (`0.0...1.0`).
public struct NormalizedRect: Equatable, Hashable, Codable, Sendable {
    public static let minimumDimension: Double = 0.04

    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public static let defaultBottomZone = NormalizedRect(x: 0.08, y: 0.78, width: 0.84, height: 0.16) // grid: ok normalized 0...1 video fraction
    public static let defaultTopZone = NormalizedRect(x: 0.15, y: 0.04, width: 0.66, height: 0.12) // grid: ok normalized 0...1 video fraction
    public static let defaultExclusionMask = NormalizedRect(x: 0.84, y: 0.03, width: 0.13, height: 0.08) // grid: ok normalized 0...1 video fraction

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var maxX: Double { x + width }
    public var maxY: Double { y + height }

    /// Clamps coordinates and dimensions strictly inside `0.0...1.0` with at least `minimumDimension`.
    public func clamped(minimum: Double = NormalizedRect.minimumDimension) -> NormalizedRect {
        let safeMin = min(max(minimum, 0.01), 0.5)
        let rawX = x.isFinite ? x : 0
        let rawY = y.isFinite ? y : 0
        let rawW = width.isFinite ? width : safeMin
        let rawH = height.isFinite ? height : safeMin

        let clampedW = min(max(rawW, safeMin), 1.0)
        let clampedH = min(max(rawH, safeMin), 1.0)
        let clampedX = min(max(rawX, 0.0), 1.0 - clampedW)
        let clampedY = min(max(rawY, 0.0), 1.0 - clampedH)

        return NormalizedRect(x: clampedX, y: clampedY, width: clampedW, height: clampedH)
    }

    /// Translates the rectangle while preserving its width and height inside `0.0...1.0`.
    public func moved(dx: Double, dy: Double) -> NormalizedRect {
        let base = clamped()
        let safeDX = dx.isFinite ? dx : 0
        let safeDY = dy.isFinite ? dy : 0
        let nextX = min(max(base.x + safeDX, 0.0), 1.0 - base.width)
        let nextY = min(max(base.y + safeDY, 0.0), 1.0 - base.height)
        return NormalizedRect(x: nextX, y: nextY, width: base.width, height: base.height)
    }

    /// Resizes by dragging a specific corner while keeping the opposite corner anchored.
    public func resized(corner: ResizeCorner, dx: Double, dy: Double) -> NormalizedRect {
        let base = clamped()
        let safeDX = dx.isFinite ? dx : 0
        let safeDY = dy.isFinite ? dy : 0
        let minDim = Self.minimumDimension

        var left = base.x
        var right = base.maxX
        var top = base.y
        var bottom = base.maxY

        switch corner {
        case .topLeft:
            left = min(max(0.0, left + safeDX), right - minDim)
            top = min(max(0.0, top + safeDY), bottom - minDim)
        case .topRight:
            right = max(min(1.0, right + safeDX), left + minDim)
            top = min(max(0.0, top + safeDY), bottom - minDim)
        case .bottomLeft:
            left = min(max(0.0, left + safeDX), right - minDim)
            bottom = max(min(1.0, bottom + safeDY), top + minDim)
        case .bottomRight:
            right = max(min(1.0, right + safeDX), left + minDim)
            bottom = max(min(1.0, bottom + safeDY), top + minDim)
        }

        return NormalizedRect(x: left, y: top, width: right - left, height: bottom - top).clamped()
    }

    /// Resizes width and height symmetrically or against edges (used by keyboard / VoiceOver actions).
    public func resized(dw: Double, dh: Double) -> NormalizedRect {
        let base = clamped()
        let safeDW = dw.isFinite ? dw : 0
        let safeDH = dh.isFinite ? dh : 0
        let newW = min(max(base.width + safeDW, Self.minimumDimension), 1.0)
        let newH = min(max(base.height + safeDH, Self.minimumDimension), 1.0)
        let centeredX = base.x - (newW - base.width) / 2.0
        let centeredY = base.y - (newH - base.height) / 2.0
        return NormalizedRect(x: centeredX, y: centeredY, width: newW, height: newH).clamped()
    }

    /// Expands ONLY the touched edge(s) for Auto-Expand Crop on clipped subtitles (`+15%` vertical,
    /// `+10%` horizontal by default, floored by `minimumStep` so tight zones uncover extra lines cleanly),
    /// clamping strictly to video bounds `[0.0, 1.0]` without shifting untouched edges.
    public func expandedForClippedEdges(
        _ edges: Set<CropEdge>,
        verticalPadFraction: Double = 0.15,
        horizontalPadFraction: Double = 0.10,
        minimumStep: Double = 0.035
    ) -> NormalizedRect {
        let base = clamped()
        guard !edges.isEmpty else { return base }

        var left = base.x
        var right = base.maxX
        var top = base.y
        var bottom = base.maxY

        let vStep = max(base.height * max(0.0, verticalPadFraction), max(0.0, minimumStep))
        let hStep = max(base.width * max(0.0, horizontalPadFraction), max(0.0, minimumStep))

        if edges.contains(.top) {
            top = max(0.0, top - vStep)
        }
        if edges.contains(.bottom) {
            bottom = min(1.0, bottom + vStep)
        }
        if edges.contains(.left) {
            left = max(0.0, left - hStep)
        }
        if edges.contains(.right) {
            right = min(1.0, right + hStep)
        }

        return NormalizedRect(
            x: left,
            y: top,
            width: max(Self.minimumDimension, right - left),
            height: max(Self.minimumDimension, bottom - top)
        ).clamped()
    }
}

/// A named red Exclusion Mask persisted in normalized `0.0...1.0` coordinates.
public struct ExclusionMask: Identifiable, Equatable, Hashable, Codable, Sendable {
    public var id: UUID
    public var label: String
    public var rect: NormalizedRect

    public init(id: UUID = UUID(), label: String, rect: NormalizedRect) {
        self.id = id
        self.label = label
        self.rect = rect.clamped()
    }
}

/// Even-pixel integer rectangle for `ffmpeg` `crop` and `drawbox` filters.
public struct PixelRect: Equatable, Hashable, Codable, Sendable {
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var summary: String {
        "\(width)×\(height) @ (\(x), \(y))"
    }
}

/// Converts normalized `0.0...1.0` Zones and Exclusion Masks into even-pixel `ffmpeg` filter strings
/// cleanly across 16:9, 4:3, and anamorphic SAR/DAR video streams.
public enum CropFilterBuilder: Sendable {
    /// Converts a normalized rectangle into strictly even-pixel coded coordinates clamped
    /// inside `[0, codedWidth]` × `[0, codedHeight]` so YUV 4:2:0 chroma subsampling stays aligned.
    public static func codedPixelRect(
        for normalized: NormalizedRect,
        codedWidth: Int,
        codedHeight: Int
    ) -> PixelRect {
        let safeW = max(2, codedWidth & ~1)
        let safeH = max(2, codedHeight & ~1)
        let rect = normalized.clamped()

        let rawX = Int((rect.x * Double(safeW)).rounded(.down))
        let rawY = Int((rect.y * Double(safeH)).rounded(.down))
        let x = min(max(0, rawX & ~1), safeW - 2)
        let y = min(max(0, rawY & ~1), safeH - 2)

        let rawRight = Int(((rect.x + rect.width) * Double(safeW)).rounded(.up))
        let rawBottom = Int(((rect.y + rect.height) * Double(safeH)).rounded(.up))
        let evenRight = min(safeW, max(x + 2, ((rawRight + 1) & ~1)))
        let evenBottom = min(safeH, max(y + 2, ((rawBottom + 1) & ~1)))

        let width = max(2, (evenRight - x) & ~1)
        let height = max(2, (evenBottom - y) & ~1)

        return PixelRect(x: x, y: y, width: min(width, safeW - x), height: min(height, safeH - y))
    }

    /// Computes even-pixel display-aspect-ratio dimensions for UI readouts on anamorphic streams
    /// (e.g., 720×480 DVD with SAR 32:27 -> 854×480 display canvas).
    public static func displayPixelRect(
        for normalized: NormalizedRect,
        codedWidth: Int,
        codedHeight: Int,
        sampleAspectRatio: String
    ) -> PixelRect {
        let sar = FFprobeParser.parseRatio(sampleAspectRatio) ?? 1.0
        let displayW = max(2, Int((Double(codedWidth) * sar).rounded()) & ~1)
        return codedPixelRect(for: normalized, codedWidth: displayW, codedHeight: codedHeight)
    }

    /// Emits `drawbox=x=...:y=...:w=...:h=...:color=black@1:t=fill` for an Exclusion Mask.
    public static func drawboxFilter(
        for mask: NormalizedRect,
        codedWidth: Int,
        codedHeight: Int
    ) -> String {
        let px = codedPixelRect(for: mask, codedWidth: codedWidth, codedHeight: codedHeight)
        return "drawbox=x=\(px.x):y=\(px.y):w=\(px.width):h=\(px.height):color=black@1:t=fill"
    }

    /// Emits `crop=w:h:x:y` for an Include Zone.
    public static func cropFilter(
        for zone: NormalizedRect,
        codedWidth: Int,
        codedHeight: Int
    ) -> String {
        let px = codedPixelRect(for: zone, codedWidth: codedWidth, codedHeight: codedHeight)
        return "crop=\(px.width):\(px.height):\(px.x):\(px.y)"
    }

    /// Builds a complete Stage 1 / crop `ffmpeg -vf` chain:
    /// 1. Solid-black `drawbox` Exclusion Masks in full coded coordinates (always BEFORE `crop`),
    /// 2. `crop` to the target Include Zone,
    /// 3. Optional SAR normalization (`scale=trunc(iw*sar/2)*2:ih,setsar=1`) for anamorphic streams.
    public static func filterGraph(
        zone: NormalizedRect,
        exclusionMasks: [NormalizedRect],
        codedWidth: Int,
        codedHeight: Int,
        sampleAspectRatio: String = "1:1"
    ) -> String {
        var filters: [String] = []
        for mask in exclusionMasks {
            filters.append(drawboxFilter(for: mask, codedWidth: codedWidth, codedHeight: codedHeight))
        }
        filters.append(cropFilter(for: zone, codedWidth: codedWidth, codedHeight: codedHeight))

        if let sar = FFprobeParser.parseRatio(sampleAspectRatio), abs(sar - 1.0) > 0.01 {
            filters.append("scale=trunc(iw*sar/2)*2:ih")
            filters.append("setsar=1")
        }
        return filters.joined(separator: ",")
    }
}
