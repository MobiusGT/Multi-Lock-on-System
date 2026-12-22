import CoreGraphics
import Dispatch
import Foundation
import MultiLockOnSystemKit
import os
import Vision

private typealias CropNormRect = MultiLockOnSystemKit.NormalizedRect

/// Snapshot of live Stage 1 progress streamed from the background worker to the main actor.
struct Stage1ProgressUpdate: Equatable, Sendable {
    let scannedFrames: Int
    let totalFrames: Int
    let fraction: Double
    let message: String
    let watchdogEvent: Stage1Watchdog.Event

    nonisolated init(
        scannedFrames: Int,
        totalFrames: Int,
        fraction: Double? = nil,
        message: String,
        watchdogEvent: Stage1Watchdog.Event = .progress
    ) {
        self.watchdogEvent = watchdogEvent
        self.scannedFrames = scannedFrames
        self.totalFrames = totalFrames
        if let fraction {
            self.fraction = min(max(0.0, fraction), 1.0)
        } else if totalFrames > 0 {
            self.fraction = min(max(0.0, Double(scannedFrames) / Double(totalFrames)), 1.0)
        } else {
            self.fraction = 0
        }
        self.message = message
    }
}

/// Pure Sendable input bundle passed into off-main Stage 1 execution.
struct Stage1RunRequest: Sendable {
    let jobUID: UUID
    let videoPath: String
    let codedWidth: Int
    let codedHeight: Int
    let sampleAspectRatio: String
    let frameRate: Double
    let durationSeconds: Double
    let preset: ShowPresetSnapshot
    let engines: EngineConfiguration
    let ffmpegPath: String
    let cacheRootDirectory: URL
    let stage1Fingerprint: String
    let probedChapters: [MediaChapter]

    nonisolated init(
        jobUID: UUID,
        videoPath: String,
        codedWidth: Int,
        codedHeight: Int,
        sampleAspectRatio: String,
        frameRate: Double,
        durationSeconds: Double,
        preset: ShowPresetSnapshot,
        engines: EngineConfiguration,
        ffmpegPath: String,
        cacheRootDirectory: URL,
        stage1Fingerprint: String,
        probedChapters: [MediaChapter] = []
    ) {
        self.jobUID = jobUID
        self.videoPath = videoPath
        self.codedWidth = codedWidth
        self.codedHeight = codedHeight
        self.sampleAspectRatio = sampleAspectRatio
        self.frameRate = frameRate
        self.durationSeconds = durationSeconds
        self.preset = preset
        self.engines = engines
        self.ffmpegPath = ffmpegPath
        self.cacheRootDirectory = cacheRootDirectory
        self.stage1Fingerprint = stage1Fingerprint
        self.probedChapters = probedChapters
    }
}

/// Completed Stage 1 output returned back to the main actor.
struct Stage1RunOutcome: Sendable {
    let cues: [CachedStage1Cue]
    let scannedFrames: Int
    let usedCache: Bool
    let wasCancelled: Bool
    let scanDurationSeconds: Double
    let refineDurationSeconds: Double
    let typesetSweepDurationSeconds: Double
    /// Detections dropped because they were grain, line art or stray marks instead of subtitles.
    let filteredNoiseCount: Int

    nonisolated init(
        cues: [CachedStage1Cue],
        scannedFrames: Int,
        usedCache: Bool,
        wasCancelled: Bool,
        scanDurationSeconds: Double = 0,
        refineDurationSeconds: Double = 0,
        typesetSweepDurationSeconds: Double = 0,
        filteredNoiseCount: Int = 0
    ) {
        self.cues = cues
        self.scannedFrames = scannedFrames
        self.usedCache = usedCache
        self.wasCancelled = wasCancelled
        self.scanDurationSeconds = scanDurationSeconds
        self.refineDurationSeconds = refineDurationSeconds
        self.typesetSweepDurationSeconds = typesetSweepDurationSeconds
        self.filteredNoiseCount = filteredNoiseCount
    }
}

enum Stage1RunnerError: Error, LocalizedError, Sendable {
    case missingFFmpeg
    case videoFileMissing(String)
    case unsupportedEngine(String)
    case ffmpegFailed(Int32)
    case timingPassFailed
    case textRecognitionFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingFFmpeg:
            "ffmpeg was not found. Install or locate ffmpeg in Settings > Dependencies."
        case .videoFileMissing(let path):
            "Source video file does not exist at \(path)."
        case .unsupportedEngine(let name):
            "\(name) requires the Milestone 4 Python worker. Switch Stage 1 to Apple Vision or Frame-Delta."
        case .ffmpegFailed(let code):
            "ffmpeg exited with status \(code) while scanning Stage 1 frames."
        case .timingPassFailed:
            "ffmpeg read no frames while timing the cues. No cues were saved. Check that the video plays, then extract again."
        case .textRecognitionFailed(let detail):
            "Apple Vision could not read text (\(detail)). No cues were saved, so none are missing. Low disk space can cause this. Free up space, reopen Multi Lock-on System and extract again."
        }
    }
}

/// Single-frame OCR output returned by Apple Vision off the main actor.
struct VisionOCRResult: Sendable {
    let text: String
    let confidence: Double
    let textBoxes: [NormalizedTextBox]
    /// True when Vision read something, but nothing in it looks like a subtitle.
    var isNoise = false
}

