import Foundation

// MARK: - Native Bitmap Subtitle Domain Models

/// Pure-Swift representation of `PsychoFrame.DVDCLUTProvenance` for DVD SPU tracks (nil for PGS).
public enum NativeDVDCLUTProvenance: String, Codable, Hashable, Sendable {
    case ifoPalette = "ifo_palette"
    case containerMetadata = "container_metadata"
    case defaultFallback = "default_fallback"

    public var displayLabel: String {
        switch self {
        case .ifoPalette: "IFO Palette"
        case .containerMetadata: "Container CLUT"
        case .defaultFallback: "Default Fallback Palette"
        }
    }
}

/// Typed errors surfaced by `NativeBitmapSubtitleAdapter`, mapping `PsychoFrame.BitmapSubtitleError`
/// cleanly with explicit 4K allocation-limit fallback messaging.
public enum NativeBitmapSubtitleError: Error, LocalizedError, Equatable, Sendable {
    case trackNotFound
    case invalidBitmap
    case allocationLimitExceeded
    case collectionLimitExceeded
    case extractionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .trackNotFound:
            return "No PGS or DVD bitmap subtitle track was found in this source."
        case .invalidBitmap:
            return "A bitmap subtitle display set contained invalid pixel geometry or RLE data."
        case .allocationLimitExceeded:
            return "Bitmap subtitle canvas exceeds the native 3840×2160 safety limit. MLS will keep the Python worker bitmap decoder available as fallback."
        case .collectionLimitExceeded:
            return "Bitmap subtitle track exceeded the in-memory cue or RGBA budget. Stream cues or decode via the worker pipeline."
        case .extractionFailed(let detail):
            return "Native bitmap subtitle extraction failed: \(detail)"
        }
    }
}

/// Native pixel dimensions of a decoded bitmap subtitle canvas.
public struct NativeBitmapPixelSize: Codable, Hashable, Sendable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = max(0, width)
        self.height = max(0, height)
    }

    public var formattedResolution: String {
        "\(width)×\(height)"
    }
}

/// Top-left pixel placement rectangle on the subtitle canvas.
public struct NativeBitmapPlacementRect: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = max(0, width)
        self.height = max(0, height)
    }

    public func normalized(in canvas: NativeBitmapPixelSize) -> NormalizedRect {
        guard canvas.width > 0, canvas.height > 0 else {
            return .defaultBottomZone
        }
        let cw = Double(canvas.width)
        let ch = Double(canvas.height)
        return NormalizedRect(
            x: x / cw,
            y: y / ch,
            width: max(0.01, width / cw),
            height: max(0.01, height / ch)
        ).clamped()
    }

    public func union(_ other: NativeBitmapPlacementRect) -> NativeBitmapPlacementRect {
        let minX = min(x, other.x)
        let minY = min(y, other.y)
        let maxX = max(x + width, other.x + other.width)
        let maxY = max(y + height, other.y + other.height)
        return NativeBitmapPlacementRect(
            x: minX,
            y: minY,
            width: max(0, maxX - minX),
            height: max(0, maxY - minY)
        )
    }
}

/// One decoded premultiplied RGBA8 bitmap object inside a display set.
public struct NativeBitmapSubtitleObject: Equatable, Sendable {
    public var isForced: Bool
    public var placementRect: NativeBitmapPlacementRect
    public var bytesPerRow: Int
    public var rgba: Data

    public init(
        isForced: Bool,
        placementRect: NativeBitmapPlacementRect,
        bytesPerRow: Int,
        rgba: Data
    ) {
        self.isForced = isForced
        self.placementRect = placementRect
        self.bytesPerRow = bytesPerRow
        self.rgba = rgba
    }
}

