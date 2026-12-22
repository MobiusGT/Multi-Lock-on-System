import CoreGraphics
import Darwin
import Foundation
import MultiLockOnSystemKit

/// Stage 1's timing pass. It decodes a Crop Zone once, from start to end, at the video's own frame rate.
///
/// Seeking to each cue is faster, but the first frame after a seek is not always the requested one, above all in
/// AVI files with sparse keyframes. Counting decoded frames from the start has no such error.
extension Stage1Runner {
    /// Gives every cue its exact first and last frame and joins cues that turn out to show one subtitle.
    nonisolated static func alignTiming(
        of cues: [ClusteredCue],
        request: Stage1RunRequest,
        zoneRect: MultiLockOnSystemKit.NormalizedRect,
        exclusionMasks: [MultiLockOnSystemKit.NormalizedRect],
        preferVideoToolbox: Bool,
        processBox: ActiveProcessBox,
        visionFailure: Stage1VisionFailure,
        progress: (_ fraction: Double, _ timedCues: Int) -> Void
    ) throws -> [ClusteredCue] {
        guard !cues.isEmpty else { return [] }
        for useVideoToolbox in preferVideoToolbox ? [true, false] : [false] {
            guard !Task.isCancelled else { return cues }
            if let aligned = try follow(
                cues, request: request, zoneRect: zoneRect, exclusionMasks: exclusionMasks, useVideoToolbox: useVideoToolbox,
                processBox: processBox, visionFailure: visionFailure, progress: progress
            ) { return aligned }
        }
        if Task.isCancelled { return cues }
        throw Stage1RunnerError.timingPassFailed
    }

    /// Returns nil when ffmpeg delivered no frames.
    private nonisolated static func follow(
        _ cues: [ClusteredCue],
        request: Stage1RunRequest,
        zoneRect: MultiLockOnSystemKit.NormalizedRect,
        exclusionMasks: [MultiLockOnSystemKit.NormalizedRect],
        useVideoToolbox: Bool,
        processBox: ActiveProcessBox,
        visionFailure: Stage1VisionFailure,
        progress: (_ fraction: Double, _ timedCues: Int) -> Void
    ) throws -> [ClusteredCue]? {
        let fps = FFmpegStage1Pipeline.timingFPS(for: request.frameRate)
        let size = FFmpegStage1Pipeline.lumaDimensions(
            for: zoneRect, codedWidth: request.codedWidth, codedHeight: request.codedHeight,
            sampleAspectRatio: request.sampleAspectRatio
        )
        var refiner = SubtitleTimingRefiner(
            cues: cues, fps: fps, similarityThreshold: request.engines.stage1SimilarityThreshold
        ) { cue, frame in
            shows(cue, in: frame, request: request, visionFailure: visionFailure)
        }

        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: request.ffmpegPath)
        process.arguments = FFmpegStage1Pipeline.lumaStreamArguments(
            videoPath: request.videoPath, zone: zoneRect, exclusionMasks: exclusionMasks,
            codedWidth: request.codedWidth, codedHeight: request.codedHeight,
            sampleAspectRatio: request.sampleAspectRatio, fps: fps, useVideoToolbox: useVideoToolbox
        )
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        processBox.register(process)
        let reader = pipe.fileHandleForReading
        defer {
            try? reader.close()
            ActiveProcessBox.terminateSafely(process)
            processBox.clearIfMatching(process)
        }

        let expectedFrames = max(1, request.durationSeconds * fps)
        var index = 0
        var lastReport = ContinuousClock.now
        progress(0, 0)
        while !refiner.isComplete, !Task.isCancelled, !visionFailure.hasFailed,
              let luma = nextFrame(size.width * size.height, from: reader.fileDescriptor) {
            refiner.consume(SubtitleLumaFrame(
                timestampMs: Int((Double(index) * 1_000 / fps).rounded()), width: size.width, height: size.height, luma: luma
            ))
            index += 1
            if ContinuousClock.now - lastReport >= .milliseconds(80) {
                lastReport = .now
                progress(min(1, Double(index) / expectedFrames), refiner.resolvedCount)
            }
        }
        try visionFailure.check()
        guard index > 0 else { return nil }
        return Task.isCancelled ? cues : refiner.finish()
    }

    /// Reads exactly one frame, or returns nil at the end of the stream.
    private nonisolated static func nextFrame(_ byteCount: Int, from descriptor: Int32) -> [UInt8]? {
        var filled = 0
        let bytes = [UInt8](unsafeUninitializedCapacity: byteCount) { buffer, initializedCount in
            while filled < byteCount, let base = buffer.baseAddress {
                let count = read(descriptor, base + filled, byteCount - filled)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { break }
                filled += count
            }
            initializedCount = filled
        }
        return filled == byteCount ? bytes : nil
    }

    /// Looks for a cue whose strokes cannot be followed, such as moving text.
    private nonisolated static func shows(
        _ cue: ClusteredCue, in frame: SubtitleLumaFrame, request: Stage1RunRequest, visionFailure: Stage1VisionFailure
    ) -> Bool {
        if request.engines.stage1Engine == .frameDelta {
            return frame.luma.count { $0 > 180 } * 1_000 >= frame.luma.count * 12
        }
        return autoreleasepool {
            guard let provider = CGDataProvider(data: Data(frame.luma) as CFData),
                  let image = CGImage(
                      width: frame.width, height: frame.height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: frame.width,
                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                      provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
                  ),
                  let reading = visionFailure.capture({
                      try recognizeText(in: image, sourceLanguage: request.preset.sourceLanguage)
                  }) else { return false }
            let threshold = max(0.55, request.engines.stage1SimilarityThreshold - 0.2)
            return CueClusterer.textSimilarity(reading.text, cue.representativeText) >= threshold
        }
    }
}
