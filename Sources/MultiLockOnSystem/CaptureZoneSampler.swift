import CoreGraphics
import Foundation
import MultiLockOnSystemKit
import PsychoFrame
import Vision

enum CaptureZoneSamplerError: LocalizedError {
    case noReadableFrames

    var errorDescription: String? {
        "No readable video frames were found. Set the zones manually."
    }
}

/// Samples frames across a video off the main actor and reads text positions for `CaptureZoneAutoDetector`.
nonisolated enum CaptureZoneSampler {
    typealias FrameSource = @Sendable (_ seconds: Double) async throws -> CGImage

    static let sampleCount = 10
    /// Second try for a black or blank frame, such as a fade.
    private static let blankRetryOffset = 3.0

    static func frames(from source: MediaSource) -> FrameSource {
        { seconds in
            let time = RationalTime(rawPTS: Int64((seconds * 1000).rounded()), timebase: Rational(1, 1_000))
            return try await PsychoFrameTools.captureFrame(from: source, at: time)
        }
    }

    /// Evenly spaced times from 10% to 90% of the video, which avoids most logos and credits.
    static func sampleTimes(duration: Double) -> [Double] {
        (0..<sampleCount).map { duration * (0.1 + 0.8 * Double($0) / Double(sampleCount - 1)) }
    }

    /// A Vision failure on every device throws instead of counting as a frame without text.
    @concurrent
    static func detect(
        duration: Double,
        exclusionMasks: [MultiLockOnSystemKit.NormalizedRect],
        capture: FrameSource,
        onProgress: @Sendable (_ finished: Int, _ total: Int) async -> Void
    ) async throws -> CaptureZoneDetection {
        let times = sampleTimes(duration: max(0, duration))
        var samples: [[NormalizedTextBox]] = []
        for (index, time) in times.enumerated() {
            try Task.checkCancellation()
            await onProgress(index, times.count)
            if let frame = try await visibleFrame(at: time, duration: duration, capture: capture) {
                samples.append(try textBoxes(in: frame))
            }
        }
        try Task.checkCancellation()
        guard !samples.isEmpty else { throw CaptureZoneSamplerError.noReadableFrames }
        return CaptureZoneAutoDetector.detect(frames: samples, exclusionMasks: exclusionMasks)
    }

    private static func visibleFrame(at time: Double, duration: Double, capture: FrameSource) async throws -> CGImage? {
        for candidate in [time, min(time + blankRetryOffset, duration * 0.95)] {
            try Task.checkCancellation()
            // One damaged frame should not end the run.
            if let frame = try? await capture(candidate), !isBlank(frame) { return frame }
        }
        return nil
    }

    /// True for black, white and other flat frames.
    static func isBlank(_ image: CGImage) -> Bool {
        guard let sample = SourcePreFlightService.extractGrayscaleLuma(from: image, targetWidth: 64, targetHeight: 36),
              let low = sample.luma.min(), let high = sample.luma.max() else { return true }
        return high - low < 12
    }

    private static func textBoxes(in image: CGImage) throws -> [NormalizedTextBox] {
        try autoreleasepool {
            try Stage1Runner.textObservations(in: image) { request in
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
