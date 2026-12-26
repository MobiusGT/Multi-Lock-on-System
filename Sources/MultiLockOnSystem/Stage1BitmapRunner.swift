import CoreGraphics
import Foundation
import ImageIO
import MultiLockOnSystemKit
import Vision

/// Pure Sendable input for off-main Blu-ray PGS (`.sup`), MKV/M2TS embedded bitmap, VobSub,
/// and DVD VOB+IFO / `VIDEO_TS` Stage 1 ingestion. Completely bypasses FFmpeg video frame scanning
/// and the timing pass, preserving built-in millisecond timestamps and normalized `(x, y, w, h)`
/// screen bounds, then runs native Apple Vision (`VNRecognizeTextRequest`) as Engine A.
struct Stage1BitmapRunRequest: Sendable {
    let jobUID: UUID
    let sourceKind: InputSourceKind
    let sourcePath: String
    let companionSubPath: String?
    let companionIFOPath: String?
    let subtitleStreamID: Int
    let subtitleTrackIndex: Int
    let subtitleCodec: String
    let titleNumber: Int
    let forcedOnly: Bool
    let ffmpegPath: String?
    let launchConfiguration: WorkerLaunchConfiguration
    let cacheRootDirectory: URL
    let stage1Fingerprint: String

    nonisolated init(
        jobUID: UUID,
        sourceKind: InputSourceKind,
        sourcePath: String,
        companionSubPath: String? = nil,
        companionIFOPath: String? = nil,
        subtitleStreamID: Int = 0x20,
        subtitleTrackIndex: Int = 0,
        subtitleCodec: String = "",
        titleNumber: Int = 1,
        forcedOnly: Bool = false,
        ffmpegPath: String? = nil,
        launchConfiguration: WorkerLaunchConfiguration,
        cacheRootDirectory: URL,
        stage1Fingerprint: String
    ) {
        self.jobUID = jobUID
        self.sourceKind = sourceKind
        self.sourcePath = sourcePath
        self.companionSubPath = companionSubPath
        self.companionIFOPath = companionIFOPath
        self.subtitleStreamID = subtitleStreamID
        self.subtitleTrackIndex = subtitleTrackIndex
        self.subtitleCodec = subtitleCodec
        self.titleNumber = titleNumber
        self.forcedOnly = forcedOnly
        self.ffmpegPath = ffmpegPath
        self.launchConfiguration = launchConfiguration
        self.cacheRootDirectory = cacheRootDirectory
        self.stage1Fingerprint = stage1Fingerprint
    }
}

enum Stage1BitmapRunnerError: Error, LocalizedError, Sendable {
    case workerEnvironmentUnavailable
    case ffmpegMissingForEmbeddedExtraction
    case embeddedTrackExtractionFailed(String)
    case missingDecodeResult
    case noBitmapCuesDecoded

    var errorDescription: String? {
        switch self {
        case .workerEnvironmentUnavailable:
            "Python worker environment is not synced. Run Install / Update in Settings > Dependencies."
        case .ffmpegMissingForEmbeddedExtraction:
            "Install or locate ffmpeg in Settings > Dependencies to demux embedded MKV/M2TS bitmap subtitles."
        case .embeddedTrackExtractionFailed(let detail):
            "Could not extract embedded bitmap subtitle track: \(detail)"
        case .missingDecodeResult:
            "Python worker finished without returning decoded bitmap subtitles."
        case .noBitmapCuesDecoded:
            "No bitmap subtitle packets were found in the selected stream."
        }
    }
}

enum Stage1BitmapRunner {
    nonisolated static func run(
        request: Stage1BitmapRunRequest,
        processBox: WorkerProcessBox,
        checkpoint: VisionCheckpoint? = nil,
        onProgress: @escaping @Sendable (Stage1ProgressUpdate) -> Void
    ) async throws -> Stage1RunOutcome {
        let cacheManager = StageCacheManager(rootDirectory: request.cacheRootDirectory)
        let cropsDir = cacheManager.stage1CropsDirectory(for: request.jobUID)
        let stage1Dir = cropsDir.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: cropsDir, withIntermediateDirectories: true)

        var effectiveSourceKind = request.sourceKind.rawValue
        var effectiveSourcePath = request.sourcePath

