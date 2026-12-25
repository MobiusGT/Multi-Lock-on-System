import Foundation
@testable import MultiLockOnSystemKit
import Testing

@Suite("19d Spectrogram tiles")
struct SpectrogramTileTests {
    private static let rate = 16_000

    /// One tone, continuous in absolute time.
    private static func tone(_ hz: Double, from start: Int, to end: Int) -> [Float] {
        (start * rate / 1_000..<end * rate / 1_000).map { Float(0.8 * sin(2 * .pi * hz * Double($0) / Double(rate))) }
    }

    private actor Reads {
        private(set) var ranges: [ClosedRange<Int>] = []
        func add(_ range: ClosedRange<Int>) { ranges.append(range) }
    }

    private static func pixels(_ tile: SpectrogramTimeTile) throws -> [UInt8] {
        let data = try #require(tile.image.dataProvider?.data as Data?)
        return [UInt8](data)
    }

    @Test("The transform puts a tone in the bin of its frequency", arguments: [440.0, 1_000, 3_000, 6_500])
    func toneBin(_ hz: Double) throws {
        let frame = try AudioSpectrogram.compute(samples: Self.tone(hz, from: 0, to: 500), sampleRate: Self.rate, startMs: 0)
        let expected = Int((hz / frame.binHz).rounded())
        #expect(abs(frame.peakBin(column: frame.columnCount / 2) - expected) <= 1)
        #expect(frame.intensity(column: frame.columnCount / 2, bin: expected) > 230)
    }

    @Test("Louder is always brighter, and the quietest part is black")
    func palette() {
        let table = SpectrogramImageRenderer.lookupTable(stops: SpectrogramPalette.darkPerceptual, boost: 1)
        let brightness = table.map { pixel -> Double in
            0.2126 * Double(pixel & 0xFF) + 0.7152 * Double((pixel >> 8) & 0xFF) + 0.0722 * Double((pixel >> 16) & 0xFF)
        }
        #expect(table.count == 256)
        #expect(zip(brightness, brightness.dropFirst()).allSatisfy { $1 >= $0 - 0.75 })
        #expect(brightness[40] < 2)
        #expect(brightness[255] > 230)
        #expect(table.allSatisfy { $0 >> 24 == 255 })
    }

    @Test("Tiles start at fixed times and stop at the end of the media")
    func grid() {
        #expect(SpectrogramTileGrid.indices(for: WaveformViewport(startMs: 3_999, spanMs: 2)) == 0..<2)
        #expect(SpectrogramTileGrid.indices(for: WaveformViewport(startMs: 4_000, spanMs: 4_000)) == 1..<2)
        #expect(SpectrogramTileGrid.indices(for: WaveformViewport(startMs: 6_000, spanMs: 8_000), mediaDurationMs: 8_500) == 1..<3)
        #expect(SpectrogramTileGrid.indices(for: WaveformViewport(startMs: 9_000, spanMs: 8_000), mediaDurationMs: 8_500).isEmpty)
    }

    @Test("Missing tiles are read together once, and the same part of the timeline comes from the cache")
    func cache() async throws {
        let store = SpectrogramTileStore(capacity: 8), reads = Reads()
        let read: SpectrogramTileStore.Reader = { start, end in
            await reads.add(start...end)
            return Self.tone(1_000, from: start, to: end)
        }
        let first = try await store.tiles(for: WaveformViewport(startMs: 5_000, spanMs: 8_000), identity: "a", read: read)
        #expect(first.map(\.index) == [1, 2, 3])
        #expect(first.allSatisfy { $0.endMs - $0.startMs == SpectrogramTileGrid.spanMs && $0.image.width == 800 })
        #expect(await reads.ranges == [3_980...16_020])
        // A line close to it, and a longer part around it.
        _ = try await store.tiles(for: WaveformViewport(startMs: 6_000, spanMs: 5_000), identity: "a", read: read)
        #expect(await reads.ranges.count == 1)
        let wide = try await store.tiles(for: WaveformViewport(startMs: 0, spanMs: 20_000), identity: "a", read: read)
        #expect(wide.map(\.index) == [0, 1, 2, 3, 4])
        #expect(await reads.ranges.dropFirst() == [0...4_020, 15_980...20_020])
        // Another sound never shows the tiles of this one.
        _ = try await store.tiles(for: WaveformViewport(startMs: 0, spanMs: 1_000), identity: "b", read: read)
        #expect(await reads.ranges.count == 4)
    }

    @Test("The tiles that were not used for the longest time go first")
    func eviction() async throws {
        let store = SpectrogramTileStore(capacity: 4), reads = Reads()
        let read: SpectrogramTileStore.Reader = { start, end in
            await reads.add(start...end)
            return Self.tone(500, from: start, to: end)
        }
        func show(_ index: Int) async throws {
            _ = try await store.tiles(for: WaveformViewport(startMs: index * 4_000, spanMs: 4_000), identity: "a", read: read)
        }
        for index in 0..<4 { try await show(index) }
        try await show(0)
        try await show(4)
        #expect(await store.count == 4)
        let before = await reads.ranges.count
        try await show(0)
        #expect(await reads.ranges.count == before)
        try await show(1)
        #expect(await reads.ranges.count == before + 1)
    }

    @Test("A tile shows the same sound whether it was read alone or with its neighbors")
    func seams() async throws {
        let read: SpectrogramTileStore.Reader = { Self.tone(2_000, from: $0, to: $1) }
        let alone = try await SpectrogramTileStore().tiles(for: WaveformViewport(startMs: 4_000, spanMs: 4_000), identity: "a", read: read)
        let together = try await SpectrogramTileStore().tiles(for: WaveformViewport(startMs: 0, spanMs: 12_000), identity: "a", read: read)
        #expect(try Self.pixels(#require(alone.first)) == Self.pixels(together[1]))
    }

    @Test("The last tile ends with the sound, and a canceled one is not kept")
    func endAndCancellation() async throws {
        let store = SpectrogramTileStore()
        let last = try await store.tiles(for: WaveformViewport(startMs: 0, spanMs: 8_000), identity: "a", mediaDurationMs: 5_000) { start, end in
            Self.tone(1_000, from: start, to: min(end, 5_000))
        }
        #expect(last.map(\.endMs) == [4_000, 5_000])

        let canceled = Task {
            try await store.tiles(for: WaveformViewport(startMs: 0, spanMs: 4_000), identity: "b") { start, end in
                withUnsafeCurrentTask { $0?.cancel() }
                return Self.tone(1_000, from: start, to: end)
            }
        }
        await #expect(throws: CancellationError.self) { try await canceled.value }
        #expect(await store.count == 2)
    }
}
