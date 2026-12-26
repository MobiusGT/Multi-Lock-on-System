import Accelerate
import Foundation

// MARK: - 12-6b Display Modes

/// How much of the Sub Compare waveform strip is shown. `.compact` is the S-041 strip every other caller keeps.
public enum AudioWaveformDisplayMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case compact
    case detailed
    case superDetailed

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .compact: "Compact"
        case .detailed: "Detailed"
        case .superDetailed: "Super Detailed"
        }
    }

    /// Detailed and Super Detailed share the zoomable Peak + RMS / spectrogram canvas.
    public var isExpanded: Bool { self != .compact }

    /// Only Super Detailed adds the Japanese / Romaji marked-interval lane.
    public var showsIntervalLane: Bool { self == .superDetailed }
}

/// Visual renderer for the expanded canvas. Both read the same zoomed PCM cache.
public enum AudioWaveformRendererStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case waveform
    case spectrogram

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .waveform: "Waveform"
        case .spectrogram: "Spectrum"
        }
    }
}

/// Script drawn in the Super Detailed interval lane.
public enum WaveformIntervalScript: String, CaseIterable, Codable, Identifiable, Sendable {
    case japanese
    case romaji

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .japanese: "Japanese"
        case .romaji: "Romaji"
        }
    }
}

// MARK: - Visual Signal Boost (display only)

/// Visual amplitude multiplier. It scales pixels only and never touches playback gain.
public enum WaveformVisualBoost {
    public static let range: ClosedRange<Double> = 1.0...4.0
    public static let defaultValue: Double = 1.0

    public static func clamp(_ boost: Double) -> Double {
        guard boost.isFinite else { return defaultValue }
        return min(max(boost, range.lowerBound), range.upperBound)
    }

    /// `min(1, amplitude × boost)` with negative or non-finite input treated as silence.
    public static func apply(_ amplitude: Float, boost: Double) -> Float {
        guard amplitude.isFinite, amplitude > 0 else { return 0 }
        return min(1, amplitude * Float(clamp(boost)))
    }

    /// Spectrogram display gain: lifts every non-floor intensity by `20·log10(boost)` dB of the
    /// `dynamicRangeDB` scale. Pure silence stays on the floor so boosting never paints noise.
    public static func spectrogramIntensity(_ intensity: Float, boost: Double, dynamicRangeDB: Float) -> Float {
        guard intensity.isFinite, intensity > 0, dynamicRangeDB > 0 else { return 0 }
        let liftDB = Float(20 * log10(clamp(boost)))
        return min(1, intensity + liftDB / dynamicRangeDB)
    }
}

// MARK: - Zoom & Pan Viewport

/// The visible `[startMs, endMs)` span of the expanded canvas on the normalized 0-based video timeline.
public struct WaveformViewport: Equatable, Hashable, Sendable {
    public var startMs: Int
    public var spanMs: Int

    public init(startMs: Int, spanMs: Int) {
        self.startMs = startMs
        self.spanMs = max(1, spanMs)
    }

    public var endMs: Int { startMs + spanMs }
    public var centerMs: Int { startMs + spanMs / 2 }

    public func contains(_ ms: Int) -> Bool { ms >= startMs && ms <= endMs }

    /// Unclamped x for `ms` across `width` points (callers clip to the canvas).
    public func x(forMs ms: Int, width: Double) -> Double {
        Double(ms - startMs) / Double(spanMs) * width
    }

    /// Timestamp under `x`, clamped to the viewport.
    public func ms(forX x: Double, width: Double) -> Int {
        guard width > 0, x.isFinite else { return startMs }
        let frac = min(max(0, x / width), 1)
        return startMs + Int((frac * Double(spanMs)).rounded())
    }
}

