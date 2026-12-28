import CoreGraphics
import Dispatch
import Foundation
import MultiLockOnSystemKit
import os
import Vision

/// 21r (S-182): Single-decode dual-zone (Bottom + Top) scanning and batched `compositeCrop` FFmpeg
/// extraction for `Stage1Runner`.
extension Stage1Runner {
    /// Number of cues extracted per batched FFmpeg invocation (using single `-ss` before each `-i`).
    nonisolated static let cropExtractionBatchSize = 12

    // MARK: - Single-Decode Dual-Zone Scan (Bottom + Top)

    nonisolated static func scanDualZones(
        request: Stage1RunRequest,
        bottomZone: CropNormRect,
        topZone: CropNormRect,
        exclusionMasks: [CropNormRect],
        scanFPS: Double,
        totalEstimatedFrames: Int,
        fractions: ClosedRange<Double>,
        ocrLanguages: [String],
        customWords: [String],
        preferVideoToolbox: Bool,
        processBox: ActiveProcessBox,
        beginAccurate: @escaping @Sendable () -> Void,
        onProgress: @escaping @Sendable (Stage1ProgressUpdate) -> Void
    ) async throws -> (
        bottomSamples: [Stage1FrameSample],
        topSamples: [Stage1FrameSample],
        usedVideoToolbox: Bool,
        noiseCount: Int
    ) {
        if preferVideoToolbox {
            do {
                let result = try await streamAndRecognizeDualZones(
                    request: request,
                    bottomZone: bottomZone,
                    topZone: topZone,
                    exclusionMasks: exclusionMasks,
                    scanFPS: scanFPS,
                    totalEstimatedFrames: totalEstimatedFrames,
                    fractions: fractions,
                    ocrLanguages: ocrLanguages,
                    customWords: customWords,
                    useVideoToolbox: true,
                    processBox: processBox,
                    beginAccurate: beginAccurate,
                    onProgress: onProgress
                )
                return (result.bottomSamples, result.topSamples, true, result.noiseCount)
            } catch Stage1RunnerError.ffmpegFailed {
                guard !Task.isCancelled else { return ([], [], true, 0) }
            }
        }
        let result = try await streamAndRecognizeDualZones(
            request: request,
            bottomZone: bottomZone,
            topZone: topZone,
            exclusionMasks: exclusionMasks,
            scanFPS: scanFPS,
            totalEstimatedFrames: totalEstimatedFrames,
            fractions: fractions,
            ocrLanguages: ocrLanguages,
            customWords: customWords,
            useVideoToolbox: false,
            processBox: processBox,
            beginAccurate: beginAccurate,
            onProgress: onProgress
        )
        return (result.bottomSamples, result.topSamples, false, result.noiseCount)
    }