        // MKV / M2TS embedded bitmap tracks: demux strictly the selected subtitle track (`-c:s copy`)
        // into `stage1/extracted.sup` (PGS) or `stage1/extracted_vobsub.mkv` (Matroska S_VOBSUB)
        // with zero extra external dependencies!
        if request.sourceKind == .mkvEmbeddedBitmap {
            guard let ffmpegPath = request.ffmpegPath, !ffmpegPath.isEmpty else {
                throw Stage1BitmapRunnerError.ffmpegMissingForEmbeddedExtraction
            }
            let trackKind = SubtitleTrackKind.classify(codecName: request.subtitleCodec)
            let isVobSub = trackKind == .bitmapVobSub
            let demuxTarget = isVobSub
                ? stage1Dir.appending(path: "extracted_vobsub.mkv")
                : stage1Dir.appending(path: "extracted.sup")

            onProgress(
                Stage1ProgressUpdate(
                    scannedFrames: 0,
                    totalFrames: 1,
                    fraction: 0.04,
                    message: isVobSub
                        ? "Extracting embedded VobSub track via ffmpeg…"
                        : "Extracting embedded Blu-ray PGS (.sup) track via ffmpeg…"
                )
            )

            try extractEmbeddedBitmapTrack(
                ffmpegPath: ffmpegPath,
                inputPath: request.sourcePath,
                subtitleTrackIndex: request.subtitleTrackIndex,
                isVobSub: isVobSub,
                outputURL: demuxTarget
            )
            effectiveSourceKind = isVobSub ? "mkv_embedded_vobsub" : InputSourceKind.pgsSup.rawValue
            effectiveSourcePath = demuxTarget.path
        }

        if Task.isCancelled {
            return Stage1RunOutcome(cues: [], scannedFrames: 0, usedCache: false, wasCancelled: true)
        }

        onProgress(
            Stage1ProgressUpdate(
                scannedFrames: 0,
                totalFrames: 1,
                fraction: 0.08,
                message: effectiveSourceKind == InputSourceKind.pgsSup.rawValue
                    ? "Decoding Blu-ray PGS (.sup) bitmaps…"
                    : "Decoding DVD / VobSub bitmap subtitles…"
            )
        )

        let payload = WorkerDecodeBitmapPayload(
            jobID: request.jobUID.uuidString,
            sourceKind: effectiveSourceKind,
            sourcePath: effectiveSourcePath,
            companionSubPath: request.companionSubPath,
            companionIFOPath: request.companionIFOPath,
            subtitleStreamID: request.subtitleStreamID,
            titleNumber: request.titleNumber,
            forcedOnly: request.forcedOnly,
            outputDir: cropsDir.path
        )

        let execution = try await WorkerProcessClient.execute(
            request: .decodeBitmapSubtitles(payload),
            launch: request.launchConfiguration,
            processBox: processBox
        ) { event in
            if event.kind == .progress, let fraction = event.fraction {
                let scaled = 0.08 + fraction * 0.42
                onProgress(
                    Stage1ProgressUpdate(
                        scannedFrames: 0,
                        totalFrames: 1,
                        fraction: scaled,
                        message: event.message ?? "Decoding bitmap subtitles…"
                    )
                )
            }
        }

        if Task.isCancelled {
            return Stage1RunOutcome(cues: [], scannedFrames: 0, usedCache: false, wasCancelled: true)
        }

        guard let decoded = execution.terminalEvent.bitmapDecodeResult else {
            throw Stage1BitmapRunnerError.missingDecodeResult
        }

        // Run native Apple Vision (`VNRecognizeTextRequest`) on every rendered bitmap PNG as Engine A.
        let total = decoded.cues.count
        var stage1Cues: [CachedStage1Cue] = []
        stage1Cues.reserveCapacity(total)