public extension AudioWaveformWindow {
    /// Project the padded peak buffer onto the same time axis as the spectrogram.
    func displaying(_ viewport: WaveformViewport) -> AudioWaveformWindow {
        let count = min(640, max(1, peaks.count))
        let step = Double(viewport.spanMs) / Double(count)
        let rate = Double(peaks.count) / Double(max(1, durationMs))
        let offset = Double(viewport.startMs - windowStartMs)
        let bars = (0..<count).map { i -> Float in
            let start = Int(floor((offset + Double(i) * step) * rate))
            let end = Int(ceil((offset + Double(i + 1) * step) * rate))
            guard end > 0, start < peaks.count else { return 0 }
            return peaks[max(0, start)..<min(peaks.count, end)].max() ?? 0
        }
        return AudioWaveformWindow(windowStartMs: viewport.startMs, windowEndMs: viewport.endMs,
                                   peaks: bars, bucketDurationMs: step, sourceKind: sourceKind)
    }
}

/// Shared zoom and pan rules for the strip and spectrogram.
public enum WaveformZoom {
    /// Precision zoom (~1.5 s visible).
    public static let minSpanMs = 1_500
    /// Wide overview (~12 s visible).
    public static let maxSpanMs = 12_000
    public static let defaultSpanMs = 8_000
    /// One `−` / `+` press.
    public static let stepFactor = 1.5

    public static func clampSpan(_ spanMs: Int) -> Int {
        min(max(spanMs, minSpanMs), maxSpanMs)
    }

    /// Clamps span to `1.5…12 s` and the start into `[0, duration − span]` when the duration is known.
    public static func clamp(_ viewport: WaveformViewport, mediaDurationMs: Int?) -> WaveformViewport {
        let span = clampSpan(viewport.spanMs)
        var start = max(0, viewport.startMs)
        if let duration = mediaDurationMs, duration > 0 {
            start = min(start, max(0, duration - span))
        }
        return WaveformViewport(startMs: start, spanMs: span)
    }

    public static func centered(on ms: Int, spanMs: Int, mediaDurationMs: Int?) -> WaveformViewport {
        let span = clampSpan(spanMs)
        return clamp(WaveformViewport(startMs: ms - span / 2, spanMs: span), mediaDurationMs: mediaDurationMs)
    }

    /// Re-spans around `anchorMs`, keeping it at the same fraction of the width (pointer or cue anchoring).
    /// An anchor outside the viewport (the cue was panned away) is centered instead.
    public static func zoom(
        _ viewport: WaveformViewport,
        toSpanMs newSpan: Int,
        anchorMs: Int,
        mediaDurationMs: Int?
    ) -> WaveformViewport {
        let span = clampSpan(newSpan)
        let frac = viewport.contains(anchorMs) ? Double(anchorMs - viewport.startMs) / Double(viewport.spanMs) : 0.5
        let start = anchorMs - Int((frac * Double(span)).rounded())
        return clamp(WaveformViewport(startMs: start, spanMs: span), mediaDurationMs: mediaDurationMs)
    }

    public static func pan(_ viewport: WaveformViewport, byMs delta: Int, mediaDurationMs: Int?) -> WaveformViewport {
        clamp(WaveformViewport(startMs: viewport.startMs + delta, spanMs: viewport.spanMs), mediaDurationMs: mediaDurationMs)
    }

    /// One button step: in divides the span by ``stepFactor``, out multiplies it.
    public static func steppedSpan(from spanMs: Int, zoomIn: Bool) -> Int {
        let raw = zoomIn ? Double(spanMs) / stepFactor : Double(spanMs) * stepFactor
        return clampSpan(Int(raw.rounded()))
    }

    /// Exponential slider position: `0` is the widest (12 s) view, `1` the tightest (1.5 s).
    public static func sliderValue(forSpanMs spanMs: Int) -> Double {
        let ratio = Double(maxSpanMs) / Double(clampSpan(spanMs))
        return log(ratio) / log(Double(maxSpanMs) / Double(minSpanMs))
    }