    private nonisolated static func streamAndRecognizeDualZones(
        request: Stage1RunRequest,
        bottomZone: CropNormRect,
        topZone: CropNormRect,
        exclusionMasks: [CropNormRect],
        scanFPS: Double,
        totalEstimatedFrames: Int,
        fractions: ClosedRange<Double>,
        ocrLanguages: [String],
        customWords: [String],
        useVideoToolbox: Bool,
        processBox: ActiveProcessBox,
        beginAccurate: @escaping @Sendable () -> Void,
        onProgress: @escaping @Sendable (Stage1ProgressUpdate) -> Void
    ) async throws -> (
        bottomSamples: [Stage1FrameSample],
        topSamples: [Stage1FrameSample],
        noiseCount: Int
    ) {
        let (args, layout) = FFmpegStage1Pipeline.dualZoneStreamArguments(
            videoPath: request.videoPath,
            bottomZone: bottomZone,
            topZone: topZone,
            exclusionMasks: exclusionMasks,
            codedWidth: request.codedWidth,
            codedHeight: request.codedHeight,
            sampleAspectRatio: request.sampleAspectRatio,
            sampleFPS: scanFPS,
            ranges: request.scanWindowRanges,
            useVideoToolbox: useVideoToolbox
        )
        let bytesPerFrame = layout.rgbaBytesPerFrame
        guard bytesPerFrame > 0, !Task.isCancelled else { return ([], [], 0) }

        let hasWindowRanges = !request.scanWindowRanges.isEmpty
        let process = Process()
        process.executableURL = URL(fileURLWithPath: request.ffmpegPath)
        process.arguments = args
        let outPipe = Pipe()
        let infoPipe: Pipe? = hasWindowRanges ? Pipe() : nil
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outPipe
        process.standardError = infoPipe ?? FileHandle.nullDevice

        let (exitStatus, exited) = AsyncStream.makeStream(of: Int32.self)
        process.terminationHandler = {
            exited.yield($0.terminationStatus)
            exited.finish()
        }
        try process.run()
        processBox.register(process)
        let reader = outPipe.fileHandleForReading
        let notes = infoPipe.map { LumaFrameNotes(readingFrom: $0.fileHandleForReading) }
        defer {
            try? reader.close()
            ActiveProcessBox.terminateSafely(process)
            processBox.clearIfMatching(process)
        }
        if Task.isCancelled { return ([], [], 0) }

        var buffer = Data()
        buffer.reserveCapacity(bytesPerFrame * 2)
        var readOffset = 0

        var bottomSamples: [Stage1FrameSample] = []
        var topSamples: [Stage1FrameSample] = []
        var noiseCount = 0
        var lastBottomWasNoise = false
        var lastTopWasNoise = false
        var frameIdx = 0
        var lastBottomHash: UInt64 = 0
        var lastTopHash: UInt64 = 0
        var lastBottomBytes: Data?
        var lastTopBytes: Data?
        var lastReportedTime = ContinuousClock.now
        let isFrameDelta = request.engines.stage1Engine == .frameDelta

        struct DualPendingFrame: Sendable {
            let frameIndex: Int
            let timestampMs: Int
            let bottomData: Data
            let topData: Data
            let skipBottom: Bool
            let skipTop: Bool
        }

        let batchSize = max(1, min(4, 256 * 1024 * 1024 / bytesPerFrame - 3))
        var pendingBatch: [DualPendingFrame] = []
        pendingBatch.reserveCapacity(batchSize)

        let visionFailure = Stage1VisionFailure()
        let clipMargin = request.engines.stage1EdgeClipMargin

        func flushBatch() async {
            guard !pendingBatch.isEmpty else { return }
            let batchSnapshot = pendingBatch
            pendingBatch.removeAll(keepingCapacity: true)

            if isFrameDelta {
                for item in batchSnapshot {
                    if Task.isCancelled { return }
                    let pair: (Stage1FrameSample?, Stage1FrameSample?) = autoreleasepool {
                        let bSample: Stage1FrameSample? = FFmpegStage1Pipeline.makeCGImage(
                            fromRGBA: item.bottomData, width: layout.bottomWidth, height: layout.bottomHeight
                        ).map { img in
                            let dHash = PerceptualHash.computeDHash(from: img)
                            let changed = lastBottomHash == 0 || PerceptualHash.similarity(lastBottomHash, dHash) < 0.92
                            let hasBright = hasSubtitleLumaPresence(rgba: item.bottomData)
                            lastBottomHash = dHash
                            return Stage1FrameSample(
                                frameIndex: item.frameIndex, timestampMs: item.timestampMs, zone: .bottom,
                                rawText: hasBright ? (changed ? "Cue \(item.frameIndex)" : (bottomSamples.last?.rawText ?? "Cue \(item.frameIndex)")) : "",
                                confidence: hasBright ? 0.80 : 0.0, dHash: dHash, clippedEdges: []
                            )
                        }
                        let tSample: Stage1FrameSample? = FFmpegStage1Pipeline.makeCGImage(
                            fromRGBA: item.topData, width: layout.topWidth, height: layout.topHeight
                        ).map { img in
                            let dHash = PerceptualHash.computeDHash(from: img)
                            let changed = lastTopHash == 0 || PerceptualHash.similarity(lastTopHash, dHash) < 0.92
                            let hasBright = hasSubtitleLumaPresence(rgba: item.topData)
                            lastTopHash = dHash
                            return Stage1FrameSample(
                                frameIndex: item.frameIndex, timestampMs: item.timestampMs, zone: .top,
                                rawText: hasBright ? (changed ? "Cue \(item.frameIndex)" : (topSamples.last?.rawText ?? "Cue \(item.frameIndex)")) : "",
                                confidence: hasBright ? 0.80 : 0.0, dHash: dHash, clippedEdges: []
                            )
                        }
                        return (bSample, tSample)
                    }
                    if let b = pair.0 { bottomSamples.append(b) }
                    if let t = pair.1 { topSamples.append(t) }
                }
            } else {
                beginAccurate()
                // Run independent Bottom and Top Vision tasks concurrently across the batch under `accurateReads`.
                struct DualFrameRead: Sendable {
                    var bottom: (sample: Stage1FrameSample, isNoise: Bool)?
                    var top: (sample: Stage1FrameSample, isNoise: Bool)?
                }

                let taskCount = batchSnapshot.count * 2
                let slotResults = await concurrentFrames(taskCount) { slot -> (sample: Stage1FrameSample, isNoise: Bool)? in
                    let framePos = slot / 2
                    let isTop = (slot % 2) == 1
                    let item = batchSnapshot[framePos]
                    if isTop ? item.skipTop : item.skipBottom { return nil }
                    guard !visionFailure.hasFailed else { return nil }

                    let data = isTop ? item.topData : item.bottomData
                    let w = isTop ? layout.topWidth : layout.bottomWidth
                    let h = isTop ? layout.topHeight : layout.bottomHeight
                    let zoneKind: ZoneKind = isTop ? .top : .bottom
                    let zoneRect = isTop ? topZone : bottomZone

                    let res: (sample: Stage1FrameSample, isNoise: Bool)?? = await visionFailure.capture(accurateReads) {
                        guard let cgImage = FFmpegStage1Pipeline.makeCGImage(fromRGBA: data, width: w, height: h) else {
                            return nil
                        }
                        let dHash = PerceptualHash.computeDHash(from: cgImage)
                        let ocr = try recognizeText(
                            in: cgImage, recognitionLanguages: ocrLanguages, customWords: customWords
                        )
                        let clipReport = EdgeClipDetector.detectClippedEdges(
                            textBoxes: ocr.textBoxes,
                            activeZone: zoneRect,
                            exclusionMasks: exclusionMasks,
                            margin: clipMargin
                        )
                        return (
                            Stage1FrameSample(
                                frameIndex: item.frameIndex,
                                timestampMs: item.timestampMs,
                                zone: zoneKind,
                                rawText: ocr.text,
                                confidence: ocr.confidence,
                                dHash: dHash,
                                clippedEdges: clipReport.touchedEdges,
                                textBoxes: ocr.textBoxes
                            ),
                            ocr.isNoise
                        )
                    }
                    return res ?? nil
                }

                for (i, item) in batchSnapshot.enumerated() {
                    if let computedBottom = slotResults[i * 2] {
                        lastBottomHash = computedBottom.sample.dHash
                        bottomSamples.append(computedBottom.sample)
                        if computedBottom.isNoise, !lastBottomWasNoise { noiseCount += 1 }
                        lastBottomWasNoise = computedBottom.isNoise
                    } else if item.skipBottom, let prev = bottomSamples.last {
                        bottomSamples.append(
                            Stage1FrameSample(
                                frameIndex: item.frameIndex,
                                timestampMs: item.timestampMs,
                                zone: .bottom,
                                rawText: prev.rawText,
                                confidence: prev.confidence,
                                dHash: prev.dHash,
                                clippedEdges: prev.clippedEdges,
                                textBoxes: prev.textBoxes
                            )
                        )
                    }

                    if let computedTop = slotResults[i * 2 + 1] {
                        lastTopHash = computedTop.sample.dHash
                        topSamples.append(computedTop.sample)
                        if computedTop.isNoise, !lastTopWasNoise { noiseCount += 1 }
                        lastTopWasNoise = computedTop.isNoise
                    } else if item.skipTop, let prev = topSamples.last {
                        topSamples.append(
                            Stage1FrameSample(
                                frameIndex: item.frameIndex,
                                timestampMs: item.timestampMs,
                                zone: .top,
                                rawText: prev.rawText,
                                confidence: prev.confidence,
                                dHash: prev.dHash,
                                clippedEdges: prev.clippedEdges,
                                textBoxes: prev.textBoxes
                            )
                        )
                    }
                }
            }

            let now = ContinuousClock.now
            if frameIdx <= batchSize || now - lastReportedTime >= .milliseconds(80) {
                lastReportedTime = now
                let totalDisplay = max(totalEstimatedFrames, frameIdx)
                onProgress(
                    Stage1ProgressUpdate(
                        scannedFrames: frameIdx,
                        totalFrames: totalDisplay,
                        fraction: fractions.lowerBound + (fractions.upperBound - fractions.lowerBound)
                            * min(1, Double(frameIdx) / (max(0.25, request.durationSeconds) * scanFPS)),
                        message: "Scanning Bottom & Top zones… \(frameIdx.formatted()) / \(totalDisplay.formatted())"
                    )
                )
            }
        }

        let stepMs = max(1, Int((1_000.0 / scanFPS).rounded()))
        var lastTimestampMs: Int? = nil
        let skipIntervals: [Range<Int>] = request.preset.skipOPEDChaptersInOCR
            ? ChapterHelper.skipIntervalsMs(from: request.probedChapters)
            : []

        while true {
            if Task.isCancelled { return (bottomSamples, topSamples, noiseCount) }
            let chunk = autoreleasepool { reader.availableData }
            if chunk.isEmpty { break }
            Stage1Pulse.current?.beat()
            buffer.append(chunk)

            while buffer.count - readOffset >= bytesPerFrame {
                if Task.isCancelled { return (bottomSamples, topSamples, noiseCount) }

                let start = buffer.startIndex + readOffset
                let frameBytes = Data(buffer[start..<(start + bytesPerFrame)])
                readOffset += bytesPerFrame

                let timestampMs: Int
                if let notes {
                    let info = notes.next()
                    timestampMs = info?.timestampMs ?? ((lastTimestampMs ?? -stepMs) + stepMs)
                    if let prevTs = lastTimestampMs, timestampMs - prevTs > stepMs * 2 {
                        lastBottomBytes = nil
                        lastTopBytes = nil
                    }
                    lastTimestampMs = timestampMs
                } else {
                    timestampMs = Int((Double(frameIdx) * 1000.0 / scanFPS).rounded())
                }
                if !skipIntervals.isEmpty && ChapterHelper.shouldSkip(timestampMs: timestampMs, skipIntervals: skipIntervals) {
                    lastBottomBytes = nil
                    lastTopBytes = nil
                    frameIdx += 1
                    continue
                }

                let slices = layout.sliceRGBA(frameBytes)
                let skipBottom: Bool
                if !isFrameDelta, let prevB = lastBottomBytes, areFramesNearlyIdentical(prevB, slices.bottom) {
                    skipBottom = true
                } else {
                    skipBottom = false
                    lastBottomBytes = slices.bottom
                }

                let skipTop: Bool
                if !isFrameDelta, let prevT = lastTopBytes, areFramesNearlyIdentical(prevT, slices.top) {
                    skipTop = true
                } else {
                    skipTop = false
                    lastTopBytes = slices.top
                }

                pendingBatch.append(DualPendingFrame(
                    frameIndex: frameIdx,
                    timestampMs: timestampMs,
                    bottomData: slices.bottom,
                    topData: slices.top,
                    skipBottom: skipBottom,
                    skipTop: skipTop
                ))
                frameIdx += 1

                if pendingBatch.count >= batchSize {
                    await flushBatch()
                    try visionFailure.check()
                }
            }

            if readOffset > 0 && (readOffset == buffer.count || readOffset >= bytesPerFrame * 2) {
                buffer.removeSubrange(buffer.startIndex..<(buffer.startIndex + readOffset))
                readOffset = 0
            }
        }

        if !Task.isCancelled {
            await flushBatch()
            try visionFailure.check()
        }
        if Task.isCancelled { return (bottomSamples, topSamples, noiseCount) }
        try? reader.close()
        if let status = await exitStatus.first(where: { _ in true }),
           !Task.isCancelled, status != 0, bottomSamples.isEmpty && topSamples.isEmpty
        {
            throw Stage1RunnerError.ffmpegFailed(status)
        }
        return (bottomSamples, topSamples, noiseCount)
    }

