import CoreGraphics
import Foundation
import MultiLockOnSystemKit
import os
import Vision


/// Stage 1's search for signs outside the Crop Zones. Nobody draws a zone for them: `DynamicSignTracker` gives each
/// sign its own box, which is active only while the sign is on screen.
extension Stage1Runner {
    nonisolated static func extractSigns(
        request: Stage1RunRequest,
        existingCues: [CachedStage1Cue],
        exclusionMasks: [CropNormRect],
        maxVideoMs: Int,
        startingCueIndex: Int,
        beginAccurate: @escaping @Sendable () -> Void,
        preferVideoToolbox: Bool,
        cacheManager: StageCacheManager,
        processBox: ActiveProcessBox,
        visionFailure: Stage1VisionFailure,
        progress: @escaping @Sendable (_ fraction: Double, _ message: String) -> Void
    ) async throws -> (cues: [CachedStage1Cue], noiseCount: Int) {
        let fps = min(max(0.5, request.engines.stage1TypesetSweepFPS), 4)
        let stepMs = Int((1_000 / fps).rounded())
        let signLanguages = Stage1VisionSupport.signScanVisionLanguages(
            scriptFilter: request.engines.stage1TypesetScriptFilter,
            presetOCRLanguage: request.preset.subtitleOCRLanguage,
            sourceLanguage: request.preset.sourceLanguage
        )
        let customWords = Stage1VisionSupport.buildCustomWords(from: request.preset)
        progress(0, "Scanning for signs…")
        let tracked = await trackSigns(
            request: request, exclusionMasks: exclusionMasks, fps: fps, stepMs: stepMs,
            languages: signLanguages, customWords: customWords, beginAccurate: beginAccurate,
            useVideoToolbox: preferVideoToolbox, processBox: processBox, visionFailure: visionFailure
        ) { progress(0.6 * $0, "Scanning for signs… \(Int($0 * 100))%") }
        try visionFailure.check()
        let candidates = TypesetSweepClusterer.deduplicate(candidates: tracked, against: existingCues)
        guard !Task.isCancelled, !candidates.isEmpty else { return ([], 0) }

        let signs = try alignTiming(
            of: candidates, stepMs: stepMs, request: request, exclusionMasks: exclusionMasks,
            preferVideoToolbox: preferVideoToolbox, processBox: processBox, visionFailure: visionFailure
        ) { progress(0.6 + 0.2 * $0, "Refining sign boundaries…") }
        guard !Task.isCancelled else { return ([], 0) }

        beginAccurate()
        let workers = min(4, max(1, ProcessInfo.processInfo.activeProcessorCount / 2))
        let cues = await withTaskGroup(of: (Int, CachedStage1Cue?).self) { group in
            func add(_ position: Int) {
                group.addTask {
                    guard !Task.isCancelled else { return (position, nil) }
                    return (position, await readSign(
                        signs[position], index: startingCueIndex + position, request: request, exclusionMasks: exclusionMasks,
                        maxVideoMs: maxVideoMs, languages: signLanguages, customWords: customWords,
                        preferVideoToolbox: preferVideoToolbox, cacheManager: cacheManager,
                        processBox: processBox, visionFailure: visionFailure
                    ))
                }
            }
            for position in 0..<min(workers, signs.count) { add(position) }
            var next = min(workers, signs.count), finished = 0
            var cues = [CachedStage1Cue?](repeating: nil, count: signs.count)
            while let (position, cue) = await group.next() {
                cues[position] = cue
                finished += 1
                progress(0.8 + 0.2 * Double(finished) / Double(signs.count), "Reading sign \(finished) / \(signs.count)…")
                if Task.isCancelled || visionFailure.hasFailed {
                    group.cancelAll()
                    break
                }
                if next < signs.count {
                    add(next)
                    next += 1
                }
            }
            return cues.compactMap(\.self)
        }
        return Task.isCancelled ? ([], 0) : (cues, signs.count - cues.count)
    }

