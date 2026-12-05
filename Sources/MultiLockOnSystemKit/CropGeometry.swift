import Foundation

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
