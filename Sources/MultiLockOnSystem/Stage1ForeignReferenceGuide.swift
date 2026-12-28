import CoreGraphics
import Foundation
import MultiLockOnSystemKit
import Observation
import os
import SwiftData

// MARK: - 21s (S-183) Transient Foreign Reference UI & Sync Probe State (Off Models.swift)

struct PendingForeignSyncProbeWarning: Identifiable, Equatable {
    let id = UUID()
    let jobUID: UUID
    let jobTitle: String
    let probeResult: ForeignSyncProbeResult
    let currentOffsetMs: Int
    let forceRerun: Bool
    let allowOverwriteImportedLines: Bool
}

/// Owned by `CaptureQueuePipelineController` so all transient foreign-sub probe/parse/fill UI state
/// stays strictly off `Models.swift`.
@MainActor
@Observable
final class ForeignReferenceUIState {
    var loadedTracks: [UUID: ForeignReferenceTrack] = [:]
    var isLoadingByJob: [UUID: Bool] = [:]
    var errorByJob: [UUID: String] = [:]
    var pendingSyncProbeWarning: PendingForeignSyncProbeWarning? = nil
    var fillingCueUID: UUID? = nil
    var fillErrorMessage: String? = nil

    @ObservationIgnored var parseTasks: [UUID: Task<Void, Never>] = [:]
    /// 21v (S-187): the one fill that may still write. A run that was stopped or replaced finds another number here.
    @ObservationIgnored private(set) var fillRunID: UUID? = nil
    @ObservationIgnored private var fillTask: Task<Bool, Never>? = nil
    @ObservationIgnored private var fillProcessBox: WorkerProcessBox? = nil

    func beginFill(_ id: UUID, cue: UUID, box: WorkerProcessBox?) {
        cancelFill()
        (fillRunID, fillingCueUID, fillProcessBox) = (id, cue, box)
    }

    func setFillTask(_ task: Task<Bool, Never>, id: UUID) {
        if fillRunID == id { fillTask = task } else { task.cancel() }
    }

    /// Without an `id` it stops whichever fill runs.
    func cancelFill(_ id: UUID? = nil) {
        guard let current = fillRunID, id.map({ $0 == current }) ?? true else { return }
        fillTask?.cancel()
        fillProcessBox?.terminateTreeAndClear()
        endFill(current)
    }

    func endFill(_ id: UUID) {
        guard fillRunID == id else { return }
        (fillRunID, fillTask, fillProcessBox, fillingCueUID) = (nil, nil, nil, nil)
    }

    func cancelAll() {
        for task in parseTasks.values { task.cancel() }
        parseTasks.removeAll()
        cancelFill()
    }

    func clear(jobUID: UUID) {
        parseTasks[jobUID]?.cancel()
        parseTasks[jobUID] = nil
        loadedTracks[jobUID] = nil
        isLoadingByJob[jobUID] = nil
        errorByJob[jobUID] = nil
        if pendingSyncProbeWarning?.jobUID == jobUID {
            pendingSyncProbeWarning = nil
        }
    }
}

// MARK: - Guided Stage 1 Runner Helpers (Pre-OCR Sync Probe, Exact Timing Overlay, Metadata & Signs)

extension Stage1Runner {
    /// Extracts temporal-median crops for a batch of cues sharing one `zoneRect` using explicit
    /// per-cue timestamp lists (e.g. `[start + 20%, mid, end - 20%]` for Exact Timing Overlay and Sync Probe),
    /// reusing `21r`'s single-spawn batched FFmpeg crop pipeline (`batchedCroppedFrameArguments`).
    nonisolated static func extractBatchedCueCrops(
        timestampItems: [(index: Int, timestampsMs: [Int])],
        zoneRect: CropNormRect,
        exclusionMasks: [CropNormRect],
        preferVideoToolbox: Bool,
        request: Stage1RunRequest,
        tempParentDir: URL,
        processBox: ActiveProcessBox,
        ffmpegSpawnCounter: OSAllocatedUnfairLock<Int>? = nil
    ) -> [Int: BatchedCueCrop] {
        guard !timestampItems.isEmpty, !Task.isCancelled else { return [:] }
        let dims = FFmpegStage1Pipeline.outputDimensions(
            for: zoneRect,
            codedWidth: request.codedWidth,
            codedHeight: request.codedHeight,
            sampleAspectRatio: request.sampleAspectRatio
        )
        let bytesPerFrame = dims.width * dims.height * 4
        guard bytesPerFrame > 0 else { return [:] }

        let batchDir = tempParentDir.appending(path: ".fref-\(UUID().uuidString)", directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: batchDir, withIntermediateDirectories: true)
        } catch {
            return [:]
        }
        defer { try? FileManager.default.removeItem(at: batchDir) }

        var specs: [FFmpegStage1Pipeline.BatchedCropExtractionSpec] = []
        specs.reserveCapacity(timestampItems.count)

