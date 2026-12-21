import Foundation

// MARK: - Errors

/// Typed errors thrown by the pure-Swift Blu-ray PGS (`.sup`) encoder.
public enum PGSEncoderError: Error, LocalizedError, Equatable, Sendable {
    case noVisibleSubtitles
    case canvasExceedsBluRayLimit(width: Int, height: Int)
    case invalidFrameGeometry(reason: String)
    case invalidPixelBuffer(expectedMinBytes: Int, actualBytes: Int)
    case invalidRationalTime(value: Int64, timescale: Int32)
    case timestampOutOfRange(pts90k: Int64)
    case rlePayloadTooLarge(byteCount: Int)

    public var errorDescription: String? {
        switch self {
        case .noVisibleSubtitles:
            "No visible subtitles were rendered."
        case .canvasExceedsBluRayLimit(let width, let height):
            "PGS canvas size \(width)×\(height) is outside Blu-ray bounds (1×1 through 3840×2160)."
        case .invalidFrameGeometry(let reason):
            "Invalid PGS bitmap geometry: \(reason)"
        case .invalidPixelBuffer(let expected, let actual):
            "PGS pixel buffer too small: expected at least \(expected) bytes, got \(actual)."
        case .invalidRationalTime(let value, let timescale):
            "Invalid rational timestamp \(value)/\(timescale)."
        case .timestampOutOfRange(let pts90k):
            "90 kHz PTS \(pts90k) is outside the 32-bit PGS presentation clock range."
        case .rlePayloadTooLarge(let byteCount):
            "RLE bitmap payload (\(byteCount) bytes) exceeds the 24-bit PGS ODS object data limit."
        }
    }
}

// MARK: - Frame Rate, Resolution & Export Options

/// Blu-ray PGS Presentation Composition Segment (PCS) frame-rate definitions.
public enum PGSFrameRate: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case fps23_976
    case fps24
    case fps25
    case fps29_97
    case fps30
    case fps50
    case fps59_94
    case fps60

    public var id: String { rawValue }

    /// Standard frame rates offered in the Export Sheet picker.
    public static let exportSheetCases: [PGSFrameRate] = [
        .fps23_976, .fps24, .fps25, .fps29_97, .fps30,
    ]

    /// Exact Blu-ray PCS `frame_rate` byte code (`0x10`–`0x80`).
    public var pcsCode: UInt8 {
        switch self {
        case .fps23_976: 0x10
        case .fps24: 0x20
        case .fps25: 0x30
        case .fps29_97: 0x40
        case .fps30: 0x50
        case .fps50: 0x60
        case .fps59_94: 0x70
        case .fps60: 0x80
        }
    }

    /// Exact rational frame-rate numerator (`frames / denominator` seconds).
    public var numerator: Int64 {
        switch self {
        case .fps23_976: 24_000
        case .fps24: 24
        case .fps25: 25
        case .fps29_97: 30_000
        case .fps30: 30
        case .fps50: 50
        case .fps59_94: 60_000
        case .fps60: 60
        }
    }

    /// Exact rational frame-rate denominator.
    public var denominator: Int32 {
        switch self {
        case .fps23_976, .fps29_97, .fps59_94: 1_001
        case .fps24, .fps25, .fps30, .fps50, .fps60: 1
        }
    }

    public var displayLabel: String {
        switch self {
        case .fps23_976: "23.976 fps"
        case .fps24: "24 fps"
        case .fps25: "25 fps"
        case .fps29_97: "29.97 fps"
        case .fps30: "30 fps"
        case .fps50: "50 fps"
        case .fps59_94: "59.94 fps"
        case .fps60: "60 fps"
        }
    }
}

/// Target canvas resolution presets for Blu-ray PGS (`.sup`) rasterization.
public enum PGSResolutionPreset: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case hd720
    case hd1080
    case uhd2160

    public var id: String { rawValue }

    public var width: Int {
        switch self {
        case .hd720: 1_280
        case .hd1080: 1_920
        case .uhd2160: 3_840
        }
    }

    public var height: Int {
        switch self {
        case .hd720: 720
        case .hd1080: 1_080
        case .uhd2160: 2_160
        }
    }

    public var displayLabel: String {
        switch self {
        case .hd720: "720p (1280×720)"
        case .hd1080: "1080p (1920×1080)"
        case .uhd2160: "2160p (3840×2160)"
        }
    }
}

/// Sampling strategy for rasterizing `.ass` scripts into PGS display sets.
public enum PGSAnimationMode: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    /// Automatically chooses `.distinctRenderedSpans(frameRate:)` when animated ASS tags are detected,
    /// and `.distinctEventSpans` for static scripts.
    case auto
    /// Fast static sampling at event start/end boundaries only (`.distinctEventSpans`).
    case staticSpans
    /// Frame-accurate sampling on the exact rational video frame grid (`.distinctRenderedSpans(frameRate:)`).
    case frameAccurate

    public var id: String { rawValue }

    public var displayLabel: String {
        switch self {
        case .auto: "Auto"
        case .staticSpans: "Static Spans"
        case .frameAccurate: "Frame-Accurate"
        }
    }
}

/// Pure-Swift PGS (`.sup`) export settings shared between UI and rasterization service.
public struct PGSEncodeOptions: Equatable, Hashable, Codable, Sendable {
    public var resolution: PGSResolutionPreset
    public var frameRate: PGSFrameRate
    public var animationMode: PGSAnimationMode
    public var isForced: Bool

    public init(
        resolution: PGSResolutionPreset = .hd1080,
        frameRate: PGSFrameRate = .fps23_976,
        animationMode: PGSAnimationMode = .auto,
        isForced: Bool = false
    ) {
        self.resolution = resolution
        self.frameRate = frameRate
        self.animationMode = animationMode
        self.isForced = isForced
    }
}

// MARK: - ASS Animated Tag & Span Detector

/// Lightweight pure-Swift detector for animated ASS override tags (`\fad`, `\fade`, `\move`, `\t`, `\k`, `\kf`, `\ko`)
/// used to select between `.distinctEventSpans` and `.distinctRenderedSpans(frameRate:)` in Auto mode.
public enum PGSScriptAnimationDetector: Sendable {
    /// Returns `true` when any `Dialogue:` line contains an animated ASS override tag inside `{...}`.
    public static func containsAnimatedTags(_ assScript: String) -> Bool {
        for rawLine in assScript.split(whereSeparator: \.isNewline) {
            let line = rawLine.drop(while: { $0 == " " || $0 == "\t" })
            guard line.hasPrefix("Dialogue:") else { continue }
            guard let text = dialogueTextField(from: line) else { continue }
            if textContainsAnimatedOverride(text) {
                return true
            }
        }
        return false
    }

    /// Estimates the number of distinct event boundary spans for static `.distinctEventSpans` progress reporting.
    public static func estimateDistinctEventSpanCount(_ assScript: String) -> Int {
        var boundaries = Set<Int>()
        for rawLine in assScript.split(whereSeparator: \.isNewline) {
            let line = rawLine.drop(while: { $0 == " " || $0 == "\t" })
            guard line.hasPrefix("Dialogue:") else { continue }
            let afterPrefix = line.dropFirst("Dialogue:".count)
            let fields = afterPrefix.split(separator: ",", maxSplits: 9, omittingEmptySubsequences: false)
            guard fields.count >= 3,
                  let startCs = parseASSTimestampCentiseconds(fields[1]),
                  let endCs = parseASSTimestampCentiseconds(fields[2]),
                  endCs > startCs
            else { continue }
            boundaries.insert(startCs)
            boundaries.insert(endCs)
        }
        return boundaries.count
    }

