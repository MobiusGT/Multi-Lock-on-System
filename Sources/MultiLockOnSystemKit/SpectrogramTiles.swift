import CoreGraphics
import Foundation

// MARK: - 19d Spectrogram of Sub Review

/// Dark perceptual colors: black, indigo, magenta, orange, pale yellow. Each step is brighter than the one before, so a louder
/// sound always looks brighter, also without color vision. The quietest fifth stays black, which keeps room noise out.
public enum SpectrogramPalette {
    public static let darkPerceptual: [SpectrogramColorStop] = [
        stop(0, 0x000004), stop(0.2, 0x000004), stop(0.32, 0x1B0C41), stop(0.44, 0x4A0C6B), stop(0.54, 0x781C6D), stop(0.64, 0xA52C60),
        stop(0.73, 0xCF4446), stop(0.82, 0xED6925), stop(0.9, 0xFB9B06), stop(0.96, 0xF7D13D), stop(1, 0xFCFFA4),
    ]

    private static func stop(_ position: Float, _ rgb: UInt32) -> SpectrogramColorStop {
        func part(_ shift: UInt32) -> Float { Float((rgb >> shift) & 0xFF) / 255 }
        return SpectrogramColorStop(position: position, red: part(16), green: part(8), blue: part(0), alpha: 1)
    }
}

/// Cuts the timeline into tiles of the same length that start at fixed times, so scrolling and other lines find them again.
public enum SpectrogramTileGrid {
    public static let spanMs = 4_000

    /// The tiles that a part of the timeline touches. None starts after the end of the media.
    public static func indices(for viewport: WaveformViewport, mediaDurationMs: Int? = nil) -> Range<Int> {
        let end = min(viewport.endMs, mediaDurationMs ?? .max), start = max(0, viewport.startMs)
        guard end > start else { return 0..<0 }
        return start / spanMs..<(end - 1) / spanMs + 1
    }

    public static func startMs(of index: Int) -> Int { index * spanMs }
}

/// A picture of the sound between two times, from 80 Hz at the bottom to 8 kHz at the top.
public struct SpectrogramTimeTile: Identifiable, Sendable {
    public let index: Int
    public let startMs: Int
    public let endMs: Int
    public let image: CGImage

    public var id: Int { index }
}

/// Reads, computes and keeps the tiles. All of it happens on this actor, away from the main thread. What was drawn once is there
/// at once, and the tiles that were not used for the longest time go first.
public actor SpectrogramTileStore {
    /// Mono samples between two times. There are fewer at the end of the media.
    public typealias Reader = @Sendable (_ startMs: Int, _ endMs: Int) async throws -> [Float]

    private struct Key: Hashable {
        let identity: String
        let index: Int
    }

    /// What the first and last column of a tile hear of its neighbors, so no seam shows between them.
    static let marginMs = 20
    static let hopMs = Int(AudioSpectrogram.defaultHopMs)

    private let capacity: Int
    private let sampleRate: Int
    private var tiles: [Key: SpectrogramTimeTile] = [:]
    /// The last one was used last.
    private var order: [Key] = []

    public init(capacity: Int = 24, sampleRate: Int = AudioPCMWindowCache.sampleRate) {
        self.capacity = max(4, capacity)
        self.sampleRate = max(1, sampleRate)
    }

    public var count: Int { tiles.count }

    /// The tiles of a part of the timeline, in order. Tiles that are missing next to each other are read together.
    public func tiles(
        for viewport: WaveformViewport, identity: String, mediaDurationMs: Int? = nil, read: Reader
    ) async throws -> [SpectrogramTimeTile] {
        let wanted = SpectrogramTileGrid.indices(for: viewport, mediaDurationMs: mediaDurationMs)
        var found: [Int: SpectrogramTimeTile] = [:]
        for index in wanted { found[index] = use(Key(identity: identity, index: index)) }
        var run: Range<Int>?
        for index in wanted where found[index] == nil {
            if let open = run, open.upperBound == index {
                run = open.lowerBound..<index + 1
            } else {
                if let run { try await found.merge(render(run, identity, read)) { $1 } }
                run = index..<index + 1
            }
        }
        if let run { try await found.merge(render(run, identity, read)) { $1 } }
        return wanted.compactMap { found[$0] }
    }

    /// The same for a WAV of Stage 1.5 or the sound of a video.
    /// - Parameter revision: Another one means that the file may have new content.
    public func tiles(
        for viewport: WaveformViewport, source: AudioPCMSource, revision: Int = 0, mediaDurationMs: Int? = nil
    ) async throws -> [SpectrogramTimeTile] {
        try await tiles(for: viewport, identity: "\(source.identity)@\(revision)", mediaDurationMs: mediaDurationMs) { [sampleRate] start, end in
            try await source.samples(startMs: start, endMs: end, sampleRate: sampleRate)
        }
    }

    public func clear() {
        tiles.removeAll()
        order.removeAll()
    }

    private func render(_ run: Range<Int>, _ identity: String, _ read: Reader) async throws -> [Int: SpectrogramTimeTile] {
        try Task.checkCancellation()
        let first = SpectrogramTileGrid.startMs(of: run.lowerBound), last = SpectrogramTileGrid.startMs(of: run.upperBound)
        let from = max(0, first - Self.marginMs)
        let samples = try await read(from, last + Self.marginMs)
        try Task.checkCancellation()
        let frame = try AudioSpectrogram.compute(samples: samples, sampleRate: sampleRate, startMs: from)
        var rendered: [Int: SpectrogramTimeTile] = [:]
        for index in run {
            try Task.checkCancellation()
            guard let tile = Self.tile(index, of: frame) else { continue }
            rendered[index] = tile
            insert(tile, for: Key(identity: identity, index: index))
        }
        return rendered
    }

    /// Cuts one tile out of a longer spectrogram. Nil after the end of the sound.
    static func tile(_ index: Int, of frame: SpectrogramFrame) -> SpectrogramTimeTile? {
        let start = SpectrogramTileGrid.startMs(of: index)
        let first = Int((Double(start - frame.startMs) / frame.hopMs).rounded())
        let count = min(Int((Double(SpectrogramTileGrid.spanMs) / frame.hopMs).rounded()), frame.columnCount - first)
        guard first >= 0, count > 0 else { return nil }
        let part = SpectrogramFrame(
            startMs: start, hopMs: frame.hopMs, columnCount: count, binCount: frame.binCount, binHz: frame.binHz,
            intensities: Array(frame.intensities[first * frame.binCount..<(first + count) * frame.binCount])
        )
        return SpectrogramImageRenderer.makeImage(frame: part, stops: SpectrogramPalette.darkPerceptual, boost: 1)
            .map { SpectrogramTimeTile(index: index, startMs: start, endMs: part.endMs, image: $0) }
    }

    private func use(_ key: Key) -> SpectrogramTimeTile? {
        guard let tile = tiles[key] else { return nil }
        order.removeAll { $0 == key }
        order.append(key)
        return tile
    }

    private func insert(_ tile: SpectrogramTimeTile, for key: Key) {
        tiles[key] = tile
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > capacity { tiles[order.removeFirst()] = nil }
    }
}