    // MARK: - Batched compositeCrop FFmpeg Extraction

    nonisolated struct BatchedCueCrop: Sendable {
        let crop: CompositedCropResult
        let sourceFramesRGBA: [Data]
    }

    /// Extracts temporal-median crops for a batch of cues sharing one `zoneRect` in a single FFmpeg call
    /// (using single `-ss` before each `-i`), returning `[cueIndex: BatchedCueCrop]`.
    nonisolated static func extractBatchedCueCrops(
        items: [(index: Int, cue: ClusteredCue)],
        zoneRect: CropNormRect,
        exclusionMasks: [CropNormRect],
        maxVideoMs: Int,
        preferVideoToolbox: Bool,
        request: Stage1RunRequest,
        tempParentDir: URL,
        processBox: ActiveProcessBox,
        ffmpegSpawnCounter: OSAllocatedUnfairLock<Int>? = nil
    ) -> [Int: BatchedCueCrop] {
        guard !items.isEmpty, !Task.isCancelled else { return [:] }
        let dims = FFmpegStage1Pipeline.outputDimensions(
            for: zoneRect,
            codedWidth: request.codedWidth,
            codedHeight: request.codedHeight,
            sampleAspectRatio: request.sampleAspectRatio
        )
        let bytesPerFrame = dims.width * dims.height * 4
        guard bytesPerFrame > 0 else { return [:] }

        let batchDir = tempParentDir.appending(path: ".batch-\(UUID().uuidString)", directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: batchDir, withIntermediateDirectories: true)
        } catch {
            return [:]
        }
        defer { try? FileManager.default.removeItem(at: batchDir) }