    private static func dialogueTextField(from line: Substring) -> Substring? {
        // Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        var commaCount = 0
        var idx = line.startIndex
        while idx < line.endIndex {
            if line[idx] == "," {
                commaCount += 1
                if commaCount == 9 {
                    return line[line.index(after: idx)...]
                }
            }
            idx = line.index(after: idx)
        }
        return nil
    }

    private static func textContainsAnimatedOverride(_ text: Substring) -> Bool {
        var idx = text.startIndex
        while idx < text.endIndex {
            if text[idx] == "{" {
                var depth = 0
                var scan = text.index(after: idx)
                var close: String.Index?
                while scan < text.endIndex {
                    let ch = text[scan]
                    if ch == "(" { depth += 1 }
                    else if ch == ")" { depth = max(0, depth - 1) }
                    else if ch == "}" && depth == 0 {
                        close = scan
                        break
                    }
                    scan = text.index(after: scan)
                }
                if let close {
                    let block = text[text.index(after: idx)..<close]
                    if overrideBlockHasAnimation(block) {
                        return true
                    }
                    idx = text.index(after: close)
                    continue
                }
            }
            idx = text.index(after: idx)
        }
        return false
    }

    private static func overrideBlockHasAnimation(_ block: Substring) -> Bool {
        var idx = block.startIndex
        while idx < block.endIndex {
            guard block[idx] == "\\" else {
                idx = block.index(after: idx)
                continue
            }
            let afterSlash = block.index(after: idx)
            guard afterSlash < block.endIndex else { break }
            let rest = block[afterSlash...]
            let lower = rest.lowercased()

            if lower.hasPrefix("fade(") || lower.hasPrefix("fad(") || lower.hasPrefix("move(") || lower.hasPrefix("t(") {
                return true
            }
            // Match \k<digits>, \kf<digits>, \ko<digits>, \K<digits> (excluding unrelated tags like \kt or \keep).
            if lower.hasPrefix("kf") || lower.hasPrefix("ko") {
                let digitIdx = rest.index(rest.startIndex, offsetBy: 2)
                if digitIdx < rest.endIndex, rest[digitIdx].isASCII && rest[digitIdx].isNumber {
                    return true
                }
            } else if lower.hasPrefix("k") {
                let digitIdx = rest.index(after: rest.startIndex)
                if digitIdx < rest.endIndex, rest[digitIdx].isASCII && rest[digitIdx].isNumber {
                    return true
                }
            }
            idx = afterSlash
        }
        return false
    }

    private static func parseASSTimestampCentiseconds(_ raw: Substring) -> Int? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        let parts = trimmed.split(separator: ":")
        guard parts.count == 3,
              let hours = Int(parts[0]),
              let minutes = Int(parts[1])
        else { return nil }
        let secParts = parts[2].split(separator: ".")
        guard secParts.count == 2,
              let seconds = Int(secParts[0]),
              let centis = Int(secParts[1].prefix(2))
        else { return nil }
        return ((hours * 3600) + (minutes * 60) + seconds) * 100 + centis
    }
}

// MARK: - Raster Input Frame

/// Pure-Swift rasterized subtitle frame input decoupled from `PsychoFrame` for unit-testable PGS encoding.
public struct PGSRasterInputFrame: Sendable, Equatable {
    public var startPts90k: UInt32
    public var endPts90k: UInt32?
    public var canvasWidth: UInt16
    public var canvasHeight: UInt16
    public var placementX: UInt16
    public var placementY: UInt16
    public var width: UInt16
    public var height: UInt16
    public var activeRegions: [(x: UInt16, y: UInt16, width: UInt16, height: UInt16)]
    public var isEmpty: Bool
    public var straightRGBA8: Data
    public var bytesPerRow: Int
    public var isForced: Bool

    public init(
        startPts90k: UInt32,
        endPts90k: UInt32? = nil,
        canvasWidth: UInt16,
        canvasHeight: UInt16,
        placementX: UInt16 = 0,
        placementY: UInt16 = 0,
        width: UInt16 = 0,
        height: UInt16 = 0,
        activeRegions: [(x: UInt16, y: UInt16, width: UInt16, height: UInt16)] = [],
        isEmpty: Bool = false,
        straightRGBA8: Data = Data(),
        bytesPerRow: Int = 0,
        isForced: Bool = false
    ) {
        self.startPts90k = startPts90k
        self.endPts90k = endPts90k
        self.canvasWidth = canvasWidth
        self.canvasHeight = canvasHeight
        self.placementX = placementX
        self.placementY = placementY
        self.width = width
        self.height = height
        self.activeRegions = activeRegions
        self.isEmpty = isEmpty
        self.straightRGBA8 = straightRGBA8
        self.bytesPerRow = bytesPerRow
        self.isForced = isForced
    }

    public static func empty(
        startPts90k: UInt32,
        endPts90k: UInt32? = nil,
        canvasWidth: UInt16,
        canvasHeight: UInt16
    ) -> PGSRasterInputFrame {
        PGSRasterInputFrame(
            startPts90k: startPts90k,
            endPts90k: endPts90k,
            canvasWidth: canvasWidth,
            canvasHeight: canvasHeight,
            isEmpty: true
        )
    }

    public static func == (lhs: PGSRasterInputFrame, rhs: PGSRasterInputFrame) -> Bool {
        guard lhs.startPts90k == rhs.startPts90k,
              lhs.endPts90k == rhs.endPts90k,
              lhs.canvasWidth == rhs.canvasWidth,
              lhs.canvasHeight == rhs.canvasHeight,
              lhs.placementX == rhs.placementX,
              lhs.placementY == rhs.placementY,
              lhs.width == rhs.width,
              lhs.height == rhs.height,
              lhs.isEmpty == rhs.isEmpty,
              lhs.straightRGBA8 == rhs.straightRGBA8,
              lhs.bytesPerRow == rhs.bytesPerRow,
              lhs.isForced == rhs.isForced,
              lhs.activeRegions.count == rhs.activeRegions.count
        else { return false }
        for (l, r) in zip(lhs.activeRegions, rhs.activeRegions) {
            if l.x != r.x || l.y != r.y || l.width != r.width || l.height != r.height {
                return false
            }
        }
        return true
    }
}

// MARK: - BT.709 / BT.601 YCbCrA Palette Quantizer

/// Limited-range YCbCr matrix selection for Blu-ray PGS palettes.
public enum PGSColorMatrix: String, Equatable, Hashable, Sendable {
    /// ITU-R BT.709 studio swing (`Y` in `16...235`, `Cb/Cr` in `16...240`) for HD (`>= 720p`).
    case bt709
    /// ITU-R BT.601 studio swing (`Y` in `16...235`, `Cb/Cr` in `16...240`) for SD (`< 720p`).
    case bt601

    public static func forCanvasHeight(_ canvasHeight: Int) -> PGSColorMatrix {
        canvasHeight >= 720 ? .bt709 : .bt601
    }
}

