import CoreGraphics
import Dispatch
import Foundation
import MultiLockOnSystemKit
import os
import Vision

typealias CropNormRect = MultiLockOnSystemKit.NormalizedRect

/// Session-local pause checkpoint. Keep only CPU values and references to
/// crops already written to Cache. A changed fingerprint starts a new scan.
nonisolated final class VisionCheckpoint: Sendable {
    struct Snapshot: Sendable {
        var clustered: [ClusteredCue] = []
        var scanned = 0
        var filtered = 0
        var refined: [Int: CachedStage1Cue] = [:]
    }
    let fingerprint: String
    let state = OSAllocatedUnfairLock(initialState: Snapshot())
    init(_ fingerprint: String) { self.fingerprint = fingerprint }
}

/// Snapshot of live Stage 1 progress streamed from the background worker to the main actor.
nonisolated struct Stage1ProgressUpdate: Equatable, Sendable {
    let scannedFrames: Int
    let totalFrames: Int
    let fraction: Double?
    let message: String
    let completion: CueCompletion?
    let watchdogEvent: Stage1Watchdog.Event

    nonisolated init(
        scannedFrames: Int,
        totalFrames: Int,
        fraction: Double? = nil,
        message: String,
        completion: CueCompletion? = nil,
        watchdogEvent: Stage1Watchdog.Event = .progress
    ) {
        self.completion = completion
        self.watchdogEvent = watchdogEvent
        self.scannedFrames = scannedFrames
        self.totalFrames = totalFrames
        if let fraction {
            self.fraction = min(max(0.0, fraction), 1.0)
        } else if totalFrames > 0 {
            self.fraction = min(max(0.0, Double(scannedFrames) / Double(totalFrames)), 1.0)
        } else {
            self.fraction = nil
        }
        self.message = message
    }
}

/// Pure Sendable input bundle passed into off-main Stage 1 execution.
nonisolated struct Stage1RunRequest: Sendable {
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
    let foreignReferenceTrack: ForeignReferenceTrack?
    let foreignReferenceConfig: ForeignReferenceConfig?
    let scanWindowRanges: [ClosedRange<Int>]
    let extraCustomWords: [String]
    let skipSyncProbe: Bool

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
        probedChapters: [MediaChapter] = [],
        foreignReferenceTrack: ForeignReferenceTrack? = nil,
        foreignReferenceConfig: ForeignReferenceConfig? = nil,
        scanWindowRanges: [ClosedRange<Int>] = [],
        extraCustomWords: [String] = [],
        skipSyncProbe: Bool = false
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
        self.foreignReferenceTrack = foreignReferenceTrack
        self.foreignReferenceConfig = foreignReferenceConfig
        self.scanWindowRanges = scanWindowRanges
        self.extraCustomWords = extraCustomWords
        self.skipSyncProbe = skipSyncProbe
    }
}