        let minFrameMs = max(1, Int((1000.0 / FFmpegFrameCommand.sanitizedFPS(request.frameRate)).rounded()))
        var specs: [FFmpegStage1Pipeline.BatchedCropExtractionSpec] = []
        specs.reserveCapacity(items.count)

        for (offset, item) in items.enumerated() {
            let cue = item.cue
            let finalStartMs = min(cue.startMs, max(0, maxVideoMs - minFrameMs))
            let finalEndMs = max(finalStartMs + minFrameMs, min(maxVideoMs, cue.endMs))
            let timestamps = TemporalMedianCompositor.sampleTimestampsMs(
                startMs: cue.completeTextMs?.lowerBound ?? finalStartMs,
                endMs: cue.completeTextMs?.upperBound ?? finalEndMs,
                maxFrames: 5
            )
            let outPath = batchDir.appending(path: "c_\(offset).rgba").path
            if timestamps.count >= 2,
               let firstMs = timestamps.first,
               let lastMs = timestamps.last,
               lastMs > firstMs
            {
                let spanSec = Double(lastMs - firstMs) / 1000.0
                let startSec = min(max(0.0, Double(firstMs) / 1000.0), max(0.0, request.durationSeconds - 0.05))
                let sampleFPS = Double(timestamps.count - 1) / max(0.08, spanSec)
                specs.append(FFmpegStage1Pipeline.BatchedCropExtractionSpec(
                    cueIndex: item.index,
                    startSeconds: startSec,
                    durationSeconds: spanSec + 0.12,
                    sampleFPS: sampleFPS,
                    maxFrames: timestamps.count,
                    outputPath: outPath
                ))
            } else {
                let ts = timestamps.first ?? finalStartMs
                let startSec = min(max(0.0, Double(ts) / 1000.0), max(0.0, request.durationSeconds - 0.005))
                specs.append(FFmpegStage1Pipeline.BatchedCropExtractionSpec(
                    cueIndex: item.index,
                    startSeconds: startSec,
                    durationSeconds: 0.10,
                    sampleFPS: nil,
                    maxFrames: 1,
                    outputPath: outPath
                ))
            }
        }