/// One 5-byte Blu-ray PGS Palette Definition Segment (PDS) entry (`entryID`, `Y`, `Cr`, `Cb`, `alpha`).
public struct PGSYCbCrAEntry: Equatable, Hashable, Sendable {
    public let entryID: UInt8
    public let y: UInt8
    public let cr: UInt8
    public let cb: UInt8
    public let alpha: UInt8

    public init(entryID: UInt8, y: UInt8, cr: UInt8, cb: UInt8, alpha: UInt8) {
        self.entryID = entryID
        self.y = y
        self.cr = cr
        self.cb = cb
        self.alpha = alpha
    }
}

/// Quantized palette and indexed pixel maps for one or more PGS objects sharing a single Display Set palette.
public struct PGSQuantizedResult: Equatable, Sendable {
    public let palette: [PGSYCbCrAEntry]
    public let objectIndices: [[UInt8]]
    public let uniqueInputColorCount: Int
    public let usedMedianCut: Bool

    public init(
        palette: [PGSYCbCrAEntry],
        objectIndices: [[UInt8]],
        uniqueInputColorCount: Int,
        usedMedianCut: Bool
    ) {
        self.palette = palette
        self.objectIndices = objectIndices
        self.uniqueInputColorCount = uniqueInputColorCount
        self.usedMedianCut = usedMedianCut
    }
}

/// Deterministic straight-RGBA8 → ≤255-color YCbCrA palette quantizer reserving `0xFF` for full transparency.
public enum PGSPaletteQuantizer: Sendable {
    /// Palette index reserved exclusively for fully transparent (`alpha == 0`) pixels.
    public static let transparentIndex: UInt8 = 0xFF
    /// Maximum number of non-transparent palette entries (`0...254`).
    public static let maxVisibleColors: Int = 255

    /// Converts one straight RGBA8 color into a limited-range Blu-ray YCbCrA PDS entry (`Y` 16...235, `Cb/Cr` 16...240).
    public static func rgbToYCbCrA(
        r: UInt8,
        g: UInt8,
        b: UInt8,
        a: UInt8,
        matrix: PGSColorMatrix,
        entryID: UInt8
    ) -> PGSYCbCrAEntry {
        let rf = Double(r)
        let gf = Double(g)
        let bf = Double(b)

        let yVal: Double
        let cbVal: Double
        let crVal: Double

        switch matrix {
        case .bt709:
            // ITU-R BT.709 limited range (Kr = 0.2126, Kg = 0.7152, Kb = 0.0722)
            yVal = 16.0 + (0.18258588235294117 * rf + 0.6142305882352941 * gf + 0.06200705882352941 * bf)
            cbVal = 128.0 + (-0.10064373131741522 * rf - 0.33857195495709457 * gf + 0.4392156862745098 * bf)
            crVal = 128.0 + (0.4392156862745098 * rf - 0.39894216278045934 * gf - 0.040273523494050455 * bf)
        case .bt601:
            // ITU-R BT.601 limited range (Kr = 0.299, Kg = 0.587, Kb = 0.114)
            yVal = 16.0 + (0.25678823529411765 * rf + 0.5041294117647059 * gf + 0.09790588235294118 * bf)
            cbVal = 128.0 + (-0.14822289945590177 * rf - 0.290992786818608 * gf + 0.4392156862745098 * bf)
            crVal = 128.0 + (0.4392156862745098 * rf - 0.36778831435723476 * gf - 0.07142737191727502 * bf)
        }

        return PGSYCbCrAEntry(
            entryID: entryID,
            y: clampByte(yVal, min: 16, max: 235),
            cr: clampByte(crVal, min: 16, max: 240),
            cb: clampByte(cbVal, min: 16, max: 240),
            alpha: a
        )
    }

    /// Quantizes a single straight-RGBA8 bitmap into a Blu-ray YCbCrA palette and index buffer.
    public static func quantize(
        straightRGBA8: Data,
        width: Int,
        height: Int,
        bytesPerRow: Int,
        canvasHeight: Int
    ) throws -> (palette: [PGSYCbCrAEntry], indices: [UInt8], usedMedianCut: Bool) {
        let result = try quantizeObjects(
            [(straightRGBA8: straightRGBA8, width: width, height: height, bytesPerRow: bytesPerRow)],
            canvasHeight: canvasHeight
        )
        return (result.palette, result.objectIndices[0], result.usedMedianCut)
    }

    /// Quantizes one or more straight-RGBA8 object bitmaps jointly into a single shared Display Set palette.
    public static func quantizeObjects(
        _ objects: [(straightRGBA8: Data, width: Int, height: Int, bytesPerRow: Int)],
        canvasHeight: Int
    ) throws -> PGSQuantizedResult {
        for obj in objects {
            guard obj.width > 0, obj.height > 0 else {
                throw PGSEncoderError.invalidFrameGeometry(reason: "Bitmap dimensions must be positive.")
            }
            let minRow = obj.width * 4
            guard obj.bytesPerRow >= minRow else {
                throw PGSEncoderError.invalidPixelBuffer(
                    expectedMinBytes: minRow * obj.height,
                    actualBytes: obj.straightRGBA8.count
                )
            }
            let requiredBytes = obj.height * obj.bytesPerRow
            guard obj.straightRGBA8.count >= requiredBytes else {
                throw PGSEncoderError.invalidPixelBuffer(
                    expectedMinBytes: requiredBytes,
                    actualBytes: obj.straightRGBA8.count
                )
            }
        }

        // 1. Build frequency histogram over all non-transparent pixels across all objects in this Display Set.
        var histogram: [UInt32: Int] = [:]
        histogram.reserveCapacity(512)

        for obj in objects {
            obj.straightRGBA8.withUnsafeBytes { raw in
                guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
                for y in 0..<obj.height {
                    let rowBase = y * obj.bytesPerRow
                    for x in 0..<obj.width {
                        let px = rowBase + x * 4
                        let a = base[px + 3]
                        if a == 0 { continue }
                        let key = packRGBA(base[px], base[px + 1], base[px + 2], a)
                        histogram[key, default: 0] &+= 1
                    }
                }
            }
        }

        let matrix = PGSColorMatrix.forCanvasHeight(canvasHeight)
        let uniqueCount = histogram.count
        var paletteEntries: [PGSYCbCrAEntry] = []
        var colorLookup: [UInt32: UInt8] = [:]
        colorLookup.reserveCapacity(uniqueCount)
        let usedMedianCut: Bool

        if uniqueCount <= maxVisibleColors {
            // Exact palette lookup (zero loss). Deterministic order: descending frequency, ascending RGBA key.
            usedMedianCut = false
            let sortedColors = histogram.sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key < rhs.key
            }
            paletteEntries.reserveCapacity(sortedColors.count + 1)
            for (index, item) in sortedColors.enumerated() {
                let entryID = UInt8(index)
                let (r, g, b, a) = unpackRGBA(item.key)
                paletteEntries.append(rgbToYCbCrA(r: r, g: g, b: b, a: a, matrix: matrix, entryID: entryID))
                colorLookup[item.key] = entryID
            }
        } else {
            // Deterministic 4D (R, G, B, A) weighted median-cut reduction to 255 colors.
            usedMedianCut = true
            let samples: [ColorSample] = histogram
                .map { key, count in
                    let (r, g, b, a) = unpackRGBA(key)
                    return ColorSample(rgba: key, r: r, g: g, b: b, a: a, count: count)
                }
                .sorted { $0.rgba < $1.rgba }

            let buckets = medianCut(samples: samples, maxBuckets: maxVisibleColors)
            var centroids: [(r: Int, g: Int, b: Int, a: Int)] = []
            centroids.reserveCapacity(buckets.count)
            paletteEntries.reserveCapacity(buckets.count + 1)

            for (index, bucket) in buckets.enumerated() {
                let entryID = UInt8(index)
                let avg = bucket.weightedAverage()
                centroids.append((Int(avg.r), Int(avg.g), Int(avg.b), Int(avg.a)))
                paletteEntries.append(rgbToYCbCrA(r: avg.r, g: avg.g, b: avg.b, a: avg.a, matrix: matrix, entryID: entryID))
                for sample in bucket.samples {
                    colorLookup[sample.rgba] = entryID
                }
            }

            // Voronoi refinement for crisp anti-aliased text/outline/shadow gradients when unique count is moderate.
            if uniqueCount <= 12_000 {
                for sample in samples {
                    let sr = Int(sample.r)
                    let sg = Int(sample.g)
                    let sb = Int(sample.b)
                    let sa = Int(sample.a)
                    var bestIdx: UInt8 = colorLookup[sample.rgba] ?? 0
                    var bestDist = Int.max
                    for (idx, c) in centroids.enumerated() {
                        let dr = sr - c.r
                        let dg = sg - c.g
                        let db = sb - c.b
                        let da = sa - c.a
                        // Weight alpha slightly higher so semi-transparent outline edges stay sharp.
                        let dist = dr * dr + dg * dg + db * db + 2 * da * da
                        if dist < bestDist {
                            bestDist = dist
                            bestIdx = UInt8(idx)
                            if dist == 0 { break }
                        }
                    }
                    colorLookup[sample.rgba] = bestIdx
                }
            }
        }

