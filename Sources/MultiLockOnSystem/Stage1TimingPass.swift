import CoreGraphics
import Darwin
import Foundation
import MultiLockOnSystemKit

/// Stage 1's timing pass. It decodes a Crop Zone once, from start to end, and takes every frame with its own time.
///
/// Seeking to each cue is faster, but the first frame after a seek is not always the requested one, above all in
/// AVI files with sparse keyframes. Counting frames at the nominal rate is off wherever the real rate varies.
extension Stage1Runner {
    /// Gives every cue its exact first and last frame and joins cues that turn out to show one subtitle.
    /// Uses merged cue-bracket `ranges:` so FFmpeg only emits luma frames around real cues instead of the full episode.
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

    /// 21r: Single-decode dual-zone timing pass for Bottom + Top zones over merged cue-bracket `ranges:`.
    /// When only one zone has cues, delegates directly to single-zone `alignTiming`.
    nonisolated static func alignTimingDualZone(
        bottomCues: [ClusteredCue],
        topCues: [ClusteredCue],
        request: Stage1RunRequest,
        bottomZone: MultiLockOnSystemKit.NormalizedRect,
        topZone: MultiLockOnSystemKit.NormalizedRect,
        exclusionMasks: [MultiLockOnSystemKit.NormalizedRect],
        preferVideoToolbox: Bool,
        processBox: ActiveProcessBox,
        visionFailure: Stage1VisionFailure,
        progress: @escaping (_ fraction: Double, _ timedCues: Int) -> Void
    ) throws -> (bottom: [ClusteredCue], top: [ClusteredCue]) {
        if topCues.isEmpty {
            let aligned = try alignTiming(
                of: bottomCues, request: request, zoneRect: bottomZone, exclusionMasks: exclusionMasks,
                preferVideoToolbox: preferVideoToolbox, processBox: processBox, visionFailure: visionFailure,
                progress: progress
            )
            return (aligned, [])
        }
        if bottomCues.isEmpty {
            let aligned = try alignTiming(
                of: topCues, request: request, zoneRect: topZone, exclusionMasks: exclusionMasks,
                preferVideoToolbox: preferVideoToolbox, processBox: processBox, visionFailure: visionFailure,
                progress: progress
            )
            return ([], aligned)
        }

        for useVideoToolbox in preferVideoToolbox ? [true, false] : [false] {
            guard !Task.isCancelled else { return (bottomCues, topCues) }
            if let aligned = try followDualZone(
                bottomCues: bottomCues, topCues: topCues, request: request,
                bottomZone: bottomZone, topZone: topZone, exclusionMasks: exclusionMasks,
                useVideoToolbox: useVideoToolbox, processBox: processBox, visionFailure: visionFailure,
                progress: progress
            ) { return aligned }
        }
        if Task.isCancelled { return (bottomCues, topCues) }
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
        let maxVideoMs = max(1, Int((request.durationSeconds * 1_000).rounded(.up)) + 1_000)
        let cueBrackets = FFmpegStage1Pipeline.cueTimingBracketRanges(for: cues, maxDurationMs: maxVideoMs)
        let selected: [ClosedRange<Int>] = {
            guard !request.scanWindowRanges.isEmpty else { return cueBrackets }
            let intersected = FFmpegStage1Pipeline.intersectTimeRanges(cueBrackets, with: request.scanWindowRanges)
            let cueSpans = cues.map { max(0, $0.startMs - 500)...min(maxVideoMs, max($0.startMs + 1, $0.endMs + 500)) }
            return FFmpegStage1Pipeline.mergeTimeRanges(intersected + cueSpans, mergeGapMs: 500)
        }()
        let selectedMs = max(1, selected.reduce(0) { $0 + $1.count })
        let ocrLanguages = Stage1VisionSupport.hardsubVisionLanguages(presetOCRLanguage: request.preset.subtitleOCRLanguage)
        let customWords = ForeignReferenceGuideEngine.supplementedCustomWords(
            base: Stage1VisionSupport.buildCustomWords(from: request.preset),
            foreignHints: request.extraCustomWords
        )
        var reachedMs = 0, hasFrames = false, timedCues = 0
        var lastReport = ContinuousClock.now
        func report() {
            guard ContinuousClock.now - lastReport >= .milliseconds(80) else { return }
            lastReport = .now
            let covered = selected.reduce(0) { $0 + max(0, min(reachedMs, $1.upperBound) - $1.lowerBound) }
            progress(min(1, Double(covered) / Double(selectedMs)), timedCues)
        }
        // Many cues can wait for the same frame, so the refiner reports after each cue and reading, not only between frames.
        var refiner = SubtitleTimingRefiner(
            cues: cues, fps: fps, similarityThreshold: request.engines.stage1SimilarityThreshold,
            onResolve: { timedCues = $0; report() }
        ) { cue, frame in
            defer { report() }
            return shows(cue, in: frame, request: request, languages: ocrLanguages, customWords: customWords, visionFailure: visionFailure)
        }
        progress(0, 0)
        try streamLuma(
            zoneRect, size: size, ranges: selected, request: request, exclusionMasks: exclusionMasks,
            useVideoToolbox: useVideoToolbox, processBox: processBox
        ) { frame in
            hasFrames = true
            reachedMs = frame.timestampMs
            refiner.consume(frame)
            report()
            return !refiner.isComplete && !visionFailure.hasFailed
        }
        try visionFailure.check()
        guard hasFrames else { return nil }
        return Task.isCancelled ? cues : refiner.finish()
    }