    public static func spanMs(forSliderValue value: Double) -> Int {
        let t = value.isFinite ? min(max(value, 0), 1) : 0
        let span = Double(maxSpanMs) * pow(Double(minSpanMs) / Double(maxSpanMs), t)
        return clampSpan(Int(span.rounded()))
    }

    /// Button and slider zoom anchor: the live playhead while it is visible, else the active cue center.
    public static func controlAnchor(
        cueStartMs: Int,
        cueEndMs: Int,
        playheadMs: Int?,
        viewport: WaveformViewport
    ) -> Int {
        if let playheadMs, viewport.contains(playheadMs) { return playheadMs }
        return cueStartMs + max(0, cueEndMs - cueStartMs) / 2
    }

    /// True once the reviewer panned or zoomed the active cue out of comfortable view.
    /// A cue shorter than the span must be fully visible; a longer one must keep its center visible.
    public static func needsRecenter(_ viewport: WaveformViewport, cueStartMs: Int, cueEndMs: Int) -> Bool {
        let end = max(cueStartMs, cueEndMs)
        if end - cueStartMs <= viewport.spanMs {
            return cueStartMs < viewport.startMs || end > viewport.endMs
        }
        return !viewport.contains(cueStartMs + (end - cueStartMs) / 2)
    }

    /// The padded PCM range fetched for a viewport (`padFactor ×` the visible span, centered).
    public static func paddedCacheRange(
        for viewport: WaveformViewport,
        padFactor: Double = 2.0,
        mediaDurationMs: Int?
    ) -> (startMs: Int, endMs: Int) {
        let factor = min(max(padFactor, 1), 4)
        let total = Int((Double(viewport.spanMs) * factor).rounded())
        let extra = max(0, total - viewport.spanMs) / 2
        var start = max(0, viewport.startMs - extra)
        var end = viewport.endMs + extra
        if let duration = mediaDurationMs, duration > 0 {
            if end > duration {
                start = max(0, start - (end - duration))
                end = duration
            }
            end = max(end, min(duration, start + 1))
        }
        return (start, max(start + 1, end))
    }
}

// MARK: - Time Ruler & Readout

public enum WaveformTimeFormat {
    /// `MM:SS.cc` (or `H:MM:SS.cc` past an hour) for the hover readout.
    public static func clock(_ ms: Int) -> String {
        let safe = max(0, ms)
        let centis = (safe % 1_000) / 10
        let totalSeconds = safe / 1_000
        let seconds = totalSeconds % 60
        let minutes = (totalSeconds / 60) % 60
        let hours = totalSeconds / 3_600
        if hours > 0 {
            return String(format: "%d:%02d:%02d.%02d", hours, minutes, seconds, centis)
        }
        return String(format: "%02d:%02d.%02d", minutes, seconds, centis)
    }

    /// Ruler label: whole seconds read `MM:SS`, half seconds keep their centiseconds.
    public static func rulerLabel(_ ms: Int) -> String {
        let full = clock(ms)
        guard ms % 1_000 == 0, let dot = full.lastIndex(of: ".") else { return full }
        return String(full[..<dot])
    }
}

public struct WaveformRulerTick: Equatable, Sendable {
    public var ms: Int
    public var isMajor: Bool
    public var label: String?

    public init(ms: Int, isMajor: Bool, label: String?) {
        self.ms = ms
        self.isMajor = isMajor
        self.label = label
    }
}

public enum WaveformRuler {
    /// Major and minor step for a visible span: `0.5 s` majors with `0.1 s` minors when zoomed in
    /// (≤ 3 s), `1 s` majors with `0.25 s` minors at mid zoom (≤ 6 s), and `1 s` / `0.5 s` when wide.
    public static func steps(forSpanMs spanMs: Int) -> (majorMs: Int, minorMs: Int) {
        if spanMs <= 3_000 { return (500, 100) }
        if spanMs <= 6_000 { return (1_000, 250) }
        return (1_000, 500)
    }

