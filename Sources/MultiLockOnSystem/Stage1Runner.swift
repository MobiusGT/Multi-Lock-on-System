import CoreGraphics
import Foundation
import MultiLockOnSystemKit
import Vision

private typealias CropNormRect = MultiLockOnSystemKit.NormalizedRect

/// Snapshot of live Stage 1 progress streamed from the background worker to the main actor.
struct Stage1ProgressUpdate: Equatable, Sendable {
    let scannedFrames: Int
    let totalFrames: Int
    let message: String

    var fraction: Double {
        guard totalFrames > 0 else { return 0 }
        return min(max(0.0, Double(scannedFrames) / Double(totalFrames)), 1.0)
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
}

/// Completed Stage 1 output returned back to the main actor.
struct Stage1RunOutcome: Sendable {
    let cues: [CachedStage1Cue]
    let scannedFrames: Int
    let usedCache: Bool
    let wasCancelled: Bool
}

enum Stage1RunnerError: Error, LocalizedError, Sendable {
    case missingFFmpeg
    case videoFileMissing(String)
    case unsupportedEngine(String)
    case ffmpegFailed(Int32)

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
        }
    }
}

/// Single-frame OCR output returned by Apple Vision off the main actor.
struct VisionOCRResult: Sendable {
    let text: String
    let confidence: Double
    let textBoxes: [NormalizedTextBox]
}