/// Executes Stage 1 cue detection completely off the main actor:
/// streams masked (`drawbox`), cropped raw RGBA frames from `ffmpeg` into Apple Vision
/// (`VNRecognizeTextRequest`, `.accurate`) or Frame-Delta, detects edge-clipped bounding boxes
/// via `EdgeClipDetector`, clusters consecutive frames via `CueClusterer`, finds exact cue times in one
/// sequential pass (`alignTiming`), and responds to `Stop` (`⌘.`) within 1 second by terminating the
/// active `ffmpeg` child process immediately.
enum Stage1Runner {
    nonisolated static func run(
        request: Stage1RunRequest,
        processBox: ActiveProcessBox,
        onProgress: @escaping @Sendable (Stage1ProgressUpdate) -> Void
    ) async throws -> Stage1RunOutcome {
        guard FileManager.default.isExecutableFile(atPath: request.ffmpegPath) else {
            throw Stage1RunnerError.missingFFmpeg
        }
        guard FileManager.default.fileExists(atPath: request.videoPath) else {
            throw Stage1RunnerError.videoFileMissing(request.videoPath)
        }
        if request.engines.stage1Engine == .paddleOCR {
            throw Stage1RunnerError.unsupportedEngine("PaddleOCR Local Stage 1")
        }

        let zones: [(ZoneKind, CropNormRect)] = request.preset.hasTopZone
            ? [(.bottom, request.preset.bottomZone), (.top, request.preset.topZone)]
            : [(.bottom, request.preset.bottomZone)]

        let masks = request.preset.exclusionMasks.map(\.rect)
        let scanFPS = min(max(0.5, request.engines.stage1ScanFPS), 30.0)
        let estimatedPerZone = max(1, Int((max(0.25, request.durationSeconds) * scanFPS).rounded(.up)))
        let totalEstimatedFrames = estimatedPerZone * zones.count

        var allClustered: [ClusteredCue] = []
        var totalScanned = 0
        var filteredNoise = 0
        var useVideoToolboxForRun = true
        let isFrameDelta = request.engines.stage1Engine == .frameDelta
        let visionFailure = Stage1VisionFailure()
        let scanStart = ContinuousClock.now
        let accurateStarted = OSAllocatedUnfairLock(initialState: false)
        let beginAccurate: @Sendable () -> Void = {
            let first = accurateStarted.withLock { started in
                guard !started else { return false }
                started = true
                return true
            }
            if first {
                onProgress(Stage1ProgressUpdate(scannedFrames: 0, totalFrames: totalEstimatedFrames, fraction: 0.01,
                                                message: "Starting accurate text recognition…", watchdogEvent: .accurateStartup))
            }
        }

        if request.preset.skipOPEDChaptersInOCR,
           let skipSummary = ChapterHelper.formatSkipSummary(from: request.probedChapters)
        {
            onProgress(
                Stage1ProgressUpdate(
                    scannedFrames: 0,
                    totalFrames: totalEstimatedFrames,
                    fraction: 0.01,
                    message: skipSummary, watchdogEvent: .message
                )
            )
        }

        for (zoneIndex, (zoneKind, zoneRect)) in zones.enumerated() {
            if Task.isCancelled {
                return Stage1RunOutcome(cues: [], scannedFrames: totalScanned, usedCache: false, wasCancelled: true)
            }

            let zoneOffset = zoneIndex * estimatedPerZone
            // Reading frames takes most of the time. The timing pass only decodes.
            let zoneShare = 0.65 / Double(zones.count)
            let zoneStart = zoneShare * Double(zoneIndex), timingStart = zoneStart + zoneShare * 0.8
            let (samples, usedVT, noiseCount) = try scanZone(
                request: request,
                zoneKind: zoneKind,
                zoneRect: zoneRect,
                exclusionMasks: masks,
                scanFPS: scanFPS,
                zoneOffset: zoneOffset,
                totalEstimatedFrames: totalEstimatedFrames,
                fractions: zoneStart...timingStart,
                preferVideoToolbox: useVideoToolboxForRun,
                processBox: processBox,
                beginAccurate: beginAccurate,
                onProgress: onProgress
            )
            useVideoToolboxForRun = usedVT
            totalScanned += samples.count
            filteredNoise += noiseCount

            if Task.isCancelled {
                return Stage1RunOutcome(cues: [], scannedFrames: totalScanned, usedCache: false, wasCancelled: true)
            }

            let stepMs = max(1, Int((1000.0 / scanFPS).rounded()))
            let clustered = CueClusterer.cluster(
                samples: samples,
                similarityThreshold: request.engines.stage1SimilarityThreshold,
                maxMergeGapMs: max(stepMs * 2, request.preset.timingRules.mergeGapThresholdMs),
                stepIntervalMs: stepMs,
                minDurationMs: 0,
                splitsOnAnyChange: !isFrameDelta
            )
            let scannedSoFar = totalScanned
            var timed = try alignTiming(
                of: clustered,
                request: request,
                zoneRect: zoneRect,
                exclusionMasks: masks,
                preferVideoToolbox: usedVT,
                processBox: processBox,
                visionFailure: visionFailure
            ) { fraction, timedCues in
                onProgress(Stage1ProgressUpdate(
                    scannedFrames: scannedSoFar, totalFrames: totalEstimatedFrames,
                    fraction: timingStart + zoneShare * 0.2 * fraction,
                    message: "Timing cue \(timedCues.formatted()) / \(clustered.count.formatted())…"
                ))
            }
            if Task.isCancelled {
                return Stage1RunOutcome(cues: [], scannedFrames: totalScanned, usedCache: false, wasCancelled: true)
            }
            if !isFrameDelta {
                let found = timed.count
                timed.removeAll { SubtitleNoiseFilter.isNoise($0.representativeText) }
                var dropped = found - timed.count
                timed = CueCoalescingEngine.combined(timed)
                let combined = timed.count
                timed.removeAll { SubtitleNoiseFilter.isPhantom($0) }
                dropped += combined - timed.count
                filteredNoise += dropped
            }
            allClustered.append(contentsOf: timed)
        }

        let scanDuration = ContinuousClock.now - scanStart
        let scanDurationSeconds = Double(scanDuration.components.seconds) + Double(scanDuration.components.attoseconds) / 1e18

        allClustered.sort { lhs, rhs in
            if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
            return lhs.zone == .bottom && rhs.zone == .top
        }

        let refineStart = ContinuousClock.now

        let cacheManager = StageCacheManager(rootDirectory: request.cacheRootDirectory)
        let cropsDir = cacheManager.stage1CropsDirectory(for: request.jobUID)
        try? FileManager.default.removeItem(at: cropsDir)
        try FileManager.default.createDirectory(at: cropsDir, withIntermediateDirectories: true)

        let maxVideoMs = max(1, Int((max(0.1, request.durationSeconds) * 1000.0).rounded()))
        let cueCount = allClustered.count
        var cachedCues: [CachedStage1Cue] = []
        cachedCues.reserveCapacity(cueCount)

        let scanned = totalScanned

        // Bounded 4-way concurrent temporal-median compositing and reading so 24-minute episodes
        // saturate Apple Silicon decode + Vision cores while keeping memory strictly bounded.
        if cueCount > 0 {
            let maxConcurrentCues = refinementWorkers(request)
            let completedCounter = OSAllocatedUnfairLock<Int>(initialState: 0)
            let useVT = useVideoToolboxForRun
            let clusteredSnapshot = allClustered

            var indexedResults: [(Int, CachedStage1Cue)] = []
            indexedResults.reserveCapacity(cueCount)

            await withTaskGroup(of: (Int, CachedStage1Cue)?.self) { group in
                var nextIdx = 0
                let initialBatch = min(maxConcurrentCues, cueCount)
                for _ in 0..<initialBatch {
                    let idx = nextIdx
                    nextIdx += 1
                    let cue = clusteredSnapshot[idx]
                    let baseZone = (cue.zone == .top && request.preset.hasTopZone)
                        ? request.preset.topZone
                        : request.preset.bottomZone
                    group.addTask {
                        guard !Task.isCancelled else { return nil }
                        let refined = await refineAndCompositeCue(
                            cue: cue,
                            cueIndex: idx + 1,
                            beginAccurate: beginAccurate,
                            baseZone: baseZone,
                            exclusionMasks: masks,
                            maxVideoMs: maxVideoMs,
                            useVideoToolbox: useVT,
                            request: request,
                            cacheManager: cacheManager,
                            processBox: processBox,
                            visionFailure: visionFailure
                        )
                        return (idx, refined)
                    }
                }

                while let item = await group.next() {
                    if let item {
                        indexedResults.append(item)
                        let done = completedCounter.withLock { c -> Int in
                            c += 1
                            return c
                        }
                        let refineFraction = 0.65 + (0.25 * (Double(done) / Double(max(1, cueCount))))
                        onProgress(
                            Stage1ProgressUpdate(
                                scannedFrames: totalScanned,
                                totalFrames: max(1, totalScanned),
                                fraction: refineFraction,
                                message: "Refining cue \(done) / \(cueCount)…"
                            )
                        )
                    }
                    if Task.isCancelled || visionFailure.hasFailed {
                        group.cancelAll()
                        break
                    }
                    if nextIdx < cueCount {
                        let idx = nextIdx
                        nextIdx += 1
                        let cue = clusteredSnapshot[idx]
                        let baseZone = (cue.zone == .top && request.preset.hasTopZone)
                            ? request.preset.topZone
                            : request.preset.bottomZone
                        group.addTask {
                            guard !Task.isCancelled else { return nil }
                            let refined = await refineAndCompositeCue(
                                cue: cue,
                                cueIndex: idx + 1,
                                beginAccurate: beginAccurate,
                                baseZone: baseZone,
                                exclusionMasks: masks,
                                maxVideoMs: maxVideoMs,
                                useVideoToolbox: useVT,
                                request: request,
                                cacheManager: cacheManager,
                                processBox: processBox,
                                visionFailure: visionFailure
                            )
                            return (idx, refined)
                        }
                    }
                }
            }

            if Task.isCancelled {
                return Stage1RunOutcome(cues: [], scannedFrames: totalScanned, usedCache: false, wasCancelled: true)
            }
            try visionFailure.check()
            indexedResults.sort { $0.0 < $1.0 }
            let read = indexedResults.map(\.1)
            let confirmed = read.filter { !$0.isNoise }
            filteredNoise += read.count - confirmed.count
            cachedCues = isFrameDelta ? confirmed : combineRepeatedCues(confirmed, in: cropsDir)
        }

        let refineDuration = ContinuousClock.now - refineStart
        let refineDurationSeconds = Double(refineDuration.components.seconds) + Double(refineDuration.components.attoseconds) / 1e18
        var typesetSweepDurationSeconds = 0.0

        // S-019a: Fast sparse full-episode Typeset & Missing-Text Sweep (720p, Bottom/Top + Masks blacked out).
        if request.engines.stage1TypesetSweepEnabled,
           request.engines.stage1Engine != .frameDelta,
           !Task.isCancelled
        {
            let sweepStart = ContinuousClock.now
            let sweepProgress: @Sendable () -> Void = {
                onProgress(Stage1ProgressUpdate(scannedFrames: scanned, totalFrames: max(1, scanned),
                                                fraction: 0.90, message: "Running full-frame Typeset Sweep…"))
            }
            sweepProgress()
            let (sweepCues, sweepNoise) = await runTypesetSweep(
                request: request,
                existingCues: cachedCues,
                exclusionMasks: masks,
                maxVideoMs: maxVideoMs,
                startingCueIndex: cachedCues.count + 1,
                beginAccurate: beginAccurate,
                progress: sweepProgress,
                preferVideoToolbox: useVideoToolboxForRun,
                cacheManager: cacheManager,
                processBox: processBox,
                visionFailure: visionFailure
            )
            if Task.isCancelled {
                return Stage1RunOutcome(cues: [], scannedFrames: totalScanned, usedCache: false, wasCancelled: true)
            }
            try visionFailure.check()
            filteredNoise += sweepNoise
            if !sweepCues.isEmpty {
                cachedCues.append(contentsOf: sweepCues)
                cachedCues.sort { lhs, rhs in
                    if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
                    return !lhs.isTypesetSweepProbe && rhs.isTypesetSweepProbe
                }
                for i in cachedCues.indices {
                    cachedCues[i].index = i + 1
                }
            }
            let sweepDuration = ContinuousClock.now - sweepStart
            typesetSweepDurationSeconds = Double(sweepDuration.components.seconds) + Double(sweepDuration.components.attoseconds) / 1e18
        }

        try cacheManager.saveStage1Cues(
            cachedCues,
            fingerprint: request.stage1Fingerprint,
            jobUID: request.jobUID
        )

        onProgress(
            Stage1ProgressUpdate(
                scannedFrames: totalScanned,
                totalFrames: max(1, totalScanned),
                fraction: 1.0,
                message: "Stage 1 complete (\(cachedCues.count) cues)"
            )
        )

        return Stage1RunOutcome(
            cues: cachedCues,
            scannedFrames: totalScanned,
            usedCache: false,
            wasCancelled: false,
            scanDurationSeconds: scanDurationSeconds,
            refineDurationSeconds: refineDurationSeconds,
            typesetSweepDurationSeconds: typesetSweepDurationSeconds,
            filteredNoiseCount: filteredNoise
        )
    }