    /// Reads the sign in a clean image of its own box. Returns nil when that image shows no sign after all.
    private nonisolated static func readSign(
        _ sign: DynamicSign, index: Int, request: Stage1RunRequest, exclusionMasks: [CropNormRect],
        maxVideoMs: Int, languages: [String], customWords: [String], preferVideoToolbox: Bool,
        cacheManager: StageCacheManager, processBox: ActiveProcessBox,
        visionFailure: Stage1VisionFailure
    ) async -> CachedStage1Cue? {
        let start = min(sign.startMs, max(0, maxVideoMs - 1)), end = max(start + 1, min(sign.endMs, maxVideoMs))
        var text = sign.text, confidence = sign.confidence, filename: String?
        if let crop = compositeCrop(
            timestampsMs: TemporalMedianCompositor.sampleTimestampsMs(startMs: start, endMs: end, maxFrames: 5),
            zoneRect: sign.cropRect, exclusionMasks: exclusionMasks, preferVideoToolbox: preferVideoToolbox,
            request: request, processBox: processBox
        ) {
            let filter = request.engines.stage1TypesetScriptFilter
            guard let reading = await visionFailure.capture(accurateReads, {
                try recognizeText(in: crop.image, recognitionLanguages: languages, customWords: customWords)
            }) else { return nil }
            // The clean image shows whether letters were part of the artwork.
            guard !SubtitleNoiseFilter.isNoise(reading.text), TypesetSweepFilter.passesScriptFilter(reading.text, filter: filter),
                  !DynamicSignTracker.isCredit(reading.text, filter: filter),
                  CueClusterer.textSimilarity(reading.text, sign.text) >= 0.35 else { return nil }
            (text, confidence) = (reading.text, reading.confidence)
            let name = String(format: "typeset_%04d.png", index)
            if (try? TemporalMedianCompositor.saveCropPNG(
                crop.image, filename: name, jobUID: request.jobUID, cacheManager: cacheManager
            )) != nil { filename = name }
        }
        guard !Task.isCancelled else { return nil }
        return CachedStage1Cue(
            id: sign.id, index: index, startMs: start, endMs: end, zone: .top, rawText: text, cropFilename: filename,
            effectiveCropRect: sign.cropRect, isTypesetSweepProbe: true, typesetBounds: sign.bounds, confidence: confidence
        )
    }