/// One visible bitmap subtitle cue preserving exact 90 kHz timestamps, clear-screen stop time,
/// forced flags, pixel placement, canvas size, and DVD CLUT provenance.
public struct NativeBitmapSubtitleCue: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var index: Int
    /// Exact inclusive presentation timestamp in 90 kHz ticks.
    public var startPTS90k: Int64
    /// Exact exclusive clear-screen / replacement stop time in 90 kHz ticks (`nil` if stream ended without clear-screen).
    public var endPTS90k: Int64?
    /// Inclusive presentation time in milliseconds.
    public var startMs: Int
    /// Exclusive clear-screen stop time in milliseconds (`nil` if unknown).
    public var endMs: Int?
    public var canvasSize: NativeBitmapPixelSize
    public var objects: [NativeBitmapSubtitleObject]
    public var dvdCLUTProvenance: NativeDVDCLUTProvenance?
    public var dvdPaletteRGBA: [UInt32]?

    public init(
        id: UUID = UUID(),
        index: Int,
        startPTS90k: Int64,
        endPTS90k: Int64?,
        canvasSize: NativeBitmapPixelSize,
        objects: [NativeBitmapSubtitleObject],
        dvdCLUTProvenance: NativeDVDCLUTProvenance? = nil,
        dvdPaletteRGBA: [UInt32]? = nil
    ) {
        let safeStart = max(0, startPTS90k)
        let safeEnd = endPTS90k.map { max(safeStart, $0) }
        self.id = id
        self.index = index
        self.startPTS90k = safeStart
        self.endPTS90k = safeEnd
        self.startMs = NativeBitmapSubtitleAdapter.milliseconds(fromTicks90k: safeStart)
        self.endMs = safeEnd.map(NativeBitmapSubtitleAdapter.milliseconds(fromTicks90k:))
        self.canvasSize = canvasSize
        self.objects = objects
        self.dvdCLUTProvenance = dvdCLUTProvenance
        self.dvdPaletteRGBA = dvdPaletteRGBA
    }

    /// True if at least one bitmap object in this display set carries the forced flag (`PGS 0x40` / `DVD FSTA_DSP`).
    public var isForced: Bool {
        objects.contains(where: \.isForced)
    }

    /// True if all bitmap objects in this display set are forced.
    public var isFullyForced: Bool {
        !objects.isEmpty && objects.allSatisfy(\.isForced)
    }

    /// Bounding box uniting all objects in this cue on the native canvas.
    public var unionPlacementRect: NativeBitmapPlacementRect? {
        guard let first = objects.first?.placementRect else { return nil }
        return objects.dropFirst().reduce(first) { $0.union($1.placementRect) }
    }

    /// Normalized `(0...1)` placement bounds for MLS's Spatial Placement Minimap and ASS export.
    public var normalizedBounds: NormalizedRect? {
        unionPlacementRect?.normalized(in: canvasSize)
    }

    /// Classifies top (`\an8`) vs. bottom dialogue zone from vertical placement on the canvas.
    public var inferredZone: ZoneKind {
        guard let bounds = normalizedBounds else { return .bottom }
        let centerY = bounds.y + bounds.height * 0.5
        return centerY < 0.35 ? .top : .bottom
    }
}

/// Lightweight summary produced when `Bitmap Subs` probes a standalone `.sup` or native PGS/VobSub track.
public struct NativeBitmapSubtitleTrackProbe: Equatable, Sendable {
    public var sourceLabel: String
    public var codecName: String
    public var canvasSize: NativeBitmapPixelSize?
    public var cueCount: Int
    public var forcedCueCount: Int
    public var dvdCLUTProvenance: NativeDVDCLUTProvenance?
    public var warningMessage: String?

    public init(
        sourceLabel: String,
        codecName: String,
        canvasSize: NativeBitmapPixelSize? = nil,
        cueCount: Int,
        forcedCueCount: Int,
        dvdCLUTProvenance: NativeDVDCLUTProvenance? = nil,
        warningMessage: String? = nil
    ) {
        self.sourceLabel = sourceLabel
        self.codecName = codecName
        self.canvasSize = canvasSize
        self.cueCount = max(0, cueCount)
        self.forcedCueCount = max(0, forcedCueCount)
        self.dvdCLUTProvenance = dvdCLUTProvenance
        self.warningMessage = warningMessage
    }

