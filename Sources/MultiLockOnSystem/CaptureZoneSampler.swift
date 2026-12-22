import CoreGraphics
import Foundation
import MultiLockOnSystemKit
import os
import PsychoFrame
import Vision

enum CaptureZoneSamplerError: LocalizedError {
    case noReadableFrames

    var errorDescription: String? {
        "No readable video frames were found. Set the zones manually."
    }
}

/// Samples frames across a video off the main actor and reads text positions for `CaptureZoneAutoDetector`.
/// Each worker holds one decoded frame at a time and keeps only its text boxes.
nonisolated enum CaptureZoneSampler {
    /// Decodes one frame per time, in order, as the consumer asks for it. An error ends the stream and belongs
    /// to the first time without a frame.
    typealias FrameSource = @Sendable (_ times: [Double]) -> AsyncThrowingStream<CGImage, any Error>

    private static let workerCount = 4
    /// A worker gives up on its part of the video after this many unreadable frames in a row.
    private static let failureLimit = 5

    /// Seeks to each frame when samples are far apart, and decodes in one pass when they share keyframes.
    static func frames(from source: MediaSource, mode: CaptureZoneScanMode) -> FrameSource {
        switch mode {
        case .standard: seekingFrames(from: source)
        case .full: sequentialFrames(from: source)
        }
    }

    private static func seekingFrames(from source: MediaSource) -> FrameSource {
        { times in
            let next = OSAllocatedUnfairLock(initialState: times.makeIterator())
            return AsyncThrowingStream(unfolding: {
                guard let time = next.withLock({ $0.next() }) else { return nil }
                return try await BuiltInFrameDecoder.frame(from: source, atSeconds: time)
            })
        }
    }

    /// The workers share one packet index, and each stream owns its decoder.
    private static func sequentialFrames(from source: MediaSource) -> FrameSource {
        let extractor = FrameExtractor(configuration: FrameExtractorConfiguration(source: source))
        return { times in
            let requests = times.map { time in
                FrameExtractionRequest(target: .pts(RationalTime(
                    rawPTS: Int64((time * 1000).rounded()), timebase: Rational(1, 1_000)
                )))
            }
            let results = OSAllocatedUnfairLock(
                uncheckedState: extractor.streamBatch(requests).makeAsyncIterator()
            )
            return AsyncThrowingStream(unfolding: {
                // One consumer pulls this stream, so the iterator is never used twice at once.
                var iterator = results.withLockUnchecked { $0 }
                guard let result = try await iterator.next() else { return nil }
                guard let image = lumaImage(result.frame) else { throw CaptureZoneSamplerError.noReadableFrames }
                return image
            })
        }
    }

    /// `onProgress` can arrive out of order, because several workers report. A Vision failure on every device
    /// throws instead of counting as a frame without text.
    @concurrent
    static func detect(
        times: [Double],
        exclusionMasks: [MultiLockOnSystemKit.NormalizedRect],
        frames: @escaping FrameSource,
        onProgress: @escaping @Sendable (_ finished: Int, _ total: Int) async -> Void
    ) async throws -> CaptureZoneDetection {
        let finished = OSAllocatedUnfairLock(initialState: 0)
        let partSize = max(1, (times.count + workerCount - 1) / workerCount)
        let samples = try await withThrowingTaskGroup(of: [Sample].self) { group in
            for start in stride(from: 0, to: times.count, by: partSize) {
                let part = Array(times[start..<min(start + partSize, times.count)])
                group.addTask(executorPreference: MediaScanExecutor.shared) {
                    try await scan(part, frames: frames) {
                        await onProgress(finished.withLock { $0 += 1; return $0 }, times.count)
                    }
                }
            }
            return try await group.reduce(into: []) { $0 += $1 }.sorted { $0.time < $1.time }
        }
        try Task.checkCancellation()
        guard !samples.isEmpty else { throw CaptureZoneSamplerError.noReadableFrames }
        return CaptureZoneAutoDetector.detect(
            frames: samples.map(\.boxes), times: samples.map(\.time), exclusionMasks: exclusionMasks
        )
    }

    private struct Sample: Sendable {
        let time: Double
        let boxes: [NormalizedTextBox]
    }

    /// Reads one part of the video. After a damaged frame, a new stream continues with the next time.
    private static func scan(
        _ times: [Double], frames: FrameSource, onFrame: @Sendable () async -> Void
    ) async throws -> [Sample] {
        var samples: [Sample] = []
        var index = 0
        var failures = 0
        while index < times.count, failures < failureLimit {
            var stream = frames(Array(times[index...])).makeAsyncIterator()
            do {
                while index < times.count {
                    try Task.checkCancellation()
                    guard let frame = try await nextFrame(&stream) else { break }
                    try Task.checkCancellation()
                    if let boxes = try textBoxes(in: frame) { samples.append(Sample(time: times[index], boxes: boxes)) }
                    index += 1
                    failures = 0
                    await onFrame()
                }
                if index < times.count { throw UnreadableFrame() }
            } catch is UnreadableFrame {
                try Task.checkCancellation()
                index += 1
                failures += 1
                await onFrame()
            }
        }
        return samples
    }

    private struct UnreadableFrame: Error {}

    /// Separates decode errors, which skip a frame, from Vision errors, which end the scan.
    private static func nextFrame(
        _ stream: inout AsyncThrowingStream<CGImage, any Error>.AsyncIterator
    ) async throws -> CGImage? {
        do {
            return try await stream.next()
        } catch {
            throw UnreadableFrame()
        }
    }

    /// True for black, white and other flat frames.
    static func isBlank(_ image: CGImage) -> Bool {
        guard let sample = SourcePreFlightService.extractGrayscaleLuma(from: image, targetWidth: 64, targetHeight: 36),
              let low = sample.luma.min(), let high = sample.luma.max() else { return true }
        return high - low < 12
    }

    /// 8-bit gray image of the visible picture. Text detection needs no color, so chroma conversion is skipped.
    /// 4K frames keep every second pixel.
    static func lumaImage(_ frame: SoftwareVideoFrame) -> CGImage? {
        // Planar RGB has no luma plane. Green comes closest.
        let planeIndex = frame.chromaSubsampling == .rgb && frame.planes.count > 1 ? 1 : 0
        let plane = frame.planes[planeIndex]
        guard plane.bitDepth <= 16 else { return nil }
        let crop = frame.containerCropRect ?? VideoCropRect(x: 0, y: 0, width: plane.width, height: plane.height)
        guard crop.x >= 0, crop.y >= 0, crop.width > 0, crop.height > 0,
              crop.x + crop.width <= plane.width, crop.y + crop.height <= plane.height else { return nil }
        let step = max(1, crop.width / 1_920)
        let width = crop.width / step, height = crop.height / step
        guard width > 0, height > 0 else { return nil }
        let component = plane.components >= 3 ? 1 : 0
        let shift = plane.bitAlignment == .msb ? 8 : max(0, plane.validBitDepth - 8)
        var pixels = Data(count: width * height)
        pixels.withUnsafeMutableBytes { (output: UnsafeMutableRawBufferPointer) in
            for y in 0..<height {
                frame.withRow(plane: planeIndex, row: crop.y + y * step) { row in
                    let first = crop.x * plane.components + component, stride = step * plane.components
                    if plane.bitDepth == 8 {
                        for x in 0..<width { output[y * width + x] = row[first + x * stride] }
                    } else {
                        let words = row.bindMemory(to: UInt16.self)
                        for x in 0..<width {
                            output[y * width + x] = UInt8(truncatingIfNeeded: min(255, words[first + x * stride] >> shift))
                        }
                    }
                }
            }
        }
        guard let provider = CGDataProvider(data: pixels as CFData) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }

    /// `nil` for a blank frame. The pool frees each frame's buffers before the next one is decoded.
    private static func textBoxes(in image: CGImage) throws -> [NormalizedTextBox]? {
        try autoreleasepool {
            guard !isBlank(image) else { return nil }
            return try Stage1Runner.textObservations(in: image) { request in
                request.recognitionLevel = .fast
                request.usesLanguageCorrection = false
                request.minimumTextHeight = 0.02
                request.recognitionLanguages = ["en-US"]
            }
            .filter { !($0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty }
            .map { NormalizedTextBox.fromVisionBoundingBox($0.boundingBox) }
        }
    }
}
