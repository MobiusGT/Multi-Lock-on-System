import Accelerate
import Foundation

/// Brightness of one decoded Crop Zone frame.
public struct SubtitleLumaFrame: Sendable {
    public let timestampMs: Int
    /// When the next frame of the video replaces this one. Nil when that is not known, as for the last frame.
    public let endMs: Int?
    /// True for the first frame after a major shot cut in the full picture.
    public let startsShot: Bool
    public let width: Int
    public let height: Int
    public let luma: [UInt8]

    public init(timestampMs: Int, endMs: Int? = nil, startsShot: Bool = false, width: Int, height: Int, luma: [UInt8]) {
        self.timestampMs = timestampMs
        self.endMs = endMs
        self.startsShot = startsShot
        self.width = width
        self.height = height
        self.luma = luma
    }
}

/// Reads what ffmpeg prints about each frame for `FFmpegStage1Pipeline.lumaStreamArguments`: its presentation time and
/// how much the full picture changed since the frame before it.
public struct LumaFrameInfoParser: Sendable {
    public struct Info: Equatable, Sendable {
        /// Nil when the file gives this frame no time.
        public let timestampMs: Int?
        public let sceneScore: Double
        /// Timing Fixer calls a change of this size a major cut, too.
        public var startsShot: Bool { sceneScore >= 0.30 }

        public init(timestampMs: Int?, sceneScore: Double) {
            (self.timestampMs, self.sceneScore) = (timestampMs, sceneScore)
        }
    }

    private var line: [UInt8] = []
    private var microseconds: Int?
    private var ready: [Info] = []

    public init() {}

    public mutating func append(_ bytes: some Sequence<UInt8>) {
        for byte in bytes {
            guard byte == UInt8(ascii: "\n") else {
                line.append(byte)
                // Something other than a frame note, which is far shorter. Its end may still hold the next note.
                if line.count > 65_536 { line.removeFirst(line.count - 1_024) }
                continue
            }
            read(String(decoding: line, as: UTF8.self))
            line.removeAll(keepingCapacity: true)
        }
    }

    /// The oldest frame that was not taken yet.
    public mutating func next() -> Info? { ready.isEmpty ? nil : ready.removeFirst() }

    private mutating func read(_ text: String) {
        if let note = text.range(of: "frame:") {
            // `pts` counts microseconds. `pts_time` is rounded to six digits, which is too coarse for a long video.
            microseconds = text[note.lowerBound...].split(separator: " ").first { $0.hasPrefix("pts:") }.flatMap { Int($0.dropFirst(4)) }
        } else if text.hasPrefix("lavfi.scene_score=") {
            ready.append(Info(
                timestampMs: microseconds.map { Int((Double($0) / 1_000).rounded()) }, sceneScore: Double(text.dropFirst(18)) ?? 0
            ))
            microseconds = nil
        } else if text.hasPrefix("mls.t=") {
            ready.append(Info(
                timestampMs: microseconds.map { Int((Double($0) / 1_000).rounded()) }, sceneScore: 0
            ))
            microseconds = nil
        }
    }
}

/// The strokes of one subtitle: bright and dark pixels that sit side by side and hold still while the picture
/// behind them moves. Reading those pixels in another frame tells whether the same subtitle is on screen there,
/// whatever the background does.
public struct SubtitleStrokeTemplate: Sendable {
    /// How much of the subtitle shows in a frame, from 0 (gone) to 1 (as clear as in the reference frames).
    public struct Visibility: Equatable, Sendable {
        /// Contrast of the least visible text row. A few disturbed letters do not lower it.
        public let presence: Double
        /// Contrast of the least visible stretch of text. One changed letter lowers it.
        public let weakest: Double
    }

    /// A stretch of one text row, about one letter wide.
    private struct Cell: Sendable {
        var bright: [Int32]
        var dark: [Int32]
        var contrast = 1.0
    }

    private let rows: [[Cell]]
    private let pixelCount: Int
    /// False when a text row had no steady strokes, so the template covers only part of the subtitle.
    public let coversEveryRow: Bool

    /// - Parameters:
    ///   - frames: Frames that show the subtitle. More frames with a moving background isolate it better.
    ///   - readings: Text boxes from each reading of the subtitle, relative to the frame.
    public init?(frames: [SubtitleLumaFrame], readings: [[NormalizedTextBox]]) {
        guard let first = frames.first, first.width > 8, first.height > 8 else { return nil }
        let count = first.width * first.height
        let usable = frames.filter { $0.width == first.width && $0.luma.count == count }
        let boxes = Self.textRows(in: readings)
        let rows = boxes.compactMap { Self.cells(in: $0, frames: usable) }
        guard !rows.isEmpty else { return nil }
        self.rows = rows
        pixelCount = count
        coversEveryRow = rows.count == boxes.count
    }