    /// Ticks inside the viewport. Labels skip majors so neighbours stay `minLabelSpacing` apart.
    public static func ticks(
        for viewport: WaveformViewport,
        width: Double,
        minLabelSpacing: Double = 56
    ) -> [WaveformRulerTick] {
        guard width > 0 else { return [] }
        let (major, minor) = steps(forSpanMs: viewport.spanMs)
        let majorPx = Double(major) / Double(viewport.spanMs) * width
        let labelEvery = max(1, Int((minLabelSpacing / max(1, majorPx)).rounded(.up)))
        var ticks: [WaveformRulerTick] = []
        var ms = (max(0, viewport.startMs) + minor - 1) / minor * minor
        while ms <= viewport.endMs {
            let isMajor = ms % major == 0
            let label = isMajor && (ms / major) % labelEvery == 0 ? WaveformTimeFormat.rulerLabel(ms) : nil
            ticks.append(WaveformRulerTick(ms: ms, isMajor: isMajor, label: label))
            ms += minor
        }
        return ticks
    }
}

// MARK: - Interval Label Fitting

/// Estimates label widths so the interval lane never draws overlapping text.
public enum WaveformLabelFitter {
    public static let ellipsis = "…"

    /// CJK, kana and full-width glyphs count as one em; everything else as 0.6 em.
    public static func estimatedWidth(_ text: String, fontSize: Double) -> Double {
        text.unicodeScalars.reduce(0) { total, scalar in
            total + (isWide(scalar) ? 1.0 : 0.6) * fontSize
        }
    }

    /// The full label when it fits, else the longest prefix + `…` that fits, else `nil` (hide it).
    public static func fit(_ text: String, availableWidth: Double, fontSize: Double) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, availableWidth > 0 else { return nil }
        if estimatedWidth(trimmed, fontSize: fontSize) <= availableWidth { return trimmed }
        let budget = availableWidth - estimatedWidth(ellipsis, fontSize: fontSize)
        var prefix = ""
        var used = 0.0
        for character in trimmed {
            let width = estimatedWidth(String(character), fontSize: fontSize)
            if used + width > budget { break }
            prefix.append(character)
            used += width
        }
        let cleaned = prefix.trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? nil : cleaned + ellipsis
    }

    static func isWide(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x1100...0x115F, 0x2E80...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE4F,
             0xFF00...0xFF60, 0xFFE0...0xFFE6, 0x20000...0x3FFFD:
            true
        default:
            false
        }
    }
}

// MARK: - Two-Tone Peak + RMS Detail Window

/// One drawn column: outer `peak = max|s|` and inner `rms = sqrt(mean(s²))`, both `0...1`.
public struct WaveformLevelBucket: Equatable, Sendable {
    public var peak: Float
    public var rms: Float

    public init(peak: Float, rms: Float) {
        self.peak = peak
        self.rms = rms
    }
}

/// High-density (`~4 ms` per bucket) Peak + RMS cache for a padded window, plus the mono PCM the
/// spectrogram reads. A final class so SwiftUI compares it by identity instead of by array contents.
public final class AudioWaveformDetailWindow: Identifiable, Equatable, Sendable {
    public static let defaultBucketDurationMs: Double = 4

    public let id = UUID()
    public let startMs: Int
    public let endMs: Int
    public let bucketDurationMs: Double
    public let peaks: [Float]
    /// Empty when the source only had peaks (coarse PsychoFrame fallback).
    public let rms: [Float]
    /// Mono PCM in `-1...1`; empty when the source had no samples.
    public let samples: [Float]
    public let sampleRate: Int
    public let sourceKind: AudioWaveformSourceKind
    public let mediaIdentity: String

