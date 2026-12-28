import CoreGraphics
import Foundation
import ImageIO
import MultiLockOnSystemKit
import Vision

/// Pure Sendable input for off-main Blu-ray PGS (`.sup`), MKV/M2TS embedded bitmap, VobSub,
/// and DVD VOB+IFO / `VIDEO_TS` Stage 1 ingestion. Completely bypasses FFmpeg video frame scanning
/// and the timing pass, preserving built-in millisecond timestamps and normalized `(x, y, w, h)`
/// screen bounds, then runs native Apple Vision (`VNRecognizeTextRequest`) as Engine A.
nonisolated struct Stage1BitmapRunRequest: Sendable {
    let jobUID: UUID
    let sourceKind: InputSourceKind
    let sourcePath: String
    let companionSubPath: String?
    let companionIFOPath: String?
    let subtitleStreamID: Int
    let subtitleTrackIndex: Int
    let subtitleCodec: String
    let subtitleTrackLanguage: String?
    let subtitleTrackLabel: String?
    let presetOCRLanguage: SubtitleOCRLanguage?
    let customWords: [String]
    let titleNumber: Int
    let forcedOnly: Bool
    let ffmpegPath: String?
    let launchConfiguration: WorkerLaunchConfiguration
    let cacheRootDirectory: URL
    let stage1Fingerprint: String
    let foreignReferenceTrack: ForeignReferenceTrack?
    let foreignReferenceConfig: ForeignReferenceConfig?

    nonisolated init(
        jobUID: UUID,
        sourceKind: InputSourceKind,
        sourcePath: String,
        companionSubPath: String? = nil,
        companionIFOPath: String? = nil,
        subtitleStreamID: Int = 0x20,
        subtitleTrackIndex: Int = 0,
        subtitleCodec: String = "",
        subtitleTrackLanguage: String? = nil,
        subtitleTrackLabel: String? = nil,
        presetOCRLanguage: SubtitleOCRLanguage? = nil,
        customWords: [String] = [],
        titleNumber: Int = 1,
        forcedOnly: Bool = false,
        ffmpegPath: String? = nil,
        launchConfiguration: WorkerLaunchConfiguration,
        cacheRootDirectory: URL,
        stage1Fingerprint: String,
        foreignReferenceTrack: ForeignReferenceTrack? = nil,
        foreignReferenceConfig: ForeignReferenceConfig? = nil
    ) {
        self.jobUID = jobUID
        self.sourceKind = sourceKind
        self.sourcePath = sourcePath
        self.companionSubPath = companionSubPath
        self.companionIFOPath = companionIFOPath
        self.subtitleStreamID = subtitleStreamID
        self.subtitleTrackIndex = subtitleTrackIndex
        self.subtitleCodec = subtitleCodec
        self.subtitleTrackLanguage = subtitleTrackLanguage
        self.subtitleTrackLabel = subtitleTrackLabel
        self.presetOCRLanguage = presetOCRLanguage
        self.customWords = customWords
        self.titleNumber = titleNumber
        self.forcedOnly = forcedOnly
        self.ffmpegPath = ffmpegPath
        self.launchConfiguration = launchConfiguration
        self.cacheRootDirectory = cacheRootDirectory
        self.stage1Fingerprint = stage1Fingerprint
        self.foreignReferenceTrack = foreignReferenceTrack
        self.foreignReferenceConfig = foreignReferenceConfig
    }

    nonisolated var resolvedVisionLanguages: [String] {
        Stage1VisionSupport.bitmapVisionLanguages(
            trackLanguage: subtitleTrackLanguage,
            trackLabel: subtitleTrackLabel,
            presetOCRLanguage: presetOCRLanguage
        )
    }
}

enum Stage1BitmapRunnerError: Error, LocalizedError, Sendable {
    case workerEnvironmentUnavailable
    case ffmpegMissingForEmbeddedExtraction
    case embeddedTrackExtractionFailed(String)
    case missingDecodeResult
    case noBitmapCuesDecoded
    case bitmapImagesMissing(Int)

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
        case .bitmapImagesMissing(let count):
            "The images of all \(count) bitmap subtitles are missing. Check the free space on the disk and run Stage 1 again."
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