    public var summaryText: String {
        var parts: [String] = []
        if let canvasSize, canvasSize.width > 0, canvasSize.height > 0 {
            parts.append(canvasSize.formattedResolution)
        }
        parts.append("\(cueCount) \(cueCount == 1 ? "cue" : "cues")")
        if forcedCueCount > 0 {
            parts.append("\(forcedCueCount) forced")
        }
        if let provenance = dvdCLUTProvenance {
            parts.append(provenance.displayLabel)
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Pure-Swift Mapping & 90 kHz Timing Adapter

/// Pure-Swift bitmap subtitle adapter. Concrete `PsychoFrameTools.extractBitmapSubtitles(_:)`
/// streaming and error bridging extend this namespace in the app target while keeping
/// `MultiLockOnSystemKit` dependency-free and unit-testable.
public enum NativeBitmapSubtitleAdapter: Sendable {
    /// Exact Blu-ray PGS and DVD SPU clock base (90,000 ticks per second).
    public static let clockTicksPerSecond: Int64 = 90_000

    /// Rescales any rational PTS into exact 90 kHz integer ticks (rounded to nearest tick).
    public static func ticks90k(rawPTS: Int64, timebaseNum: Int32, timebaseDen: Int32) -> Int64 {
        guard timebaseNum > 0, timebaseDen > 0 else { return max(0, rawPTS) }
        if timebaseNum == 1 && timebaseDen == 90_000 {
            return max(0, rawPTS)
        }
        let numerator = Double(rawPTS) * Double(timebaseNum) * Double(clockTicksPerSecond)
        let scaled = (numerator / Double(timebaseDen)).rounded()
        guard scaled.isFinite else { return 0 }
        return max(0, Int64(scaled))
    }

    /// Converts exact 90 kHz ticks to rounded milliseconds.
    public static func milliseconds(fromTicks90k ticks: Int64) -> Int {
        guard ticks > 0 else { return 0 }
        // Exact integer arithmetic with half-up rounding: (ticks * 1000 + 45_000) / 90_000
        let (product, overflow) = ticks.multipliedReportingOverflow(by: 1_000)
        if !overflow {
            let (sum, addOverflow) = product.addingReportingOverflow(45_000)
            if !addOverflow {
                return Int(sum / clockTicksPerSecond)
            }
        }
        return Int((Double(ticks) / 90.0).rounded())
    }

    /// Maps one raw decoded bitmap display set (including clear-screen `endTime` and CLUT provenance)
    /// into a `NativeBitmapSubtitleCue`.
    public static func mapCue(
        index: Int,
        startPTS: Int64,
        startTimebaseNum: Int32,
        startTimebaseDen: Int32,
        endPTS: Int64?,
        endTimebaseNum: Int32?,
        endTimebaseDen: Int32?,
        canvasWidth: Int,
        canvasHeight: Int,
        objects: [NativeBitmapSubtitleObject],
        dvdCLUTProvenance: NativeDVDCLUTProvenance? = nil,
        dvdPaletteRGBA: [UInt32]? = nil
    ) -> NativeBitmapSubtitleCue {
        let start90k = ticks90k(rawPTS: startPTS, timebaseNum: startTimebaseNum, timebaseDen: startTimebaseDen)
        let end90k: Int64? = endPTS.map { pts in
            ticks90k(
                rawPTS: pts,
                timebaseNum: endTimebaseNum ?? startTimebaseNum,
                timebaseDen: endTimebaseDen ?? startTimebaseDen
            )
        }
        return NativeBitmapSubtitleCue(
            index: index,
            startPTS90k: start90k,
            endPTS90k: end90k,
            canvasSize: NativeBitmapPixelSize(width: canvasWidth, height: canvasHeight),
            objects: objects,
            dvdCLUTProvenance: dvdCLUTProvenance,
            dvdPaletteRGBA: dvdPaletteRGBA
        )
    }

    /// Filters cues when `forcedOnly` is active, retaining only forced objects within each cue.
    public static func filterForced(
        _ cues: [NativeBitmapSubtitleCue],
        forcedOnly: Bool
    ) -> [NativeBitmapSubtitleCue] {
        guard forcedOnly else { return cues }
        var filtered: [NativeBitmapSubtitleCue] = []
        var nextIndex = 1
        for cue in cues {
            let forcedObjects = cue.objects.filter(\.isForced)
            guard !forcedObjects.isEmpty else { continue }
            var copy = cue
            copy.index = nextIndex
            copy.objects = forcedObjects
            filtered.append(copy)
            nextIndex += 1
        }
        return filtered
    }
}