    public func visibility(in frame: SubtitleLumaFrame) -> Visibility {
        guard frame.luma.count == pixelCount else { return Visibility(presence: 0, weakest: 0) }
        var presence = 1.0, weakest = 1.0
        for cells in rows {
            let scores = cells.map { min(1, max(0, Self.contrast(of: $0, in: frame) / $0.contrast)) }.sorted()
            presence = min(presence, scores[scores.count * 15 / 100])
            weakest = min(weakest, scores[0])
        }
        return Visibility(presence: presence, weakest: weakest)
    }

    /// Contrast of all strokes together, about 0 when the subtitle is gone. Single letters are too noisy to show the
    /// faint first and last frames of a fade. Their sum is not.
    public func strength(in frame: SubtitleLumaFrame) -> Double {
        guard frame.luma.count == pixelCount else { return 0 }
        return rows.map { cells in
            cells.reduce(0) { $0 + Self.contrast(of: $1, in: frame) } / cells.reduce(0) { $0 + $1.contrast }
        }.min() ?? 0
    }

    /// Typical visibility over several frames.
    public func visibility(in frames: [SubtitleLumaFrame]) -> Visibility {
        let all = frames.map { visibility(in: $0) }
        guard !all.isEmpty else { return Visibility(presence: 0, weakest: 0) }
        return Visibility(
            presence: all.map(\.presence).sorted()[all.count / 2], weakest: all.map(\.weakest).sorted()[all.count / 2]
        )
    }

    // MARK: - Building

    /// One box per text row. A row must appear in half of the readings, so a stray mark read once is left out.
    static func textRows(in readings: [[NormalizedTextBox]]) -> [NormalizedTextBox] {
        func isSameRow(_ a: NormalizedTextBox, _ b: NormalizedTextBox) -> Bool {
            let overlap = min(a.maxY, b.maxY) - max(a.y, b.y)
            return overlap > 0.5 * min(a.height, b.height)
        }
        var groups: [[NormalizedTextBox]] = []
        for reading in readings {
            var rows: [NormalizedTextBox] = []
            for box in reading where box.width > 0 && box.height > 0 {
                guard let index = rows.firstIndex(where: { isSameRow($0, box) }) else { rows.append(box); continue }
                let row = rows[index]
                let x = min(row.x, box.x), y = min(row.y, box.y)
                rows[index] = NormalizedTextBox(
                    x: x, y: y, width: max(row.maxX, box.maxX) - x, height: max(row.maxY, box.maxY) - y
                )
            }
            for row in rows {
                if let index = groups.firstIndex(where: { isSameRow($0[0], row) }) {
                    groups[index].append(row)
                } else {
                    groups.append([row])
                }
            }
        }
        let needed = (readings.count { !$0.isEmpty } + 1) / 2
        return groups.filter { $0.count >= max(1, needed) }.map { group in
            func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
            let x = median(group.map(\.x)), y = median(group.map(\.y))
            return NormalizedTextBox(
                x: x, y: y, width: max(0, median(group.map(\.maxX)) - x), height: max(0, median(group.map(\.maxY)) - y)
            )
        }.sorted { $0.y < $1.y }
    }