    /// The accurate reading can show that two cues hold the same line after all. Keeps the crop with the full text.
    private nonisolated static func combineRepeatedCues(_ cues: [CachedStage1Cue], in cropsDirectory: URL) -> [CachedStage1Cue] {
        let found = CueCoalescingEngine.automaticCombinations(in: cues.map {
            CoalescingCue(id: $0.id, startMs: $0.startMs, endMs: $0.endMs, zone: $0.zone, text: $0.rawText, confidence: $0.confidence)
        })
        guard !found.isEmpty else { return cues }
        let byID = Dictionary(uniqueKeysWithValues: cues.map { ($0.id, $0) })
        let starts = Dictionary(uniqueKeysWithValues: found.map { ($0.ids[0], $0) })
        let absorbed = Set(found.flatMap { $0.ids.dropFirst() })
        for combination in found {
            for id in combination.ids where id != combination.sourceIDs[0] {
                guard let name = byID[id]?.cropFilename else { continue }
                try? FileManager.default.removeItem(at: cropsDirectory.appending(path: name, directoryHint: .notDirectory))
            }
        }
        var combined = cues.filter { !absorbed.contains($0.id) }.map { cue in
            guard let combination = starts[cue.id], var source = byID[combination.sourceIDs[0]] else { return cue }
            source.id = cue.id
            source.startMs = combination.startMs
            source.endMs = combination.endMs
            source.rawText = combination.text
            return source
        }
        for index in combined.indices { combined[index].index = index + 1 }
        return combined
    }

    // MARK: - S-015 Temporal-Median Crop, Reading & Auto-Expand

    /// How many cues to refine at once. Each one holds up to eight frames while it is composed.
    private nonisolated static func refinementWorkers(_ request: Stage1RunRequest) -> Int {
        let zones = request.preset.hasTopZone
            ? [request.preset.bottomZone, request.preset.topZone] : [request.preset.bottomZone]
        let bytes = zones.map { zone in
            let size = FFmpegStage1Pipeline.outputDimensions(
                for: zone, codedWidth: request.codedWidth, codedHeight: request.codedHeight,
                sampleAspectRatio: request.sampleAspectRatio
            )
            return max(1, size.width * size.height * 4)
        }.max() ?? 1
        let slots = min(16, 256 * 1024 * 1024 / bytes)
        return max(1, min(4, ProcessInfo.processInfo.activeProcessorCount / 2, slots / 8))
    }

    private nonisolated static func refineAndCompositeCue(
        cue: ClusteredCue,
        cueIndex: Int,
        beginAccurate: @Sendable () -> Void,
        baseZone: CropNormRect,
        exclusionMasks: [CropNormRect],
        maxVideoMs: Int,
        useVideoToolbox: Bool,
        request: Stage1RunRequest,
        cacheManager: StageCacheManager,
        processBox: ActiveProcessBox,
        visionFailure: Stage1VisionFailure
    ) async -> CachedStage1Cue {
        let isFrameDelta = request.engines.stage1Engine == .frameDelta
        let minFrameMs = max(1, Int((1000.0 / FFmpegFrameCommand.sanitizedFPS(request.frameRate)).rounded()))
        let finalStartMs = min(cue.startMs, max(0, maxVideoMs - minFrameMs))
        let finalEndMs = max(finalStartMs + minFrameMs, min(maxVideoMs, cue.endMs))

        // 1. Extract 3–5 middle frames in a single ffmpeg call and composite full-color RGB temporal median.
        let middleTimestamps = TemporalMedianCompositor.sampleTimestampsMs(
            startMs: cue.completeTextMs?.lowerBound ?? finalStartMs,
            endMs: cue.completeTextMs?.upperBound ?? finalEndMs,
            maxFrames: 5
        )

        var effectiveRect = baseZone
        var wasAutoExpanded = false
        var finalText = cue.representativeText
        var finalConfidence = cue.confidence
        var recordedClippedEdges = cue.clippedEdges
        var activeClippedEdges = cue.clippedEdges
        var isUnconfirmed = false

        var composited = compositeCrop(
            timestampsMs: middleTimestamps,
            zoneRect: effectiveRect,
            exclusionMasks: exclusionMasks,
            preferVideoToolbox: useVideoToolbox,
            request: request,
            processBox: processBox
        )

        if let initialCrop = composited, !isFrameDelta, !Task.isCancelled {
            beginAccurate()
            let reading: (VisionOCRResult, EdgeClipReport)? = autoreleasepool {
                guard let ocr = visionFailure.capture({
                    try recognizeText(
                        in: initialCrop.image,
                        sourceLanguage: request.preset.sourceLanguage,
                        level: .accurate
                    )
                }) else { return nil }
                let report = EdgeClipDetector.detectClippedEdges(
                    textBoxes: ocr.textBoxes,
                    activeZone: effectiveRect,
                    exclusionMasks: exclusionMasks,
                    margin: request.engines.stage1EdgeClipMargin
                )
                return (ocr, report)
            }
            if let (ocr, report) = reading {
                if ocr.text.isEmpty {
                    // Up to three letters that the clean image does not show came from the background.
                    isUnconfirmed = SubtitleNoiseFilter.letterCount(cue.representativeText) <= 3 && cue.sampleTimestampsMs.count < 3
                } else {
                    // The median image is cleaner than any scanned frame, so it counts as much as half of them.
                    let votes = cue.readings.map { (text: $0.rawText, weight: max(0.05, $0.confidence)) }
                    let weight = ocr.confidence * (1 + Double(votes.count) / 2)
                    finalText = CueCoalescingEngine.cleanestText(votes + [(text: ocr.text, weight: weight)])
                    if finalText == ocr.text { finalConfidence = ocr.confidence }
                }
                activeClippedEdges.formUnion(report.touchedEdges)
                recordedClippedEdges.formUnion(report.touchedEdges)
            }
        }

        // 2. Auto-Expand Crop on Clipped Text: expand ONLY touched edge(s) (+15% V / +10% H),
        // preserving all red Exclusion Masks, up to stage1MaxAutoExpandSteps until unclipped.
        if request.engines.stage1AutoExpandEnabled && !activeClippedEdges.isEmpty {
            let maxSteps = max(1, min(request.engines.stage1MaxAutoExpandSteps, 4))
            for _ in 0..<maxSteps {
                if Task.isCancelled || activeClippedEdges.isEmpty { break }

                let expanded = effectiveRect.expandedForClippedEdges(
                    activeClippedEdges,
                    verticalPadFraction: 0.15,
                    horizontalPadFraction: 0.10
                )
                guard expanded != effectiveRect else { break }

                guard let expandedCrop = compositeCrop(
                    timestampsMs: middleTimestamps,
                    zoneRect: expanded,
                    exclusionMasks: exclusionMasks,
                    preferVideoToolbox: useVideoToolbox,
                    request: request,
                    processBox: processBox
                ) else {
                    break
                }

                effectiveRect = expanded
                wasAutoExpanded = true
                composited = expandedCrop

                if !isFrameDelta && !Task.isCancelled {
                    let reading: (VisionOCRResult, EdgeClipReport)? = autoreleasepool {
                        guard let ocr = visionFailure.capture({
                            try recognizeText(in: expandedCrop.image, sourceLanguage: request.preset.sourceLanguage)
                        }) else { return nil }
                        let nextReport = EdgeClipDetector.detectClippedEdges(
                            textBoxes: ocr.textBoxes,
                            activeZone: effectiveRect,
                            exclusionMasks: exclusionMasks,
                            margin: request.engines.stage1EdgeClipMargin
                        )
                        return (ocr, nextReport)
                    }
                    guard let (ocr, nextReport) = reading else { break }
                    if !ocr.text.isEmpty {
                        isUnconfirmed = false
                        finalText = ocr.text
                        finalConfidence = ocr.confidence
                    }
                    activeClippedEdges = nextReport.touchedEdges
                    recordedClippedEdges.formUnion(nextReport.touchedEdges)
                    if !nextReport.isClipped {
                        break
                    }
                } else {
                    break
                }
            }
        }

        // 3. Save full-color lossless RGB PNG crop inside jobs/<jobID>/stage1/crops/.
        let isNoise = !isFrameDelta && (isUnconfirmed || SubtitleNoiseFilter.isNoise(finalText))
        var savedFilename: String? = nil
        if let finalCrop = composited, !isNoise, !Task.isCancelled {
            let filename = String(format: "cue_%04d.png", cueIndex)
            if (try? TemporalMedianCompositor.saveCropPNG(
                finalCrop.image,
                filename: filename,
                jobUID: request.jobUID,
                cacheManager: cacheManager
            )) != nil {
                savedFilename = filename
            }
        }

        let edgeNames = CropEdge.allCases.filter { recordedClippedEdges.contains($0) }.map(\.rawValue)
        return CachedStage1Cue(
            id: cue.id,
            index: cueIndex,
            startMs: finalStartMs,
            endMs: finalEndMs,
            zone: cue.zone,
            rawText: finalText,
            cropFilename: savedFilename,
            effectiveCropRect: effectiveRect,
            wasAutoExpanded: wasAutoExpanded,
            clippedEdges: edgeNames,
            // Reserved as a safety-net flag for Stage 2's VLM if text remains clipped after auto-expand.
            isTextClipped: false,
            isNoise: isNoise,
            confidence: finalConfidence
        )
    }

