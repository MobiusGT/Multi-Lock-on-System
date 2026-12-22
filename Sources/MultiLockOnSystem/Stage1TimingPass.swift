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
        progress: @escaping (_ fraction: Double, _ timedCues: Int) -> Void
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
        progress: @escaping (_ fraction: Double, _ timedCues: Int) -> Void
    ) throws -> [ClusteredCue]? {
        let fps = FFmpegStage1Pipeline.timingFPS(for: request.frameRate)
        let size = FFmpegStage1Pipeline.lumaDimensions(
            for: zoneRect, codedWidth: request.codedWidth, codedHeight: request.codedHeight,
            sampleAspectRatio: request.sampleAspectRatio
        )
        let expectedFrames = max(1, request.durationSeconds * fps)
        var frameCount = 0, timedCues = 0
        var lastReport = ContinuousClock.now
        func report() {
            guard ContinuousClock.now - lastReport >= .milliseconds(80) else { return }
            lastReport = .now
            progress(min(1, Double(frameCount) / expectedFrames), timedCues)
        }
        // Many cues can wait for the same frame, so the refiner reports after each cue and reading, not only between frames.
        var refiner = SubtitleTimingRefiner(
            cues: cues, fps: fps, similarityThreshold: request.engines.stage1SimilarityThreshold,
            onResolve: { timedCues = $0; report() }
        ) { cue, frame in
            defer { report() }
            return shows(cue, in: frame, request: request, visionFailure: visionFailure)
        }
        progress(0, 0)
        try streamLuma(
            zoneRect, size: size, fps: fps, request: request, exclusionMasks: exclusionMasks,
            useVideoToolbox: useVideoToolbox, processBox: processBox
        ) { _, frame in
            refiner.consume(frame)
            frameCount += 1
            report()
            return !refiner.isComplete && !visionFailure.hasFailed
        }
        try visionFailure.check()
        guard frameCount > 0 else { return nil }
        return Task.isCancelled ? cues : refiner.finish()
    }

    /// Gives every sign its exact first and last frame. The video is decoded once for all of them, and ffmpeg sends
    /// only the frames around each sign.
    nonisolated static func alignTiming(
        of signs: [DynamicSign], stepMs: Int, request: Stage1RunRequest,
        exclusionMasks: [MultiLockOnSystemKit.NormalizedRect], preferVideoToolbox: Bool,
        processBox: ActiveProcessBox, visionFailure: Stage1VisionFailure,
        progress: @escaping (_ fraction: Double) -> Void
    ) throws -> [DynamicSign] {
        guard !signs.isEmpty else { return [] }
        let fps = FFmpegStage1Pipeline.timingFPS(for: request.frameRate)
        let fullFrame = MultiLockOnSystemKit.NormalizedRect(x: 0, y: 0, width: 1, height: 1)
        let size = FFmpegStage1Pipeline.lumaDimensions(
            for: fullFrame, codedWidth: request.codedWidth, codedHeight: request.codedHeight,
            sampleAspectRatio: request.sampleAspectRatio
        )
        // The refiner looks this far beyond the samples that showed the text.
        let windows = signs.map { sign -> ClosedRange<Int> in
            let first = Double(sign.startMs - 3_100) / 1_000 * fps, last = Double(sign.endMs + 3_100) / 1_000 * fps
            return max(0, Int(first))...max(0, Int(last.rounded(.up)))
        }
        let selected = windows.sorted { $0.lowerBound < $1.lowerBound }.reduce(into: [ClosedRange<Int>]()) { merged, next in
            if let last = merged.last, next.lowerBound <= last.upperBound + 1 {
                merged[merged.count - 1] = last.lowerBound...max(last.upperBound, next.upperBound)
            } else {
                merged.append(next)
            }
        }
        let expectedFrames = selected.reduce(0) { $0 + $1.count }

        for useVideoToolbox in preferVideoToolbox ? [true, false] : [false] where !Task.isCancelled {
            var refiners = signs.map { sign in
                SubtitleTimingRefiner(
                    cues: [sign.clusteredCue(stepMs: stepMs)], fps: fps, onResolve: { _ in Stage1Pulse.current?.beat() }
                ) { cue, frame in
                    defer { Stage1Pulse.current?.beat() }
                    return shows(cue, in: frame, request: request, visionFailure: visionFailure)
                }
            }
            var frameCount = 0
            try streamLuma(
                fullFrame, size: size, fps: fps, frames: selected, request: request, exclusionMasks: exclusionMasks,
                useVideoToolbox: useVideoToolbox, processBox: processBox
            ) { number, frame in
                for index in signs.indices where windows[index].contains(number) && !refiners[index].isComplete {
                    refiners[index].consume(frame.cropped(to: signs[index].cropRect))
                }
                frameCount += 1
                progress(min(1, Double(frameCount) / Double(expectedFrames)))
                return !visionFailure.hasFailed && frameCount < expectedFrames
            }
            try visionFailure.check()
            guard frameCount > 0 else { continue }
            return signs.indices.map { index in
                var sign = signs[index]
                if !Task.isCancelled, let timed = refiners[index].finish().first, timed.hasExactTimes {
                    (sign.startMs, sign.endMs) = (timed.startMs, timed.endMs)
                } else {
                    sign.endMs += stepMs / 2
                }
                return sign
            }
        }
        if Task.isCancelled { return [] }
        throw Stage1RunnerError.timingPassFailed
    }

    /// Decodes a Crop Zone from the start of the video and passes its frames on until `consume` returns false.
    /// `frames` limits the output to those frame numbers.
    private nonisolated static func streamLuma(
        _ zone: MultiLockOnSystemKit.NormalizedRect, size: (width: Int, height: Int), fps: Double,
        frames: [ClosedRange<Int>] = [], request: Stage1RunRequest, exclusionMasks: [MultiLockOnSystemKit.NormalizedRect],
        useVideoToolbox: Bool, processBox: ActiveProcessBox,
        consume: (_ number: Int, _ frame: SubtitleLumaFrame) -> Bool
    ) throws {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: request.ffmpegPath)
        process.arguments = FFmpegStage1Pipeline.lumaStreamArguments(
            videoPath: request.videoPath, zone: zone, exclusionMasks: exclusionMasks,
            codedWidth: request.codedWidth, codedHeight: request.codedHeight,
            sampleAspectRatio: request.sampleAspectRatio, fps: fps, frames: frames, useVideoToolbox: useVideoToolbox
        )
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        // Damaged files make ffmpeg write a warning per frame. Nobody reads them here, and a full pipe would stop it.
        process.standardError = FileHandle.nullDevice
        try process.run()
        processBox.register(process)
        let reader = pipe.fileHandleForReading
        defer {
            try? reader.close()
            ActiveProcessBox.terminateSafely(process)
            processBox.clearIfMatching(process)
        }

        func next(_ number: Int) -> Bool {
            guard !Task.isCancelled, let luma = nextFrame(size.width * size.height, from: reader.fileDescriptor) else { return false }
            return consume(number, SubtitleLumaFrame(
                timestampMs: Int((Double(number) * 1_000 / fps).rounded()), width: size.width, height: size.height, luma: luma
            ))
        }
        if frames.isEmpty {
            var number = 0
            while next(number) { number += 1 }
        } else {
            for range in frames {
                for number in range where !next(number) { return }
            }
        }
    }

    /// Reads exactly one frame, or returns nil at the end of the stream.
    nonisolated static func nextFrame(_ byteCount: Int, from descriptor: Int32) -> [UInt8]? {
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

private extension SubtitleLumaFrame {
    nonisolated func cropped(to rect: MultiLockOnSystemKit.NormalizedRect) -> SubtitleLumaFrame {
        let left = min(max(0, Int(rect.x * Double(width))), width - 1), top = min(max(0, Int(rect.y * Double(height))), height - 1)
        let right = min(width, max(left + 1, Int((rect.maxX * Double(width)).rounded(.up))))
        let bottom = min(height, max(top + 1, Int((rect.maxY * Double(height)).rounded(.up))))
        var pixels: [UInt8] = []
        pixels.reserveCapacity((right - left) * (bottom - top))
        for row in top..<bottom { pixels += luma[(row * width + left)..<(row * width + right)] }
        return SubtitleLumaFrame(timestampMs: timestampMs, width: right - left, height: bottom - top, luma: pixels)
    }
}