        // Always reserve index 0xFF for full transparency (alpha == 0).
        paletteEntries.append(PGSYCbCrAEntry(entryID: transparentIndex, y: 16, cr: 128, cb: 128, alpha: 0))

        // 2. Map every pixel of each object to its palette index.
        var allIndices: [[UInt8]] = []
        allIndices.reserveCapacity(objects.count)
        for obj in objects {
            var indices = [UInt8](repeating: transparentIndex, count: obj.width * obj.height)
            obj.straightRGBA8.withUnsafeBytes { raw in
                guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
                indices.withUnsafeMutableBufferPointer { dst in
                    for y in 0..<obj.height {
                        let srcRow = y * obj.bytesPerRow
                        let dstRow = y * obj.width
                        for x in 0..<obj.width {
                            let px = srcRow + x * 4
                            let a = base[px + 3]
                            if a == 0 { continue }
                            let key = packRGBA(base[px], base[px + 1], base[px + 2], a)
                            dst[dstRow + x] = colorLookup[key] ?? transparentIndex
                        }
                    }
                }
            }
            allIndices.append(indices)
        }

        return PGSQuantizedResult(
            palette: paletteEntries,
            objectIndices: allIndices,
            uniqueInputColorCount: uniqueCount,
            usedMedianCut: usedMedianCut
        )
    }

    // MARK: Median-Cut Internals

    private struct ColorSample {
        let rgba: UInt32
        let r: UInt8
        let g: UInt8
        let b: UInt8
        let a: UInt8
        let count: Int
    }

    private struct ColorBucket {
        var samples: [ColorSample]
        var totalPixels: Int
        var minR: UInt8
        var maxR: UInt8
        var minG: UInt8
        var maxG: UInt8
        var minB: UInt8
        var maxB: UInt8
        var minA: UInt8
        var maxA: UInt8

        init(_ samples: [ColorSample]) {
            self.samples = samples
            var total = 0
            var loR: UInt8 = 255, hiR: UInt8 = 0
            var loG: UInt8 = 255, hiG: UInt8 = 0
            var loB: UInt8 = 255, hiB: UInt8 = 0
            var loA: UInt8 = 255, hiA: UInt8 = 0
            for s in samples {
                total &+= s.count
                if s.r < loR { loR = s.r }
                if s.r > hiR { hiR = s.r }
                if s.g < loG { loG = s.g }
                if s.g > hiG { hiG = s.g }
                if s.b < loB { loB = s.b }
                if s.b > hiB { hiB = s.b }
                if s.a < loA { loA = s.a }
                if s.a > hiA { hiA = s.a }
            }
            totalPixels = total
            minR = loR; maxR = hiR
            minG = loG; maxG = hiG
            minB = loB; maxB = hiB
            minA = loA; maxA = hiA
        }

        var canSplit: Bool { samples.count > 1 }

        var widestChannel: Int {
            let rRange = Int(maxR) - Int(minR)
            let gRange = Int(maxG) - Int(minG)
            let bRange = Int(maxB) - Int(minB)
            let aRange = Int(maxA) - Int(minA)
            var bestChannel = 0
            var bestRange = rRange
            if gRange > bestRange { bestRange = gRange; bestChannel = 1 }
            if bRange > bestRange { bestRange = bRange; bestChannel = 2 }
            if aRange > bestRange { bestChannel = 3 }
            return bestChannel
        }

        var maxRange: Int {
            max(
                Int(maxR) - Int(minR),
                Int(maxG) - Int(minG),
                Int(maxB) - Int(minB),
                Int(maxA) - Int(minA)
            )
        }

        /// Priority score favoring wide color/alpha spread weighted by pixel area.
        var splitScore: Int64 {
            guard canSplit else { return -1 }
            let spread = Int64(maxRange)
            guard spread > 0 else { return 0 }
            // Combine range with log-like bounded pixel weight so small vibrant accents aren't starved by huge outlines.
            let weight = Int64(min(totalPixels, 65_536))
            return spread * spread * max(1, weight)
        }

        func split() -> (ColorBucket, ColorBucket) {
            let channel = widestChannel
            let sorted = samples.sorted { lhs, rhs in
                let lv: UInt8
                let rv: UInt8
                switch channel {
                case 0: lv = lhs.r; rv = rhs.r
                case 1: lv = lhs.g; rv = rhs.g
                case 2: lv = lhs.b; rv = rhs.b
                default: lv = lhs.a; rv = rhs.a
                }
                if lv != rv { return lv < rv }
                return lhs.rgba < rhs.rgba
            }
            let halfWeight = totalPixels / 2
            var accum = 0
            var splitIndex = 1
            for i in 0..<(sorted.count - 1) {
                accum &+= sorted[i].count
                splitIndex = i + 1
                if accum >= halfWeight {
                    break
                }
            }
            let left = Array(sorted[..<splitIndex])
            let right = Array(sorted[splitIndex...])
            return (ColorBucket(left), ColorBucket(right))
        }

        func weightedAverage() -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
            var sumR: Int64 = 0
            var sumG: Int64 = 0
            var sumB: Int64 = 0
            var sumA: Int64 = 0
            var weight: Int64 = 0
            for s in samples {
                let w = Int64(s.count)
                sumR += Int64(s.r) * w
                sumG += Int64(s.g) * w
                sumB += Int64(s.b) * w
                sumA += Int64(s.a) * w
                weight += w
            }
            guard weight > 0 else { return (0, 0, 0, 1) }
            let r = UInt8(clamping: Int((sumR + weight / 2) / weight))
            let g = UInt8(clamping: Int((sumG + weight / 2) / weight))
            let b = UInt8(clamping: Int((sumB + weight / 2) / weight))
            // Keep quantized non-transparent colors at alpha >= 1 so they never collide with 0xFF transparency.
            let a = max(1, UInt8(clamping: Int((sumA + weight / 2) / weight)))
            return (r, g, b, a)
        }
    }

    private static func medianCut(samples: [ColorSample], maxBuckets: Int) -> [ColorBucket] {
        guard !samples.isEmpty else { return [] }
        var buckets = [ColorBucket(samples)]
        buckets.reserveCapacity(maxBuckets)

        while buckets.count < maxBuckets {
            var bestIdx: Int?
            var bestScore: Int64 = -1
            for i in buckets.indices where buckets[i].canSplit {
                let score = buckets[i].splitScore
                if score > bestScore {
                    bestScore = score
                    bestIdx = i
                }
            }
            guard let idx = bestIdx, bestScore >= 0 else { break }
            let chosen = buckets.remove(at: idx)
            let (left, right) = chosen.split()
            buckets.append(left)
            buckets.append(right)
        }

        // Deterministic final palette order: descending pixel count, then ascending first RGBA.
        buckets.sort { lhs, rhs in
            if lhs.totalPixels != rhs.totalPixels { return lhs.totalPixels > rhs.totalPixels }
            return (lhs.samples.first?.rgba ?? 0) < (rhs.samples.first?.rgba ?? 0)
        }
        return buckets
    }

    @inline(__always)
    private static func packRGBA(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: UInt8) -> UInt32 {
        (UInt32(r) << 24) | (UInt32(g) << 16) | (UInt32(b) << 8) | UInt32(a)
    }

    @inline(__always)
    private static func unpackRGBA(_ packed: UInt32) -> (UInt8, UInt8, UInt8, UInt8) {
        (
            UInt8((packed >> 24) & 0xFF),
            UInt8((packed >> 16) & 0xFF),
            UInt8((packed >> 8) & 0xFF),
            UInt8(packed & 0xFF)
        )
    }

    @inline(__always)
    private static func clampByte(_ value: Double, min lo: Int, max hi: Int) -> UInt8 {
        let rounded = Int(value.rounded())
        return UInt8(Swift.min(hi, Swift.max(lo, rounded)))
    }
}