    public init(
        startMs: Int,
        endMs: Int,
        bucketDurationMs: Double,
        peaks: [Float],
        rms: [Float],
        samples: [Float] = [],
        sampleRate: Int = 0,
        sourceKind: AudioWaveformSourceKind,
        mediaIdentity: String
    ) {
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs + 1, endMs)
        self.bucketDurationMs = max(0.5, bucketDurationMs)
        self.peaks = peaks
        self.rms = rms.count == peaks.count ? rms : []
        self.samples = samples
        self.sampleRate = max(0, sampleRate)
        self.sourceKind = sourceKind
        self.mediaIdentity = mediaIdentity
    }

    public static func == (lhs: AudioWaveformDetailWindow, rhs: AudioWaveformDetailWindow) -> Bool {
        lhs.id == rhs.id
    }

    public var hasRMS: Bool { !rms.isEmpty }
    public var hasPCM: Bool { !samples.isEmpty && sampleRate > 0 }

    public func covers(_ viewport: WaveformViewport) -> Bool {
        viewport.startMs >= startMs && viewport.endMs <= endMs
    }

    /// Downsamples in memory to `count` columns across `[viewStartMs, viewEndMs)` (zero respawn on zoom/pan).
    /// Peak takes the column max; RMS is the energy-preserving `sqrt(mean(rms²))` of covered buckets.
    public func columns(viewStartMs: Int, viewEndMs: Int, count: Int) -> [WaveformLevelBucket] {
        let columnCount = max(1, count)
        guard !peaks.isEmpty, viewEndMs > viewStartMs else {
            return Array(repeating: WaveformLevelBucket(peak: 0, rms: 0), count: columnCount)
        }
        let span = Double(viewEndMs - viewStartMs)
        var out = [WaveformLevelBucket](repeating: WaveformLevelBucket(peak: 0, rms: 0), count: columnCount)
        let total = peaks.count
        for column in 0..<columnCount {
            let t0 = Double(viewStartMs) + Double(column) / Double(columnCount) * span - Double(startMs)
            let t1 = Double(viewStartMs) + Double(column + 1) / Double(columnCount) * span - Double(startMs)
            guard t1 > 0, t0 < Double(total) * bucketDurationMs else { continue }
            let b0 = max(0, Int((t0 / bucketDurationMs).rounded(.down)))
            let b1 = min(total, max(b0 + 1, Int((t1 / bucketDurationMs).rounded(.up))))
            guard b0 < b1 else { continue }
            var peak: Float = 0
            var energy: Float = 0
            for index in b0..<b1 {
                peak = max(peak, peaks[index])
                if hasRMS { energy += rms[index] * rms[index] }
            }
            let level = hasRMS ? (energy / Float(b1 - b0)).squareRoot() : 0
            out[column] = WaveformLevelBucket(peak: min(1, peak), rms: min(1, min(level, peak)))
        }
        return out
    }

    /// Builds buckets with `vDSP` max-magnitude and RMS. The whole padded window shares one gentle
    /// quiet-dialogue gain (same rule as the compact strip) so zoom and pan inside it never rescale.
    public static func make(
        samples: [Float],
        sampleRate: Int,
        startMs: Int,
        endMs: Int,
        bucketDurationMs: Double = defaultBucketDurationMs,
        sourceKind: AudioWaveformSourceKind,
        mediaIdentity: String
    ) -> AudioWaveformDetailWindow {
        let bucketMs = max(0.5, bucketDurationMs)
        let span = max(1, endMs - startMs)
        let bucketCount = max(1, Int((Double(span) / bucketMs).rounded(.up)))
        var peaks = [Float](repeating: 0, count: bucketCount)
        var rms = [Float](repeating: 0, count: bucketCount)
        let samplesPerBucket = Double(max(1, sampleRate)) * bucketMs / 1000
        samples.withUnsafeBufferPointer { buffer in
            for bucket in 0..<bucketCount {
                let s0 = Int((Double(bucket) * samplesPerBucket).rounded(.down))
                let s1 = min(buffer.count, Int((Double(bucket + 1) * samplesPerBucket).rounded(.down)))
                guard s0 < s1 else { continue }
                let slice = UnsafeBufferPointer(rebasing: buffer[s0..<s1])
                peaks[bucket] = min(1, vDSP.maximumMagnitude(slice))
                rms[bucket] = min(1, vDSP.rootMeanSquare(slice))
            }
        }
        let globalMax = peaks.max() ?? 0
        if globalMax > 0.025, globalMax < 0.85 {
            let gain = min(4, 0.92 / globalMax)
            vDSP.multiply(gain, peaks, result: &peaks)
            vDSP.multiply(gain, rms, result: &rms)
            vDSP.clip(peaks, to: 0...1, result: &peaks)
            vDSP.clip(rms, to: 0...1, result: &rms)
        }
        return AudioWaveformDetailWindow(
            startMs: startMs, endMs: startMs + span, bucketDurationMs: bucketMs, peaks: peaks, rms: rms,
            samples: samples, sampleRate: sampleRate, sourceKind: sourceKind, mediaIdentity: mediaIdentity
        )
    }

    /// Deterministic speech-like PCM (syllable bursts over a voiced carrier with a sibilant band),
    /// continuous in absolute time, for snapshot and self-test stores that never read real media.
    public static func syntheticPreview(startMs: Int, endMs: Int, sampleRate: Int = 16_000) -> AudioWaveformDetailWindow {
        let start = max(0, startMs)
        let span = max(1, endMs - start)
        let count = span * sampleRate / 1000
        let rate = Double(sampleRate)
        let samples = (0..<count).map { index -> Float in
            let t = Double(start) / 1000 + Double(index) / rate
            let phrase = abs(sin(2 * .pi * 0.21 * t)) > 0.35 ? 1.0 : 0.08
            let syllable = 0.55 * abs(sin(2 * .pi * 3.1 * t)) * phrase + 0.02
            let carrier = sin(2 * .pi * 220 * t) + 0.4 * sin(2 * .pi * 660 * t) + 0.15 * sin(2 * .pi * 2_400 * t)
            return Float(syllable * carrier / 1.55)
        }
        return make(samples: samples, sampleRate: sampleRate, startMs: start, endMs: start + span,
                    sourceKind: .synthetic, mediaIdentity: "synthetic")
    }

    /// Peak-only fallback from an already sliced compact window (no PCM, no RMS).
    public convenience init(compact window: AudioWaveformWindow, mediaIdentity: String) {
        self.init(
            startMs: window.windowStartMs, endMs: window.windowEndMs,
            bucketDurationMs: Double(window.durationMs) / Double(max(1, window.peaks.count)),
            peaks: window.peaks, rms: [], sourceKind: window.sourceKind, mediaIdentity: mediaIdentity
        )
    }
}