    /// Single-decode dual-zone timing pass over merged Bottom + Top cue-bracket ranges.
    private nonisolated static func followDualZone(
        bottomCues: [ClusteredCue],
        topCues: [ClusteredCue],
        request: Stage1RunRequest,
        bottomZone: MultiLockOnSystemKit.NormalizedRect,
        topZone: MultiLockOnSystemKit.NormalizedRect,
        exclusionMasks: [MultiLockOnSystemKit.NormalizedRect],
        useVideoToolbox: Bool,
        processBox: ActiveProcessBox,
        visionFailure: Stage1VisionFailure,
        progress: @escaping (_ fraction: Double, _ timedCues: Int) -> Void
    ) throws -> (bottom: [ClusteredCue], top: [ClusteredCue])? {
        let fps = FFmpegStage1Pipeline.timingFPS(for: request.frameRate)
        let maxVideoMs = max(1, Int((request.durationSeconds * 1_000).rounded(.up)) + 1_000)
        let bottomRanges = FFmpegStage1Pipeline.cueTimingBracketRanges(for: bottomCues, maxDurationMs: maxVideoMs)
        let topRanges = FFmpegStage1Pipeline.cueTimingBracketRanges(for: topCues, maxDurationMs: maxVideoMs)
        let mergedBrackets = FFmpegStage1Pipeline.mergeTimeRanges(bottomRanges + topRanges, mergeGapMs: 500)
        let selected: [ClosedRange<Int>] = {
            guard !request.scanWindowRanges.isEmpty else { return mergedBrackets }
            let intersected = FFmpegStage1Pipeline.intersectTimeRanges(mergedBrackets, with: request.scanWindowRanges)
            let cueSpans = (bottomCues + topCues).map {
                max(0, $0.startMs - 500)...min(maxVideoMs, max($0.startMs + 1, $0.endMs + 500))
            }
            return FFmpegStage1Pipeline.mergeTimeRanges(intersected + cueSpans, mergeGapMs: 500)
        }()
        let selectedMs = max(1, selected.reduce(0) { $0 + $1.count })
        let ocrLanguages = Stage1VisionSupport.hardsubVisionLanguages(presetOCRLanguage: request.preset.subtitleOCRLanguage)
        let customWords = ForeignReferenceGuideEngine.supplementedCustomWords(
            base: Stage1VisionSupport.buildCustomWords(from: request.preset),
            foreignHints: request.extraCustomWords
        )

        let (args, layout) = FFmpegStage1Pipeline.dualZoneLumaStreamArguments(
            videoPath: request.videoPath,
            bottomZone: bottomZone,
            topZone: topZone,
            exclusionMasks: exclusionMasks,
            codedWidth: request.codedWidth,
            codedHeight: request.codedHeight,
            sampleAspectRatio: request.sampleAspectRatio,
            frameRate: request.frameRate,
            ranges: selected,
            useVideoToolbox: useVideoToolbox
        )

        var reachedMs = 0, hasFrames = false
        var timedBottom = 0, timedTop = 0
        var lastReport = ContinuousClock.now
        func report() {
            guard ContinuousClock.now - lastReport >= .milliseconds(80) else { return }
            lastReport = .now
            let covered = selected.reduce(0) { $0 + max(0, min(reachedMs, $1.upperBound) - $1.lowerBound) }
            progress(min(1, Double(covered) / Double(selectedMs)), timedBottom + timedTop)
        }

        var bottomRefiner = SubtitleTimingRefiner(
            cues: bottomCues, fps: fps, similarityThreshold: request.engines.stage1SimilarityThreshold,
            onResolve: { timedBottom = $0; report() }
        ) { cue, frame in
            defer { report() }
            return shows(cue, in: frame, request: request, languages: ocrLanguages, customWords: customWords, visionFailure: visionFailure)
        }
        var topRefiner = SubtitleTimingRefiner(
            cues: topCues, fps: fps, similarityThreshold: request.engines.stage1SimilarityThreshold,
            onResolve: { timedTop = $0; report() }
        ) { cue, frame in
            defer { report() }
            return shows(cue, in: frame, request: request, languages: ocrLanguages, customWords: customWords, visionFailure: visionFailure)
        }

        progress(0, 0)
        try streamLumaPipeline(
            arguments: args,
            byteCount: layout.lumaBytesPerFrame,
            width: layout.stackWidth,
            height: layout.stackHeight,
            ranges: selected,
            request: request,
            processBox: processBox
        ) { stackedFrame in
            hasFrames = true
            reachedMs = stackedFrame.timestampMs
            let slices = layout.sliceLuma(stackedFrame.luma)
            if !bottomRefiner.isComplete {
                bottomRefiner.consume(SubtitleLumaFrame(
                    timestampMs: stackedFrame.timestampMs, endMs: stackedFrame.endMs, startsShot: stackedFrame.startsShot,
                    width: layout.bottomWidth, height: layout.bottomHeight, luma: slices.bottom
                ))
            }
            if !topRefiner.isComplete {
                topRefiner.consume(SubtitleLumaFrame(
                    timestampMs: stackedFrame.timestampMs, endMs: stackedFrame.endMs, startsShot: stackedFrame.startsShot,
                    width: layout.topWidth, height: layout.topHeight, luma: slices.top
                ))
            }
            report()
            return (!bottomRefiner.isComplete || !topRefiner.isComplete) && !visionFailure.hasFailed
        }
        try visionFailure.check()
        guard hasFrames else { return nil }
        if Task.isCancelled { return (bottomCues, topCues) }
        return (bottomRefiner.finish(), topRefiner.finish())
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
        let signLanguages = Stage1VisionSupport.signScanVisionLanguages(
            scriptFilter: request.engines.stage1TypesetScriptFilter,
            presetOCRLanguage: request.preset.subtitleOCRLanguage,
            sourceLanguage: request.preset.sourceLanguage
        )
        let customWords = Stage1VisionSupport.buildCustomWords(from: request.preset)
        // The refiner looks this far beyond the samples that showed the text.
        let windows = signs.map { max(0, $0.startMs - 3_100)...max(0, $0.endMs + 3_100) }
        let selected = FFmpegStage1Pipeline.mergeTimeRanges(windows, mergeGapMs: 100)
        let selectedMs = selected.reduce(0) { $0 + $1.count }

        for useVideoToolbox in preferVideoToolbox ? [true, false] : [false] where !Task.isCancelled {
            var refiners = signs.map { sign in
                SubtitleTimingRefiner(
                    cues: [sign.clusteredCue(stepMs: stepMs)], fps: fps, onResolve: { _ in Stage1Pulse.current?.beat() }
                ) { cue, frame in
                    defer { Stage1Pulse.current?.beat() }
                    return shows(cue, in: frame, request: request, languages: signLanguages, customWords: customWords, visionFailure: visionFailure)
                }
            }
            var hasFrames = false
            try streamLuma(
                fullFrame, size: size, ranges: selected, request: request, exclusionMasks: exclusionMasks,
                useVideoToolbox: useVideoToolbox, processBox: processBox
            ) { frame in
                hasFrames = true
                for index in signs.indices where windows[index].contains(frame.timestampMs) && !refiners[index].isComplete {
                    refiners[index].consume(frame.cropped(to: signs[index].cropRect))
                }
                let reachedMs = selected.reduce(0) { $0 + max(0, min(frame.timestampMs, $1.upperBound) - $1.lowerBound) }
                progress(min(1, Double(reachedMs) / Double(max(1, selectedMs))))
                return !visionFailure.hasFailed
            }
            try visionFailure.check()
            guard hasFrames else { continue }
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
    /// `ranges` limits the output to those times in milliseconds.
    private nonisolated static func streamLuma(
        _ zone: MultiLockOnSystemKit.NormalizedRect, size: (width: Int, height: Int),
        ranges: [ClosedRange<Int>] = [], request: Stage1RunRequest, exclusionMasks: [MultiLockOnSystemKit.NormalizedRect],
        useVideoToolbox: Bool, processBox: ActiveProcessBox, consume: (SubtitleLumaFrame) -> Bool
    ) throws {
        let args = FFmpegStage1Pipeline.lumaStreamArguments(
            videoPath: request.videoPath, zone: zone, exclusionMasks: exclusionMasks,
            codedWidth: request.codedWidth, codedHeight: request.codedHeight,
            sampleAspectRatio: request.sampleAspectRatio, frameRate: request.frameRate, ranges: ranges,
            useVideoToolbox: useVideoToolbox
        )
        try streamLumaPipeline(
            arguments: args, byteCount: size.width * size.height, width: size.width, height: size.height,
            ranges: ranges, request: request, processBox: processBox, consume: consume
        )
    }

    private nonisolated static func streamLumaPipeline(
        arguments: [String], byteCount: Int, width: Int, height: Int,
        ranges: [ClosedRange<Int>], request: Stage1RunRequest, processBox: ActiveProcessBox,
        consume: (SubtitleLumaFrame) -> Bool
    ) throws {
        let process = Process(), pipe = Pipe(), infoPipe = Pipe()
        process.executableURL = URL(fileURLWithPath: request.ffmpegPath)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = infoPipe
        try process.run()
        processBox.register(process)
        let reader = pipe.fileHandleForReading, notes = LumaFrameNotes(readingFrom: infoPipe.fileHandleForReading)
        defer {
            try? reader.close()
            ActiveProcessBox.terminateSafely(process)
            processBox.clearIfMatching(process)
        }

        let frameMs = 1_000 / FFmpegStage1Pipeline.timingFPS(for: request.frameRate)
        /// Waits for the next frame, which tells how long this one is shown.
        var held: (timestampMs: Int, startsShot: Bool, luma: [UInt8])?
        func pass(until end: Int?) -> Bool {
            guard let frame = held else { return true }
            return consume(SubtitleLumaFrame(
                timestampMs: frame.timestampMs, endMs: end, startsShot: frame.startsShot,
                width: width, height: height, luma: frame.luma
            ))
        }
        while !Task.isCancelled, let luma = nextFrame(byteCount, from: reader.fileDescriptor) {
            // ffmpeg writes the note about a frame before its pixels, so this does not wait for long.
            guard let info = notes.next() else { break }
            // Times must rise. A frame without a usable one follows the last at the nominal rate.
            let earliest = held.map { $0.timestampMs + 1 } ?? 0
            let time = info.timestampMs.flatMap { $0 >= earliest ? $0 : nil }
                ?? held.map { $0.timestampMs + max(1, Int(frameMs.rounded())) } ?? 0
            // The frames between two ranges are missing, so the first frame after such a gap ends nothing.
            let isAdjacent = ranges.isEmpty || ranges.contains { range in held.map { range.contains($0.timestampMs) && range.contains(time) } ?? false }
            guard pass(until: isAdjacent ? time : nil) else { return }
            held = (time, info.startsShot, luma)
        }
        if !Task.isCancelled { _ = pass(until: nil) }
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
        _ cue: ClusteredCue, in frame: SubtitleLumaFrame, request: Stage1RunRequest,
        languages: [String], customWords: [String], visionFailure: Stage1VisionFailure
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
                      try recognizeText(in: image, recognitionLanguages: languages, customWords: customWords)
                  }) else { return false }
            let threshold = max(0.55, request.engines.stage1SimilarityThreshold - 0.2)
            return CueClusterer.textSimilarity(reading.text, cue.representativeText) >= threshold
        }
    }
}