// MARK: - Blu-ray PGS RLE Encoder & Multi-Packet ODS Fragmenter

/// Exact Blu-ray HDMV PGS run-length encoder and multi-packet ODS (`0x15`) fragmenter.
///
/// RLE byte grammar (HDMV PGS specification):
/// - `C` (`C != 0`): 1 pixel of palette index `C`
/// - `00 00`: End of line
/// - `00 01..3F`: `L` (`1...63`) pixels of palette index `0`
/// - `00 40..7F LL`: `L` (`64...16383`) pixels of palette index `0`
/// - `00 80..BF C`: `L` (`1...63`) pixels of palette index `C`
/// - `00 C0..FF LL C`: `L` (`64...16383`) pixels of palette index `C`
public enum PGSRLEEncoder: Sendable {
    /// Maximum segment payload size per ODS packet (leaving safe margin under 65,535 UInt16 cap).
    public static let maxSegmentPayloadLength = 65_515
    /// Maximum run length encodable in a 14-bit PGS RLE run (`0x3FFF`).
    public static let maxRunLength = 16_383
    /// Maximum total RLE length representable in the 24-bit ODS `object_data_length` field (`0xFFFFFF - 4`).
    public static let maxObjectRLEBytes = 0x00FF_FFFF - 4

    /// Encodes a row-major indexed bitmap (`width * height` bytes) into Blu-ray PGS RLE bytes.
    public static func encode(indices: [UInt8], width: Int, height: Int) -> Data {
        guard width > 0, height > 0, indices.count >= width * height else { return Data() }
        var out = Data()
        out.reserveCapacity(max(64, (width * height) / 4))

        indices.withUnsafeBufferPointer { buf in
            for y in 0..<height {
                let rowStart = y * width
                var x = 0
                while x < width {
                    let color = buf[rowStart + x]
                    var run = 1
                    while x + run < width && run < maxRunLength && buf[rowStart + x + run] == color {
                        run += 1
                    }
                    appendRun(color: color, length: run, to: &out)
                    x += run
                }
                // End-of-line marker (`00 00`).
                out.append(0x00)
                out.append(0x00)
            }
        }
        return out
    }

    private static func appendRun(color: UInt8, length: Int, to out: inout Data) {
        if color == 0 {
            if length < 64 {
                out.append(0x00)
                out.append(UInt8(length))
            } else {
                out.append(0x00)
                out.append(0x40 | UInt8((length >> 8) & 0x3F))
                out.append(UInt8(length & 0xFF))
            }
        } else {
            switch length {
            case 1:
                out.append(color)
            case 2:
                // Two direct bytes (2 bytes) is strictly more compact than `00 82 C` (3 bytes).
                out.append(color)
                out.append(color)
            case 3..<64:
                out.append(0x00)
                out.append(0x80 | UInt8(length))
                out.append(color)
            default:
                out.append(0x00)
                out.append(0xC0 | UInt8((length >> 8) & 0x3F))
                out.append(UInt8(length & 0xFF))
                out.append(color)
            }
        }
    }

