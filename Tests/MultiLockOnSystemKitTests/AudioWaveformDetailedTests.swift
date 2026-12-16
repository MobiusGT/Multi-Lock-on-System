import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("12-6b Detailed Waveform: Peak + RMS, Boost, Zoom & Spectrogram")
struct AudioWaveformDetailedTests {
    private static func sine(hz: Double, amplitude: Float, seconds: Double, sampleRate: Int = 16_000) -> [Float] {
        let count = Int(seconds * Double(sampleRate))
        return (0..<count).map { amplitude * Float(sin(2 * Double.pi * hz * Double($0) / Double(sampleRate))) }
    }

    // MARK: Peak + RMS

    @Test("Peak + RMS buckets keep the peak ≥ RMS and the sine ratio across zoom levels")
    func peakAndRMSBuckets() throws {
        // 1 s of silence, then 1 s of a 0.9 full-scale tone (above the quiet-dialogue auto-gain band).
        let samples = [Float](repeating: 0, count: 16_000) + Self.sine(hz: 440, amplitude: 0.9, seconds: 1)
        let window = AudioWaveformDetailWindow.make(
            samples: samples, sampleRate: 16_000, startMs: 10_000, endMs: 12_000,
            sourceKind: .cachedWAV, mediaIdentity: "test"
        )
        #expect(window.hasRMS && window.hasPCM)
        #expect(window.peaks.count == 500) // 2 s / 4 ms

        let columns = window.columns(viewStartMs: 10_000, viewEndMs: 12_000, count: 20)
        #expect(columns.count == 20)
        for silent in columns[0..<10] {
            #expect(silent.peak == 0 && silent.rms == 0)
        }
        for tone in columns[10..<20] {
            #expect(abs(tone.peak - 0.9) < 0.02)
            #expect(abs(tone.rms - 0.9 / Float(2).squareRoot()) < 0.02)
            #expect(tone.rms <= tone.peak)
        }
        // Zooming into the tone in memory keeps the same levels.
        let zoomed = window.columns(viewStartMs: 11_200, viewEndMs: 11_700, count: 5)
        #expect(zoomed.allSatisfy { abs($0.peak - 0.9) < 0.02 })
        // Columns outside the cached range stay silent instead of reading out of bounds.
        let outside = window.columns(viewStartMs: 20_000, viewEndMs: 21_000, count: 4)
        #expect(outside.allSatisfy { $0.peak == 0 })
    }

    @Test("Quiet dialogue gets one shared gain so peak / RMS ratios survive")
    func quietGainPreservesRatio() {
        let samples = Self.sine(hz: 300, amplitude: 0.2, seconds: 0.5)
        let window = AudioWaveformDetailWindow.make(
            samples: samples, sampleRate: 16_000, startMs: 0, endMs: 500, sourceKind: .ffmpegSlice, mediaIdentity: "q"
        )
        let column = window.columns(viewStartMs: 100, viewEndMs: 400, count: 1)[0]
        #expect(abs(column.peak - 0.8) < 0.02) // 0.2 × the 4× gain cap
        #expect(abs(column.rms / column.peak - 1 / Float(2).squareRoot()) < 0.03)
    }