/// Collects ffmpeg's note about each frame on its own thread, so ffmpeg never has to wait to write one, whatever
/// else a damaged file makes it print.
final class LumaFrameNotes: @unchecked Sendable {
    private let condition = NSCondition()
    // Both are read and written only while `condition` is locked.
    private nonisolated(unsafe) var parser = LumaFrameInfoParser()
    private nonisolated(unsafe) var hasEnded = false

    nonisolated init(readingFrom handle: FileHandle) {
        // The thread ends and closes the pipe once ffmpeg has exited.
        Thread.detachNewThread { [self] in
            var bytes = [UInt8](repeating: 0, count: 4_096)
            while true {
                let count = read(handle.fileDescriptor, &bytes, bytes.count)
                if count < 0, errno == EINTR { continue }
                condition.withLock {
                    if count > 0 { parser.append(bytes.prefix(count)) } else { hasEnded = true }
                    condition.signal()
                }
                guard count > 0 else { break }
            }
            try? handle.close()
        }
    }

    /// Waits for the next frame's note. Returns nil when ffmpeg has ended without one.
    nonisolated func next() -> LumaFrameInfoParser.Info? {
        condition.withLock {
            while true {
                if let info = parser.next() { return info }
                guard !hasEnded else { return nil }
                condition.wait()
            }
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
        return SubtitleLumaFrame(
            timestampMs: timestampMs, endMs: endMs, startsShot: startsShot, width: right - left, height: bottom - top, luma: pixels
        )
    }
}