    /// Re-extracts a directional padded temporal-median crop PNG for a cue flagged `is_text_clipped`
    /// by Stage 2's VLM safety net (`+18%` vertical / `+12%` horizontal, clamped to video bounds
    /// while preserving all red Exclusion Masks).
    nonisolated static func extractPaddedRecropPNG(
        videoPath: String,
        codedWidth: Int,
        codedHeight: Int,
        sampleAspectRatio: String,
        durationSeconds: Double,
        ffmpegPath: String,
        jobUID: UUID,
        cueID: UUID,
        startMs: Int,
        endMs: Int,
        currentRect: MultiLockOnSystemKit.NormalizedRect,
        exclusionMasks: [MultiLockOnSystemKit.NormalizedRect],
        cacheRootDirectory: URL,
        processBox: ActiveProcessBox = ActiveProcessBox()
    ) -> (cropFilename: String, cropPath: String, effectiveRect: MultiLockOnSystemKit.NormalizedRect)? {
        guard FileManager.default.isExecutableFile(atPath: ffmpegPath),
              FileManager.default.fileExists(atPath: videoPath)
        else { return nil }

        let expanded = currentRect.expandedForClippedEdges(
            Set(CropEdge.allCases),
            verticalPadFraction: 0.18,
            horizontalPadFraction: 0.12
        )
        guard expanded != currentRect else { return nil }

        let dummyRequest = Stage1RunRequest(
            jobUID: jobUID,
            videoPath: videoPath,
            codedWidth: codedWidth,
            codedHeight: codedHeight,
            sampleAspectRatio: sampleAspectRatio,
            frameRate: 24.0,
            durationSeconds: durationSeconds,
            preset: ShowPresetSnapshot(
                sourceLanguage: "jpn",
                bottomZone: expanded,
                hasTopZone: false,
                topZone: .defaultTopZone,
                exclusionMasks: [],
                styleSampleFilenames: [],
                timingRules: .default,
                glossaryEntries: []
            ),
            engines: EngineConfiguration(),
            ffmpegPath: ffmpegPath,
            cacheRootDirectory: cacheRootDirectory,
            stage1Fingerprint: ""
        )

        let timestamps = TemporalMedianCompositor.sampleTimestampsMs(
            startMs: startMs,
            endMs: endMs,
            maxFrames: 5
        )
        guard let composited = compositeCrop(
            timestampsMs: timestamps,
            zoneRect: expanded,
            exclusionMasks: exclusionMasks,
            request: dummyRequest,
            processBox: processBox
        ) else {
            return nil
        }

        let cacheManager = StageCacheManager(rootDirectory: cacheRootDirectory)
        let filename = CropPathResolver.recropFilename(for: cueID)
        guard let savedURL = try? TemporalMedianCompositor.saveCropPNG(
            composited.image,
            filename: filename,
            jobUID: jobUID,
            cacheManager: cacheManager
        ) else {
            return nil
        }
        return (filename, savedURL.path, expanded)
    }

    /// Extracts a masked full-frame + zone midpoint snapshot PNG (`probe_<cue UUID>.png`) for S-020
    /// audio-driven Missing-Line Gap probes so Stage 2's VLM can inspect both the primary subtitle
    /// zone and any floating screen text at the midpoint of an uncovered spoken interval.
    nonisolated static func extractMissingLineProbePNG(
        videoPath: String,
        codedWidth: Int,
        codedHeight: Int,
        sampleAspectRatio: String,
        durationSeconds: Double,
        ffmpegPath: String,
        jobUID: UUID,
        cueID: UUID,
        midpointMs: Int,
        exclusionMasks: [MultiLockOnSystemKit.NormalizedRect],
        cacheRootDirectory: URL,
        processBox: ActiveProcessBox = ActiveProcessBox()
    ) -> (cropFilename: String, cropPath: String, effectiveRect: MultiLockOnSystemKit.NormalizedRect)? {
        guard FileManager.default.isExecutableFile(atPath: ffmpegPath),
              FileManager.default.fileExists(atPath: videoPath)
        else { return nil }

        let fullFrame = MultiLockOnSystemKit.NormalizedRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)
        let dummyRequest = Stage1RunRequest(
            jobUID: jobUID,
            videoPath: videoPath,
            codedWidth: codedWidth,
            codedHeight: codedHeight,
            sampleAspectRatio: sampleAspectRatio,
            frameRate: 24.0,
            durationSeconds: durationSeconds,
            preset: ShowPresetSnapshot(
                sourceLanguage: "jpn",
                bottomZone: fullFrame,
                hasTopZone: false,
                topZone: .defaultTopZone,
                exclusionMasks: [],
                styleSampleFilenames: [],
                timingRules: .default,
                glossaryEntries: []
            ),
            engines: EngineConfiguration(),
            ffmpegPath: ffmpegPath,
            cacheRootDirectory: cacheRootDirectory,
            stage1Fingerprint: ""
        )

        let sec = min(max(0.0, Double(midpointMs) / 1000.0), max(0.0, durationSeconds - 0.005))
        guard let frame = extractSingleCroppedRGBA(
            request: dummyRequest,
            atSeconds: sec,
            zoneRect: fullFrame,
            exclusionMasks: exclusionMasks,
            processBox: processBox
        ),
        let cgImage = FFmpegStage1Pipeline.makeCGImage(
            fromRGBA: frame.data,
            width: frame.width,
            height: frame.height
        ) else {
            return nil
        }