    /// Splits an object's RLE payload into one or more valid `0x15` ODS segment payloads
    /// obeying the `65,515`-byte segment payload cap (`0xC0` single, or `0x80` / `0x00` / `0x40` multi-packet).
    public static func fragmentODSPayloads(
        objectID: UInt16,
        objectVersion: UInt8 = 0,
        width: UInt16,
        height: UInt16,
        rleData: Data
    ) throws -> [Data] {
        guard rleData.count <= maxObjectRLEBytes else {
            throw PGSEncoderError.rlePayloadTooLarge(byteCount: rleData.count)
        }

        // First ODS header: objectID(2) + version(1) + seqFlag(1) + dataLen(3) + width(2) + height(2) = 11 bytes.
        let firstHeaderBytes = 11
        let firstChunkCapacity = maxSegmentPayloadLength - firstHeaderBytes
        // Continuation/last ODS header: objectID(2) + version(1) + seqFlag(1) = 4 bytes.
        let continuationHeaderBytes = 4
        let continuationCapacity = maxSegmentPayloadLength - continuationHeaderBytes

        let totalObjectDataLength = rleData.count + 4 // includes width (2) + height (2)

        if rleData.count <= firstChunkCapacity {
            var payload = Data()
            payload.reserveCapacity(firstHeaderBytes + rleData.count)
            appendUInt16BE(objectID, to: &payload)
            payload.append(objectVersion)
            payload.append(0xC0) // first_in_sequence | last_in_sequence
            appendUInt24BE(UInt32(totalObjectDataLength), to: &payload)
            appendUInt16BE(width, to: &payload)
            appendUInt16BE(height, to: &payload)
            payload.append(rleData)
            return [payload]
        }

        var packets: [Data] = []
        var offset = rleData.startIndex
        let end = rleData.endIndex

        // First packet (`0x80`)
        let firstEnd = rleData.index(offset, offsetBy: firstChunkCapacity)
        var firstPayload = Data()
        firstPayload.reserveCapacity(maxSegmentPayloadLength)
        appendUInt16BE(objectID, to: &firstPayload)
        firstPayload.append(objectVersion)
        firstPayload.append(0x80) // first_in_sequence
        appendUInt24BE(UInt32(totalObjectDataLength), to: &firstPayload)
        appendUInt16BE(width, to: &firstPayload)
        appendUInt16BE(height, to: &firstPayload)
        firstPayload.append(rleData[offset..<firstEnd])
        packets.append(firstPayload)
        offset = firstEnd

        // Continuation (`0x00`) and final (`0x40`) packets
        while offset < end {
            let remaining = rleData.distance(from: offset, to: end)
            let chunkSize = min(remaining, continuationCapacity)
            let chunkEnd = rleData.index(offset, offsetBy: chunkSize)
            let isLast = (chunkEnd == end)

            var cont = Data()
            cont.reserveCapacity(continuationHeaderBytes + chunkSize)
            appendUInt16BE(objectID, to: &cont)
            cont.append(objectVersion)
            cont.append(isLast ? 0x40 : 0x00)
            cont.append(rleData[offset..<chunkEnd])
            packets.append(cont)
            offset = chunkEnd
        }

        return packets
    }
}

// MARK: - Blu-ray PGS Stream Encoder

/// Pure-Swift Blu-ray PGS (`.sup`) Display Set packetizer supporting 1- or 2-object `activeRegions` splitting,
/// multi-packet ODS fragmentation, exact 90 kHz timestamps, forced flags, and clean clear-screen boundaries.
public struct PGSStreamEncoder: Sendable {
    public static let maxCanvasWidth = 3_840
    public static let maxCanvasHeight = 2_160
    public static let magicBytes: [UInt8] = [0x50, 0x47] // "PG"

    private static let segmentPDS: UInt8 = 0x14
    private static let segmentODS: UInt8 = 0x15
    private static let segmentPCS: UInt8 = 0x16
    private static let segmentWDS: UInt8 = 0x17
    private static let segmentEND: UInt8 = 0x80

    private static let compositionStateNormal: UInt8 = 0x00
    private static let compositionStateEpochStart: UInt8 = 0x80

    public let frameRate: PGSFrameRate
    public private(set) var compositionNumber: UInt16 = 0
    public private(set) var emittedDisplaySetCount: Int = 0
    public private(set) var emittedVisibleFrameCount: Int = 0

    private var isScreenVisible = false
    private var activeEndPts90k: UInt32?
    private var activeCanvasWidth: UInt16 = 1_920
    private var activeCanvasHeight: UInt16 = 1_080

    public init(frameRate: PGSFrameRate = .fps23_976) {
        self.frameRate = frameRate
    }

    /// Converts a rational timestamp (`value / timescale` seconds) directly to exact 90 kHz PGS ticks
    /// using overflow-safe 128-bit integer arithmetic with zero floating-point drift.
    public static func pts90k(value: Int64, timescale: Int32) throws -> UInt32 {
        guard timescale > 0, value >= 0 else {
            throw PGSEncoderError.invalidRationalTime(value: value, timescale: timescale)
        }
        let scale = Int128(timescale)
        let ticks = (Int128(value) * 90_000 + scale / 2) / scale
        guard ticks >= 0, ticks <= Int128(UInt32.max) else {
            throw PGSEncoderError.timestampOutOfRange(pts90k: Int64(clamping: ticks))
        }
        return UInt32(ticks)
    }

    /// Batch-encodes a sequence of `PGSRasterInputFrame`s into a complete Blu-ray `.sup` byte stream.
    public static func encode(
        frames: [PGSRasterInputFrame],
        frameRate: PGSFrameRate = .fps23_976
    ) throws -> Data {
        var encoder = PGSStreamEncoder(frameRate: frameRate)
        var out = Data()
        for frame in frames {
            try Task.checkCancellation()
            out.append(try encoder.append(frame))
        }
        out.append(try encoder.finish())
        return out
    }

    /// Appends one rasterized frame (or clear-screen epoch) and returns the newly emitted `.sup` bytes.
    public mutating func append(_ frame: PGSRasterInputFrame) throws -> Data {
        try validateCanvas(width: Int(frame.canvasWidth), height: Int(frame.canvasHeight))

        var out = Data()

        if frame.isEmpty {
            if isScreenVisible {
                let clearPts: UInt32
                if let pendingEnd = activeEndPts90k, pendingEnd < frame.startPts90k {
                    clearPts = pendingEnd
                } else {
                    clearPts = frame.startPts90k
                }
                emitClearDisplaySet(
                    pts90k: clearPts,
                    canvasWidth: activeCanvasWidth,
                    canvasHeight: activeCanvasHeight,
                    to: &out
                )
                isScreenVisible = false
                activeEndPts90k = nil
            }
            return out
        }

        // Validate visible frame geometry and pixel buffer.
        try validateVisibleFrame(frame)

        // If a previous subtitle ended before this frame begins, emit its clear-screen display set first.
        if isScreenVisible, let pendingEnd = activeEndPts90k, pendingEnd < frame.startPts90k {
            emitClearDisplaySet(
                pts90k: pendingEnd,
                canvasWidth: activeCanvasWidth,
                canvasHeight: activeCanvasHeight,
                to: &out
            )
            isScreenVisible = false
            activeEndPts90k = nil
        }

        activeCanvasWidth = frame.canvasWidth
        activeCanvasHeight = frame.canvasHeight

        // Resolve 1 or 2 composition objects using disjoint `activeRegions` when beneficial.
        let objectRects = resolveObjectRects(for: frame)
        let slicedObjects = objectRects.map { rect in
            sliceRGBA(from: frame, rect: rect)
        }

        let quantized = try PGSPaletteQuantizer.quantizeObjects(
            slicedObjects.map { ($0.data, Int($0.rect.width), Int($0.rect.height), $0.bytesPerRow) },
            canvasHeight: Int(frame.canvasHeight)
        )

        guard quantized.palette.contains(where: { $0.alpha > 0 }) else { return out }

        var rlePayloads: [Data] = []
        rlePayloads.reserveCapacity(slicedObjects.count)
        for (idx, obj) in slicedObjects.enumerated() {
            let rle = PGSRLEEncoder.encode(
                indices: quantized.objectIndices[idx],
                width: Int(obj.rect.width),
                height: Int(obj.rect.height)
            )
            rlePayloads.append(rle)
        }

        try emitVisibleDisplaySet(
            pts90k: frame.startPts90k,
            canvasWidth: frame.canvasWidth,
            canvasHeight: frame.canvasHeight,
            isForced: frame.isForced,
            palette: quantized.palette,
            objects: zip(objectRects, rlePayloads).map { ($0, $1) },
            to: &out
        )

        isScreenVisible = true
        activeEndPts90k = frame.endPts90k
        emittedVisibleFrameCount += 1
        return out
    }