    private static func cells(in box: NormalizedTextBox, frames: [SubtitleLumaFrame]) -> [Cell]? {
        let width = frames[0].width, height = frames[0].height
        let textHeight = box.height * Double(height)
        // The outline and shadow reach past the box that Vision draws around the letters.
        let left = max(0, Int(box.x * Double(width) - 0.3 * textHeight))
        let right = min(width, Int((box.maxX * Double(width) + 0.3 * textHeight).rounded(.up)))
        let top = max(0, Int(box.y * Double(height) - 0.15 * textHeight))
        let bottom = min(height, Int((box.maxY * Double(height) + 0.15 * textHeight).rounded(.up)))
        let columns = right - left, lines = bottom - top
        guard columns >= 6, lines >= 6 else { return nil }

        let (low, high) = steadyRange(frames, left: left, top: top, columns: columns, lines: lines)
        let radius = min(8, max(2, Int((0.11 * textHeight).rounded())))
        let darkNearby = extreme(high, columns: columns, lines: lines, radius: radius, filter: vImageMin_Planar8)
        let brightNearby = extreme(low, columns: columns, lines: lines, radius: radius, filter: vImageMax_Planar8)

        let count = max(1, Int((Double(columns) / (0.9 * textHeight)).rounded()))
        let needed = max(6, columns * lines * 3 / (count * 100))
        for step in [72, 44] {
            var cells = [Cell](repeating: Cell(bright: [], dark: []), count: count)
            for y in 0..<lines {
                for x in 0..<columns {
                    let index = y * columns + x
                    let isBright = Int(low[index]) - Int(darkNearby[index]) >= step
                    let isDark = Int(brightNearby[index]) - Int(high[index]) >= step
                    guard isBright != isDark else { continue }
                    let pixel = Int32((top + y) * width + left + x)
                    if isBright { cells[x * count / columns].bright.append(pixel) } else { cells[x * count / columns].dark.append(pixel) }
                }
            }
            let valid = cells.filter { $0.bright.count >= needed && $0.dark.count >= needed }.map { cell in
                var cell = Cell(bright: thinned(cell.bright), dark: thinned(cell.dark))
                cell.contrast = max(1, frames.reduce(0) { $0 + contrast(of: cell, in: $1) } / Double(frames.count))
                return cell
            }
            if valid.count * 5 >= max(1, count) * 2 { return valid }
        }
        return nil
    }

    /// The darkest and brightest value of each pixel over time. With enough frames, one bad frame is ignored.
    private static func steadyRange(
        _ frames: [SubtitleLumaFrame], left: Int, top: Int, columns: Int, lines: Int
    ) -> (low: [UInt8], high: [UInt8]) {
        var low = [UInt8](repeating: 255, count: columns * lines), secondLow = low
        var high = [UInt8](repeating: 0, count: columns * lines), secondHigh = high
        for frame in frames {
            frame.luma.withUnsafeBufferPointer { luma in
                for y in 0..<lines {
                    let source = (top + y) * frame.width + left, row = y * columns
                    for x in 0..<columns {
                        let value = luma[source + x], index = row + x
                        if value < low[index] {
                            secondLow[index] = low[index]
                            low[index] = value
                        } else if value < secondLow[index] {
                            secondLow[index] = value
                        }
                        if value > high[index] {
                            secondHigh[index] = high[index]
                            high[index] = value
                        } else if value > secondHigh[index] {
                            secondHigh[index] = value
                        }
                    }
                }
            }
        }
        return frames.count >= 6 ? (secondLow, secondHigh) : (low, high)
    }

    private typealias RangeFilter = (
        UnsafePointer<vImage_Buffer>, UnsafePointer<vImage_Buffer>, UnsafeMutableRawPointer?,
        vImagePixelCount, vImagePixelCount, vImagePixelCount, vImagePixelCount, vImage_Flags
    ) -> vImage_Error

    /// The smallest or largest value within `radius` pixels of each pixel.
    private static func extreme(_ values: [UInt8], columns: Int, lines: Int, radius: Int, filter: RangeFilter) -> [UInt8] {
        var input = values, output = values
        input.withUnsafeMutableBytes { source in
            output.withUnsafeMutableBytes { target in
                func buffer(_ data: UnsafeMutableRawPointer?) -> vImage_Buffer {
                    vImage_Buffer(data: data, height: vImagePixelCount(lines), width: vImagePixelCount(columns), rowBytes: columns)
                }
                var from = buffer(source.baseAddress), to = buffer(target.baseAddress)
                let side = vImagePixelCount(2 * radius + 1)
                // On an error the values stay as they are, so no strokes are found and the cue is read frame by frame.
                _ = filter(&from, &to, nil, 0, 0, side, side, vImage_Flags(kvImageNoFlags))
            }
        }
        return output
    }

    private static func thinned(_ pixels: [Int32]) -> [Int32] {
        let step = pixels.count / 200 + 1
        return step == 1 ? pixels : stride(from: 0, to: pixels.count, by: step).map { pixels[$0] }
    }

    private static func contrast(of cell: Cell, in frame: SubtitleLumaFrame) -> Double {
        frame.luma.withUnsafeBufferPointer { luma in
            func mean(_ pixels: [Int32]) -> Double {
                var sum = 0
                for pixel in pixels { sum += Int(luma[Int(pixel)]) }
                return Double(sum) / Double(pixels.count)
            }
            return mean(cell.bright) - mean(cell.dark)
        }
    }