        let saved = checkpoint?.state.withLock { $0.refined } ?? [:]
        var lastCompletion: Double?
        for (offset, item) in decoded.cues.enumerated() {
            if let cue = saved[item.index], cue.startMs == item.startMs, cue.endMs == item.endMs,
               cue.cropFilename == item.cropFilename {
                stage1Cues.append(cue)
                continue
            }
            if Task.isCancelled {
                let rows = Dictionary(stage1Cues.map { ($0.index, $0) }, uniquingKeysWith: { first, _ in first })
                checkpoint?.state.withLock { $0.refined = rows }
                return Stage1RunOutcome(cues: [], scannedFrames: offset, usedCache: false, wasCancelled: true)
            }

            guard let crop = CropPathResolver.resolve(cropsDir: cropsDir, filename: item.cropFilename) else { continue }
            let ocr = try autoreleasepool {
                try recognizeBitmapPNG(at: crop)
            }
            let zone: ZoneKind = item.zone == "top" ? .top : .bottom
            stage1Cues.append(
                CachedStage1Cue(
                    id: UUID(),
                    index: item.index,
                    startMs: item.startMs,
                    endMs: item.endMs,
                    zone: zone,
                    rawText: ocr.text,
                    cropFilename: item.cropFilename,
                    effectiveCropRect: item.typesetBounds,
                    wasAutoExpanded: false,
                    clippedEdges: [],
                    isTextClipped: false,
                    isMissingLineProbe: false,
                    isTypesetSweepProbe: false,
                    isTypeset: item.isTypeset,
                    isForced: item.isForced,
                    typesetBounds: item.typesetBounds,
                    confidence: ocr.confidence
                )
            )

            let now = ProcessInfo.processInfo.systemUptime
            let seconds = lastCompletion.map { now - $0 } ?? 0
            lastCompletion = now
            onProgress(
                Stage1ProgressUpdate(
                    scannedFrames: offset + 1,
                    totalFrames: max(1, total),
                    fraction: 0.50 + 0.48 * (Double(offset + 1) / Double(max(1, total))),
                    message: "Apple Vision OCR (Engine A) \(offset + 1) / \(total)…",
                    completion: CueCompletion(modelID: "appleVision", completed: offset + 1, total: total, seconds: seconds)
                )
            )
        }

        try cacheManager.saveStage1Cues(
            stage1Cues,
            fingerprint: request.stage1Fingerprint,
            jobUID: request.jobUID
        )

        onProgress(
            Stage1ProgressUpdate(
                scannedFrames: total,
                totalFrames: max(1, total),
                fraction: 1.0,
                message: "Decoded \(stage1Cues.count) bitmap cues (built-in timing preserved)"
            )
        )

        return Stage1RunOutcome(
            cues: stage1Cues,
            scannedFrames: total,
            usedCache: false,
            wasCancelled: false
        )
    }

    /// Demuxes an embedded MKV/M2TS PGS or VobSub stream off the main actor via `ffmpeg -c:s copy`.
    nonisolated static func extractEmbeddedBitmapTrack(
        ffmpegPath: String,
        inputPath: String,
        subtitleTrackIndex: Int,
        isVobSub: Bool,
        outputURL: URL
    ) throws {
        try? FileManager.default.removeItem(at: outputURL)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: ffmpegPath)
        var args = [
            "-y", "-v", "error",
            "-nostdin", "-protocol_whitelist", "file",
            "-i", inputPath,
            "-map", "0:s:\(max(0, subtitleTrackIndex))",
            "-c:s", "copy",
        ]
        if isVobSub {
            args.append(contentsOf: ["-f", "matroska"])
        }
        args.append(outputURL.path)
        proc.arguments = args

        let errPipe = Pipe()
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = errPipe

        try proc.run()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()

        guard proc.terminationStatus == 0, FileManager.default.fileExists(atPath: outputURL.path) else {
            let msg = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "ffmpeg exit \(proc.terminationStatus)"
            throw Stage1BitmapRunnerError.embeddedTrackExtractionFailed(msg.isEmpty ? "ffmpeg exit \(proc.terminationStatus)" : msg)
        }
    }

    /// Runs `VNRecognizeTextRequest` (accurate, English/Latin) on a rendered bitmap PNG.
    nonisolated static func recognizeBitmapPNG(at url: URL) throws -> (text: String, confidence: Double) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            return ("", 0.0)
        }

        let observations = try Stage1Runner.textObservations(in: cgImage) { request in
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ["en-US"]
        }.sorted { lhs, rhs in
            if abs(lhs.boundingBox.midY - rhs.boundingBox.midY) > 0.08 {
                return lhs.boundingBox.midY > rhs.boundingBox.midY
            }
            return lhs.boundingBox.minX < rhs.boundingBox.minX
        }
        var lines: [String] = []
        var confSum = 0.0
        for obs in observations {
            if let top = obs.topCandidates(1).first {
                let text = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    lines.append(text)
                    confSum += Double(top.confidence)
                }
            }
        }
        guard !lines.isEmpty else { return ("", 0.0) }
        return (lines.joined(separator: "\n"), confSum / Double(lines.count))
    }
}