        let cacheManager = StageCacheManager(rootDirectory: cacheRootDirectory)
        let filename = CropPathResolver.probeFilename(for: cueID)
        guard let savedURL = try? TemporalMedianCompositor.saveCropPNG(
            cgImage,
            filename: filename,
            jobUID: jobUID,
            cacheManager: cacheManager
        ) else {
            return nil
        }
        return (filename, savedURL.path, fullFrame)
    }

    private nonisolated static func compositeCrop(
        timestampsMs: [Int],
        zoneRect: CropNormRect,
        exclusionMasks: [CropNormRect],
        preferVideoToolbox: Bool = true,
        request: Stage1RunRequest,
        processBox: ActiveProcessBox
    ) -> CompositedCropResult? {
        guard !timestampsMs.isEmpty, !Task.isCancelled else { return nil }

        // Single-spawn range extraction for 2–5 middle frames instead of 5 separate ffmpeg seeks.
        if timestampsMs.count >= 2,
           let firstMs = timestampsMs.first,
           let lastMs = timestampsMs.last,
           lastMs > firstMs
        {
            let spanSec = Double(lastMs - firstMs) / 1000.0
            let startSec = min(max(0.0, Double(firstMs) / 1000.0), max(0.0, request.durationSeconds - 0.05))
            let sampleFPS = Double(timestampsMs.count - 1) / max(0.08, spanSec)
            if let range = extractCroppedFrameRange(
                request: request,
                startSeconds: startSec,
                durationSeconds: spanSec + 0.12,
                sampleFPS: sampleFPS,
                maxFrames: timestampsMs.count,
                zoneRect: zoneRect,
                exclusionMasks: exclusionMasks,
                preferVideoToolbox: preferVideoToolbox,
                processBox: processBox
            ), !range.frames.isEmpty {
                return autoreleasepool {
                    TemporalMedianCompositor.composite(
                        rgbaFrames: range.frames,
                        width: range.width,
                        height: range.height
                    )
                }
            }
        }

        // Fallback for single-frame / very short cues
        var frames: [Data] = []
        frames.reserveCapacity(timestampsMs.count)
        var frameW = 0
        var frameH = 0

        for tsMs in timestampsMs {
            guard !Task.isCancelled else { return nil }
            let sec = min(max(0.0, Double(tsMs) / 1000.0), max(0.0, request.durationSeconds - 0.005))
            if let extracted = extractSingleCroppedRGBA(
                request: request,
                atSeconds: sec,
                zoneRect: zoneRect,
                exclusionMasks: exclusionMasks,
                preferVideoToolbox: preferVideoToolbox,
                processBox: processBox
            ) {
                if frameW == 0 {
                    frameW = extracted.width
                    frameH = extracted.height
                }
                if extracted.width == frameW && extracted.height == frameH {
                    frames.append(extracted.data)
                }
            }
        }

        guard !frames.isEmpty, frameW > 0, frameH > 0 else { return nil }
        return autoreleasepool {
            TemporalMedianCompositor.composite(
                rgbaFrames: frames,
                width: frameW,
                height: frameH
            )
        }
    }

    private nonisolated static func extractCroppedFrameRange(
        request: Stage1RunRequest,
        startSeconds: Double,
        durationSeconds: Double,
        sampleFPS: Double?,
        maxFrames: Int,
        zoneRect: CropNormRect,
        exclusionMasks: [CropNormRect],
        preferVideoToolbox: Bool,
        processBox: ActiveProcessBox
    ) -> (frames: [Data], width: Int, height: Int)? {
        guard !Task.isCancelled else { return nil }
        if preferVideoToolbox,
           let hw = runCroppedFrameRangeFFmpeg(
               request: request,
               startSeconds: startSeconds,
               durationSeconds: durationSeconds,
               sampleFPS: sampleFPS,
               maxFrames: maxFrames,
               zoneRect: zoneRect,
               exclusionMasks: exclusionMasks,
               useVideoToolbox: true,
               processBox: processBox
           )
        {
            return hw
        }
        guard !Task.isCancelled else { return nil }
        return runCroppedFrameRangeFFmpeg(
            request: request,
            startSeconds: startSeconds,
            durationSeconds: durationSeconds,
            sampleFPS: sampleFPS,
            maxFrames: maxFrames,
            zoneRect: zoneRect,
            exclusionMasks: exclusionMasks,
            useVideoToolbox: false,
            processBox: processBox
        )
    }

    private nonisolated static func runCroppedFrameRangeFFmpeg(
        request: Stage1RunRequest,
        startSeconds: Double,
        durationSeconds: Double,
        sampleFPS: Double?,
        maxFrames: Int,
        zoneRect: CropNormRect,
        exclusionMasks: [CropNormRect],
        useVideoToolbox: Bool,
        processBox: ActiveProcessBox
    ) -> (frames: [Data], width: Int, height: Int)? {
        let dims = FFmpegStage1Pipeline.outputDimensions(
            for: zoneRect,
            codedWidth: request.codedWidth,
            codedHeight: request.codedHeight,
            sampleAspectRatio: request.sampleAspectRatio
        )
        let bytesPerFrame = dims.width * dims.height * 4
        guard bytesPerFrame > 0, maxFrames > 0, !Task.isCancelled else { return nil }

        let args = FFmpegStage1Pipeline.croppedFrameRangeArguments(
            videoPath: request.videoPath,
            startSeconds: startSeconds,
            durationSeconds: durationSeconds,
            sampleFPS: sampleFPS,
            maxFrames: maxFrames,
            zone: zoneRect,
            exclusionMasks: exclusionMasks,
            codedWidth: request.codedWidth,
            codedHeight: request.codedHeight,
            sampleAspectRatio: request.sampleAspectRatio,
            useVideoToolbox: useVideoToolbox
        )

        let process = Process()
        process.executableURL = URL(fileURLWithPath: request.ffmpegPath)
        process.arguments = args
        let outPipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outPipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        processBox.register(process)
        let reader = outPipe.fileHandleForReading
        defer {
            try? reader.close()
            ActiveProcessBox.terminateSafely(process)
            processBox.clearIfMatching(process)
        }

        if Task.isCancelled {
            return nil
        }

        var buffer = Data()
        buffer.reserveCapacity(bytesPerFrame * 2)
        var readOffset = 0
        var frames: [Data] = []
        frames.reserveCapacity(maxFrames)

        while frames.count < maxFrames {
            if Task.isCancelled {
                return nil
            }
            let chunk = autoreleasepool { reader.availableData }
            if chunk.isEmpty { break }
            buffer.append(chunk)

            while buffer.count - readOffset >= bytesPerFrame && frames.count < maxFrames {
                let start = buffer.startIndex + readOffset
                frames.append(Data(buffer[start..<(start + bytesPerFrame)]))
                readOffset += bytesPerFrame
            }
            if readOffset > 0 && (readOffset == buffer.count || readOffset >= bytesPerFrame * 2) {
                buffer.removeSubrange(buffer.startIndex..<(buffer.startIndex + readOffset))
                readOffset = 0
            }
        }

        if Task.isCancelled {
            return nil
        }
        try? reader.close()
        process.waitUntilExit()
        guard process.terminationStatus == 0, !frames.isEmpty else {
            return nil
        }
        return (frames, dims.width, dims.height)
    }

    private nonisolated static func extractSingleCroppedRGBA(
        request: Stage1RunRequest,
        atSeconds seconds: Double,
        zoneRect: CropNormRect,
        exclusionMasks: [CropNormRect],
        preferVideoToolbox: Bool = true,
        processBox: ActiveProcessBox
    ) -> (data: Data, width: Int, height: Int)? {
        guard !Task.isCancelled else { return nil }
        if preferVideoToolbox,
           let hw = runSingleCroppedFFmpeg(
               request: request,
               atSeconds: seconds,
               zoneRect: zoneRect,
               exclusionMasks: exclusionMasks,
               useVideoToolbox: true,
               processBox: processBox
           )
        {
            return hw
        }
        guard !Task.isCancelled else { return nil }
        return runSingleCroppedFFmpeg(
            request: request,
            atSeconds: seconds,
            zoneRect: zoneRect,
            exclusionMasks: exclusionMasks,
            useVideoToolbox: false,
            processBox: processBox
        )
    }

    private nonisolated static func runSingleCroppedFFmpeg(
        request: Stage1RunRequest,
        atSeconds seconds: Double,
        zoneRect: CropNormRect,
        exclusionMasks: [CropNormRect],
        useVideoToolbox: Bool,
        processBox: ActiveProcessBox
    ) -> (data: Data, width: Int, height: Int)? {
        let dims = FFmpegStage1Pipeline.outputDimensions(
            for: zoneRect,
            codedWidth: request.codedWidth,
            codedHeight: request.codedHeight,
            sampleAspectRatio: request.sampleAspectRatio
        )
        let expectedBytes = dims.width * dims.height * 4
        guard expectedBytes > 0, !Task.isCancelled else { return nil }

        let args = FFmpegStage1Pipeline.singleCroppedFrameArguments(
            videoPath: request.videoPath,
            atSeconds: seconds,
            zone: zoneRect,
            exclusionMasks: exclusionMasks,
            codedWidth: request.codedWidth,
            codedHeight: request.codedHeight,
            sampleAspectRatio: request.sampleAspectRatio,
            useVideoToolbox: useVideoToolbox
        )

        let process = Process()
        process.executableURL = URL(fileURLWithPath: request.ffmpegPath)
        process.arguments = args
        let outPipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outPipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        processBox.register(process)
        let reader = outPipe.fileHandleForReading
        defer {
            try? reader.close()
            ActiveProcessBox.terminateSafely(process)
            processBox.clearIfMatching(process)
        }
        if Task.isCancelled {
            return nil
        }

        var buffer = Data()
        buffer.reserveCapacity(expectedBytes)
        while buffer.count < expectedBytes {
            if Task.isCancelled {
                return nil
            }
            let chunk = autoreleasepool { reader.availableData }
            if chunk.isEmpty { break }
            buffer.append(chunk)
        }

        if Task.isCancelled {
            return nil
        }
        try? reader.close()
        process.waitUntilExit()
        guard process.terminationStatus == 0, buffer.count >= expectedBytes else {
            return nil
        }
        return (Data(buffer.prefix(expectedBytes)), dims.width, dims.height)
    }

    // MARK: - S-019a Fast Full-Episode Typeset & Missing-Text Sweep

    private nonisolated static func runTypesetSweep(
        request: Stage1RunRequest,
        existingCues: [CachedStage1Cue],
        exclusionMasks: [CropNormRect],
        maxVideoMs: Int,
        startingCueIndex: Int,
        beginAccurate: @escaping @Sendable () -> Void,
        progress: @escaping @Sendable () -> Void,
        preferVideoToolbox: Bool,
        cacheManager: StageCacheManager,
        processBox: ActiveProcessBox,
        visionFailure: Stage1VisionFailure
    ) async -> (cues: [CachedStage1Cue], noiseCount: Int) {
        let sweepFPS = min(max(0.5, request.engines.stage1TypesetSweepFPS), 2.0)
        let topZone = request.preset.hasTopZone ? request.preset.topZone : nil
        let observations = scanTypesetSweepFrames(
            request: request,
            bottomZone: request.preset.bottomZone,
            topZone: topZone,
            exclusionMasks: exclusionMasks,
            sweepFPS: sweepFPS,
            beginAccurate: beginAccurate,
            progress: progress,
            useVideoToolbox: preferVideoToolbox,
            processBox: processBox,
            visionFailure: visionFailure
        )
        guard !Task.isCancelled, !observations.isEmpty else { return ([], 0) }

        let stepMs = max(100, Int((1000.0 / sweepFPS).rounded()))
        let rawCandidates = TypesetSweepClusterer.cluster(
            observations: observations,
            stepIntervalMs: stepMs,
            minConsecutiveHits: 2
        )
        let candidates = TypesetSweepClusterer.deduplicate(candidates: rawCandidates, against: existingCues)
        guard !candidates.isEmpty else { return ([], 0) }

        let maxConcurrent = min(4, max(1, ProcessInfo.processInfo.activeProcessorCount / 2))
        var indexed: [(Int, CachedStage1Cue)] = []
        indexed.reserveCapacity(candidates.count)

        await withTaskGroup(of: (Int, CachedStage1Cue)?.self) { group in
            var nextPos = 0
            let enqueueNext: (inout TaskGroup<(Int, CachedStage1Cue)?>) -> Void = { grp in
                guard nextPos < candidates.count else { return }
                let pos = nextPos
                nextPos += 1
                let candidate = candidates[pos]
                let cueIndex = startingCueIndex + pos
                grp.addTask {
                    guard !Task.isCancelled else { return nil }
                    let box = candidate.typesetBounds
                    let matchThreshold = 0.55

                    let isPresent: @Sendable (Int) async -> Bool = { tsMs in
                        guard !Task.isCancelled else { return false }
                        let sec = min(max(0.0, Double(tsMs) / 1000.0), max(0.0, request.durationSeconds - 0.005))
                        guard let frame = extractSingleCroppedRGBA(
                            request: request,
                            atSeconds: sec,
                            zoneRect: box,
                            exclusionMasks: exclusionMasks,
                            preferVideoToolbox: preferVideoToolbox,
                            processBox: processBox
                        ) else { return false }
                        return autoreleasepool {
                            guard let cg = FFmpegStage1Pipeline.makeCGImage(
                                fromRGBA: frame.data,
                                width: frame.width,
                                height: frame.height
                            ) else { return false }
                            let probeLevel: VNRequestTextRecognitionLevel =
                                request.engines.stage1TypesetScriptFilter == .latinOnly ? .fast : .accurate
                            guard let ocr = visionFailure.capture({
                                try recognizeText(
                                    in: cg,
                                    sourceLanguage: request.preset.sourceLanguage,
                                    level: probeLevel
                                )
                            }) else { return false }
                            guard TypesetSweepFilter.passesScriptFilter(ocr.text, filter: request.engines.stage1TypesetScriptFilter) else {
                                return false
                            }
                            return CueClusterer.textSimilarity(ocr.text, candidate.representativeText) >= matchThreshold
                        }
                    }

                    let refinedStart = await BoundaryRefiner.refineStart(
                        lowMs: max(0, candidate.startBracketLowMs),
                        highMs: min(maxVideoMs, candidate.startMs),
                        fps: request.frameRate,
                        maxProbes: 4,
                        isCuePresentAt: isPresent
                    )
                    let refinedEnd = await BoundaryRefiner.refineEnd(
                        lowMs: min(maxVideoMs, candidate.startMs),
                        highMs: min(maxVideoMs, max(candidate.endMs, candidate.endBracketHighMs)),
                        fps: request.frameRate,
                        maxProbes: 4,
                        isCuePresentAt: isPresent
                    )

                    let finalStart = refinedStart.timestampMs
                    let finalEnd = max(finalStart + 250, refinedEnd.timestampMs)
                    let midTimes = TemporalMedianCompositor.sampleTimestampsMs(startMs: finalStart, endMs: finalEnd, maxFrames: 5)
                    var savedFile: String? = nil
                    var finalTypesetText = candidate.representativeText
                    var finalTypesetConf = candidate.confidence
                    var isNoise = false
                    if let comp = compositeCrop(
                        timestampsMs: midTimes,
                        zoneRect: box,
                        exclusionMasks: exclusionMasks,
                        preferVideoToolbox: preferVideoToolbox,
                        request: request,
                        processBox: processBox
                    ) {
                        beginAccurate()
                        let accurateOCR = visionFailure.capture {
                            try recognizeText(
                                in: comp.image,
                                sourceLanguage: request.preset.sourceLanguage,
                                level: .accurate
                            )
                        }
                        if let accurateOCR {
                            // The fast sweep sees letters in artwork. A sign must also be readable in the clean image.
                            isNoise = SubtitleNoiseFilter.isNoise(accurateOCR.text)
                                || !TypesetSweepFilter.passesScriptFilter(accurateOCR.text, filter: request.engines.stage1TypesetScriptFilter)
                            finalTypesetText = accurateOCR.text
                            finalTypesetConf = accurateOCR.confidence
                        }
                        let name = String(format: "typeset_%04d.png", cueIndex)
                        if !isNoise, (try? TemporalMedianCompositor.saveCropPNG(comp.image, filename: name, jobUID: request.jobUID, cacheManager: cacheManager)) != nil {
                            savedFile = name
                        }
                    }

                    return (
                        pos,
                        CachedStage1Cue(
                            id: candidate.id,
                            index: cueIndex,
                            startMs: finalStart,
                            endMs: finalEnd,
                            zone: .top,
                            rawText: finalTypesetText,
                            cropFilename: savedFile,
                            effectiveCropRect: box,
                            wasAutoExpanded: false,
                            clippedEdges: [],
                            isTextClipped: false,
                            isTypesetSweepProbe: true,
                            isNoise: isNoise,
                            typesetBounds: box,
                            confidence: finalTypesetConf
                        )
                    )
                }
            }

            for _ in 0..<min(maxConcurrent, candidates.count) {
                enqueueNext(&group)
            }
            while let item = await group.next() {
                if let item { indexed.append(item) }
                progress()
                if Task.isCancelled || visionFailure.hasFailed {
                    group.cancelAll()
                    break
                }
                enqueueNext(&group)
            }
        }

        if Task.isCancelled { return ([], 0) }
        indexed.sort { $0.0 < $1.0 }
        let signs = indexed.map(\.1).filter { !$0.isNoise }
        return (signs, indexed.count - signs.count)
    }

    private nonisolated static func scanTypesetSweepFrames(
        request: Stage1RunRequest,
        bottomZone: CropNormRect,
        topZone: CropNormRect?,
        exclusionMasks: [CropNormRect],
        sweepFPS: Double,
        beginAccurate: @escaping @Sendable () -> Void,
        progress: @escaping @Sendable () -> Void,
        useVideoToolbox: Bool,
        processBox: ActiveProcessBox,
        visionFailure: Stage1VisionFailure
    ) -> [TypesetBoxObservation] {
        let outDims = TypesetSweepFFmpeg.outputDimensions(
            codedWidth: request.codedWidth,
            codedHeight: request.codedHeight,
            sampleAspectRatio: request.sampleAspectRatio,
            maxHeight: 720
        )
        let bytesPerFrame = outDims.width * outDims.height * 4
        guard bytesPerFrame > 0, !Task.isCancelled else { return [] }

        let args = TypesetSweepFFmpeg.streamArguments(
            videoPath: request.videoPath,
            bottomZone: bottomZone,
            topZone: topZone,
            exclusionMasks: exclusionMasks,
            codedWidth: request.codedWidth,
            codedHeight: request.codedHeight,
            sampleAspectRatio: request.sampleAspectRatio,
            sweepFPS: sweepFPS,
            maxHeight: 720,
            useVideoToolbox: useVideoToolbox
        )

        let process = Process()
        process.executableURL = URL(fileURLWithPath: request.ffmpegPath)
        process.arguments = args
        let outPipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outPipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return []
        }

        processBox.register(process)
        let reader = outPipe.fileHandleForReading
        defer {
            try? reader.close()
            ActiveProcessBox.terminateSafely(process)
            processBox.clearIfMatching(process)
        }
        if Task.isCancelled {
            return []
        }

        var buffer = Data()
        buffer.reserveCapacity(bytesPerFrame * 2)
        var readOffset = 0
        var observations: [TypesetBoxObservation] = []
        var frameIdx = 0

        let skipIntervals: [Range<Int>] = request.preset.skipOPEDChaptersInOCR
            ? ChapterHelper.skipIntervalsMs(from: request.probedChapters)
            : []
        let batchSize = max(1, min(8, 256 * 1024 * 1024 / bytesPerFrame - 3))
        var pendingBatch: [(timestampMs: Int, data: Data)] = []
        pendingBatch.reserveCapacity(batchSize)

        let flushBatch: () -> Void = {
            guard !pendingBatch.isEmpty else { return }
            let batchSnapshot = pendingBatch
            pendingBatch.removeAll(keepingCapacity: true)
            let slotBox = OSAllocatedUnfairLock<[[TypesetBoxObservation]]>(
                initialState: Array(repeating: [], count: batchSnapshot.count)
            )
            let sourceLang = request.preset.sourceLanguage
            let scriptFilter = request.engines.stage1TypesetScriptFilter
            if scriptFilter != .latinOnly { beginAccurate() }

            concurrentFrames(batchSnapshot.count) { i, isCancelled in
                guard !isCancelled(), !visionFailure.hasFailed else { return }
                let item = batchSnapshot[i]
                let hits: [TypesetBoxObservation] = autoreleasepool {
                    guard let cgImage = FFmpegStage1Pipeline.makeCGImage(
                        fromRGBA: item.data,
                        width: outDims.width,
                        height: outDims.height
                    ) else { return [] }
                    return visionFailure.capture {
                        try recognizeIndividualLines(
                            in: cgImage,
                            sourceLanguage: sourceLang,
                            timestampMs: item.timestampMs,
                            scriptFilter: scriptFilter,
                            isCancelled: isCancelled
                        )
                    } ?? []
                }
                if !hits.isEmpty {
                    slotBox.withLock { $0[i] = hits }
                }
            }

            progress()
            let orderedHits = slotBox.withLock { $0 }
            for hits in orderedHits where !hits.isEmpty {
                observations.append(contentsOf: hits)
            }
        }

        while true {
            if Task.isCancelled || visionFailure.hasFailed {
                return []
            }
            let chunk = autoreleasepool { reader.availableData }
            if chunk.isEmpty { break }
            buffer.append(chunk)

            while buffer.count - readOffset >= bytesPerFrame {
                if Task.isCancelled {
                    return []
                }
                let start = buffer.startIndex + readOffset
                let frameBytes = Data(buffer[start..<(start + bytesPerFrame)])
                readOffset += bytesPerFrame
                let timestampMs = Int((Double(frameIdx) * 1000.0 / sweepFPS).rounded())
                frameIdx += 1
                if !skipIntervals.isEmpty && ChapterHelper.shouldSkip(timestampMs: timestampMs, skipIntervals: skipIntervals) {
                    continue
                }
                pendingBatch.append((timestampMs, frameBytes))
                if pendingBatch.count >= batchSize {
                    flushBatch()
                }
            }
            if readOffset > 0 && (readOffset == buffer.count || readOffset >= bytesPerFrame * 2) {
                buffer.removeSubrange(buffer.startIndex..<(buffer.startIndex + readOffset))
                readOffset = 0
            }
        }

        if !Task.isCancelled {
            flushBatch()
        }

        if Task.isCancelled {
            return []
        }
        try? reader.close()
        process.waitUntilExit()
        if process.terminationStatus != 0 && frameIdx == 0 && useVideoToolbox {
            return scanTypesetSweepFrames(
                request: request,
                bottomZone: bottomZone,
                topZone: topZone,
                exclusionMasks: exclusionMasks,
                sweepFPS: sweepFPS,
                beginAccurate: beginAccurate,
                progress: progress,
                useVideoToolbox: false,
                processBox: processBox,
                visionFailure: visionFailure
            )
        }
        return observations
    }

    private nonisolated static func recognizeIndividualLines(
        in image: CGImage,
        sourceLanguage: String,
        timestampMs: Int,
        scriptFilter: TypesetScriptFilter,
        isCancelled: () -> Bool
    ) throws -> [TypesetBoxObservation] {
        try autoreleasepool {
            let useFast = (scriptFilter == .latinOnly)
            let observations = try textObservations(in: image, isCancelled: isCancelled) { req in
                req.recognitionLevel = useFast ? .fast : .accurate
                req.usesLanguageCorrection = !useFast
                req.minimumTextHeight = 0.025
                req.recognitionLanguages = useFast ? ["en-US"] : visionLanguageHints(for: sourceLanguage)
            }
            var results: [TypesetBoxObservation] = []
            for obs in observations {
                guard let top = obs.topCandidates(1).first else { continue }
                let text = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
                guard TypesetSweepFilter.passesScriptFilter(text, filter: scriptFilter) else { continue }
                let norm = NormalizedTextBox.fromVisionBoundingBox(obs.boundingBox)
                let rect = CropNormRect(x: norm.x, y: norm.y, width: norm.width, height: norm.height)
                results.append(
                    TypesetBoxObservation(
                        timestampMs: timestampMs,
                        text: text,
                        confidence: Double(top.confidence),
                        boundingBox: rect
                    )
                )
            }
            return results
        }
    }

    // MARK: - Streaming Zone Scanner

    private nonisolated static func scanZone(
        request: Stage1RunRequest,
        zoneKind: ZoneKind,
        zoneRect: CropNormRect,
        exclusionMasks: [CropNormRect],
        scanFPS: Double,
        zoneOffset: Int,
        totalEstimatedFrames: Int,
        fractions: ClosedRange<Double>,
        preferVideoToolbox: Bool,
        processBox: ActiveProcessBox,
        beginAccurate: @escaping @Sendable () -> Void,
        onProgress: @escaping @Sendable (Stage1ProgressUpdate) -> Void
    ) throws -> (samples: [Stage1FrameSample], usedVideoToolbox: Bool, noiseCount: Int) {
        if preferVideoToolbox {
            do {
                let (samples, noiseCount) = try streamAndRecognize(
                    request: request,
                    zoneKind: zoneKind,
                    zoneRect: zoneRect,
                    exclusionMasks: exclusionMasks,
                    scanFPS: scanFPS,
                    zoneOffset: zoneOffset,
                    totalEstimatedFrames: totalEstimatedFrames,
                    fractions: fractions,
                    useVideoToolbox: true,
                    processBox: processBox,
                    beginAccurate: beginAccurate,
                    onProgress: onProgress
                )
                return (samples, true, noiseCount)
            } catch Stage1RunnerError.ffmpegFailed {
                guard !Task.isCancelled else { return ([], true, 0) }
            }
        }
        let (samples, noiseCount) = try streamAndRecognize(
            request: request,
            zoneKind: zoneKind,
            zoneRect: zoneRect,
            exclusionMasks: exclusionMasks,
            scanFPS: scanFPS,
            zoneOffset: zoneOffset,
            totalEstimatedFrames: totalEstimatedFrames,
            fractions: fractions,
            useVideoToolbox: false,
            processBox: processBox,
            beginAccurate: beginAccurate,
            onProgress: onProgress
        )
        return (samples, false, noiseCount)
    }

    private nonisolated static func streamAndRecognize(
        request: Stage1RunRequest,
        zoneKind: ZoneKind,
        zoneRect: CropNormRect,
        exclusionMasks: [CropNormRect],
        scanFPS: Double,
        zoneOffset: Int,
        totalEstimatedFrames: Int,
        fractions: ClosedRange<Double>,
        useVideoToolbox: Bool,
        processBox: ActiveProcessBox,
        beginAccurate: @escaping @Sendable () -> Void,
        onProgress: @escaping @Sendable (Stage1ProgressUpdate) -> Void
    ) throws -> (samples: [Stage1FrameSample], noiseCount: Int) {
        let dims = FFmpegStage1Pipeline.outputDimensions(
            for: zoneRect,
            codedWidth: request.codedWidth,
            codedHeight: request.codedHeight,
            sampleAspectRatio: request.sampleAspectRatio
        )
        let bytesPerFrame = dims.width * dims.height * 4
        guard bytesPerFrame > 0 else { return ([], 0) }

        let args = FFmpegStage1Pipeline.streamArguments(
            videoPath: request.videoPath,
            zone: zoneRect,
            exclusionMasks: exclusionMasks,
            codedWidth: request.codedWidth,
            codedHeight: request.codedHeight,
            sampleAspectRatio: request.sampleAspectRatio,
            sampleFPS: scanFPS,
            useVideoToolbox: useVideoToolbox
        )

        guard !Task.isCancelled else { return ([], 0) }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: request.ffmpegPath)
        process.arguments = args
        let outPipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outPipe
        process.standardError = FileHandle.nullDevice

        try process.run()
        processBox.register(process)
        let reader = outPipe.fileHandleForReading
        defer {
            try? reader.close()
            ActiveProcessBox.terminateSafely(process)
            processBox.clearIfMatching(process)
        }
        if Task.isCancelled {
            return ([], 0)
        }

        var buffer = Data()
        buffer.reserveCapacity(bytesPerFrame * 2)
        var readOffset = 0

        var samples: [Stage1FrameSample] = []
        // Marks that stay for several frames count once.
        var noiseCount = 0
        var lastWasNoise = false
        var frameIdx = 0
        var lastHash: UInt64 = 0
        var lastFrameBytes: Data? = nil
        var lastReportedTime = ContinuousClock.now
        let isFrameDelta = request.engines.stage1Engine == .frameDelta

        let batchSize = max(1, min(4, 256 * 1024 * 1024 / bytesPerFrame - 3))
        var pendingBatch: [(frameIndex: Int, timestampMs: Int, data: Data, skipSameAsPrev: Bool)] = []
        pendingBatch.reserveCapacity(batchSize)

        let visionFailure = Stage1VisionFailure()
        let flushBatch: () -> Void = {
            guard !pendingBatch.isEmpty else { return }
            let batchSnapshot = pendingBatch
            pendingBatch.removeAll(keepingCapacity: true)

            if isFrameDelta {
                for item in batchSnapshot {
                    if Task.isCancelled { return }
                    let sample: Stage1FrameSample? = autoreleasepool {
                        guard let cgImage = FFmpegStage1Pipeline.makeCGImage(
                            fromRGBA: item.data,
                            width: dims.width,
                            height: dims.height
                        ) else { return nil }
                        let dHash = PerceptualHash.computeDHash(from: cgImage)
                        let changed = lastHash == 0 || PerceptualHash.similarity(lastHash, dHash) < 0.92
                        let hasBrightText = hasSubtitleLumaPresence(rgba: item.data)
                        lastHash = dHash
                        return Stage1FrameSample(
                            frameIndex: item.frameIndex,
                            timestampMs: item.timestampMs,
                            zone: zoneKind,
                            rawText: hasBrightText ? (changed ? "Cue \(item.frameIndex)" : (samples.last?.rawText ?? "Cue \(item.frameIndex)")) : "",
                            confidence: hasBrightText ? 0.80 : 0.0,
                            dHash: dHash,
                            clippedEdges: []
                        )
                    }
                    if let sample {
                        samples.append(sample)
                    }
                }
            } else {
                // Parallel bounded Apple Vision OCR across up to 4 frames inside strict autoreleasepools.
                beginAccurate()
                let slotBox = OSAllocatedUnfairLock<[(sample: Stage1FrameSample, isNoise: Bool)?]>(
                    initialState: Array(repeating: nil, count: batchSnapshot.count)
                )
                let sourceLang = request.preset.sourceLanguage
                let clipMargin = request.engines.stage1EdgeClipMargin

                concurrentFrames(batchSnapshot.count) { i, isCancelled in
                    guard !isCancelled(), !visionFailure.hasFailed else { return }
                    let item = batchSnapshot[i]
                    if item.skipSameAsPrev { return }
                    let result: (Stage1FrameSample, Bool)? = autoreleasepool {
                        guard let cgImage = FFmpegStage1Pipeline.makeCGImage(
                            fromRGBA: item.data,
                            width: dims.width,
                            height: dims.height
                        ) else { return nil }
                        let dHash = PerceptualHash.computeDHash(from: cgImage)
                        guard let ocr = visionFailure.capture({
                            try recognizeText(
                                in: cgImage,
                                sourceLanguage: sourceLang,
                                isCancelled: isCancelled
                            )
                        }) else { return nil }
                        let clipReport = EdgeClipDetector.detectClippedEdges(
                            textBoxes: ocr.textBoxes,
                            activeZone: zoneRect,
                            exclusionMasks: exclusionMasks,
                            margin: clipMargin
                        )
                        return (Stage1FrameSample(
                            frameIndex: item.frameIndex,
                            timestampMs: item.timestampMs,
                            zone: zoneKind,
                            rawText: ocr.text,
                            confidence: ocr.confidence,
                            dHash: dHash,
                            clippedEdges: clipReport.touchedEdges,
                            textBoxes: ocr.textBoxes
                        ), ocr.isNoise)
                    }
                    if let result {
                        slotBox.withLock { $0[i] = result }
                    }
                }

                let ordered = slotBox.withLock { $0 }
                for (i, item) in batchSnapshot.enumerated() {
                    if let computed = ordered[i] {
                        lastHash = computed.sample.dHash
                        samples.append(computed.sample)
                        if computed.isNoise, !lastWasNoise { noiseCount += 1 }
                        lastWasNoise = computed.isNoise
                    } else if item.skipSameAsPrev, let prev = samples.last {
                        samples.append(
                            Stage1FrameSample(
                                frameIndex: item.frameIndex,
                                timestampMs: item.timestampMs,
                                zone: zoneKind,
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
            let globalFrame = zoneOffset + frameIdx
            if frameIdx <= batchSize || now - lastReportedTime >= .milliseconds(80) {
                lastReportedTime = now
                let totalDisplay = max(totalEstimatedFrames, globalFrame)
                onProgress(
                    Stage1ProgressUpdate(
                        scannedFrames: globalFrame,
                        totalFrames: totalDisplay,
                        fraction: fractions.lowerBound + (fractions.upperBound - fractions.lowerBound)
                            * min(1, Double(frameIdx) / (max(0.25, request.durationSeconds) * scanFPS)),
                        message: "Scanning frame \(globalFrame.formatted()) / \(totalDisplay.formatted())…"
                    )
                )
            }
        }

        let skipIntervals: [Range<Int>] = request.preset.skipOPEDChaptersInOCR
            ? ChapterHelper.skipIntervalsMs(from: request.probedChapters)
            : []

        while true {
            if Task.isCancelled {
                return (samples, noiseCount)
            }

            let chunk = autoreleasepool { reader.availableData }
            if chunk.isEmpty {
                break
            }
            buffer.append(chunk)

            while buffer.count - readOffset >= bytesPerFrame {
                if Task.isCancelled {
                    return (samples, noiseCount)
                }

                let start = buffer.startIndex + readOffset
                let frameBytes = Data(buffer[start..<(start + bytesPerFrame)])
                readOffset += bytesPerFrame

                let timestampMs = Int((Double(frameIdx) * 1000.0 / scanFPS).rounded())
                if !skipIntervals.isEmpty && ChapterHelper.shouldSkip(timestampMs: timestampMs, skipIntervals: skipIntervals) {
                    lastFrameBytes = nil
                    frameIdx += 1
                    continue
                }
                let skipSame: Bool
                if !isFrameDelta, let prev = lastFrameBytes, areFramesNearlyIdentical(prev, frameBytes) {
                    skipSame = true
                } else {
                    skipSame = false
                    lastFrameBytes = frameBytes
                }

                pendingBatch.append((frameIdx, timestampMs, frameBytes, skipSame))
                frameIdx += 1

                if pendingBatch.count >= batchSize {
                    flushBatch()
                    try visionFailure.check()
                }
            }

            if readOffset > 0 && (readOffset == buffer.count || readOffset >= bytesPerFrame * 2) {
                buffer.removeSubrange(buffer.startIndex..<(buffer.startIndex + readOffset))
                readOffset = 0
            }
        }

        if !Task.isCancelled {
            flushBatch()
            try visionFailure.check()
        }

        if Task.isCancelled {
            return (samples, noiseCount)
        }
        try? reader.close()
        process.waitUntilExit()
        if !Task.isCancelled && process.terminationStatus != 0 && samples.isEmpty {
            throw Stage1RunnerError.ffmpegFailed(process.terminationStatus)
        }
        return (samples, noiseCount)
    }

    /// Finds held frames, which need no second reading. It checks enough pixels to notice one changed letter.
    private nonisolated static func areFramesNearlyIdentical(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count, lhs.count >= 4 else { return false }
        let totalPixels = lhs.count / 4
        let pixelStep = max(1, totalPixels / 8_192)
        return lhs.withUnsafeBytes { aRaw in
            rhs.withUnsafeBytes { bRaw in
                guard let pa = aRaw.bindMemory(to: UInt8.self).baseAddress,
                      let pb = bRaw.bindMemory(to: UInt8.self).baseAddress
                else { return false }
                var sumDelta = 0
                var sampled = 0
                var px = 0
                while px < totalPixels {
                    let o = px * 4
                    let dr = abs(Int(pa[o]) - Int(pb[o]))
                    let dg = abs(Int(pa[o + 1]) - Int(pb[o + 1]))
                    let db = abs(Int(pa[o + 2]) - Int(pb[o + 2]))
                    if dr > 10 || dg > 10 || db > 10 {
                        return false
                    }
                    sumDelta += dr + dg + db
                    sampled += 1
                    px += pixelStep
                }
                guard sampled > 0 else { return false }
                return (Double(sumDelta) / Double(sampled * 3)) < 1.2
            }
        }
    }

    // MARK: - Apple Vision OCR

    /// Runs a text request with CPU recovery. An empty result means Vision read the image and found no
    /// text. A failure throws.
    nonisolated static func textObservations(
        in image: CGImage,
        isCancelled: () -> Bool = { Task.isCancelled },
        configure: (VNRecognizeTextRequest) -> Void
    ) throws -> [VNRecognizedTextObservation] {
        // Vision rejects images up to 2 px on a side, which cannot hold text.
        guard image.width > 2, image.height > 2 else { return [] }
        return try VisionTextRecovery.recognize(isCancelled: isCancelled) { compute in
            let request = VNRecognizeTextRequest()
            configure(request)
            try VisionTextRecovery.apply(compute, to: request)
            let isAccurate = request.recognitionLevel == .accurate
            if isAccurate { accurateRequests.wait() }
            defer { if isAccurate { accurateRequests.signal() } }
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
            return request.results ?? []
        }
    }

    /// The Neural Engine takes accurate requests one after another, and each one blocks several threads while it
    /// waits. More at once are no faster, and enough of them leave Vision without a thread to finish on.
    private nonisolated static let accurateRequests = DispatchSemaphore(value: 4)

    /// `Task.isCancelled` is always false on the worker threads of `concurrentPerform`, so each frame
    /// reads the calling task's flag instead.
    private nonisolated static func concurrentFrames(
        _ count: Int, _ body: @Sendable (_ index: Int, _ isCancelled: () -> Bool) -> Void
    ) {
        withUnsafeCurrentTask { task in
            // Any thread may read `isCancelled`, and every iteration ends before this scope does.
            nonisolated(unsafe) let task = task
            DispatchQueue.concurrentPerform(iterations: count) { index in
                body(index) { task?.isCancelled ?? false }
            }
        }
    }

    /// Reads the subtitle text in a Crop Zone image. Accurate readings leave out marks that are not subtitles.
    nonisolated static func recognizeText(
        in image: CGImage,
        sourceLanguage: String,
        level: VNRequestTextRecognitionLevel = .accurate,
        isCancelled: () -> Bool = { Task.isCancelled }
    ) throws -> VisionOCRResult {
        try autoreleasepool {
            let observations = try textObservations(in: enlarged(image), isCancelled: isCancelled) { request in
                request.recognitionLevel = level
                request.usesLanguageCorrection = (level == .accurate)
                request.minimumTextHeight = 0.04
                request.recognitionLanguages = (level == .fast)
                    ? ["en-US"]
                    : visionLanguageHints(for: sourceLanguage)
            }
            guard !observations.isEmpty else {
                return VisionOCRResult(text: "", confidence: 0, textBoxes: [])
            }

            // Order lines top-to-bottom (Vision origin is bottom-left, so higher Y comes first).
            let sorted = observations.sorted { lhs, rhs in
                let yDiff = abs(lhs.boundingBox.midY - rhs.boundingBox.midY)
                if yDiff > 0.08 {
                    return lhs.boundingBox.midY > rhs.boundingBox.midY
                }
                return lhs.boundingBox.minX < rhs.boundingBox.minX
            }

            let found = sorted.compactMap { observation -> RecognizedSubtitleLine? in
                guard let top = observation.topCandidates(1).first else { return nil }
                let text = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return nil }
                return RecognizedSubtitleLine(
                    text: text, confidence: Double(top.confidence),
                    box: NormalizedTextBox.fromVisionBoundingBox(observation.boundingBox)
                )
            }
            let lines = level == .accurate ? SubtitleNoiseFilter.subtitleLines(in: found) : found
            guard !lines.isEmpty else {
                return VisionOCRResult(text: "", confidence: 0, textBoxes: [], isNoise: !found.isEmpty)
            }
            return VisionOCRResult(
                text: SubtitleNoiseFilter.sanitized(lines.map(\.text).joined(separator: "\n")),
                confidence: lines.reduce(0) { $0 + $1.confidence } / Double(lines.count),
                textBoxes: lines.map(\.box)
            )
        }
    }

    /// Vision misses short words and mixes up letters in small SD crops. Twice the size reads far better.
    private nonisolated static func enlarged(_ image: CGImage) -> CGImage {
        guard image.height < 180, image.width <= 2_048, let context = CGContext(
            data: nil, width: image.width * 2, height: image.height * 2, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: context.width, height: context.height))
        return context.makeImage() ?? image
    }

    private nonisolated static func visionLanguageHints(for sourceLanguage: String) -> [String] {
        // Fansubs are commonly English even over non-English audio, so keep en-US first alongside
        // the show's source language when recognizing burned-in subtitle glyphs.
        switch ISO639Language.canonical(sourceLanguage) {
        case "jpn": ["en-US", "ja-JP"]
        case "zho": ["en-US", "zh-Hans", "zh-Hant"]
        case "kor": ["en-US", "ko-KR"]
        case "spa": ["en-US", "es-ES"]
        case "fra": ["en-US", "fr-FR"]
        case "deu": ["en-US", "de-DE"]
        default: ["en-US"]
        }
    }

    private nonisolated static func hasSubtitleLumaPresence(rgba: Data) -> Bool {
        var brightPixels = 0
        let totalPixels = rgba.count / 4
        guard totalPixels > 0 else { return false }
        let stride = max(4, (totalPixels / 1500) * 4)
        var sampled = 0
        var i = 0
        while i + 2 < rgba.count {
            let r = Int(rgba[i])
            let g = Int(rgba[i + 1])
            let b = Int(rgba[i + 2])
            if (r + g + b) > 540 {
                brightPixels += 1
            }
            sampled += 1
            i += stride
        }
        return sampled > 0 && (Double(brightPixels) / Double(sampled)) >= 0.012
    }
}
