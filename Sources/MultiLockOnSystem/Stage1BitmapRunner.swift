import CoreGraphics
import Foundation
import ImageIO
import MultiLockOnSystemKit
import Vision

/// Pure Sendable input for off-main S-028 DVD VobSub / VOB+IFO / `VIDEO_TS` Stage 1 ingestion.
/// Completely bypasses FFmpeg video frame scanning and `BoundaryRefiner`, preserving built-in
/// SPU millisecond timestamps and normalized `(x, y, w, h)` screen bounds, then runs native
/// Apple Vision (`VNRecognizeTextRequest`) on every rendered bitmap PNG as Engine A.
struct Stage1BitmapRunRequest: Sendable {
    let jobUID: UUID
    let sourceKind: InputSourceKind
    let sourcePath: String
    let companionSubPath: String?
    let companionIFOPath: String?
    let subtitleStreamID: Int
    let titleNumber: Int
    let launchConfiguration: WorkerLaunchConfiguration
    let cacheRootDirectory: URL
    let stage1Fingerprint: String
}

enum Stage1BitmapRunnerError: Error, LocalizedError, Sendable {
    case workerEnvironmentUnavailable
    case missingDecodeResult
    case noBitmapCuesDecoded

    var errorDescription: String? {
        switch self {
        case .workerEnvironmentUnavailable:
            "Python worker environment is not synced. Run Install / Update in Settings > Dependencies."
        case .missingDecodeResult:
            "Python worker finished without returning decoded DVD bitmap subtitles."
        case .noBitmapCuesDecoded:
            "No bitmap subtitle packets were found in the selected stream."
        }
    }
}

enum Stage1BitmapRunner {
    nonisolated static func run(
        request: Stage1BitmapRunRequest,
        processBox: WorkerProcessBox,
        onProgress: @escaping @Sendable (Stage1ProgressUpdate) -> Void
    ) async throws -> Stage1RunOutcome {
        let cacheManager = StageCacheManager(rootDirectory: request.cacheRootDirectory)
        let cropsDir = cacheManager.stage1CropsDirectory(for: request.jobUID)
        try FileManager.default.createDirectory(at: cropsDir, withIntermediateDirectories: true)

        onProgress(Stage1ProgressUpdate(scannedFrames: 0, totalFrames: 1, fraction: 0.05, message: "Decoding DVD bitmap subtitles…"))

        let payload = WorkerDecodeBitmapPayload(
            jobID: request.jobUID.uuidString,
            sourceKind: request.sourceKind.rawValue,
            sourcePath: request.sourcePath,
            companionSubPath: request.companionSubPath,
            companionIFOPath: request.companionIFOPath,
            subtitleStreamID: request.subtitleStreamID,
            titleNumber: request.titleNumber,
            outputDir: cropsDir.path
        )

        let execution = try await WorkerProcessClient.execute(
            request: .decodeBitmapSubtitles(payload),
            launch: request.launchConfiguration,
            processBox: processBox
        ) { event in
            if event.kind == .progress {
                let scaled = (event.fraction ?? 0.25) * 0.50
                onProgress(
                    Stage1ProgressUpdate(
                        scannedFrames: 0,
                        totalFrames: 1,
                        fraction: scaled,
                        message: event.message ?? "Decoding DVD bitmap subtitles…"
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

        for (offset, item) in decoded.cues.enumerated() {
            if Task.isCancelled {
                return Stage1RunOutcome(cues: [], scannedFrames: offset, usedCache: false, wasCancelled: true)
            }

            let ocr = recognizeBitmapPNG(at: URL(fileURLWithPath: item.cropPath))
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
                    typesetBounds: item.typesetBounds,
                    confidence: ocr.confidence
                )
            )

            if offset % 6 == 0 || offset + 1 == total {
                onProgress(
                    Stage1ProgressUpdate(
                        scannedFrames: offset + 1,
                        totalFrames: max(1, total),
                        fraction: 0.50 + 0.48 * (Double(offset + 1) / Double(max(1, total))),
                        message: "Apple Vision OCR (Engine A) \(offset + 1) / \(total)…"
                    )
                )
            }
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

    /// Runs `VNRecognizeTextRequest` (accurate, English/Latin) on a rendered DVD bitmap PNG.
    nonisolated static func recognizeBitmapPNG(at url: URL) -> (text: String, confidence: Double) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            return ("", 0.0)
        }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["en-US"]

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return ("", 0.0)
        }

        let observations = (request.results ?? []).sorted { lhs, rhs in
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