    /// Soft per-pixel stroke weight map (`0...255`, where `255` marks steady subtitle strokes/outlines and `0` marks
    /// non-stroke background) for conditional non-destructive contrast enhancement in Stage 1.
    /// Returns `nil` when frames are too small or contain no discernible stroke contrast.
    public static func strokeMask(
        in frames: [SubtitleLumaFrame],
        textBoxes: [NormalizedTextBox] = []
    ) -> [UInt8]? {
        guard let first = frames.first, first.width > 8, first.height > 8 else { return nil }
        let width = first.width
        let height = first.height
        let count = width * height
        let usable = frames.filter { $0.width == width && $0.height == height && $0.luma.count == count }
        guard !usable.isEmpty else { return nil }

        let regions: [NormalizedTextBox]
        if textBoxes.isEmpty {
            regions = [NormalizedTextBox(x: 0, y: 0, width: 1, height: 1)]
        } else {
            let grouped = textRows(in: [textBoxes])
            regions = grouped.isEmpty ? [NormalizedTextBox(x: 0, y: 0, width: 1, height: 1)] : grouped
        }

        var mask = [UInt8](repeating: 0, count: count)
        var anySignal = false

        for box in regions {
            let textHeight = textBoxes.isEmpty
                ? max(14.0, Double(height) * 0.28)
                : max(10.0, box.height * Double(height))
            let padX = textBoxes.isEmpty ? 0.0 : 0.35 * textHeight
            let padY = textBoxes.isEmpty ? 0.0 : 0.25 * textHeight
            let left = max(0, Int((box.x * Double(width) - padX).rounded(.down)))
            let right = min(width, Int((box.maxX * Double(width) + padX).rounded(.up)))
            let top = max(0, Int((box.y * Double(height) - padY).rounded(.down)))
            let bottom = min(height, Int((box.maxY * Double(height) + padY).rounded(.up)))
            let columns = right - left
            let lines = bottom - top
            guard columns >= 6, lines >= 6 else { continue }

            let (low, high) = steadyRange(usable, left: left, top: top, columns: columns, lines: lines)
            let radius = min(8, max(2, Int((0.11 * textHeight).rounded())))
            let darkNearby = extreme(high, columns: columns, lines: lines, radius: radius, filter: vImageMin_Planar8)
            let brightNearby = extreme(low, columns: columns, lines: lines, radius: radius, filter: vImageMax_Planar8)

            let regionCount = columns * lines
            var contrasts = [Int](repeating: 0, count: regionCount)
            var peakContrast = 0
            for idx in 0..<regionCount {
                let c = max(Int(low[idx]) - Int(darkNearby[idx]), Int(brightNearby[idx]) - Int(high[idx]))
                contrasts[idx] = c
                if c > peakContrast { peakContrast = c }
            }
            guard peakContrast >= 12 else { continue }

            let hi = max(24, min(72, (peakContrast * 85) / 100))
            let lo = max(8, hi / 3)
            let span = max(1, hi - lo)

            for y in 0..<lines {
                let rowStart = (top + y) * width + left
                let srcRow = y * columns
                for x in 0..<columns {
                    let c = contrasts[srcRow + x]
                    guard c > lo else { continue }
                    let scaled = min(255, ((c - lo) * 255) / span)
                    let dst = rowStart + x
                    if scaled > Int(mask[dst]) {
                        mask[dst] = UInt8(scaled)
                        anySignal = true
                    }
                }
            }
        }

        guard anySignal else { return nil }

        // Softly dilate and smooth the stroke mask so glyph interiors and anti-aliased outlines stay intact.
        let dilated = extreme(mask, columns: width, lines: height, radius: 2, filter: vImageMax_Planar8)
        var srcBuf = dilated
        var dstBuf = [UInt8](repeating: 0, count: count)
        let blurError: vImage_Error = srcBuf.withUnsafeMutableBytes { srcRaw in
            dstBuf.withUnsafeMutableBytes { dstRaw in
                var src = vImage_Buffer(
                    data: srcRaw.baseAddress,
                    height: vImagePixelCount(height),
                    width: vImagePixelCount(width),
                    rowBytes: width
                )
                var dst = vImage_Buffer(
                    data: dstRaw.baseAddress,
                    height: vImagePixelCount(height),
                    width: vImagePixelCount(width),
                    rowBytes: width
                )
                return vImageBoxConvolve_Planar8(
                    &src, &dst, nil, 0, 0, 5, 5, 0, vImage_Flags(kvImageEdgeExtend)
                )
            }
        }
        return blurError == kvImageNoError ? dstBuf : dilated
    }
}