/// Executes Stage 1 cue detection completely off the main actor:
/// streams masked (`drawbox`), cropped raw RGBA frames from `ffmpeg` into Apple Vision
/// (`VNRecognizeTextRequest`, `.accurate`) or Frame-Delta, detects edge-clipped bounding boxes
/// via `EdgeClipDetector`, clusters consecutive frames via `CueClusterer`, and responds to
/// `Stop` (`⌘.`) within 1 second by terminating the active `ffmpeg` child process immediately.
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

        for (zoneIndex, (zoneKind, zoneRect)) in zones.enumerated() {
            if Task.isCancelled {
                return Stage1RunOutcome(cues: [], scannedFrames: totalScanned, usedCache: false, wasCancelled: true)
            }

            let zoneOffset = zoneIndex * estimatedPerZone
            let samples = try scanZone(
                request: request,
                zoneKind: zoneKind,
                zoneRect: zoneRect,
                exclusionMasks: masks,
                scanFPS: scanFPS,
                zoneOffset: zoneOffset,
                totalEstimatedFrames: totalEstimatedFrames,
                processBox: processBox,
                onProgress: onProgress
            )
            totalScanned += samples.count

            if Task.isCancelled {
                return Stage1RunOutcome(cues: [], scannedFrames: totalScanned, usedCache: false, wasCancelled: true)
            }

            let stepMs = max(1, Int((1000.0 / scanFPS).rounded()))
            let clustered = CueClusterer.cluster(
                samples: samples,
                similarityThreshold: request.engines.stage1SimilarityThreshold,
                maxMergeGapMs: max(stepMs * 2, request.preset.timingRules.mergeGapThresholdMs),
                stepIntervalMs: stepMs,
                minDurationMs: 0
            )
            allClustered.append(contentsOf: clustered)
        }

        allClustered.sort { lhs, rhs in
            if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
            return lhs.zone == .bottom && rhs.zone == .top
        }

        var cachedCues: [CachedStage1Cue] = []
        for (idx, cue) in allClustered.enumerated() {
            let baseZone = (cue.zone == .top && request.preset.hasTopZone)
                ? request.preset.topZone
                : request.preset.bottomZone
            let edgeNames = CropEdge.allCases.filter { cue.clippedEdges.contains($0) }.map(\.rawValue)
            cachedCues.append(
                CachedStage1Cue(
                    id: cue.id,
                    index: idx + 1,
                    startMs: cue.startMs,
                    endMs: cue.endMs,
                    zone: cue.zone,
                    rawText: cue.representativeText,
                    cropFilename: nil,
                    effectiveCropRect: baseZone,
                    wasAutoExpanded: false,
                    clippedEdges: edgeNames,
                    isTextClipped: false,
                    confidence: cue.confidence
                )
            )
        }

        let cacheManager = StageCacheManager(rootDirectory: request.cacheRootDirectory)
        try cacheManager.saveStage1Cues(
            cachedCues,
            fingerprint: request.stage1Fingerprint,
            jobUID: request.jobUID
        )

        return Stage1RunOutcome(
            cues: cachedCues,
            scannedFrames: totalScanned,
            usedCache: false,
            wasCancelled: false
        )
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
        processBox: ActiveProcessBox,
        onProgress: @escaping @Sendable (Stage1ProgressUpdate) -> Void
    ) throws -> [Stage1FrameSample] {
        // Try VideoToolbox first; if frame 0 yields non-zero exit, retry cleanly with software decode.
        do {
            return try streamAndRecognize(
                request: request,
                zoneKind: zoneKind,
                zoneRect: zoneRect,
                exclusionMasks: exclusionMasks,
                scanFPS: scanFPS,
                zoneOffset: zoneOffset,
                totalEstimatedFrames: totalEstimatedFrames,
                useVideoToolbox: true,
                processBox: processBox,
                onProgress: onProgress
            )
        } catch Stage1RunnerError.ffmpegFailed {
            guard !Task.isCancelled else { return [] }
            return try streamAndRecognize(
                request: request,
                zoneKind: zoneKind,
                zoneRect: zoneRect,
                exclusionMasks: exclusionMasks,
                scanFPS: scanFPS,
                zoneOffset: zoneOffset,
                totalEstimatedFrames: totalEstimatedFrames,
                useVideoToolbox: false,
                processBox: processBox,
                onProgress: onProgress
            )
        }
    }

    private nonisolated static func streamAndRecognize(
        request: Stage1RunRequest,
        zoneKind: ZoneKind,
        zoneRect: CropNormRect,
        exclusionMasks: [CropNormRect],
        scanFPS: Double,
        zoneOffset: Int,
        totalEstimatedFrames: Int,
        useVideoToolbox: Bool,
        processBox: ActiveProcessBox,
        onProgress: @escaping @Sendable (Stage1ProgressUpdate) -> Void
    ) throws -> [Stage1FrameSample] {
        let dims = FFmpegStage1Pipeline.outputDimensions(
            for: zoneRect,
            codedWidth: request.codedWidth,
            codedHeight: request.codedHeight,
            sampleAspectRatio: request.sampleAspectRatio
        )
        let bytesPerFrame = dims.width * dims.height * 4
        guard bytesPerFrame > 0 else { return [] }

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

        guard !Task.isCancelled else { return [] }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: request.ffmpegPath)
        process.arguments = args
        let outPipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outPipe
        process.standardError = FileHandle.nullDevice

        try process.run()
        processBox.store(process)
        if Task.isCancelled {
            process.terminate()
            processBox.clearIfMatching(process)
            return []
        }
        defer {
            if process.isRunning {
                process.terminate()
            }
            processBox.clearIfMatching(process)
        }

        let reader = outPipe.fileHandleForReading
        var buffer = Data()
        buffer.reserveCapacity(bytesPerFrame * 2)

        var samples: [Stage1FrameSample] = []
        var frameIdx = 0
        var lastHash: UInt64 = 0
        var lastReportedTime = ContinuousClock.now
        let isFrameDelta = request.engines.stage1Engine == .frameDelta

        while true {
            if Task.isCancelled {
                process.terminate()
                return samples
            }

            let chunk = reader.availableData
            if chunk.isEmpty {
                break
            }
            buffer.append(chunk)

            while buffer.count >= bytesPerFrame {
                if Task.isCancelled {
                    process.terminate()
                    return samples
                }

                let frameBytes = Data(buffer.prefix(bytesPerFrame))
                buffer.removeFirst(bytesPerFrame)

                let timestampMs = Int((Double(frameIdx) * 1000.0 / scanFPS).rounded())

                if let cgImage = FFmpegStage1Pipeline.makeCGImage(
                    fromRGBA: frameBytes,
                    width: dims.width,
                    height: dims.height
                ) {
                    let dHash = PerceptualHash.computeDHash(from: cgImage)
                    let sample: Stage1FrameSample

                    if isFrameDelta {
                        let changed = lastHash == 0 || PerceptualHash.similarity(lastHash, dHash) < 0.92
                        let hasBrightText = hasSubtitleLumaPresence(rgba: frameBytes)
                        sample = Stage1FrameSample(
                            frameIndex: frameIdx,
                            timestampMs: timestampMs,
                            zone: zoneKind,
                            rawText: hasBrightText ? (changed ? "Cue \(frameIdx)" : (samples.last?.rawText ?? "Cue \(frameIdx)")) : "",
                            confidence: hasBrightText ? 0.80 : 0.0,
                            dHash: dHash,
                            clippedEdges: []
                        )
                    } else {
                        let ocr = recognizeText(in: cgImage, sourceLanguage: request.preset.sourceLanguage)
                        let clipReport = EdgeClipDetector.detectClippedEdges(
                            textBoxes: ocr.textBoxes,
                            activeZone: zoneRect,
                            exclusionMasks: exclusionMasks,
                            margin: request.engines.stage1EdgeClipMargin
                        )
                        sample = Stage1FrameSample(
                            frameIndex: frameIdx,
                            timestampMs: timestampMs,
                            zone: zoneKind,
                            rawText: ocr.text,
                            confidence: ocr.confidence,
                            dHash: dHash,
                            clippedEdges: clipReport.touchedEdges
                        )
                    }

                    lastHash = dHash
                    samples.append(sample)
                }

                frameIdx += 1
                let now = ContinuousClock.now
                let globalFrame = zoneOffset + frameIdx
                if frameIdx == 1 || now - lastReportedTime >= .milliseconds(80) {
                    lastReportedTime = now
                    let totalDisplay = max(totalEstimatedFrames, globalFrame)
                    onProgress(
                        Stage1ProgressUpdate(
                            scannedFrames: globalFrame,
                            totalFrames: totalDisplay,
                            message: "Scanning frame \(globalFrame.formatted()) / \(totalDisplay.formatted())…"
                        )
                    )
                }
            }
        }

        if Task.isCancelled {
            process.terminate()
            return samples
        }
        process.waitUntilExit()
        if !Task.isCancelled && process.terminationStatus != 0 && samples.isEmpty {
            throw Stage1RunnerError.ffmpegFailed(process.terminationStatus)
        }
        return samples
    }

    // MARK: - Apple Vision OCR

    nonisolated static func recognizeText(
        in image: CGImage,
        sourceLanguage: String
    ) -> VisionOCRResult {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.minimumTextHeight = 0.04
        request.recognitionLanguages = visionLanguageHints(for: sourceLanguage)

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return VisionOCRResult(text: "", confidence: 0, textBoxes: [])
        }

        let observations = request.results ?? []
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

        var lines: [String] = []
        var boxes: [NormalizedTextBox] = []
        var confidenceSum = 0.0

        for obs in sorted {
            guard let top = obs.topCandidates(1).first else { continue }
            let text = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            lines.append(text)
            boxes.append(NormalizedTextBox.fromVisionBoundingBox(obs.boundingBox))
            confidenceSum += Double(top.confidence)
        }

        guard !lines.isEmpty else {
            return VisionOCRResult(text: "", confidence: 0, textBoxes: [])
        }

        return VisionOCRResult(
            text: lines.joined(separator: "\n"),
            confidence: confidenceSum / Double(lines.count),
            textBoxes: boxes
        )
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