        for (offset, item) in timestampItems.enumerated() {
            let timestamps = item.timestampsMs
            guard !timestamps.isEmpty else { continue }
            let outPath = batchDir.appending(path: "f_\(offset).rgba").path
            if timestamps.count >= 2,
               let firstMs = timestamps.first,
               let lastMs = timestamps.last,
               lastMs > firstMs
            {
                let spanSec = Double(lastMs - firstMs) / 1000.0
                let startSec = min(max(0.0, Double(firstMs) / 1000.0), max(0.0, request.durationSeconds))
                let sampleFPS = Double(timestamps.count - 1) / spanSec
                specs.append(FFmpegStage1Pipeline.BatchedCropExtractionSpec(
                    cueIndex: item.index,
                    startSeconds: startSec,
                    durationSeconds: spanSec + 0.12,
                    sampleFPS: sampleFPS,
                    maxFrames: timestamps.count,
                    outputPath: outPath
                ))
            } else {
                let ts = timestamps[0]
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

    // MARK: Pre-OCR Sync Probe (Hardsubs — Exact Timing Overlay)

    /// Probes 8–10 evenly spread foreign dialogue cues (or all if fewer) with batched `compositeCrop`
    /// + Vision before running Exact Timing Overlay.
    nonisolated static func runForeignSyncProbe(
        request: Stage1RunRequest,
        track: ForeignReferenceTrack,
        processBox: ActiveProcessBox,
        targetCount: Int = ForeignReferenceGuideEngine.defaultSyncProbeCueCount,
        ffmpegSpawnCounter: OSAllocatedUnfairLock<Int>? = nil,
        onProgress: @escaping @Sendable (Stage1ProgressUpdate) -> Void = { _ in }
    ) async throws -> ForeignSyncProbeResult {
        guard FileManager.default.isExecutableFile(atPath: request.ffmpegPath) else {
            throw Stage1RunnerError.missingFFmpeg
        }
        guard FileManager.default.fileExists(atPath: request.videoPath) else {
            throw Stage1RunnerError.videoFileMissing(request.videoPath)
        }

        let probeCues = ForeignReferenceGuideEngine.selectSyncProbeCues(
            from: track.dialogue,
            targetCount: targetCount
        )
        guard !probeCues.isEmpty else {
            return ForeignSyncProbeResult(probedCount: 0, visibleTextCount: 0)
        }

        let cacheManager = StageCacheManager(rootDirectory: request.cacheRootDirectory)
        let probeDir = cacheManager.stage1CropsDirectory(for: request.jobUID)
        try FileManager.default.createDirectory(at: probeDir, withIntermediateDirectories: true)

        let masks = request.preset.exclusionMasks.map(\.rect)
        let ocrLanguages = Stage1VisionSupport.hardsubVisionLanguages(presetOCRLanguage: request.preset.subtitleOCRLanguage)
        let customWords = ForeignReferenceGuideEngine.supplementedCustomWords(
            base: Stage1VisionSupport.buildCustomWords(from: request.preset),
            foreignHints: request.extraCustomWords
        )
        let maxVideoMs = max(1, Int((max(0.1, request.durationSeconds) * 1_000.0).rounded()))
        let isFrameDelta = request.engines.stage1Engine == .frameDelta

        onProgress(Stage1ProgressUpdate(
            scannedFrames: 0,
            totalFrames: probeCues.count,
            fraction: 0.05,
            message: "Checking sync against \(probeCues.count) foreign cues…"
        ))

        var cropsByOffset: [Int: BatchedCueCrop] = [:]
        for zoneKind in [ZoneKind.bottom, ZoneKind.top] {
            let matching = probeCues.enumerated().filter { _, cue in
                let effective: ZoneKind = (cue.isTopZone && request.preset.hasTopZone) ? .top : .bottom
                return effective == zoneKind
            }
            guard !matching.isEmpty else { continue }
            let zoneRect = (zoneKind == .top && request.preset.hasTopZone)
                ? request.preset.topZone
                : request.preset.bottomZone

            let items: [(index: Int, timestampsMs: [Int])] = matching.map { offset, cue in
                let ts = ForeignReferenceGuideEngine.exactOverlaySampleTimestampsMs(
                    startMs: cue.startMs,
                    endMs: cue.endMs,
                    maxVideoMs: maxVideoMs
                )
                return (offset, ts)
            }
            let batchResult = extractBatchedCueCrops(
                timestampItems: items,
                zoneRect: zoneRect,
                exclusionMasks: masks,
                preferVideoToolbox: true,
                request: request,
                tempParentDir: probeDir,
                processBox: processBox,
                ffmpegSpawnCounter: ffmpegSpawnCounter
            )
            for (k, v) in batchResult { cropsByOffset[k] = v }
        }

        if Task.isCancelled {
            throw CancellationError()
        }

        let visionFailure = Stage1VisionFailure()
        var visibleCount = 0
        let frozenCrops = cropsByOffset

        let detectedFlags = await concurrentFrames(probeCues.count) { offset -> Bool? in
            guard !Task.isCancelled, !visionFailure.hasFailed else { return nil }
            guard let entry = frozenCrops[offset] else { return false }
            if isFrameDelta {
                return hasSubtitleLumaPresence(rgba: entry.crop.rgbaData)
            }
            let res: Bool? = await visionFailure.capture(accurateReads) {
                let outcome = try recognizeCompositedCropWithConditionalContrast(
                    crop: entry.crop,
                    sourceFramesRGBA: entry.sourceFramesRGBA,
                    recognitionLanguages: ocrLanguages,
                    customWords: customWords
                )
                let cleaned = outcome.result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                return !cleaned.isEmpty && !outcome.result.isNoise
            }
            return res ?? false
        }

        if Task.isCancelled {
            throw CancellationError()
        }
        try visionFailure.check()

        for hasText in detectedFlags where hasText == true {
            visibleCount += 1
        }

        let evaluation = ForeignReferenceGuideEngine.evaluateSyncProbe(
            probedCount: probeCues.count,
            visibleTextCount: visibleCount
        )
        onProgress(Stage1ProgressUpdate(
            scannedFrames: probeCues.count,
            totalFrames: probeCues.count,
            fraction: 1.0,
            message: "Sync probe: \(evaluation.summaryText)"
        ))
        return evaluation
    }

    // MARK: Exact Timing Overlay (Fastest Guided Hardsub Stage 1)

    /// Skips full-episode 2–4 fps scanning and `Stage1TimingPass`. Samples 3-frame temporal medians
    /// strictly inside each offset-adjusted foreign dialogue cue via batched `compositeCrop`, runs
    /// `21r` Vision OCR + conditional contrast 2nd pass + Auto-Expand, deduplicates consecutive
    /// split foreign cues producing identical normalized OCR text, preserves empty-OCR cues flagged,
    /// and optionally imports positioned signs.
    nonisolated static func runExactTimingOverlay(
        request: Stage1RunRequest,
        track: ForeignReferenceTrack,
        config: ForeignReferenceConfig,
        processBox: ActiveProcessBox,
        ffmpegSpawnCounter: OSAllocatedUnfairLock<Int>? = nil,
        onProgress: @escaping @Sendable (Stage1ProgressUpdate) -> Void
    ) async throws -> Stage1RunOutcome {
        let startClock = ContinuousClock.now
        let masks = request.preset.exclusionMasks.map(\.rect)
        let ocrLanguages = Stage1VisionSupport.hardsubVisionLanguages(presetOCRLanguage: request.preset.subtitleOCRLanguage)
        let customWords = ForeignReferenceGuideEngine.supplementedCustomWords(
            base: Stage1VisionSupport.buildCustomWords(from: request.preset),
            foreignHints: request.extraCustomWords
        )
        let isFrameDelta = request.engines.stage1Engine == .frameDelta
        let maxVideoMs = max(1, Int((max(0.1, request.durationSeconds) * 1_000.0).rounded()))
        let cacheManager = StageCacheManager(rootDirectory: request.cacheRootDirectory)
        let cropsDir = cacheManager.stage1CropsDirectory(for: request.jobUID)
        try? FileManager.default.removeItem(at: cropsDir)
        try FileManager.default.createDirectory(at: cropsDir, withIntermediateDirectories: true)

        let dialogue = track.dialogue
        let total = dialogue.count
        var candidates = [ExactOverlayCueCandidate?](repeating: nil, count: total)
        let visionFailure = Stage1VisionFailure()
        var completed = 0
        var previousCompletion: Double?

        onProgress(Stage1ProgressUpdate(
            scannedFrames: 0,
            totalFrames: max(1, total),
            fraction: 0.02,
            message: "Reading \(total.formatted()) foreign-timed dialogue cues…",
            watchdogEvent: .accurateStartup
        ))

        if total > 0 {
            var zoneBatches: [(zoneRect: CropNormRect, indices: [Int])] = []
            for zoneKind in [ZoneKind.bottom, ZoneKind.top] {
                let matching = dialogue.indices.filter { idx in
                    let effective: ZoneKind = (dialogue[idx].isTopZone && request.preset.hasTopZone) ? .top : .bottom
                    return effective == zoneKind
                }
                guard !matching.isEmpty else { continue }
                let zoneRect = (zoneKind == .top && request.preset.hasTopZone)
                    ? request.preset.topZone
                    : request.preset.bottomZone
                for start in stride(from: 0, to: matching.count, by: cropExtractionBatchSize) {
                    let slice = Array(matching[start..<min(start + cropExtractionBatchSize, matching.count)])
                    zoneBatches.append((zoneRect, slice))
                }
            }

            let maxWorkers = min(4, max(1, ProcessInfo.processInfo.activeProcessorCount / 2))

            for batch in zoneBatches {
                if Task.isCancelled || visionFailure.hasFailed { break }
                let tsItems: [(index: Int, timestampsMs: [Int])] = batch.indices.map { idx in
                    let cue = dialogue[idx]
                    return (
                        idx,
                        ForeignReferenceGuideEngine.exactOverlaySampleTimestampsMs(
                            startMs: cue.startMs,
                            endMs: cue.endMs,
                            maxVideoMs: maxVideoMs
                        )
                    )
                }
                let cropsMap = extractBatchedCueCrops(
                    timestampItems: tsItems,
                    zoneRect: batch.zoneRect,
                    exclusionMasks: masks,
                    preferVideoToolbox: true,
                    request: request,
                    tempParentDir: cropsDir,
                    processBox: processBox,
                    ffmpegSpawnCounter: ffmpegSpawnCounter
                )
                if Task.isCancelled { break }

                await withTaskGroup(of: (Int, ExactOverlayCueCandidate)?.self) { group in
                    var nextPos = 0
                    let initial = min(maxWorkers, batch.indices.count)

                    func enqueue(_ idx: Int) {
                        let foreign = dialogue[idx]
                        let pre = cropsMap[idx]
                        let baseZone = batch.zoneRect
                        let sampleTimes = ForeignReferenceGuideEngine.exactOverlaySampleTimestampsMs(
                            startMs: foreign.startMs,
                            endMs: foreign.endMs,
                            maxVideoMs: maxVideoMs
                        )
                        group.addTask {
                            guard !Task.isCancelled, !visionFailure.hasFailed else { return nil }
                            let built = await readExactOverlayCue(
                                foreign: foreign,
                                cueNumber: idx + 1,
                                sampleTimestampsMs: sampleTimes,
                                baseZone: baseZone,
                                exclusionMasks: masks,
                                ocrLanguages: ocrLanguages,
                                customWords: customWords,
                                precomposited: pre,
                                isFrameDelta: isFrameDelta,
                                request: request,
                                cacheManager: cacheManager,
                                processBox: processBox,
                                visionFailure: visionFailure
                            )
                            return (idx, built)
                        }
                    }

                    while nextPos < initial {
                        enqueue(batch.indices[nextPos])
                        nextPos += 1
                    }

                    while let pair = await group.next() {
                        if let (idx, cand) = pair {
                            candidates[idx] = cand
                        }
                        completed += 1
                        let now = ProcessInfo.processInfo.systemUptime
                        let elapsed = previousCompletion.map { now - $0 } ?? 0
                        previousCompletion = now
                        onProgress(Stage1ProgressUpdate(
                            scannedFrames: completed,
                            totalFrames: max(1, total),
                            fraction: 0.05 + 0.88 * (Double(completed) / Double(max(1, total))),
                            message: "Exact Overlay OCR \(completed.formatted()) / \(total.formatted()) cues…",
                            completion: CueCompletion(
                                modelID: request.engines.stage1Engine.rawValue,
                                completed: completed,
                                total: total,
                                seconds: elapsed
                            )
                        ))

                        if Task.isCancelled || visionFailure.hasFailed {
                            group.cancelAll()
                            break
                        }
                        if nextPos < batch.indices.count {
                            enqueue(batch.indices[nextPos])
                            nextPos += 1
                        }
                    }
                }
            }
        }

        if Task.isCancelled {
            return Stage1RunOutcome(cues: [], scannedFrames: completed, usedCache: false, wasCancelled: true)
        }
        try visionFailure.check()

        let orderedCandidates = candidates.compactMap(\.self)
        let deduped = ForeignReferenceGuideEngine.deduplicateAdjacentExactOverlayCues(orderedCandidates)

        // Remove orphaned crops from absorbed split-duplicate cues cleanly.
        let keptCropNames = Set(deduped.compactMap(\.cropFilename))
        for cand in orderedCandidates {
            if let name = cand.cropFilename, !keptCropNames.contains(name) {
                try? FileManager.default.removeItem(at: cropsDir.appending(path: name))
            }
        }

        var finalCues: [CachedStage1Cue] = deduped.enumerated().map { offset, item in
            CachedStage1Cue(
                id: item.id,
                index: offset + 1,
                startMs: item.startMs,
                endMs: item.endMs,
                zone: item.isTopZone ? .top : item.zone,
                rawText: item.ocrText,
                cropFilename: item.cropFilename,
                effectiveCropRect: item.effectiveCropRect,
                wasAutoExpanded: item.wasAutoExpanded,
                clippedEdges: item.clippedEdges,
                isTextClipped: false,
                isMissingLineProbe: false,
                isTypesetSweepProbe: false,
                isTypeset: false,
                isNoise: false,
                isForced: false,
                typesetBounds: nil,
                confidence: item.ocrText.isEmpty ? 0.0 : item.confidence,
                foreignReferenceText: item.foreignReferenceText,
                speakerLabel: item.actor,
                isItalic: item.isItalic,
                isSign: false,
                signComment: "",
                importedASS: nil
            )
        }

        if config.importPositionedSigns && !track.signs.isEmpty {
            finalCues.append(contentsOf: makeImportedSignCues(from: track.signs))
            finalCues.sort { lhs, rhs in
                if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
                return !lhs.isSign && rhs.isSign
            }
            for i in finalCues.indices { finalCues[i].index = i + 1 }
        }

        try cacheManager.saveStage1Cues(
            finalCues,
            fingerprint: request.stage1Fingerprint,
            jobUID: request.jobUID
        )

        let elapsed = ContinuousClock.now - startClock
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18

        onProgress(Stage1ProgressUpdate(
            scannedFrames: total,
            totalFrames: max(1, total),
            fraction: 1.0,
            message: "Exact Timing Overlay complete (\(finalCues.count) cues)"
        ))

        return Stage1RunOutcome(
            cues: finalCues,
            scannedFrames: total,
            usedCache: false,
            wasCancelled: false,
            scanDurationSeconds: 0,
            refineDurationSeconds: seconds,
            typesetSweepDurationSeconds: 0,
            filteredNoiseCount: 0
        )
    }

    private nonisolated static func readExactOverlayCue(
        foreign: ForeignReferenceDialogueCue,
        cueNumber: Int,
        sampleTimestampsMs: [Int],
        baseZone: CropNormRect,
        exclusionMasks: [CropNormRect],
        ocrLanguages: [String],
        customWords: [String],
        precomposited: BatchedCueCrop?,
        isFrameDelta: Bool,
        request: Stage1RunRequest,
        cacheManager: StageCacheManager,
        processBox: ActiveProcessBox,
        visionFailure: Stage1VisionFailure
    ) async -> ExactOverlayCueCandidate {
        var effectiveRect = baseZone
        var wasAutoExpanded = false
        var composited = precomposited?.crop ?? compositeCrop(
            timestampsMs: sampleTimestampsMs,
            zoneRect: effectiveRect,
            exclusionMasks: exclusionMasks,
            preferVideoToolbox: true,
            request: request,
            processBox: processBox
        )

        var finalText = ""
        var finalConfidence = 0.0
        var recordedClippedEdges = Set<CropEdge>()
        var activeClippedEdges = Set<CropEdge>()

        if let initialCrop = composited, !Task.isCancelled {
            if isFrameDelta {
                let hasBright = hasSubtitleLumaPresence(rgba: initialCrop.rgbaData)
                finalText = hasBright ? "Cue \(cueNumber)" : ""
                finalConfidence = hasBright ? 0.80 : 0.0
            } else if let outcome = await visionFailure.capture(accurateReads, {
                try recognizeCompositedCropWithConditionalContrast(
                    crop: initialCrop,
                    sourceFramesRGBA: precomposited?.sourceFramesRGBA ?? [],
                    recognitionLanguages: ocrLanguages,
                    customWords: customWords
                )
            }) {
                let ocr = outcome.result
                let cleaned = ocr.isNoise ? "" : ocr.text.trimmingCharacters(in: .whitespacesAndNewlines)
                finalText = cleaned
                finalConfidence = cleaned.isEmpty ? 0.0 : ocr.confidence
                let report = EdgeClipDetector.detectClippedEdges(
                    textBoxes: ocr.textBoxes,
                    activeZone: effectiveRect,
                    exclusionMasks: exclusionMasks,
                    margin: request.engines.stage1EdgeClipMargin
                )
                activeClippedEdges = report.touchedEdges
                recordedClippedEdges = report.touchedEdges
            }
        }

        if request.engines.stage1AutoExpandEnabled && !activeClippedEdges.isEmpty && !isFrameDelta {
            let maxSteps = max(1, min(request.engines.stage1MaxAutoExpandSteps, 4))
            for _ in 0..<maxSteps {
                if Task.isCancelled || activeClippedEdges.isEmpty { break }
                let expanded = effectiveRect.expandedForClippedEdges(
                    activeClippedEdges,
                    verticalPadFraction: 0.15,
                    horizontalPadFraction: 0.10
                )
                guard expanded != effectiveRect,
                      let expandedCrop = compositeCrop(
                          timestampsMs: sampleTimestampsMs,
                          zoneRect: expanded,
                          exclusionMasks: exclusionMasks,
                          preferVideoToolbox: true,
                          request: request,
                          processBox: processBox
                      )
                else { break }

                effectiveRect = expanded
                wasAutoExpanded = true
                composited = expandedCrop

                if let ocr = await visionFailure.capture(accurateReads, {
                    try recognizeText(in: expandedCrop.image, recognitionLanguages: ocrLanguages, customWords: customWords)
                }) {
                    let cleaned = ocr.isNoise ? "" : ocr.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleaned.isEmpty {
                        finalText = cleaned
                        finalConfidence = ocr.confidence
                    }
                    let report = EdgeClipDetector.detectClippedEdges(
                        textBoxes: ocr.textBoxes,
                        activeZone: effectiveRect,
                        exclusionMasks: exclusionMasks,
                        margin: request.engines.stage1EdgeClipMargin
                    )
                    activeClippedEdges = report.touchedEdges
                    recordedClippedEdges.formUnion(report.touchedEdges)
                    if !report.isClipped { break }
                } else {
                    break
                }
            }
        }

        // Always save crop PNG (including empty-OCR cues) so the reviewer can inspect the frame in Sub Review.
        var savedFilename: String? = nil
        if let finalCrop = composited, !Task.isCancelled {
            let filename = String(format: "cue_%04d.png", cueNumber)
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
        return ExactOverlayCueCandidate(
            id: UUID(),
            startMs: foreign.startMs,
            endMs: foreign.endMs,
            zone: foreign.zone,
            ocrText: finalText,
            confidence: finalConfidence,
            cropFilename: savedFilename,
            effectiveCropRect: effectiveRect,
            wasAutoExpanded: wasAutoExpanded,
            clippedEdges: edgeNames,
            foreignReferenceText: foreign.text,
            actor: foreign.actor,
            isItalic: foreign.isItalic,
            isTopZone: foreign.isTopZone
        )
    }

    // MARK: Post-OCR Metadata Transfer & Sign Import (Windowed Scan, Metadata-Only, & Bitmap OCR)

    // Scoped to each runner task, including bitmap decoding. New detections have no source lock.
    @TaskLocal nonisolated static var sourceLocks: [UUID: CueLockFlags] = [:]

    /// Matches discovered hardsub or bitmap OCR cues against offset-adjusted foreign dialogue cues
    /// by best temporal overlap, transfers `Actor`/speaker, `\i1` italic, `\an8` top-line alignment,
    /// and `foreignReferenceText`, and appends optional imported positioned signs.
    nonisolated static func applyForeignMetadataAndSigns(
        to cues: [CachedStage1Cue],
        track: ForeignReferenceTrack,
        config: ForeignReferenceConfig
    ) -> [CachedStage1Cue] {
        var updated = cues.map { cue -> CachedStage1Cue in
            guard !cue.isTypeset && !cue.isSign && !cue.isTypesetSweepProbe && !cue.isNoise else {
                return cue
            }
            guard let match = ForeignReferenceGuideEngine.matchOverlappingForeignCues(
                startMs: cue.startMs,
                endMs: cue.endMs,
                in: track.dialogue
            ) else {
                return cue
            }
            let transfer = ForeignReferenceGuideEngine.applyMetadataTransfer(
                existingSpeaker: cue.speakerLabel,
                existingIsItalic: cue.isItalic,
                existingZone: cue.zone,
                locks: sourceLocks[cue.id] ?? CueLockFlags(),
                matchedForeign: match.primary,
                combinedForeignText: match.combinedForeignText
            )
            var copy = cue
            copy.speakerLabel = transfer.speakerLabel
            copy.isItalic = transfer.isItalic
            copy.zone = transfer.zone
            copy.foreignReferenceText = transfer.foreignReferenceText
            return copy
        }

        if config.importPositionedSigns && !track.signs.isEmpty {
            updated.append(contentsOf: makeImportedSignCues(from: track.signs))
            updated.sort { lhs, rhs in
                if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
                return !lhs.isSign && rhs.isSign
            }
            for idx in updated.indices {
                updated[idx].index = idx + 1
            }
        }
        return updated
    }

    nonisolated static func makeImportedSignCues(from signs: [ForeignReferenceSignEvent]) -> [CachedStage1Cue] {
        signs.enumerated().map { offset, sign in
            CachedStage1Cue(
                id: UUID(),
                index: offset + 1,
                startMs: sign.startMs,
                endMs: sign.endMs,
                zone: sign.isTopZone ? .top : .bottom,
                rawText: sign.text,
                cropFilename: nil,
                effectiveCropRect: sign.typesetBounds,
                wasAutoExpanded: false,
                clippedEdges: [],
                isTextClipped: false,
                isMissingLineProbe: false,
                isTypesetSweepProbe: false,
                isTypeset: true,
                isNoise: false,
                isForced: false,
                typesetBounds: sign.typesetBounds,
                confidence: 1.0,
                foreignReferenceText: sign.text.isEmpty ? nil : sign.text,
                speakerLabel: sign.actor,
                isItalic: sign.isItalic,
                isSign: true,
                signComment: sign.signComment,
                importedASS: sign.importedASS
            )
        }
    }
}

// MARK: - AppModel Foreign Reference Lifecycle, Karaoke Harvest & Single-Cue S-081 Fill

extension AppModel {
    /// Attaches an optional foreign reference subtitle file (`.ass`, `.ssa`, `.srt`, `.vtt`) to a job,
    /// parsing strictly off the main actor via `SubtitleImportEngine` and reporting via `ActivityCenter`.
    @discardableResult
    func attachForeignReferenceSubtitle(
        url: URL,
        to jobUID: UUID,
        offsetMs: Int = 0,
        limits: SubtitleImportLimits = .default
    ) -> Task<Void, Never> {
        let state = capturePipeline.foreignReference
        state.parseTasks[jobUID]?.cancel()
        state.errorByJob[jobUID] = nil
        state.isLoadingByJob[jobUID] = true

        let stdURL = url.standardizedFileURL
        let clampedOffset = ForeignReferenceConfig.clampOffset(offsetMs)
        let page: SidebarItem = fetchJob(uid: jobUID)?.inputSourceKind.isBitmapSubtitle == true ? .bitmapSubs : .captureQueue
        let run = activity(
            "Foreign Reference Sub",
            page: page,
            jobUID: jobUID,
            step: "Parsing \(stdURL.lastPathComponent)…"
        )

        let task = run.task { [weak self] in
            guard let self else { return }
            defer {
                state.isLoadingByJob[jobUID] = false
                state.parseTasks[jobUID] = nil
            }
            do {
                let track = try await BackgroundIO.run {
                    try Task.checkCancellation()
                    return try ForeignReferenceGuideEngine.loadAndClassify(
                        url: stdURL,
                        offsetMs: clampedOffset,
                        limits: limits
                    )
                }
                guard !Task.isCancelled, let job = self.fetchJob(uid: jobUID) else { return }

                let existingMode = job.foreignReferenceConfig?.mode ?? .windowedScan
                let config = track.defaultConfig(filePath: stdURL.path, mode: existingMode)
                job.foreignReferenceConfig = config
                state.loadedTracks[jobUID] = track
                state.errorByJob[jobUID] = nil
                try? self.container.mainContext.save()
                self.cacheRevision &+= 1
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                run.fail(error)
                state.errorByJob[jobUID] = error.localizedDescription
            }
        }
        state.parseTasks[jobUID] = task
        return task
    }

    func removeForeignReferenceSubtitle(from jobUID: UUID) {
        capturePipeline.foreignReference.clear(jobUID: jobUID)
        guard let job = fetchJob(uid: jobUID) else { return }
        job.foreignReferenceConfig = nil
        try? container.mainContext.save()
        cacheRevision &+= 1
    }

    func updateForeignReferenceMode(_ mode: ForeignReferenceGuideMode, for jobUID: UUID) {
        guard let job = fetchJob(uid: jobUID), var config = job.foreignReferenceConfig else { return }
        guard config.mode != mode else { return }
        config.mode = mode
        job.foreignReferenceConfig = config
        try? container.mainContext.save()
        cacheRevision &+= 1
    }

    func updateForeignReferenceOffset(_ offsetMs: Int, for jobUID: UUID) {
        guard let job = fetchJob(uid: jobUID), var config = job.foreignReferenceConfig else { return }
        let clamped = ForeignReferenceConfig.clampOffset(offsetMs)
        guard config.offsetMs != clamped else { return }
        config.offsetMs = clamped
        job.foreignReferenceConfig = config
        // Invalidate cached in-memory track so next extraction/probe re-classifies with the updated offset.
        capturePipeline.foreignReference.loadedTracks[jobUID] = nil
        try? container.mainContext.save()
        cacheRevision &+= 1
    }

    func updateForeignReferenceToggles(
        for jobUID: UUID,
        importPositionedSigns: Bool? = nil,
        harvestRomajiKaraoke: Bool? = nil,
        hintProperNouns: Bool? = nil
    ) {
        guard let job = fetchJob(uid: jobUID), var config = job.foreignReferenceConfig else { return }
        if let importPositionedSigns { config.importPositionedSigns = importPositionedSigns }
        if let harvestRomajiKaraoke { config.harvestRomajiKaraoke = harvestRomajiKaraoke }
        if let hintProperNouns { config.hintProperNouns = hintProperNouns }
        job.foreignReferenceConfig = config
        try? container.mainContext.save()
        cacheRevision &+= 1
    }

    /// Loads or returns the offset-current `ForeignReferenceTrack` off `@MainActor` when a job has
    /// an attached `foreignReferenceConfig`.
    func loadForeignReferenceTrackOffMain(
        for config: ForeignReferenceConfig,
        jobUID: UUID
    ) async throws -> ForeignReferenceTrack {
        guard config.filePath.hasPrefix("/") else { throw CocoaError(.fileNoSuchFile) }
        if let cached = capturePipeline.foreignReference.loadedTracks[jobUID],
           cached.offsetMs == config.offsetMs,
           cached.contentDigest == config.contentDigest
        {
            return cached
        }
        let url = URL(fileURLWithPath: config.filePath)
        let offset = config.offsetMs
        let track = try await BackgroundIO.run {
            try Task.checkCancellation()
            return try ForeignReferenceGuideEngine.loadAndClassify(url: url, offsetMs: offset)
        }
        capturePipeline.foreignReference.loadedTracks[jobUID] = track
        return track
    }

    // MARK: Sync Probe Warning Resolution Actions

    func resolveSyncProbeAdjustOffset(_ newOffsetMs: Int) {
        guard let warning = capturePipeline.foreignReference.pendingSyncProbeWarning else { return }
        capturePipeline.foreignReference.pendingSyncProbeWarning = nil
        updateForeignReferenceOffset(newOffsetMs, for: warning.jobUID)
        startStage1Extraction(
            for: warning.jobUID,
            forceRerun: warning.forceRerun,
            allowOverwriteImportedLines: warning.allowOverwriteImportedLines,
            resumingProbe: true
        )
    }

    func resolveSyncProbeSwitchToWindowedScan() {
        guard let warning = capturePipeline.foreignReference.pendingSyncProbeWarning else { return }
        capturePipeline.foreignReference.pendingSyncProbeWarning = nil
        updateForeignReferenceMode(.windowedScan, for: warning.jobUID)
        startStage1Extraction(
            for: warning.jobUID,
            forceRerun: warning.forceRerun,
            allowOverwriteImportedLines: warning.allowOverwriteImportedLines,
            resumingProbe: true
        )
    }

    func resolveSyncProbeContinueAnyway() {
        guard let warning = capturePipeline.foreignReference.pendingSyncProbeWarning else { return }
        capturePipeline.foreignReference.pendingSyncProbeWarning = nil
        startStage1Extraction(
            for: warning.jobUID,
            forceRerun: warning.forceRerun,
            allowOverwriteImportedLines: warning.allowOverwriteImportedLines,
            skipForeignSyncProbe: true,
            resumingProbe: true
        )
    }

    func dismissSyncProbeWarning() {
        if let pending = capturePipeline.foreignReference.pendingSyncProbeWarning {
            capturePipeline.stage1Baselines[pending.jobUID] = nil
        }
        capturePipeline.foreignReference.pendingSyncProbeWarning = nil
    }

    // MARK: Romaji \k Karaoke Harvest (21p Timing-Source Protection)

    func harvestState(for jobUID: UUID) -> ZGMFXKaraokeState? {
        if karaokeJobUID == jobUID { return currentKaraokeState() }
        let store = zgmfxStore
        return sessionFiles.sync { store.loadKaraokeState(jobUID: jobUID) }
    }

    /// Populates Karaoke lines and song span directly from harvested Romaji `\k` events while
    /// strictly preserving `21p` timing-source protection for existing aligned/tapped/hand-edited lines.
    @discardableResult
    func harvestForeignRomajiKaraoke(
        from track: ForeignReferenceTrack,
        for job: ExtractionJob,
        undoManager: UndoManager? = nil
    ) -> HarvestedRomajiKaraokeResult? {
        guard !track.romajiKaraoke.isEmpty, fetchJob(uid: job.uid) === job,
              karaokeJobUID != job.uid || !isKaraokePersistenceSuspended else { return nil }
        let existingState = harvestState(for: job.uid)
        if let state = existingState {
            guard state.rawTranslation.isEmpty else { return nil }
            let original = state.document?.lines.map(\.romaji).joined(separator: "\n") ?? ""
            guard state.rawLyrics.isEmpty || state.rawLyrics == original else { return nil }
        } else if FileManager.default.fileExists(atPath: zgmfxStore.karaokeStateURL(jobUID: job.uid).path) {
            karaokeErrorMessage = "Could not read the saved karaoke. Kept the existing song."
            return nil
        }

        guard let harvested = ForeignReferenceGuideEngine.buildHarvestedKaraokeDocument(
            from: track.romajiKaraoke,
            existingDocument: existingState?.document
        ), harvested.harvestedLineCount > 0 else {
            return nil
        }

        let updatedState = ZGMFXKaraokeState(
            rawLyrics: harvested.rawLyrics,
            rawTranslation: existingState?.rawTranslation ?? "",
            requestedCutMode: existingState?.requestedCutMode ?? .auto,
            songStartMs: harvested.songStartMs,
            songEndMs: harvested.songEndMs,
            renderConfig: existingState?.renderConfig ?? KaraokeRenderConfig(),
            document: harvested.document,
            importedBlocks: existingState?.importedBlocks,
            beatGrid: existingState?.beatGrid,
            cueLinks: existingState?.cueLinks
        )

        guard harvestState(for: job.uid) == existingState,
              applyEpisodeKaraokeState(updatedState, restoring: existingState, for: job.uid,
                                       actionName: "Import Romaji Karaoke", undoManager: undoManager ?? mainUndoManager)
        else { return nil }
        return harvested
    }

    // MARK: One-Click Single-Cue "Fill from Foreign Sub" (S-081 Relay Bridge)

    /// Translates a single empty or truncated cue from its attached `foreignReferenceText` via `S-081`
    /// (`SubtitleRelayTranslationEngine`), respecting `CueLockFlags.text`, reporting strictly through
    /// `ActivityCenter`, and applying in ONE atomic `⌘Z` step.
    @discardableResult
    func fillCueFromForeignReference(
        cueUID: UUID,
        launchOverride: WorkerLaunchConfiguration? = nil,
        mockResponses: [String]? = nil,
        providerOverride: (any SubtitleTranslationProviderProtocol)? = nil,
        undoManager: UndoManager? = nil
    ) -> Task<Bool, Never> {
        let state = capturePipeline.foreignReference
        state.cancelFill()
        state.fillErrorMessage = nil

        guard flushPendingCueEdits(), let cue = fetchCue(uid: cueUID) else {
            return Task { false }
        }
        guard cue.cueLocks.canMutateText else {
            lastBatchSkippedLockedCount = 1
            reportTool("Line text is locked", on: [cueUID])
            return Task { false }
        }
        let foreignText = (cue.foreignReferenceText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !foreignText.isEmpty else {
            reportTool("No foreign reference line attached", on: [cueUID])
            return Task { false }
        }

        let jobUID = cue.jobUID
        let cueIndex = cue.index
        let original = (text: cue.editedText, second: cue.secondaryText, foreign: cue.foreignReferenceText, isApproved: cue.userApprovedText)
        let id = UUID()
        let job = fetchJob(uid: jobUID)
        let preset = job.flatMap { resolvedPreset(for: $0) }
        let sourceCue = RelaySourceCue(
            cueID: cue.uid,
            index: cue.index,
            startMs: cue.startMs,
            endMs: cue.endMs,
            rawText: foreignText,
            styleName: cue.isSign ? "Typeset" : (cue.zoneRaw == ZoneKind.top.rawValue ? "Top" : "Default"),
            actorName: cue.sttSpeakerLabel.isEmpty ? nil : cue.sttSpeakerLabel,
            isItalic: cue.isItalic,
            isTopZone: cue.zoneRaw == ZoneKind.top.rawValue,
            isSignOrTypeset: false
        )

        var transcriptCues: [RelaySourceCue] = []
        let stt = cue.sttOriginal.trimmingCharacters(in: .whitespacesAndNewlines)
        if !stt.isEmpty {
            transcriptCues.append(RelaySourceCue(
                cueID: UUID(),
                index: cue.index,
                startMs: cue.startMs,
                endMs: cue.endMs,
                rawText: stt
            ))
        }

        let mode: SubtitleRelayMode = transcriptCues.isEmpty ? .directRelay : .transcriptGroundedRelay
        let request = RelayTranslationRequest(
            mode: mode,
            backend: .mlsAIProvider,
            sourceLanguageCode: "auto",
            targetLanguage: relayTargetLanguage,
            timingAnchor: .keepForeignSubTiming,
            includeSignsAndTypesets: true,
            dualHonorificsEnabled: false,
            honorificsPolicy: preset?.honorificsPolicy ?? .flagMismatches,
            customHonorifics: preset?.customHonorifics ?? [],
            glossary: preset?.glossaryEntries ?? [],
            characterSheet: preset.flatMap { $0.characterSheet.isEmpty ? nil : $0.characterSheet },
            translationMemory: preset.flatMap { $0.translationMemory.isEmpty ? nil : $0.translationMemory },
            primaryCues: [sourceCue],
            transcriptCues: transcriptCues
        )

        let resolvedProvider: any SubtitleTranslationProviderProtocol
        let run = activity(
            "Fill from Foreign Sub",
            page: .sttCompare,
            jobUID: jobUID,
            step: "Translating line #\(cueIndex)…"
        ) { [weak self] in
            self?.capturePipeline.foreignReference.cancelFill(id)
        }
        var processBox: WorkerProcessBox?

        if let providerOverride {
            resolvedProvider = providerOverride
        } else {
            do {
                let (target, launch) = try textEngineLaunch(override: launchOverride, mocked: mockResponses != nil)
                let box = run.workerBox()
                processBox = box
                resolvedProvider = MLSWorkerSubtitleTranslationProvider(
                    target: target,
                    launch: launch,
                    processBox: box,
                    maxRateLimitWaitSeconds: engines.configuration.geminiMaxRateLimitWaitSeconds,
                    mockResponses: mockResponses
                ) { message in
                    Task { @MainActor in run.report(message) }
                }
            } catch {
                run.fail(error)
                state.fillErrorMessage = error.localizedDescription
                reportTool(error.localizedDescription, on: [cueUID])
                return Task { false }
            }
        }

        state.beginFill(id, cue: cueUID, box: processBox)
        let task = Task<Bool, Never> { @MainActor [weak self] in
            defer {
                run.finish()
                state.endFill(id)
            }
            guard let self else { return false }
            @MainActor func isCurrent() -> Bool {
                guard !Task.isCancelled else { return false }
                return state.fillRunID == id
            }
            do {
                let result = try await SubtitleRelayTranslationEngine.translate(
                    request: request,
                    provider: resolvedProvider
                ) { completed, total in
                    Task { @MainActor in
                        run.report(
                            "Translating line #\(cueIndex)…",
                            fraction: total > 0 ? Double(completed) / Double(total) : 1.0
                        )
                    }
                }
                guard isCurrent() else { throw CancellationError() }
                guard let translated = result.items.first?.translatedText
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                    !translated.isEmpty
                else {
                    let err = SubtitleRelayError.providerFailed("Translation returned empty text for line #\(cueIndex).")
                    run.fail(err)
                    state.fillErrorMessage = err.localizedDescription
                    self.reportTool(err.localizedDescription, on: [cueUID])
                    return false
                }

                // Re-check live cue and lock state after await (actor reentrancy safety). What is still being typed counts too.
                guard self.flushPendingCueEdits(), isCurrent(), let liveCue = self.fetchCue(uid: cueUID), liveCue.jobUID == jobUID else {
                    return false
                }
                guard liveCue.cueLocks.canMutateText else {
                    self.lastBatchSkippedLockedCount = 1
                    self.reportTool("Line text is locked", on: [cueUID])
                    return false
                }
                guard liveCue.editedText == original.text, liveCue.secondaryText == original.second,
                      liveCue.foreignReferenceText == original.foreign, liveCue.userApprovedText == original.isApproved
                else {
                    self.reportTool("Line changed during the translation, so it stayed as it is", on: [cueUID])
                    return false
                }

                let changed = self.changeCues(
                    [cueUID],
                    name: "Fill from Foreign Sub",
                    respectsTextLock: true,
                    undoManager: undoManager
                ) { target in
                    target.editedText = translated
                    target.userModifiedText = true
                    target.removeForeignOCRCoverageFlags()
                }.changed

                if changed > 0 {
                    self.reportTool("Filled line #\(liveCue.index) from foreign sub (⌘Z to undo)", on: [cueUID])
                    return true
                }
                return false
            } catch {
                guard isCurrent(), !(error is CancellationError) else { return false }
                run.fail(error)
                state.fillErrorMessage = error.localizedDescription
                self.reportTool(error.localizedDescription, on: [cueUID])
                return false
            }
        }
        state.setFillTask(task, id: id)
        return task
    }
}

extension SubtitleCue {
    /// Applies empty/truncated OCR flagging from `ForeignReferenceGuideEngine.detectOCRCoverageIssue`.
    func refreshForeignOCRCoverageFlags() {
        removeForeignOCRCoverageFlags()
        guard !isSign, !isNoise, !hasSettledText,
              let issue = ForeignReferenceGuideEngine.detectOCRCoverageIssue(
                  ocrText: editedText,
                  foreignReferenceText: foreignReferenceText
              )
        else { return }
        let existing = flagReasonsRaw.split(separator: "|").map(String.init)
        let reason = issue.flagReason.rawValue
        if !existing.contains(reason) {
            flagReasonsRaw = (existing + [reason]).joined(separator: "|")
            isVerified = false
        }
    }

    func removeForeignOCRCoverageFlags() {
        guard !flagReasonsRaw.isEmpty else { return }
        let missing = CueFlagReason.missingOCRFromForeign.rawValue
        let truncated = CueFlagReason.truncatedOCRFromForeign.rawValue
        let filtered = flagReasonsRaw.split(separator: "|").map(String.init).filter { $0 != missing && $0 != truncated }
        flagReasonsRaw = filtered.joined(separator: "|")
    }

    /// True when this cue has a foreign reference line and is currently flagged empty or severely truncated.
    var hasForeignOCRCoverageIssue: Bool {
        guard !isSign, !isNoise, !hasSettledText else { return false }
        return ForeignReferenceGuideEngine.detectOCRCoverageIssue(
            ocrText: editedText,
            foreignReferenceText: foreignReferenceText
        ) != nil
    }
}