// MARK: - Zero-Stall PCM Window Cache

/// Where the expanded canvas reads PCM from. `identity` keys every cache entry.
public struct AudioPCMSource: Hashable, Sendable {
    public var cachedWavURL: URL?
    public var videoURL: URL?
    public var audioTrackIndex: Int
    public var ffmpegPath: String?

    public init(cachedWavURL: URL?, videoURL: URL?, audioTrackIndex: Int, ffmpegPath: String?) {
        self.cachedWavURL = cachedWavURL
        self.videoURL = videoURL
        self.audioTrackIndex = max(0, audioTrackIndex)
        self.ffmpegPath = ffmpegPath
    }

    /// The Stage 1.5 WAV only holds the first audio track, so another track always reads from video.
    public var prefersCachedWAV: Bool {
        cachedWavURL != nil && (videoURL == nil || audioTrackIndex == 0)
    }

    public var identity: String {
        if prefersCachedWAV, let wav = cachedWavURL { return "wav:\(wav.path)" }
        if let video = videoURL { return "vid:\(video.path)#\(audioTrackIndex)" }
        return "none"
    }

    /// Mono samples between two times, from the WAV when there is one and from the video otherwise.
    public func samples(startMs: Int, endMs: Int, sampleRate: Int) async throws -> [Float] {
        if prefersCachedWAV, let wav = cachedWavURL {
            let read = try AudioWaveformExtractor.readCachedWAVSamples(wavURL: wav, windowStartMs: startMs, windowEndMs: endMs)
            return read.sampleRate == sampleRate
                ? read.samples : AudioWaveformExtractor.resampleLinear(read.samples, from: read.sampleRate, to: sampleRate)
        }
        guard let videoURL else { throw AudioWaveformExtractionError.missingMedia }
        guard let ffmpegPath else { throw AudioWaveformExtractionError.missingFFmpeg }
        return try await AudioWaveformExtractor.extractPCMViaFFmpeg(
            ffmpegPath: ffmpegPath, mediaURL: videoURL, audioTrackIndex: audioTrackIndex,
            windowStartMs: startMs, windowEndMs: endMs, sampleRate: sampleRate
        )
    }
}