    /// Flushes any trailing clear-screen Display Set for the last visible frame's `endPts90k`.
    public mutating func finish() throws -> Data {
        var out = Data()
        guard emittedVisibleFrameCount > 0, emittedDisplaySetCount > 0 else { throw PGSEncoderError.noVisibleSubtitles }
        if isScreenVisible, let endPts = activeEndPts90k {
            emitClearDisplaySet(
                pts90k: endPts,
                canvasWidth: activeCanvasWidth,
                canvasHeight: activeCanvasHeight,
                to: &out
            )
            isScreenVisible = false
            activeEndPts90k = nil
        }
        return out
    }

    // MARK: Validation

    private func validateCanvas(width: Int, height: Int) throws {
        guard width > 0, height > 0, width <= Self.maxCanvasWidth, height <= Self.maxCanvasHeight else {
            throw PGSEncoderError.canvasExceedsBluRayLimit(width: width, height: height)
        }
    }

    private func validateVisibleFrame(_ frame: PGSRasterInputFrame) throws {
        let w = Int(frame.width)
        let h = Int(frame.height)
        let x = Int(frame.placementX)
        let y = Int(frame.placementY)
        let cw = Int(frame.canvasWidth)
        let ch = Int(frame.canvasHeight)

        guard w > 0, h > 0 else {
            throw PGSEncoderError.invalidFrameGeometry(reason: "Non-empty frame must have positive width and height.")
        }
        guard x + w <= cw, y + h <= ch else {
            throw PGSEncoderError.invalidFrameGeometry(
                reason: "Placement (\(x),\(y)) + \(w)×\(h) exceeds canvas \(cw)×\(ch)."
            )
        }
        let minRow = w * 4
        guard frame.bytesPerRow >= minRow else {
            throw PGSEncoderError.invalidPixelBuffer(
                expectedMinBytes: minRow * h,
                actualBytes: frame.straightRGBA8.count
            )
        }
        let requiredBytes = h * frame.bytesPerRow
        guard frame.straightRGBA8.count >= requiredBytes else {
            throw PGSEncoderError.invalidPixelBuffer(
                expectedMinBytes: requiredBytes,
                actualBytes: frame.straightRGBA8.count
            )
        }
    }

    // MARK: 2-Object Disjoint Region Splitting

    private struct IntRect: Equatable {
        var x: Int
        var y: Int
        var width: Int
        var height: Int

        var minX: Int { x }
        var minY: Int { y }
        var maxX: Int { x + width }
        var maxY: Int { y + height }
        var area: Int { width * height }

        func union(_ other: IntRect) -> IntRect {
            let nx0 = min(minX, other.minX)
            let ny0 = min(minY, other.minY)
            let nx1 = max(maxX, other.maxX)
            let ny1 = max(maxY, other.maxY)
            return IntRect(x: nx0, y: ny0, width: nx1 - nx0, height: ny1 - ny0)
        }

        func intersects(_ other: IntRect) -> Bool {
            minX < other.maxX && other.minX < maxX && minY < other.maxY && other.minY < maxY
        }

        func clipped(to bounds: IntRect) -> IntRect? {
            let nx0 = max(minX, bounds.minX)
            let ny0 = max(minY, bounds.minY)
            let nx1 = min(maxX, bounds.maxX)
            let ny1 = min(maxY, bounds.maxY)
            guard nx1 > nx0, ny1 > ny0 else { return nil }
            return IntRect(x: nx0, y: ny0, width: nx1 - nx0, height: ny1 - ny0)
        }
    }

    /// Splits a frame into 2 non-overlapping Blu-ray composition objects when `activeRegions` form
    /// disjoint clusters (e.g., top sign + bottom dialogue) that save significant transparent area.
    private func resolveObjectRects(for frame: PGSRasterInputFrame) -> [IntRect] {
        let fullRect = IntRect(
            x: Int(frame.placementX),
            y: Int(frame.placementY),
            width: Int(frame.width),
            height: Int(frame.height)
        )

        let validRegions: [IntRect] = frame.activeRegions.compactMap { r in
            guard r.width > 0, r.height > 0 else { return nil }
            return IntRect(x: Int(r.x), y: Int(r.y), width: Int(r.width), height: Int(r.height))
                .clipped(to: fullRect)
        }
        guard validRegions.count >= 2 else { return [fullRect] }

        // Evaluate candidate 2-cluster partitions along Y and X axes; pick the non-overlapping pair with smallest area.
        var bestPair: (IntRect, IntRect)?
        var bestArea = Int.max

        let candidateOrderings: [[IntRect]] = [
            validRegions.sorted { ($0.minY, $0.minX) < ($1.minY, $1.minX) },
            validRegions.sorted { ($0.minX, $0.minY) < ($1.minX, $1.minY) },
        ]

        for ordered in candidateOrderings {
            for cut in 1..<ordered.count {
                let left = ordered[..<cut].dropFirst().reduce(ordered[0]) { $0.union($1) }
                let right = ordered[cut...].dropFirst().reduce(ordered[cut]) { $0.union($1) }
                guard !left.intersects(right) else { continue }
                let combinedArea = left.area + right.area
                if combinedArea < bestArea {
                    bestArea = combinedArea
                    bestPair = (left, right)
                }
            }
        }

        // Only split into 2 objects when strictly beneficial (saves >= 15% wasted transparent area)
        // AND every non-transparent pixel in `straightRGBA8` lies inside `first ∪ second`.
        guard let pair = bestPair,
              Double(bestArea) < Double(fullRect.area) * 0.85,
              allVisiblePixelsCovered(in: frame, by: pair.0, and: pair.1)
        else {
            return [fullRect]
        }

        // Canonical top-to-bottom, left-to-right composition order.
        if (pair.0.minY, pair.0.minX) <= (pair.1.minY, pair.1.minX) {
            return [pair.0, pair.1]
        }
        return [pair.1, pair.0]
    }