    /// Reads the whole picture at `fps` and follows every text in it. Only text boxes are kept between frames.
    private nonisolated static func trackSigns(
        request: Stage1RunRequest,
        exclusionMasks: [CropNormRect],
        fps: Double,
        stepMs: Int,
        languages: [String],
        customWords: [String],
        beginAccurate: @escaping @Sendable () -> Void,
        useVideoToolbox: Bool,
        processBox: ActiveProcessBox,
        visionFailure: Stage1VisionFailure,
        progress: @escaping @Sendable (_ fraction: Double) -> Void
    ) async -> [DynamicSign] {
        let size = TypesetSweepFFmpeg.outputDimensions(
            codedWidth: request.codedWidth, codedHeight: request.codedHeight,
            sampleAspectRatio: request.sampleAspectRatio, maxHeight: 720
        )
        let bytesPerFrame = size.width * size.height * 4
        guard !Task.isCancelled else { return [] }
        let filter = request.engines.stage1TypesetScriptFilter
        var tracker = DynamicSignTracker(
            stepMs: stepMs, zones: [request.preset.bottomZone] + (request.preset.hasTopZone ? [request.preset.topZone] : []),
            exclusionMasks: exclusionMasks, scriptFilter: filter, aspectRatio: Double(size.width) / Double(size.height)
        )

        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: request.ffmpegPath)
        process.arguments = TypesetSweepFFmpeg.streamArguments(
            videoPath: request.videoPath, exclusionMasks: exclusionMasks,
            codedWidth: request.codedWidth, codedHeight: request.codedHeight, sampleAspectRatio: request.sampleAspectRatio,
            sweepFPS: fps, maxHeight: 720, useVideoToolbox: useVideoToolbox
        )
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return [] }
        processBox.register(process)
        let reader = pipe.fileHandleForReading
        defer {
            try? reader.close()
            ActiveProcessBox.terminateSafely(process)
            processBox.clearIfMatching(process)
        }

        let skipped = request.preset.skipOPEDChaptersInOCR ? ChapterHelper.skipIntervalsMs(from: request.probedChapters) : []
        let batchSize = max(1, min(8, 256 * 1024 * 1024 / bytesPerFrame - 3))
        let frameTotal = max(1, request.durationSeconds * fps)
        beginAccurate()
        var frameIndex = 0, isAtEnd = false
        var lastFrame = Data(), lastBoxes: [TypesetBoxObservation] = []
        while !isAtEnd, !Task.isCancelled, !visionFailure.hasFailed {
            var batch: [(timestampMs: Int, data: Data)] = []
            while batch.count < batchSize, !Task.isCancelled {
                guard let data = nextFrame(bytesPerFrame, from: reader.fileDescriptor) else {
                    isAtEnd = true
                    break
                }
                let time = Int((Double(frameIndex) * 1_000 / fps).rounded())
                frameIndex += 1
                progress(min(1, Double(frameIndex) / frameTotal))
                if !ChapterHelper.shouldSkip(timestampMs: time, skipIntervals: skipped) { batch.append((time, Data(data))) }
            }
            let frames = batch
            // Held pictures are common in animation and need no second reading.
            let isHeld = frames.indices.map { areFramesNearlyIdentical($0 == 0 ? lastFrame : frames[$0 - 1].data, frames[$0].data) }
            let results = await concurrentFrames(frames.count) { index -> [TypesetBoxObservation]? in
                guard !isHeld[index], !visionFailure.hasFailed else { return nil }
                return await visionFailure.capture(accurateReads) {
                    try textBoxes(
                        in: frames[index].data, size: size, timestampMs: frames[index].timestampMs,
                        languages: languages, customWords: customWords
                    )
                }
            }
            for index in frames.indices {
                if !isHeld[index] { lastBoxes = results[index] ?? [] }
                tracker.consume(timestampMs: frames[index].timestampMs, boxes: lastBoxes)
            }
            lastFrame = frames.last?.data ?? lastFrame
        }
        guard !Task.isCancelled, !visionFailure.hasFailed else { return [] }
        if frameIndex == 0, useVideoToolbox {
            return await trackSigns(
                request: request, exclusionMasks: exclusionMasks, fps: fps, stepMs: stepMs,
                languages: languages, customWords: customWords, beginAccurate: beginAccurate,
                useVideoToolbox: false, processBox: processBox, visionFailure: visionFailure, progress: progress
            )
        }
        return tracker.finish()
    }

    private nonisolated static func textBoxes(
        in rgba: Data, size: (width: Int, height: Int), timestampMs: Int, languages: [String], customWords: [String]
    ) throws -> [TypesetBoxObservation] {
        try autoreleasepool {
            guard let image = FFmpegStage1Pipeline.makeCGImage(fromRGBA: rgba, width: size.width, height: size.height) else { return [] }
            let minTextHeight = Stage1VisionSupport.adaptiveMinimumTextHeight(
                originalCropHeight: size.height, paddedVisionHeight: size.height, scale: 1, targetGlyphPx: 12.0
            )
            return try textObservations(in: image) { request in
                // The fast level misses outlined text over a moving picture and reads Latin letters into Japanese.
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.minimumTextHeight = minTextHeight
                request.recognitionLanguages = languages
                request.customWords = customWords
            }.compactMap { observation in
                let candidates = observation.topCandidates(3).map {
                    VisionTextCandidate(text: $0.string, confidence: Double($0.confidence))
                }
                guard let best = Stage1VisionSupport.selectBestCandidate(from: candidates, confirmedTerms: customWords) else {
                    return nil
                }
                let box = NormalizedTextBox.fromVisionBoundingBox(observation.boundingBox)
                return TypesetBoxObservation(
                    timestampMs: timestampMs, text: best.text,
                    confidence: best.confidence, boundingBox: CropNormRect(x: box.x, y: box.y, width: box.width, height: box.height)
                )
            }
        }
    }
}