        let succeeded = runBatchedCropFFmpeg(
            request: request,
            specs: specs,
            zoneRect: zoneRect,
            exclusionMasks: exclusionMasks,
            preferVideoToolbox: preferVideoToolbox,
            processBox: processBox,
            ffmpegSpawnCounter: ffmpegSpawnCounter
        )
        guard succeeded, !Task.isCancelled else { return [:] }

        var results: [Int: BatchedCueCrop] = [:]
        results.reserveCapacity(specs.count)

        for spec in specs {
            if Task.isCancelled { break }
            let fileURL = URL(fileURLWithPath: spec.outputPath)
            defer { try? FileManager.default.removeItem(at: fileURL) }
            guard let rawData = try? Data(contentsOf: fileURL), rawData.count >= bytesPerFrame else { continue }
            let frameCount = min(spec.maxFrames, rawData.count / bytesPerFrame)
            guard frameCount > 0 else { continue }
            var frames: [Data] = []
            frames.reserveCapacity(frameCount)
            for f in 0..<frameCount {
                let s = rawData.startIndex + f * bytesPerFrame
                frames.append(Data(rawData[s..<(s + bytesPerFrame)]))
            }
            if let composited = autoreleasepool(invoking: {
                TemporalMedianCompositor.composite(rgbaFrames: frames, width: dims.width, height: dims.height)
            }) {
                results[spec.cueIndex] = BatchedCueCrop(crop: composited, sourceFramesRGBA: frames)
            }
        }
        return results
    }

    nonisolated static func runBatchedCropFFmpeg(
        request: Stage1RunRequest,
        specs: [FFmpegStage1Pipeline.BatchedCropExtractionSpec],
        zoneRect: CropNormRect,
        exclusionMasks: [CropNormRect],
        preferVideoToolbox: Bool,
        processBox: ActiveProcessBox,
        ffmpegSpawnCounter: OSAllocatedUnfairLock<Int>?
    ) -> Bool {
        for useVT in preferVideoToolbox ? [true, false] : [false] {
            guard !Task.isCancelled else { return false }
            let args = FFmpegStage1Pipeline.batchedCroppedFrameArguments(
                videoPath: request.videoPath,
                specs: specs,
                zone: zoneRect,
                exclusionMasks: exclusionMasks,
                codedWidth: request.codedWidth,
                codedHeight: request.codedHeight,
                sampleAspectRatio: request.sampleAspectRatio,
                useVideoToolbox: useVT
            )
            guard !args.isEmpty else { return false }

            let process = Process()
            process.executableURL = URL(fileURLWithPath: request.ffmpegPath)
            process.arguments = args
            let progressPipe = Pipe()
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = progressPipe
            process.standardError = FileHandle.nullDevice

            do {
                try process.run()
            } catch {
                continue
            }
            ffmpegSpawnCounter?.withLock { $0 += 1 }
            processBox.register(process)
            let reader = progressPipe.fileHandleForReading
            defer {
                try? reader.close()
                ActiveProcessBox.terminateSafely(process)
                processBox.clearIfMatching(process)
            }

            while !Task.isCancelled {
                let chunk = autoreleasepool { reader.availableData }
                if chunk.isEmpty { break }
                Stage1Pulse.current?.beat()
            }

            if Task.isCancelled { return false }
            try? reader.close()
            process.waitUntilExit()
            if process.terminationStatus == 0 {
                return true
            }
            // Clean partial files before retrying with software decode.
            for spec in specs {
                try? FileManager.default.removeItem(atPath: spec.outputPath)
            }
        }
        return false
    }
}