            try await extractEmbeddedBitmapTrack(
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

        // Run native Apple Vision (`VNRecognizeTextRequest`, 4-way bounded concurrency) on every rendered bitmap PNG as Engine A.
        let total = decoded.cues.count
        let recognitionLanguages = request.resolvedVisionLanguages
        var (stage1Cues, wasCancelled) = try await recognizeDecodedBitmapCues(
            decoded.cues,
            cropsDir: cropsDir,
            languages: recognitionLanguages,
            customWords: request.customWords,
            checkpoint: checkpoint,
            onProgress: onProgress
        )

        if wasCancelled {
            return Stage1RunOutcome(cues: [], scannedFrames: stage1Cues.count, usedCache: false, wasCancelled: true)
        }

        if let track = request.foreignReferenceTrack,
           let config = request.foreignReferenceConfig
        {
            stage1Cues = Stage1Runner.applyForeignMetadataAndSigns(to: stage1Cues, track: track, config: config)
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

    /// 21r: 4-way bounded parallel Apple Vision OCR over decoded bitmap cues via `Stage1Runner.accurateReads`,
    /// preserving exact deterministic cue order, `VisionCheckpoint` pause/resume, cancellation, and progress.
    nonisolated static func recognizeDecodedBitmapCues(
        _ items: [WorkerBitmapCueOutput],
        cropsDir: URL,
        languages: [String],
        customWords: [String],
        checkpoint: VisionCheckpoint? = nil,
        recognize: @escaping @Sendable (URL, [String], [String]) throws -> (text: String, confidence: Double) = { url, langs, words in
            try recognizeBitmapPNG(at: url, languages: langs, customWords: words)
        },
        onProgress: @escaping @Sendable (Stage1ProgressUpdate) -> Void
    ) async throws -> (cues: [CachedStage1Cue], wasCancelled: Bool) {
        let total = items.count
        guard total > 0 else { return ([], false) }

        let saved = checkpoint?.state.withLock { $0.refined } ?? [:]
        var ordered = [CachedStage1Cue?](repeating: nil, count: total)
        var pendingOffsets: [Int] = []
        pendingOffsets.reserveCapacity(total)

        for (offset, item) in items.enumerated() {
            if let cue = saved[item.index],
               cue.startMs == item.startMs,
               cue.endMs == item.endMs,
               cue.cropFilename == item.cropFilename
            {
                ordered[offset] = cue
            } else {
                pendingOffsets.append(offset)
            }
        }

        let visionFailure = Stage1VisionFailure()
        var completedCount = total - pendingOffsets.count
        var lastCompletion: Double?
        let maxConcurrent = min(4, max(1, pendingOffsets.count))

        if !pendingOffsets.isEmpty {
            await withTaskGroup(of: (Int, CachedStage1Cue?).self) { group in
                var nextPos = 0

                func enqueue(_ offset: Int) {
                    let item = items[offset]
                    group.addTask {
                        guard !Task.isCancelled, !visionFailure.hasFailed else { return (offset, nil) }
                        guard let crop = CropPathResolver.resolve(cropsDir: cropsDir, filename: item.cropFilename) else {
                            return (offset, nil)
                        }
                        guard let ocr = await visionFailure.capture(Stage1Runner.accurateReads, {
                            try autoreleasepool {
                                try recognize(crop, languages, customWords)
                            }
                        }) else {
                            return (offset, nil)
                        }
                        let zone: ZoneKind = item.zone == "top" ? .top : .bottom
                        let cue = CachedStage1Cue(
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
                        return (offset, cue)
                    }
                }

                while nextPos < maxConcurrent {
                    enqueue(pendingOffsets[nextPos])
                    nextPos += 1
                }

                while let (offset, cue) = await group.next() {
                    if let cue {
                        ordered[offset] = cue
                    }
                    completedCount += 1
                    let now = ProcessInfo.processInfo.systemUptime
                    let seconds = lastCompletion.map { now - $0 } ?? 0
                    lastCompletion = now
                    onProgress(
                        Stage1ProgressUpdate(
                            scannedFrames: completedCount,
                            totalFrames: max(1, total),
                            fraction: 0.50 + 0.48 * (Double(completedCount) / Double(max(1, total))),
                            message: "Apple Vision OCR (Engine A) \(completedCount) / \(total)…",
                            completion: CueCompletion(
                                modelID: "appleVision",
                                completed: completedCount,
                                total: total,
                                seconds: seconds
                            )
                        )
                    )

                    if Task.isCancelled || visionFailure.hasFailed {
                        group.cancelAll()
                        break
                    }
                    if nextPos < pendingOffsets.count {
                        enqueue(pendingOffsets[nextPos])
                        nextPos += 1
                    }
                }
            }
        }

        let read = ordered.compactMap(\.self)
        if Task.isCancelled {
            let rows = Dictionary(read.map { ($0.index, $0) }, uniquingKeysWith: { first, _ in first })
            checkpoint?.state.withLock { $0.refined = rows }
            return (read, true)
        }
        try visionFailure.check()
        guard !read.isEmpty || total == 0 else { throw Stage1BitmapRunnerError.bitmapImagesMissing(total) }
        // 21v (S-187): a subtitle without its image keeps its times and shows up in Flagged Review.
        let finished = zip(items, ordered).map { item, cue in
            cue ?? CachedStage1Cue(
                index: item.index, startMs: item.startMs, endMs: item.endMs, zone: item.zone == "top" ? .top : .bottom,
                rawText: "", effectiveCropRect: item.typesetBounds, isMissingLineProbe: true,
                isTypeset: item.isTypeset, isForced: item.isForced, typesetBounds: item.typesetBounds, confidence: 0
            )
        }
        return (finished, false)
    }

    /// Demuxes an embedded MKV/M2TS PGS or VobSub stream off the main actor via `ffmpeg -c:s copy`.
    /// 21v (S-187): cancelling the task ends FFmpeg, and `outputURL` only ever has a complete track.
    nonisolated static func extractEmbeddedBitmapTrack(
        ffmpegPath: String,
        inputPath: String,
        subtitleTrackIndex: Int,
        isVobSub: Bool,
        outputURL: URL
    ) async throws {
        let partial = outputURL.deletingLastPathComponent()
            .appending(path: "partial-\(UUID().uuidString).\(outputURL.pathExtension)")
        defer { try? FileManager.default.removeItem(at: partial) }
        try? FileManager.default.removeItem(at: outputURL)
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
        args.append(partial.path)

        let output = try await LocalProcessBox().run(executable: ffmpegPath, arguments: args)
        guard output.status == 0, FileManager.default.fileExists(atPath: partial.path) else {
            throw Stage1BitmapRunnerError.embeddedTrackExtractionFailed(output.detail.isEmpty ? "ffmpeg exit \(output.status)" : output.detail)
        }
        try FileManager.default.moveItem(at: partial, to: outputURL)
    }

    /// Runs `VNRecognizeTextRequest` (Revision 3, accurate, contrasting matte + border padding + 2× upscale
    /// for small crops, track-aware recognition languages, confirmed `customWords`, `topCandidates(3)` reranking,
    /// and relative vertical-overlap row grouping) on a rendered bitmap PNG.
    nonisolated static func recognizeBitmapPNG(
        at url: URL,
        languages: [String] = ["en-US"],
        customWords: [String] = []
    ) throws -> (text: String, confidence: Double) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            return ("", 0.0)
        }
        return try recognizeBitmapImage(cgImage, languages: languages, customWords: customWords)
    }

    /// Runs upgraded bitmap Apple Vision OCR directly on an in-memory `CGImage`.
    nonisolated static func recognizeBitmapImage(
        _ cgImage: CGImage,
        languages: [String] = ["en-US"],
        customWords: [String] = []
    ) throws -> (text: String, confidence: Double) {
        try autoreleasepool {
            let prepared = Stage1VisionSupport.prepareBitmapForVision(cgImage)
            let resolvedLanguages = languages.isEmpty ? ["en-US"] : languages
            let minTextHeight = Stage1VisionSupport.adaptiveMinimumTextHeight(
                originalCropHeight: cgImage.height,
                paddedVisionHeight: prepared.image.height,
                scale: prepared.transform.scale
            )

            let observations = try Stage1Runner.textObservations(in: prepared.image) { request in
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.recognitionLanguages = resolvedLanguages
                request.customWords = customWords
                request.minimumTextHeight = minTextHeight
            }
            guard !observations.isEmpty else { return ("", 0.0) }

            let found: [RecognizedSubtitleLine] = observations.compactMap { obs in
                let candidates = obs.topCandidates(3).map {
                    VisionTextCandidate(text: $0.string, confidence: Double($0.confidence))
                }
                guard let best = Stage1VisionSupport.selectBestCandidate(from: candidates, confirmedTerms: customWords) else {
                    return nil
                }
                return RecognizedSubtitleLine(
                    text: best.text,
                    confidence: best.confidence,
                    box: prepared.transform.unpad(visionBoundingBox: obs.boundingBox)
                )
            }
            let mergedRows = Stage1VisionSupport.mergeGroupedRows(found)
            guard !mergedRows.isEmpty else { return ("", 0.0) }
            let avgConf = mergedRows.reduce(0.0) { $0 + $1.confidence } / Double(mergedRows.count)
            return (mergedRows.map(\.text).joined(separator: "\n"), avgConf)
        }
    }
}