/// Bounded LRU of padded Peak + RMS windows and their spectrograms. Zoom and pan inside a cached
/// window never re-read audio; only leaving it fetches a new padded (`2×` span) window.
public actor AudioPCMWindowCache {
    public static let sampleRate = 16_000

    private let capacity: Int
    private var windows: [AudioWaveformDetailWindow] = []
    private var spectrograms: [(windowID: UUID, frame: SpectrogramFrame)] = []

    public init(capacity: Int = 6) {
        self.capacity = max(2, capacity)
    }

    public func cachedWindow(covering viewport: WaveformViewport, identity: String) -> AudioWaveformDetailWindow? {
        guard let index = windows.lastIndex(where: { $0.mediaIdentity == identity && $0.covers(viewport) }) else {
            return nil
        }
        let hit = windows.remove(at: index)
        windows.append(hit)
        return hit
    }

    public func insert(_ window: AudioWaveformDetailWindow) {
        windows.append(window)
        while windows.count > capacity { windows.removeFirst() }
    }

    /// Returns a cached window covering `viewport`, or reads a padded one (WAV byte seek first, then ffmpeg).
    public func window(
        for viewport: WaveformViewport,
        source: AudioPCMSource,
        mediaDurationMs: Int?,
        padFactor: Double = 2.0
    ) async throws -> AudioWaveformDetailWindow {
        try Task.checkCancellation()
        let identity = source.identity
        if let hit = cachedWindow(covering: viewport, identity: identity) { return hit }
        let range = WaveformZoom.paddedCacheRange(for: viewport, padFactor: padFactor, mediaDurationMs: mediaDurationMs)
        let samples = try await source.samples(startMs: range.startMs, endMs: range.endMs, sampleRate: Self.sampleRate)
        let kind: AudioWaveformSourceKind = source.prefersCachedWAV ? .cachedWAV : .ffmpegSlice
        try Task.checkCancellation()
        let window = AudioWaveformDetailWindow.make(
            samples: samples, sampleRate: Self.sampleRate, startMs: range.startMs, endMs: range.endMs,
            sourceKind: kind, mediaIdentity: identity
        )
        insert(window)
        return window
    }

    /// The window's `vDSP` spectrogram, computed once and kept while the window stays cached.
    public func spectrogram(for window: AudioWaveformDetailWindow) throws -> SpectrogramFrame {
        if let hit = spectrograms.first(where: { $0.windowID == window.id }) { return hit.frame }
        let frame = try AudioSpectrogram.compute(
            samples: window.samples, sampleRate: window.sampleRate, startMs: window.startMs
        )
        spectrograms.append((window.id, frame))
        while spectrograms.count > max(2, capacity / 2) { spectrograms.removeFirst() }
        return frame
    }

    public func clear() {
        windows.removeAll()
        spectrograms.removeAll()
    }
}