    @Test("Interleaved stereo s16le averages to mono floats")
    func stereoMixdown() {
        var data = Data()
        for value: Int16 in [16_384, -16_384, 32_767, 32_767] {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        let mono = AudioWaveformExtractor.monoFloats(fromInt16LE: data, channels: 2)
        #expect(mono.count == 2)
        #expect(abs(mono[0]) < 0.001)
        #expect(abs(mono[1] - 1) < 0.001)
    }

    // MARK: Boost

    @Test("Visual boost clamps to 1×–4× and never exceeds full scale", arguments: [
        (0.5, 0.25, Float(0.25)), (1.0, 0.25, Float(0.25)), (2.0, 0.25, Float(0.5)),
        (4.0, 0.25, Float(1.0)), (9.0, 0.2, Float(0.8)), (.nan, 0.3, Float(0.3)),
    ] as [(Double, Float, Float)])
    func boostClamping(boost: Double, amplitude: Float, expected: Float) {
        #expect(abs(WaveformVisualBoost.apply(amplitude, boost: boost) - expected) < 0.0001)
        #expect(WaveformVisualBoost.range.contains(WaveformVisualBoost.clamp(boost)))
    }

    @Test("Spectrogram boost lifts signal by dB but keeps the silence floor dark")
    func spectrogramBoost() {
        #expect(WaveformVisualBoost.spectrogramIntensity(0, boost: 4, dynamicRangeDB: 80) == 0)
        let lifted = WaveformVisualBoost.spectrogramIntensity(0.5, boost: 2, dynamicRangeDB: 80)
        #expect(abs(lifted - (0.5 + Float(20 * log10(2.0)) / 80)) < 0.0001)
        #expect(WaveformVisualBoost.spectrogramIntensity(0.99, boost: 4, dynamicRangeDB: 80) == 1)
        #expect(WaveformVisualBoost.spectrogramIntensity(0.5, boost: 1, dynamicRangeDB: 80) == 0.5)
    }

    // MARK: Zoom & pan

    @Test("Pointer zoom keeps the anchored timestamp under the same x")
    func pointerAnchoredZoom() {
        let viewport = WaveformViewport(startMs: 60_000, spanMs: 8_000)
        let anchor = 62_000 // a quarter of the way in
        let zoomed = WaveformZoom.zoom(viewport, toSpanMs: 2_000, anchorMs: anchor, mediaDurationMs: 1_440_000)
        #expect(zoomed.spanMs == 2_000)
        #expect(zoomed.startMs == 61_500)
        let before = viewport.x(forMs: anchor, width: 800)
        let after = zoomed.x(forMs: anchor, width: 800)
        #expect(abs(before - after) < 0.5)
    }

    @Test("Button and slider zoom anchor the cue center unless a visible playhead is live")
    func controlAnchoring() {
        let viewport = WaveformViewport(startMs: 10_000, spanMs: 8_000)
        #expect(WaveformZoom.controlAnchor(cueStartMs: 12_000, cueEndMs: 14_000, playheadMs: nil, viewport: viewport) == 13_000)
        #expect(WaveformZoom.controlAnchor(cueStartMs: 12_000, cueEndMs: 14_000, playheadMs: 15_500, viewport: viewport) == 15_500)
        #expect(WaveformZoom.controlAnchor(cueStartMs: 12_000, cueEndMs: 14_000, playheadMs: 40_000, viewport: viewport) == 13_000)
        let centered = WaveformZoom.zoom(viewport, toSpanMs: 4_000, anchorMs: 14_000, mediaDurationMs: nil)
        #expect(centered.centerMs == 14_000)
    }

    @Test("An anchor panned out of view is centered instead of pinned to an edge")
    func offscreenAnchorCenters() {
        let viewport = WaveformViewport(startMs: 30_000, spanMs: 8_000)
        let zoomed = WaveformZoom.zoom(viewport, toSpanMs: 4_000, anchorMs: 13_000, mediaDurationMs: nil)
        #expect(zoomed.centerMs == 13_000)
    }

    @Test("PCM cache reads the WAV once and serves zoom / pan inside the padded window from memory")
    func zeroStallWAVCache() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "mls-12-6b-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let wav = directory.appending(path: "audio.wav")
        try Self.writeWAV(Self.sine(hz: 1_000, amplitude: 0.5, seconds: 30), to: wav)

        let cache = AudioPCMWindowCache()
        let source = AudioPCMSource(cachedWavURL: wav, videoURL: nil, audioTrackIndex: 0, ffmpegPath: nil)
        let viewport = WaveformViewport(startMs: 10_000, spanMs: 4_000)
        let first = try await cache.window(for: viewport, source: source, mediaDurationMs: 30_000)
        #expect(first.sourceKind == .cachedWAV && first.hasPCM && first.hasRMS)
        #expect(first.startMs == 8_000 && first.endMs == 16_000)
        #expect(first.samples.count == 8 * 16_000)

        // Zooming in and nudging right stays inside the padded window: same instance, no re-read.
        try FileManager.default.removeItem(at: wav)
        let zoomed = WaveformZoom.zoom(viewport, toSpanMs: 1_500, anchorMs: 12_000, mediaDurationMs: 30_000)
        let again = try await cache.window(for: WaveformZoom.pan(zoomed, byMs: 1_000, mediaDurationMs: 30_000),
                                           source: source, mediaDurationMs: 30_000)
        #expect(again === first)

        let frame = try await cache.spectrogram(for: first)
        #expect(frame.peakBin(column: frame.columnCount / 2) == 32)
        #expect(try await cache.spectrogram(for: first) === frame)
    }