    private func allVisiblePixelsCovered(in frame: PGSRasterInputFrame, by a: IntRect, and b: IntRect) -> Bool {
        let originX = Int(frame.placementX)
        let originY = Int(frame.placementY)
        let w = Int(frame.width)
        let h = Int(frame.height)
        let bpr = frame.bytesPerRow

        return frame.straightRGBA8.withUnsafeBytes { raw in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return false }
            for row in 0..<h {
                let gy = originY + row
                let inAY = gy >= a.minY && gy < a.maxY
                let inBY = gy >= b.minY && gy < b.maxY
                let rowOffset = row * bpr
                if !inAY && !inBY {
                    for col in 0..<w {
                        if base[rowOffset + col * 4 + 3] != 0 { return false }
                    }
                } else {
                    for col in 0..<w {
                        if base[rowOffset + col * 4 + 3] == 0 { continue }
                        let gx = originX + col
                        let insideA = inAY && gx >= a.minX && gx < a.maxX
                        let insideB = inBY && gx >= b.minX && gx < b.maxX
                        if !insideA && !insideB { return false }
                    }
                }
            }
            return true
        }
    }

    private func sliceRGBA(
        from frame: PGSRasterInputFrame,
        rect: IntRect
    ) -> (rect: IntRect, data: Data, bytesPerRow: Int) {
        let originX = Int(frame.placementX)
        let originY = Int(frame.placementY)
        if rect.x == originX && rect.y == originY
            && rect.width == Int(frame.width) && rect.height == Int(frame.height)
        {
            return (rect, frame.straightRGBA8, frame.bytesPerRow)
        }

        let dstBPR = rect.width * 4
        var sub = Data(count: rect.height * dstBPR)
        let srcOffsetX = (rect.x - originX) * 4
        let srcStartY = rect.y - originY

        frame.straightRGBA8.withUnsafeBytes { srcRaw in
            sub.withUnsafeMutableBytes { dstRaw in
                guard let srcBase = srcRaw.baseAddress, let dstBase = dstRaw.baseAddress else { return }
                for row in 0..<rect.height {
                    let srcPtr = srcBase.advanced(by: (srcStartY + row) * frame.bytesPerRow + srcOffsetX)
                    let dstPtr = dstBase.advanced(by: row * dstBPR)
                    dstPtr.copyMemory(from: srcPtr, byteCount: dstBPR)
                }
            }
        }
        return (rect, sub, dstBPR)
    }

    // MARK: Segment Serialization

    private mutating func emitVisibleDisplaySet(
        pts90k: UInt32,
        canvasWidth: UInt16,
        canvasHeight: UInt16,
        isForced: Bool,
        palette: [PGSYCbCrAEntry],
        objects: [(rect: IntRect, rle: Data)],
        to out: inout Data
    ) throws {
        // 1. PCS (`0x16`, Epoch Start = 0x80)
        var pcs = Data()
        pcs.reserveCapacity(11 + 8 * objects.count)
        appendUInt16BE(canvasWidth, to: &pcs)
        appendUInt16BE(canvasHeight, to: &pcs)
        pcs.append(frameRate.pcsCode)
        appendUInt16BE(compositionNumber, to: &pcs)
        pcs.append(Self.compositionStateEpochStart)
        pcs.append(0x00) // palette_update_flag = false
        pcs.append(0x00) // palette_id = 0
        pcs.append(UInt8(objects.count))
        for (idx, item) in objects.enumerated() {
            appendUInt16BE(UInt16(idx), to: &pcs) // object_id
            pcs.append(UInt8(idx))                 // window_id
            pcs.append(isForced ? 0x40 : 0x00)     // forced_on_flag (0x40) | cropped_flag (0x00)
            appendUInt16BE(UInt16(item.rect.x), to: &pcs)
            appendUInt16BE(UInt16(item.rect.y), to: &pcs)
        }
        appendPGPacket(pts90k: pts90k, dts90k: 0, type: Self.segmentPCS, payload: pcs, to: &out)

        // 2. WDS (`0x17`)
        var wds = Data()
        wds.reserveCapacity(1 + 9 * objects.count)
        wds.append(UInt8(objects.count))
        for (idx, item) in objects.enumerated() {
            wds.append(UInt8(idx)) // window_id
            appendUInt16BE(UInt16(item.rect.x), to: &wds)
            appendUInt16BE(UInt16(item.rect.y), to: &wds)
            appendUInt16BE(UInt16(item.rect.width), to: &wds)
            appendUInt16BE(UInt16(item.rect.height), to: &wds)
        }
        appendPGPacket(pts90k: pts90k, dts90k: 0, type: Self.segmentWDS, payload: wds, to: &out)

        // 3. PDS (`0x14`)
        var pds = Data()
        pds.reserveCapacity(2 + 5 * palette.count)
        pds.append(0x00) // palette_id
        pds.append(0x00) // palette_version
        for entry in palette {
            pds.append(entry.entryID)
            pds.append(entry.y)
            pds.append(entry.cr)
            pds.append(entry.cb)
            pds.append(entry.alpha)
        }
        appendPGPacket(pts90k: pts90k, dts90k: 0, type: Self.segmentPDS, payload: pds, to: &out)

        // 4. ODS (`0x15`, single or multi-packet fragmented)
        for (idx, item) in objects.enumerated() {
            let odsPackets = try PGSRLEEncoder.fragmentODSPayloads(
                objectID: UInt16(idx),
                objectVersion: 0,
                width: UInt16(item.rect.width),
                height: UInt16(item.rect.height),
                rleData: item.rle
            )
            for payload in odsPackets {
                appendPGPacket(pts90k: pts90k, dts90k: 0, type: Self.segmentODS, payload: payload, to: &out)
            }
        }

        // 5. END (`0x80`)
        appendPGPacket(pts90k: pts90k, dts90k: 0, type: Self.segmentEND, payload: Data(), to: &out)

        compositionNumber &+= 1
        emittedDisplaySetCount += 1
    }

    private mutating func emitClearDisplaySet(
        pts90k: UInt32,
        canvasWidth: UInt16,
        canvasHeight: UInt16,
        to out: inout Data
    ) {
        // 1. PCS (`0x16`, Normal state, 0 composition objects)
        var pcs = Data()
        pcs.reserveCapacity(11)
        appendUInt16BE(canvasWidth, to: &pcs)
        appendUInt16BE(canvasHeight, to: &pcs)
        pcs.append(frameRate.pcsCode)
        appendUInt16BE(compositionNumber, to: &pcs)
        pcs.append(Self.compositionStateNormal)
        pcs.append(0x00) // palette_update_flag
        pcs.append(0x00) // palette_id
        pcs.append(0x00) // composition_object_count = 0
        appendPGPacket(pts90k: pts90k, dts90k: 0, type: Self.segmentPCS, payload: pcs, to: &out)

        // 2. WDS (`0x17`, 0 windows)
        appendPGPacket(pts90k: pts90k, dts90k: 0, type: Self.segmentWDS, payload: Data([0x00]), to: &out)

        // 3. END (`0x80`)
        appendPGPacket(pts90k: pts90k, dts90k: 0, type: Self.segmentEND, payload: Data(), to: &out)

        compositionNumber &+= 1
        emittedDisplaySetCount += 1
    }

    private func appendPGPacket(
        pts90k: UInt32,
        dts90k: UInt32,
        type: UInt8,
        payload: Data,
        to out: inout Data
    ) {
        out.append(contentsOf: Self.magicBytes)
        appendUInt32BE(pts90k, to: &out)
        appendUInt32BE(dts90k, to: &out)
        out.append(type)
        appendUInt16BE(UInt16(payload.count), to: &out)
        if !payload.isEmpty {
            out.append(payload)
        }
    }
}

// MARK: - Big-Endian Byte Helpers

@inline(__always)
private func appendUInt16BE(_ value: UInt16, to data: inout Data) {
    data.append(UInt8((value >> 8) & 0xFF))
    data.append(UInt8(value & 0xFF))
}

@inline(__always)
private func appendUInt24BE(_ value: UInt32, to data: inout Data) {
    data.append(UInt8((value >> 16) & 0xFF))
    data.append(UInt8((value >> 8) & 0xFF))
    data.append(UInt8(value & 0xFF))
}

@inline(__always)
private func appendUInt32BE(_ value: UInt32, to data: inout Data) {
    data.append(UInt8((value >> 24) & 0xFF))
    data.append(UInt8((value >> 16) & 0xFF))
    data.append(UInt8((value >> 8) & 0xFF))
    data.append(UInt8(value & 0xFF))
}