/// Completed Stage 1 output returned back to the main actor.
nonisolated struct Stage1RunOutcome: Sendable {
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
nonisolated struct VisionOCRResult: Sendable {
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
    /// Reading ffmpeg blocks a thread, so the run and its child tasks stay on `MediaScanExecutor` and never take one
    /// from Swift's shared pool.
    nonisolated static func run(
        request: Stage1RunRequest,
        processBox: ActiveProcessBox,
        checkpoint: VisionCheckpoint? = nil,
        onProgress: @escaping @Sendable (Stage1ProgressUpdate) -> Void
    ) async throws -> Stage1RunOutcome {
        let pulse = Stage1Pulse(onProgress)
        return try await withTaskExecutorPreference(MediaScanExecutor.shared) {
            try await Stage1Pulse.$current.withValue(pulse) {
                try await extract(request: request, processBox: processBox, checkpoint: checkpoint, onProgress: pulse.send)
            }
        }
    }

    private nonisolated static func extract(
        request: Stage1RunRequest,
        processBox: ActiveProcessBox,
        checkpoint: VisionCheckpoint? = nil,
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

        // 21s (S-183): Exact Timing Overlay skips full-episode scanning and Stage1TimingPass entirely.
        if let track = request.foreignReferenceTrack,
           let config = request.foreignReferenceConfig,
           config.mode == .exactTimingOverlay
        {
            return try await runExactTimingOverlay(
                request: request,
                track: track,
                config: config,
                processBox: processBox,
                onProgress: onProgress
            )
        }

        let zones: [(ZoneKind, CropNormRect)] = request.preset.hasTopZone
            ? [(.bottom, request.preset.bottomZone), (.top, request.preset.topZone)]
            : [(.bottom, request.preset.bottomZone)]

        let masks = request.preset.exclusionMasks.map(\.rect)
        let ocrLanguages = Stage1VisionSupport.hardsubVisionLanguages(presetOCRLanguage: request.preset.subtitleOCRLanguage)
        let customWords = ForeignReferenceGuideEngine.supplementedCustomWords(
            base: Stage1VisionSupport.buildCustomWords(from: request.preset),
            foreignHints: request.extraCustomWords
        )
        let scanFPS = min(max(0.5, request.engines.stage1ScanFPS), 30.0)
        let coveredSeconds: Double = request.scanWindowRanges.isEmpty
            ? request.durationSeconds
            : Double(request.scanWindowRanges.reduce(0) { $0 + $1.count }) / 1_000.0
        let estimatedPerZone = max(1, Int((max(0.25, coveredSeconds) * scanFPS).rounded(.up)))
        let totalEstimatedFrames = request.preset.hasTopZone ? estimatedPerZone : (estimatedPerZone * zones.count)

        let saved = checkpoint?.state.withLock { $0 } ?? VisionCheckpoint.Snapshot()
        var allClustered = saved.clustered
        var totalScanned = saved.scanned
        var filteredNoise = saved.filtered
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

        onProgress(Stage1ProgressUpdate(
            scannedFrames: 0, totalFrames: totalEstimatedFrames, fraction: 0, message: "Scanning frames…", watchdogEvent: .message
        ))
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

        if saved.clustered.isEmpty {
            let stepMs = max(1, Int((1000.0 / scanFPS).rounded()))
            let maxMergeGapMs = max(stepMs * 2, request.preset.timingRules.mergeGapThresholdMs)

            if request.preset.hasTopZone {
                // 21r: Single-decode dual-zone (Bottom + Top) scan & timing passes.
                let dual = try await scanDualZones(
                    request: request,
                    bottomZone: request.preset.bottomZone,
                    topZone: request.preset.topZone,
                    exclusionMasks: masks,
                    scanFPS: scanFPS,
                    totalEstimatedFrames: totalEstimatedFrames,
                    fractions: 0.0...0.52,
                    ocrLanguages: ocrLanguages,
                    customWords: customWords,
                    preferVideoToolbox: useVideoToolboxForRun,
                    processBox: processBox,
                    beginAccurate: beginAccurate,
                    onProgress: onProgress
                )
                useVideoToolboxForRun = dual.usedVideoToolbox
                totalScanned += dual.bottomSamples.count
                filteredNoise += dual.noiseCount

                if Task.isCancelled {
                    return Stage1RunOutcome(cues: [], scannedFrames: totalScanned, usedCache: false, wasCancelled: true)
                }

                let bottomClustered = CueClusterer.cluster(
                    samples: dual.bottomSamples,
                    similarityThreshold: request.engines.stage1SimilarityThreshold,
                    maxMergeGapMs: maxMergeGapMs,
                    stepIntervalMs: stepMs,
                    minDurationMs: 0,
                    splitsOnAnyChange: !isFrameDelta
                )
                let topClustered = CueClusterer.cluster(
                    samples: dual.topSamples,
                    similarityThreshold: request.engines.stage1SimilarityThreshold,
                    maxMergeGapMs: maxMergeGapMs,
                    stepIntervalMs: stepMs,
                    minDurationMs: 0,
                    splitsOnAnyChange: !isFrameDelta
                )
                let totalClusteredCount = bottomClustered.count + topClustered.count
                let scannedSoFar = totalScanned
                let alignedDual = try alignTimingDualZone(
                    bottomCues: bottomClustered,
                    topCues: topClustered,
                    request: request,
                    bottomZone: request.preset.bottomZone,
                    topZone: request.preset.topZone,
                    exclusionMasks: masks,
                    preferVideoToolbox: dual.usedVideoToolbox,
                    processBox: processBox,
                    visionFailure: visionFailure
                ) { fraction, timedCues in
                    onProgress(Stage1ProgressUpdate(
                        scannedFrames: scannedSoFar, totalFrames: totalEstimatedFrames,
                        fraction: 0.52 + 0.13 * fraction,
                        message: "Refining boundaries… \(timedCues.formatted()) / \(totalClusteredCount.formatted()) cues"
                    ))
                }
                if Task.isCancelled {
                    return Stage1RunOutcome(cues: [], scannedFrames: totalScanned, usedCache: false, wasCancelled: true)
                }
                for rawZoneTimed in [alignedDual.bottom, alignedDual.top] {
                    var timed = rawZoneTimed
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
            } else {
                let (zoneKind, zoneRect) = zones[0]
                let (samples, usedVT, noiseCount) = try await scanZone(
                    request: request,
                    zoneKind: zoneKind,
                    zoneRect: zoneRect,
                    exclusionMasks: masks,
                    scanFPS: scanFPS,
                    zoneOffset: 0,
                    totalEstimatedFrames: totalEstimatedFrames,
                    fractions: 0.0...0.52,
                    ocrLanguages: ocrLanguages,
                    customWords: customWords,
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

                let clustered = CueClusterer.cluster(
                    samples: samples,
                    similarityThreshold: request.engines.stage1SimilarityThreshold,
                    maxMergeGapMs: maxMergeGapMs,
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
                        fraction: 0.52 + 0.13 * fraction,
                        message: "Refining boundaries… \(timedCues.formatted()) / \(clustered.count.formatted()) cues"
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
        if saved.clustered.isEmpty { try? FileManager.default.removeItem(at: cropsDir) }
        try FileManager.default.createDirectory(at: cropsDir, withIntermediateDirectories: true)

        let maxVideoMs = max(1, Int((max(0.1, request.durationSeconds) * 1000.0).rounded()))
        let cueCount = allClustered.count
        var cachedCues: [CachedStage1Cue] = []
        cachedCues.reserveCapacity(cueCount)

        let scanned = totalScanned

        // 21r: Batched FFmpeg crop extraction (12 cues per FFmpeg call with single `-ss` before `-i`)
        // combined with bounded 4-way concurrent Apple Vision reading and conditional contrast 2nd pass.
        if cueCount > 0 {
            let maxConcurrentCues = refinementWorkers(request)
            var previousCompletion: Double?
            let pending = allClustered.indices.filter { saved.refined[$0] == nil }
            let useVT = useVideoToolboxForRun
            let clusteredSnapshot = allClustered

            var indexedResults = saved.refined.map { ($0.key, $0.value) }
            indexedResults.reserveCapacity(cueCount)

            // Partition pending cues by zone so every cue in a batch shares identical crop geometry.
            var zoneBatches: [(zoneRect: CropNormRect, indices: [Int])] = []
            for zoneKind in [ZoneKind.bottom, ZoneKind.top] {
                let zoneIndices = pending.filter { idx in
                    let effectiveZone: ZoneKind = (clusteredSnapshot[idx].zone == .top && request.preset.hasTopZone) ? .top : .bottom
                    return effectiveZone == zoneKind
                }
                guard !zoneIndices.isEmpty else { continue }
                let zoneRect = (zoneKind == .top && request.preset.hasTopZone)
                    ? request.preset.topZone
                    : request.preset.bottomZone
                for start in stride(from: 0, to: zoneIndices.count, by: cropExtractionBatchSize) {
                    let slice = Array(zoneIndices[start..<min(start + cropExtractionBatchSize, zoneIndices.count)])
                    zoneBatches.append((zoneRect, slice))
                }
            }

            for batch in zoneBatches {
                if Task.isCancelled || visionFailure.hasFailed { break }
                let batchItems = batch.indices.map { (index: $0, cue: clusteredSnapshot[$0]) }
                let precompositedMap = extractBatchedCueCrops(
                    items: batchItems,
                    zoneRect: batch.zoneRect,
                    exclusionMasks: masks,
                    maxVideoMs: maxVideoMs,
                    preferVideoToolbox: useVT,
                    request: request,
                    tempParentDir: cropsDir,
                    processBox: processBox
                )
                if Task.isCancelled { break }

                await withTaskGroup(of: (Int, CachedStage1Cue)?.self) { group in
                    var nextIdx = 0
                    let initialBatch = min(maxConcurrentCues, batch.indices.count)
                    for _ in 0..<initialBatch {
                        let idx = batch.indices[nextIdx]
                        nextIdx += 1
                        let cue = clusteredSnapshot[idx]
                        let precomposited = precompositedMap[idx]
                        let baseZone = batch.zoneRect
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
                                ocrLanguages: ocrLanguages,
                                customWords: customWords,
                                precomposited: precomposited,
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
                            let done = indexedResults.count
                            let now = ProcessInfo.processInfo.systemUptime
                            let elapsed = previousCompletion.map { now - $0 } ?? 0
                            previousCompletion = now
                            let refineFraction = 0.65 + (0.25 * (Double(done) / Double(max(1, cueCount))))
                            onProgress(
                                Stage1ProgressUpdate(
                                    scannedFrames: totalScanned,
                                    totalFrames: max(1, totalScanned),
                                    fraction: refineFraction,
                                    message: "Reading cue \(done.formatted()) / \(cueCount.formatted())…",
                                    completion: CueCompletion(modelID: request.engines.stage1Engine.rawValue,
                                                              completed: done, total: cueCount, seconds: elapsed)
                                )
                            )
                        }
                        if Task.isCancelled || visionFailure.hasFailed {
                            group.cancelAll()
                            break
                        }
                        if nextIdx < batch.indices.count {
                            let idx = batch.indices[nextIdx]
                            nextIdx += 1
                            let cue = clusteredSnapshot[idx]
                            let precomposited = precompositedMap[idx]
                            let baseZone = batch.zoneRect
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
                                    ocrLanguages: ocrLanguages,
                                    customWords: customWords,
                                    precomposited: precomposited,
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
            }

            if Task.isCancelled {
                let snapshot = VisionCheckpoint.Snapshot(clustered: allClustered, scanned: totalScanned, filtered: filteredNoise,
                                                         refined: Dictionary(uniqueKeysWithValues: indexedResults))
                checkpoint?.state.withLock { $0 = snapshot }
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

        // Signs and titles outside the Crop Zones.
        if request.engines.stage1TypesetSweepEnabled,
           request.engines.stage1Engine != .frameDelta,
           !Task.isCancelled
        {
            let sweepStart = ContinuousClock.now
            let (sweepCues, sweepNoise) = try await extractSigns(
                request: request,
                existingCues: cachedCues,
                exclusionMasks: masks,
                maxVideoMs: maxVideoMs,
                startingCueIndex: cachedCues.count + 1,
                beginAccurate: beginAccurate,
                preferVideoToolbox: useVideoToolboxForRun,
                cacheManager: cacheManager,
                processBox: processBox,
                visionFailure: visionFailure
            ) { fraction, message in
                onProgress(Stage1ProgressUpdate(
                    scannedFrames: scanned, totalFrames: max(1, scanned), fraction: 0.90 + 0.09 * fraction, message: message
                ))
            }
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

        if let track = request.foreignReferenceTrack,
           let config = request.foreignReferenceConfig
        {
            cachedCues = applyForeignMetadataAndSigns(to: cachedCues, track: track, config: config)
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
        ocrLanguages: [String],
        customWords: [String],
        precomposited: BatchedCueCrop? = nil,
        request: Stage1RunRequest,
        cacheManager: StageCacheManager,
        processBox: ActiveProcessBox,
        visionFailure: Stage1VisionFailure
    ) async -> CachedStage1Cue {
        let isFrameDelta = request.engines.stage1Engine == .frameDelta
        let minFrameMs = max(1, Int((1000.0 / FFmpegFrameCommand.sanitizedFPS(request.frameRate)).rounded()))
        let finalStartMs = min(cue.startMs, max(0, maxVideoMs - minFrameMs))
        let finalEndMs = max(finalStartMs + minFrameMs, min(maxVideoMs, cue.endMs))

        // 1. Use pre-extracted batched frames when available, falling back to single-cue compositeCrop if missing.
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

        var composited = precomposited?.crop ?? compositeCrop(
            timestampsMs: middleTimestamps,
            zoneRect: effectiveRect,
            exclusionMasks: exclusionMasks,
            preferVideoToolbox: useVideoToolbox,
            request: request,
            processBox: processBox
        )

        if let initialCrop = composited, !isFrameDelta, !Task.isCancelled {
            beginAccurate()
            let initialReading = await visionFailure.capture(accurateReads) {
                try recognizeText(in: initialCrop.image, recognitionLanguages: ocrLanguages, customWords: customWords)
            }
            var ocr = initialReading
            // 21r: Conditional stroke-contrast 2nd pass ONLY when the clean temporal-median crop returns
            // empty text, confidence < 0.70, or doubtful words. Never overwrites the clean saved PNG.
            if let primary = initialReading,
               !Task.isCancelled,
               Stage1VisionSupport.shouldRunContrastSecondPass(
                   text: primary.text,
                   confidence: primary.confidence,
                   isNoise: primary.isNoise,
                   confirmedTerms: customWords
               ),
               let enhancedImage = Stage1VisionSupport.strokeContrastEnhancedImage(
                   rgba: initialCrop.rgbaData,
                   width: initialCrop.width,
                   height: initialCrop.height,
                   textBoxes: primary.textBoxes.isEmpty ? cue.readings.flatMap(\.textBoxes) : primary.textBoxes,
                   sourceFramesRGBA: precomposited?.sourceFramesRGBA ?? []
               ),
               let enhanced = await visionFailure.capture(accurateReads, {
                   try recognizeText(in: enhancedImage, recognitionLanguages: ocrLanguages, customWords: customWords)
               }),
               Stage1VisionSupport.shouldPreferEnhancedReading(
                   primaryText: primary.text,
                   primaryConfidence: primary.confidence,
                   primaryIsNoise: primary.isNoise,
                   enhancedText: enhanced.text,
                   enhancedConfidence: enhanced.confidence,
                   enhancedIsNoise: enhanced.isNoise,
                   confirmedTerms: customWords
               )
            {
                ocr = enhanced
            }

            if let ocr {
                let report = EdgeClipDetector.detectClippedEdges(
                    textBoxes: ocr.textBoxes,
                    activeZone: effectiveRect,
                    exclusionMasks: exclusionMasks,
                    margin: request.engines.stage1EdgeClipMargin
                )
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
                    let reading = await visionFailure.capture(accurateReads) {
                        try recognizeText(in: expandedCrop.image, recognitionLanguages: ocrLanguages, customWords: customWords)
                    }
                    guard let ocr = reading else { break }
                    let nextReport = EdgeClipDetector.detectClippedEdges(
                        textBoxes: ocr.textBoxes,
                        activeZone: effectiveRect,
                        exclusionMasks: exclusionMasks,
                        margin: request.engines.stage1EdgeClipMargin
                    )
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

    nonisolated static func compositeCrop(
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
            let startSec = min(max(0.0, Double(firstMs) / 1000.0), max(0.0, request.durationSeconds))
            let sampleFPS = Double(timestampsMs.count - 1) / spanSec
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
            Stage1Pulse.current?.beat()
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
            Stage1Pulse.current?.beat()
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
        ocrLanguages: [String],
        customWords: [String],
        preferVideoToolbox: Bool,
        processBox: ActiveProcessBox,
        beginAccurate: @escaping @Sendable () -> Void,
        onProgress: @escaping @Sendable (Stage1ProgressUpdate) -> Void
    ) async throws -> (samples: [Stage1FrameSample], usedVideoToolbox: Bool, noiseCount: Int) {
        if preferVideoToolbox {
            do {
                let (samples, noiseCount) = try await streamAndRecognize(
                    request: request,
                    zoneKind: zoneKind,
                    zoneRect: zoneRect,
                    exclusionMasks: exclusionMasks,
                    scanFPS: scanFPS,
                    zoneOffset: zoneOffset,
                    totalEstimatedFrames: totalEstimatedFrames,
                    fractions: fractions,
                    ocrLanguages: ocrLanguages,
                    customWords: customWords,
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
        let (samples, noiseCount) = try await streamAndRecognize(
            request: request,
            zoneKind: zoneKind,
            zoneRect: zoneRect,
            exclusionMasks: exclusionMasks,
            scanFPS: scanFPS,
            zoneOffset: zoneOffset,
            totalEstimatedFrames: totalEstimatedFrames,
            fractions: fractions,
            ocrLanguages: ocrLanguages,
            customWords: customWords,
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
        ocrLanguages: [String],
        customWords: [String],
        useVideoToolbox: Bool,
        processBox: ActiveProcessBox,
        beginAccurate: @escaping @Sendable () -> Void,
        onProgress: @escaping @Sendable (Stage1ProgressUpdate) -> Void
    ) async throws -> (samples: [Stage1FrameSample], noiseCount: Int) {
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
            ranges: request.scanWindowRanges,
            useVideoToolbox: useVideoToolbox
        )

        guard !Task.isCancelled else { return ([], 0) }

        let hasWindowRanges = !request.scanWindowRanges.isEmpty
        let process = Process()
        process.executableURL = URL(fileURLWithPath: request.ffmpegPath)
        process.arguments = args
        let outPipe = Pipe()
        let infoPipe: Pipe? = hasWindowRanges ? Pipe() : nil
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outPipe
        process.standardError = infoPipe ?? FileHandle.nullDevice

        // `waitUntilExit()` can wait forever when it runs on another thread than `run()`, as it does after an `await`.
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
        func flushBatch() async {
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
                let clipMargin = request.engines.stage1EdgeClipMargin

                let ordered = await concurrentFrames(batchSnapshot.count) { i -> (sample: Stage1FrameSample, isNoise: Bool)? in
                    let item = batchSnapshot[i]
                    guard !item.skipSameAsPrev, !visionFailure.hasFailed else { return nil }
                    let result: (sample: Stage1FrameSample, isNoise: Bool)?? = await visionFailure.capture(accurateReads) {
                        guard let cgImage = FFmpegStage1Pipeline.makeCGImage(
                            fromRGBA: item.data,
                            width: dims.width,
                            height: dims.height
                        ) else { return nil }
                        let dHash = PerceptualHash.computeDHash(from: cgImage)
                        let ocr = try recognizeText(in: cgImage, recognitionLanguages: ocrLanguages, customWords: customWords)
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
                    return result ?? nil
                }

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
                        message: "Scanning frames… \(globalFrame.formatted()) / \(totalDisplay.formatted())"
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
            if Task.isCancelled {
                return (samples, noiseCount)
            }

            let chunk = autoreleasepool { reader.availableData }
            if chunk.isEmpty {
                break
            }
            Stage1Pulse.current?.beat()
            buffer.append(chunk)

            while buffer.count - readOffset >= bytesPerFrame {
                if Task.isCancelled {
                    return (samples, noiseCount)
                }

                let start = buffer.startIndex + readOffset
                let frameBytes = Data(buffer[start..<(start + bytesPerFrame)])
                readOffset += bytesPerFrame

                let timestampMs: Int
                if let notes {
                    let info = notes.next()
                    timestampMs = info?.timestampMs ?? ((lastTimestampMs ?? -stepMs) + stepMs)
                    if let prevTs = lastTimestampMs, timestampMs - prevTs > stepMs * 2 {
                        lastFrameBytes = nil
                    }
                    lastTimestampMs = timestampMs
                } else {
                    timestampMs = Int((Double(frameIdx) * 1000.0 / scanFPS).rounded())
                }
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

        if Task.isCancelled {
            return (samples, noiseCount)
        }
        try? reader.close()
        // Cancelling ends the wait too. 21v (S-187): a scan that FFmpeg gave up on is not the whole episode, however many frames came.
        if let status = await exitStatus.first(where: { _ in true }), !Task.isCancelled, status != 0 {
            throw Stage1RunnerError.ffmpegFailed(status)
        }
        return (samples, noiseCount)
    }

    /// 21r: Full-buffer vectorized Accelerate frame diff so tiny punctuation cues (`"..."`, `"I"`)
    /// can never fall between stride samples.
    nonisolated static func areFramesNearlyIdentical(_ lhs: Data, _ rhs: Data) -> Bool {
        Stage1VisionSupport.areFramesNearlyIdentical(lhs, rhs)
    }

    // MARK: - Apple Vision OCR

    /// Runs a Revision 3 text request with E5RT CPU recovery. An empty result means Vision read the
    /// image and found no text. A failure throws.
    nonisolated static func textObservations(
        in image: CGImage,
        isCancelled: () -> Bool = { Task.isCancelled },
        configure: (VNRecognizeTextRequest) -> Void
    ) throws -> [VNRecognizedTextObservation] {
        // Vision rejects images up to 2 px on a side, which cannot hold text.
        guard image.width > 2, image.height > 2 else { return [] }
        return try VisionTextRecovery.recognize(isCancelled: isCancelled) { compute in
            let request = VNRecognizeTextRequest()
            request.revision = VNRecognizeTextRequestRevision3
            configure(request)
            try VisionTextRecovery.apply(compute, to: request)
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
            return request.results ?? []
        }
    }

    /// The Neural Engine takes accurate requests one after another, and each one blocks several threads while it
    /// waits. More at once are no faster, and enough of them leave Vision without a thread to finish on. Code that
    /// reads frames in parallel takes a permit for each accurate request.
    nonisolated static let accurateReads = AsyncPermits(4)

    /// Works on all frames of a batch at once and returns the results in frame order.
    nonisolated static func concurrentFrames<Output: Sendable>(
        _ count: Int, _ body: @escaping @Sendable (_ index: Int) async -> Output?
    ) async -> [Output?] {
        await withTaskGroup(of: (Int, Output?).self) { group in
            for index in 0..<count {
                group.addTask { (index, Task.isCancelled ? nil : await body(index)) }
            }
            return await group.reduce(into: Array(repeating: nil, count: count)) { $0[$1.0] = $1.1 }
        }
    }

    /// Reads the subtitle text in a Crop Zone image using decoupled default OCR languages (`["en-US"]`).
    nonisolated static func recognizeText(
        in image: CGImage,
        sourceLanguage: String = "eng",
        level: VNRequestTextRecognitionLevel = .accurate,
        isCancelled: () -> Bool = { Task.isCancelled }
    ) throws -> VisionOCRResult {
        _ = sourceLanguage
        return try recognizeText(
            in: image,
            recognitionLanguages: Stage1VisionSupport.hardsubVisionLanguages(presetOCRLanguage: nil),
            customWords: [],
            level: level,
            isCancelled: isCancelled
        )
    }

    /// Reads the subtitle text in a Crop Zone image with border padding + unpadded box remapping,
    /// adaptive `minimumTextHeight`, Revision 3 pinning, confirmed `customWords`, `topCandidates(3)`
    /// reranking, and relative vertical-overlap row grouping.
    nonisolated static func recognizeText(
        in image: CGImage,
        recognitionLanguages: [String],
        customWords: [String] = [],
        level: VNRequestTextRecognitionLevel = .accurate,
        isCancelled: () -> Bool = { Task.isCancelled }
    ) throws -> VisionOCRResult {
        try autoreleasepool {
            let prepared = Stage1VisionSupport.prepareHardsubForVision(image)
            let minTextHeight = Stage1VisionSupport.adaptiveMinimumTextHeight(
                originalCropHeight: image.height,
                paddedVisionHeight: prepared.image.height,
                scale: prepared.transform.scale
            )
            let resolvedLanguages = (level == .fast)
                ? ["en-US"]
                : (recognitionLanguages.isEmpty ? ["en-US"] : recognitionLanguages)

            let observations = try textObservations(in: prepared.image, isCancelled: isCancelled) { request in
                request.recognitionLevel = level
                request.usesLanguageCorrection = (level == .accurate)
                request.minimumTextHeight = minTextHeight
                request.recognitionLanguages = resolvedLanguages
                request.customWords = (level == .accurate) ? customWords : []
            }
            guard !observations.isEmpty else {
                return VisionOCRResult(text: "", confidence: 0, textBoxes: [])
            }

            let rawFound = observations.compactMap { observation -> RecognizedSubtitleLine? in
                let candidates = observation.topCandidates(3).map {
                    VisionTextCandidate(text: $0.string, confidence: Double($0.confidence))
                }
                guard let best = Stage1VisionSupport.selectBestCandidate(from: candidates, confirmedTerms: customWords) else {
                    return nil
                }
                return RecognizedSubtitleLine(
                    text: best.text,
                    confidence: best.confidence,
                    box: prepared.transform.unpad(visionBoundingBox: observation.boundingBox)
                )
            }
            guard !rawFound.isEmpty else {
                return VisionOCRResult(text: "", confidence: 0, textBoxes: [])
            }

            // Drop low-confidence stray junk specks before row merging so they never attach onto clean lines,
            // while preserving punctuation/dash fragments (`—`, `-`, `...`, quotes) and normal text.
            let hasConfidentReal = rawFound.contains { $0.confidence >= 0.5 && !SubtitleNoiseFilter.isNoise($0.text) }
            let mergeInput = hasConfidentReal
                ? rawFound.filter { !($0.confidence < 0.40 && SubtitleNoiseFilter.isJunkLine($0.text)) }
                : rawFound
            let mergedRows = Stage1VisionSupport.mergeGroupedRows(mergeInput)
            let lines = level == .accurate ? SubtitleNoiseFilter.subtitleLines(in: mergedRows) : mergedRows
            guard !lines.isEmpty else {
                return VisionOCRResult(text: "", confidence: 0, textBoxes: [], isNoise: !rawFound.isEmpty)
            }
            return VisionOCRResult(
                text: SubtitleNoiseFilter.sanitized(lines.map(\.text).joined(separator: "\n")),
                confidence: lines.reduce(0) { $0 + $1.confidence } / Double(lines.count),
                textBoxes: lines.map(\.box)
            )
        }
    }

    /// Runs primary Vision recognition on a composited crop and, ONLY when empty / confidence < 0.70 /
    /// doubtful words, runs one conditional stroke-contrast-enhanced second Vision pass and keeps the cleaner read.
    nonisolated static func recognizeCompositedCropWithConditionalContrast(
        crop: CompositedCropResult,
        fallbackTextBoxes: [NormalizedTextBox] = [],
        sourceFramesRGBA: [Data] = [],
        recognitionLanguages: [String],
        customWords: [String] = [],
        isCancelled: () -> Bool = { Task.isCancelled }
    ) throws -> (result: VisionOCRResult, didRunSecondPass: Bool) {
        let primary = try recognizeText(
            in: crop.image,
            recognitionLanguages: recognitionLanguages,
            customWords: customWords,
            isCancelled: isCancelled
        )
        guard !isCancelled(),
              Stage1VisionSupport.shouldRunContrastSecondPass(
                  text: primary.text,
                  confidence: primary.confidence,
                  isNoise: primary.isNoise,
                  confirmedTerms: customWords
              ),
              let enhancedImage = Stage1VisionSupport.strokeContrastEnhancedImage(
                  rgba: crop.rgbaData,
                  width: crop.width,
                  height: crop.height,
                  textBoxes: primary.textBoxes.isEmpty ? fallbackTextBoxes : primary.textBoxes,
                  sourceFramesRGBA: sourceFramesRGBA
              )
        else {
            return (primary, false)
        }

        let enhanced = try recognizeText(
            in: enhancedImage,
            recognitionLanguages: recognitionLanguages,
            customWords: customWords,
            isCancelled: isCancelled
        )
        let keepEnhanced = Stage1VisionSupport.shouldPreferEnhancedReading(
            primaryText: primary.text,
            primaryConfidence: primary.confidence,
            primaryIsNoise: primary.isNoise,
            enhancedText: enhanced.text,
            enhancedConfidence: enhanced.confidence,
            enhancedIsNoise: enhanced.isNoise,
            confirmedTerms: customWords
        )
        return (keepEnhanced ? enhanced : primary, true)
    }

    nonisolated static func visionLanguageHints(for preset: ShowPresetSnapshot) -> [String] {
        Stage1VisionSupport.hardsubVisionLanguages(presetOCRLanguage: preset.subtitleOCRLanguage)
    }

    nonisolated static func hasSubtitleLumaPresence(rgba: Data) -> Bool {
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