    private static func writeWAV(_ samples: [Float], to url: URL, sampleRate: Int = 16_000) throws {
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let pcmBytes = samples.count * 2
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + pcmBytes))
        data.append(contentsOf: Array("WAVE".utf8)); data.append(contentsOf: Array("fmt ".utf8))
        append(UInt32(16)); append(UInt16(1)); append(UInt16(1)); append(UInt32(sampleRate))
        append(UInt32(sampleRate * 2)); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(UInt32(pcmBytes))
        for sample in samples { append(Int16(max(-1, min(1, sample)) * 32_767)) }
        try data.write(to: url)
    }

    @Test("Span clamps to 1.5–12 s and the start to media bounds")
    func boundsClamping() {
        let tight = WaveformZoom.zoom(WaveformViewport(startMs: 0, spanMs: 2_000), toSpanMs: 100, anchorMs: 1_000, mediaDurationMs: nil)
        #expect(tight.spanMs == WaveformZoom.minSpanMs)
        let wide = WaveformZoom.centered(on: 5_000, spanMs: 60_000, mediaDurationMs: nil)
        #expect(wide.spanMs == WaveformZoom.maxSpanMs && wide.startMs == 0)
        let nearEnd = WaveformZoom.centered(on: 99_000, spanMs: 8_000, mediaDurationMs: 100_000)
        #expect(nearEnd.endMs == 100_000)
        #expect(WaveformZoom.steppedSpan(from: 12_000, zoomIn: false) == 12_000)
        #expect(WaveformZoom.steppedSpan(from: 6_000, zoomIn: true) == 4_000)
    }

    @Test("Pan clamps at zero and the media end")
    func panClamping() {
        let viewport = WaveformViewport(startMs: 1_000, spanMs: 4_000)
        #expect(WaveformZoom.pan(viewport, byMs: -5_000, mediaDurationMs: 50_000).startMs == 0)
        #expect(WaveformZoom.pan(viewport, byMs: 2_500, mediaDurationMs: 50_000).startMs == 3_500)
        #expect(WaveformZoom.pan(viewport, byMs: 90_000, mediaDurationMs: 50_000).endMs == 50_000)
    }

    @Test("Exponential slider maps both ends and round-trips")
    func sliderMapping() {
        #expect(WaveformZoom.spanMs(forSliderValue: 0) == 12_000)
        #expect(WaveformZoom.spanMs(forSliderValue: 1) == 1_500)
        for span in [1_500, 3_000, 4_243, 8_000, 12_000] {
            let roundTrip = WaveformZoom.spanMs(forSliderValue: WaveformZoom.sliderValue(forSpanMs: span))
            #expect(abs(roundTrip - span) <= 1)
        }
    }

    @Test("Recenter appears only once the active cue leaves comfortable view")
    func recenterDetection() {
        let viewport = WaveformViewport(startMs: 10_000, spanMs: 4_000)
        #expect(!WaveformZoom.needsRecenter(viewport, cueStartMs: 11_000, cueEndMs: 13_000))
        #expect(WaveformZoom.needsRecenter(viewport, cueStartMs: 13_000, cueEndMs: 15_000))
        // A cue longer than the span only needs its center visible.
        #expect(!WaveformZoom.needsRecenter(viewport, cueStartMs: 8_000, cueEndMs: 16_000))
    }

    @Test("Padded cache window is ~2× the span and covers the viewport")
    func paddedCache() {
        let viewport = WaveformViewport(startMs: 20_000, spanMs: 4_000)
        let range = WaveformZoom.paddedCacheRange(for: viewport, mediaDurationMs: 600_000)
        #expect(range.startMs == 18_000 && range.endMs == 26_000)
        let early = WaveformZoom.paddedCacheRange(for: WaveformViewport(startMs: 500, spanMs: 4_000), mediaDurationMs: nil)
        #expect(early.startMs == 0 && early.endMs == 6_500)
    }

    @Test("Ruler adapts tick density and labels clock time")
    func rulerTicks() {
        let tight = WaveformRuler.ticks(for: WaveformViewport(startMs: 61_000, spanMs: 2_000), width: 800)
        #expect(tight.filter(\.isMajor).map(\.ms) == [61_000, 61_500, 62_000, 62_500, 63_000])
        #expect(tight.count == 21)
        #expect(tight.first?.label == "01:01")
        #expect(tight[5].label == "01:01.50")
        let wide = WaveformRuler.ticks(for: WaveformViewport(startMs: 0, spanMs: 12_000), width: 300)
        #expect(wide.contains { $0.isMajor && $0.label == nil }) // crowded labels are skipped
        #expect(WaveformTimeFormat.clock(83_456) == "01:23.45")
        #expect(WaveformTimeFormat.clock(3_723_450) == "1:02:03.45")
    }

    @Test("Label fitter keeps, ellipsizes or hides labels by width")
    func labelFitting() {
        #expect(WaveformLabelFitter.fit("kyou", availableWidth: 40, fontSize: 10) == "kyou")
        #expect(WaveformLabelFitter.fit("tenki desu", availableWidth: 30, fontSize: 10) == "tenk…")
        #expect(WaveformLabelFitter.fit("天気", availableWidth: 8, fontSize: 10) == nil)
    }

    // MARK: vDSP spectrogram

    @Test("A pure 1 kHz sine peaks in the 1 kHz bin")
    func spectrogramSinePeak() throws {
        let samples = Self.sine(hz: 1_000, amplitude: 0.8, seconds: 0.5)
        let frame = try AudioSpectrogram.compute(samples: samples, sampleRate: 16_000, startMs: 4_000)
        #expect(frame.binCount == 257)
        #expect(abs(frame.binHz - 31.25) < 0.001)
        #expect(frame.columnCount == 100) // 0.5 s / 5 ms
        #expect(frame.startMs == 4_000 && frame.endMs == 4_500)
        let expectedBin = Int((1_000 / frame.binHz).rounded())
        for column in [20, 50, 80] {
            #expect(frame.peakBin(column: column) == expectedBin)
            #expect(frame.intensity(column: column, bin: expectedBin) > 230)
            #expect(frame.intensity(column: column, bin: 200) < 60)
        }
    }

    @Test("Silence stays on the floor")
    func spectrogramSilence() throws {
        let frame = try AudioSpectrogram.compute(samples: [Float](repeating: 0, count: 8_000), sampleRate: 16_000, startMs: 0)
        #expect(frame.columnCount == 100)
        #expect(frame.intensities.allSatisfy { $0 == 0 })
    }

    @Test("Spectrogram computation stops on cancellation")
    func spectrogramCancellation() async {
        let samples = Self.sine(hz: 500, amplitude: 0.5, seconds: 2)
        let task = Task { () throws -> SpectrogramFrame in
            withUnsafeCurrentTask { $0?.cancel() }
            return try AudioSpectrogram.compute(samples: samples, sampleRate: 16_000, startMs: 0)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test("Heatmap image is column-major in time with low frequencies at the bottom")
    func spectrogramImage() throws {
        let frame = try AudioSpectrogram.compute(samples: Self.sine(hz: 1_000, amplitude: 0.8, seconds: 0.2),
                                                 sampleRate: 16_000, startMs: 0)
        let stops = [
            SpectrogramColorStop(position: 0, red: 0, green: 0, blue: 1, alpha: 0),
            SpectrogramColorStop(position: 1, red: 1, green: 0.5, blue: 0, alpha: 1),
        ]
        let image = try #require(SpectrogramImageRenderer.makeImage(frame: frame, stops: stops, boost: 1))
        #expect(image.width == frame.columnCount && image.height == frame.binCount)
        let lut = SpectrogramImageRenderer.lookupTable(stops: stops, boost: 1)
        #expect(lut[0] == 0) // floor is fully transparent
        #expect(lut[255] >> 24 == 255)
        #expect(SpectrogramImageRenderer.lookupTable(stops: stops, boost: 4)[128] >> 24 > lut[128] >> 24)
    }
}

@Suite("12-6b Super Detailed Japanese / Romaji Interval Lane")
struct WaveformTranscriptIntervalTests {
    private static let words = [
        STTWordTimestamp(word: "今日", startMs: 10_000, endMs: 10_400),
        STTWordTimestamp(word: "は", startMs: 10_400, endMs: 10_600),
        STTWordTimestamp(word: "いい", startMs: 10_700, endMs: 11_000),
        STTWordTimestamp(word: "天気", startMs: 11_000, endMs: 11_500),
        STTWordTimestamp(word: "ですね", startMs: 11_500, endMs: 12_100),
    ]
    private static let segment = CachedSTTSegment(startMs: 10_000, endMs: 12_100, language: "ja",
                                                  text: "今日はいい天気ですね", words: words)
    private static let reference = WaveformTranscriptReference(
        startMs: 9_900, endMs: 12_200, japanese: "今日はいい天気ですね", romaji: "kyou wa ii tenki desu ne"
    )

    @Test("Word-timed Japanese keeps exact Stage 1.5 word bounds")
    func wordTimedJapanese() {
        let lane = WaveformTranscriptIntervalBuilder.build(
            wordSegments: [Self.segment], references: [Self.reference],
            windowStartMs: 8_000, windowEndMs: 16_000, script: .japanese
        )
        #expect(lane.provenance == .wordTimed)
        #expect(lane.intervals.map(\.label) == ["今日", "は", "いい", "天気", "ですね"])
        #expect(lane.intervals.map(\.startMs) == [10_000, 10_400, 10_700, 11_000, 11_500])
        #expect(lane.intervals.last?.endMs == 12_100)
        #expect(lane.interval(at: 10_750)?.label == "いい")
    }

    @Test("Word-timed Romaji pairs Stage 2.5 tokens 1:1 when kanji blocks kana mapping")
    func wordTimedRomajiFromTokens() {
        let reference = WaveformTranscriptReference(startMs: 9_900, endMs: 12_200, japanese: Self.reference.japanese,
                                                    romaji: "kyou wa ii tenki desu-ne")
        let lane = WaveformTranscriptIntervalBuilder.build(
            wordSegments: [Self.segment], references: [reference],
            windowStartMs: 8_000, windowEndMs: 16_000, script: .romaji
        )
        #expect(lane.provenance == .wordTimed)
        #expect(lane.intervals.map(\.label) == ["kyou", "wa", "ii", "tenki", "desu-ne"])
    }

    @Test("Kana-only words romanize deterministically in ASCII Modified Hepburn")
    func kanaHepburn() {
        #expect(KanaHepburn.romanize(word: "は") == "wa")
        #expect(KanaHepburn.romanize(word: "を") == "o")
        #expect(KanaHepburn.romanize(word: "しんよう") == "shin'you")
        #expect(KanaHepburn.romanize(word: "まっちゃ") == "matcha")
        #expect(KanaHepburn.romanize(word: "きっぷ") == "kippu")
        #expect(KanaHepburn.romanize(word: "ちょっと") == "chotto")
        #expect(KanaHepburn.romanize(word: "じゅう") == "juu")
        #expect(KanaHepburn.romanize(word: "せんせい") == "sensei")
        #expect(KanaHepburn.romanize(word: "ふつう") == "futsuu")
        #expect(KanaHepburn.romanize(word: "コーヒー") == "koohii")
        #expect(KanaHepburn.romanize(word: "ファイル") == "fairu")
        #expect(KanaHepburn.romanize(word: "天気") == nil)
    }

    @Test("Romaji switches to kana mapping when every word is kana")
    func wordTimedRomajiFromKana() {
        let segment = CachedSTTSegment(startMs: 0, endMs: 1_200, language: "ja", text: "ちょっと まって", words: [
            STTWordTimestamp(word: "ちょっと", startMs: 0, endMs: 500),
            STTWordTimestamp(word: "まって", startMs: 600, endMs: 1_200),
        ])
        let lane = WaveformTranscriptIntervalBuilder.build(
            wordSegments: [segment], references: [], windowStartMs: 0, windowEndMs: 4_000, script: .romaji
        )
        #expect(lane.provenance == .wordTimed)
        #expect(lane.intervals.map(\.label) == ["chotto", "matte"])
    }

    @Test("Estimated fallback splits by character length across the cue")
    func estimatedProportional() {
        let lane = WaveformTranscriptIntervalBuilder.build(
            wordSegments: [], references: [Self.reference],
            windowStartMs: 8_000, windowEndMs: 16_000, script: .romaji
        )
        #expect(lane.provenance == .estimated)
        #expect(lane.intervals.map(\.label) == ["kyou", "wa", "ii", "tenki", "desu", "ne"])
        #expect(lane.intervals.first?.startMs == 9_900)
        #expect(lane.intervals.last?.endMs == 12_200)
        // 4 + 2 + 2 + 5 + 4 + 2 = 19 letters over 2 300 ms: "kyou" gets 4/19.
        #expect(lane.intervals[0].endMs == 9_900 + Int((2_300.0 * 4 / 19).rounded()))
        for (left, right) in zip(lane.intervals, lane.intervals.dropFirst()) {
            #expect(left.endMs == right.startMs)
        }
    }

    @Test("Japanese estimates use bunsetsu-friendly chunks")
    func japaneseChunks() {
        #expect(WaveformTranscriptIntervalBuilder.japaneseChunks("今日はいい天気ですね") == ["今日はいい", "天気ですね"])
        #expect(WaveformTranscriptIntervalBuilder.japaneseChunks("おはようございます、先輩") == ["おはよう", "ございます", "先輩"])
        #expect(WaveformTranscriptIntervalBuilder.japaneseChunks("テレビを見る") == ["テレビを", "見る"])
        let lane = WaveformTranscriptIntervalBuilder.build(
            wordSegments: [], references: [Self.reference], windowStartMs: 8_000, windowEndMs: 16_000, script: .japanese
        )
        #expect(lane.intervals.map(\.label) == ["今日はいい", "天気ですね"])
    }

    @Test("Word timing wins over an overlapping JP CC estimate")
    func wordTimedPriority() {
        let lane = WaveformTranscriptIntervalBuilder.build(
            wordSegments: [Self.segment],
            references: [Self.reference, WaveformTranscriptReference(startMs: 14_000, endMs: 15_000, japanese: "行くぞ", romaji: "iku zo")],
            windowStartMs: 8_000, windowEndMs: 16_000, script: .japanese
        )
        #expect(lane.provenance == .mixed)
        #expect(lane.intervals.filter { $0.provenance == .wordTimed }.count == 5)
        #expect(lane.intervals.filter { $0.provenance == .estimated }.map(\.label) == ["行くぞ"])
    }

    @Test("Segments without words fall back to estimates")
    func segmentWithoutWords() {
        let bare = CachedSTTSegment(startMs: 2_000, endMs: 3_000, language: "ja", text: "信じてくれ")
        let lane = WaveformTranscriptIntervalBuilder.build(
            wordSegments: [bare], references: [], windowStartMs: 0, windowEndMs: 8_000, script: .japanese
        )
        #expect(lane.provenance == .estimated)
        #expect(lane.intervals.first?.startMs == 2_000 && lane.intervals.last?.endMs == 3_000)
    }

    @Test("Empty references report a clean unavailable lane")
    func emptyReference() {
        let lane = WaveformTranscriptIntervalBuilder.build(
            wordSegments: [], references: [], windowStartMs: 0, windowEndMs: 8_000, script: .japanese
        )
        #expect(lane == .empty)
        #expect(lane.provenance.title == "No JP / Romaji reference")
        // A loaded reference outside the window is not "missing".
        let outside = WaveformTranscriptIntervalBuilder.build(
            wordSegments: [], references: [Self.reference], windowStartMs: 40_000, windowEndMs: 48_000, script: .japanese
        )
        #expect(outside.intervals.isEmpty && outside.hasReference && outside.provenance == .unavailable)
        // Japanese-only references have no Romaji to draw (kanji blocks kana mapping).
        let noRomaji = WaveformTranscriptIntervalBuilder.build(
            wordSegments: [],
            references: [WaveformTranscriptReference(startMs: 0, endMs: 1_000, japanese: "天気", romaji: "")],
            windowStartMs: 0, windowEndMs: 8_000, script: .romaji
        )
        #expect(noRomaji.intervals.isEmpty)
    }

    @Test("Overlapping sources are clipped so intervals never overlap")
    func overlapClipping() {
        let lane = WaveformTranscriptIntervalBuilder.build(
            wordSegments: [],
            references: [
                WaveformTranscriptReference(startMs: 0, endMs: 1_000, japanese: "", romaji: "a b"),
                WaveformTranscriptReference(startMs: 800, endMs: 1_600, japanese: "", romaji: "c"),
            ],
            windowStartMs: 0, windowEndMs: 4_000, script: .romaji
        )
        for (left, right) in zip(lane.intervals, lane.intervals.dropFirst()) {
            #expect(left.endMs <= right.startMs)
        }
        #expect(lane.intervals.last?.startMs == 1_000)
    }
}
