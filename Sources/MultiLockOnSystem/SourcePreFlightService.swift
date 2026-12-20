import CoreGraphics
import Foundation
import MultiLockOnSystemKit
import PsychoFrame

// MARK: - 12-21a Off-Main Source Pre-Flight Service (CropBlock + MediaIntegrityScanner + ContactSheetGenerator)

/// Runs Full Source Pre-Flight diagnostics off `@MainActor` with cooperative cancellation:
/// 1. Deterministic letterbox/pillarbox detection (`CropBlockDetector`) on representative frames,
/// 2. Embedded-vs-hardsub guidance & commentary track warnings (`SourcePreFlightAnalyzer`),
/// 3. Episode 1 season-baseline drift comparison,
/// 4. `PsychoFrame v0.4.2` `MediaIntegrityScanner`, and
/// 5. `PsychoFrame v0.4.2` `ContactSheetGenerator` stored strictly under backup-excluded `Cache/<id>/preflight/`.
nonisolated enum SourcePreFlightService: Sendable {
    struct Request: Sendable {
        let episodeID: UUID
        let episodeTitle: String
        let mediaSource: MediaSource?
        let probedInfo: ProbedMediaInfo
        let preferredLanguage: String?
        let seasonSnapshots: [SeasonBaselineEpisodeSnapshot]
        let explicitBaselineID: UUID?
        let storageLayout: ProjectStorageLayout
        let runIntegrityScan: Bool
        let integrityMode: MediaIntegrityScanMode
        let generateContactSheet: Bool
        let sampleFrameCount: Int

        init(
            episodeID: UUID,
            episodeTitle: String,
            mediaSource: MediaSource?,
            probedInfo: ProbedMediaInfo,
            preferredLanguage: String? = "jpn",
            seasonSnapshots: [SeasonBaselineEpisodeSnapshot] = [],
            explicitBaselineID: UUID? = nil,
            storageLayout: ProjectStorageLayout,
            runIntegrityScan: Bool = true,
            integrityMode: MediaIntegrityScanMode = .demuxOnly,
            generateContactSheet: Bool = true,
            sampleFrameCount: Int = 9
        ) {
            self.episodeID = episodeID
            self.episodeTitle = episodeTitle
            self.mediaSource = mediaSource
            self.probedInfo = probedInfo
            self.preferredLanguage = preferredLanguage
            self.seasonSnapshots = seasonSnapshots
            self.explicitBaselineID = explicitBaselineID
            self.storageLayout = storageLayout
            self.runIntegrityScan = runIntegrityScan
            self.integrityMode = integrityMode
            self.generateContactSheet = generateContactSheet
            self.sampleFrameCount = min(max(3, sampleFrameCount), 16)
        }
    }

    /// Executes the full Source Pre-Flight pass off `@MainActor`, degrading gracefully when media is offline.
    @concurrent
    static func run(
        _ request: Request,
        onProgress: (@Sendable (Double, String) -> Void)? = nil
    ) async throws -> SourcePreFlightReport {
        try Task.checkCancellation()
        onProgress?(0.05, "Analyzing subtitle and audio track layout…")

        let subtitleGuidance = SourcePreFlightAnalyzer.analyzeSubtitleGuidance(
            for: request.probedInfo,
            preferredLanguage: "eng"
        )
        let commentaryWarnings = SourcePreFlightAnalyzer.detectCommentaryTracks(
            in: request.probedInfo.audioTracks,
            preferredSourceLanguage: request.preferredLanguage
        )

        var cropDetection: CropBlockDetectionResult? = nil
        var integritySummary: MediaIntegritySummary = .unavailable("Media file is offline or not attached.")
        var contactSheetSummary: PreFlightContactSheetSummary? = nil

        if let source = request.mediaSource {
            // 1. Sample representative frames for CropBlock letterbox/pillarbox detection.
            try Task.checkCancellation()
            onProgress?(0.20, "Sampling frames for letterbox & pillarbox detection…")
            cropDetection = await detectCropBlock(
                source: source,
                probedInfo: request.probedInfo,
                sampleCount: request.sampleFrameCount
            )

            // 2. Run PsychoFrame v0.4.2 MediaIntegrityScanner (demux-only by default, fast & safe).
            try Task.checkCancellation()
            if request.runIntegrityScan {
                onProgress?(0.50, "Scanning stream packets for corruption & discontinuities…")
                integritySummary = await scanIntegrity(source: source, mode: request.integrityMode)
            } else {
                integritySummary = MediaIntegritySummary(
                    status: .notRun,
                    scanModeLabel: request.integrityMode == .demuxOnly ? "Demux Integrity" : "Decode Integrity",
                    scannedPacketCount: 0,
                    streamCount: 0,
                    errorCount: 0,
                    warningCount: 0,
                    infoCount: 0,
                    corruptPacketCount: 0,
                    decodeErrorCount: 0,
                    timestampDiscontinuityCount: 0,
                    sampleIssues: [],
                    detailMessage: "Packet integrity scan skipped."
                )
            }

            // 3. Generate Contact Sheet PNG strictly inside backup-excluded Cache/<id>/preflight/.
            try Task.checkCancellation()
            if request.generateContactSheet {
                onProgress?(0.78, "Generating contact sheet preview…")
                contactSheetSummary = await generateContactSheet(
                    source: source,
                    episodeID: request.episodeID,
                    layout: request.storageLayout
                )
            }
        }

        // 4. Episode 1 season-baseline drift comparison (attaching freshly detected crop if present).
        try Task.checkCancellation()
        onProgress?(0.92, "Comparing against Episode 1 season baseline…")
        let enrichedSnapshots: [SeasonBaselineEpisodeSnapshot] = request.seasonSnapshots.map { snap in
            if snap.id == request.episodeID, let cropDetection {
                var copy = snap
                copy.cropDetection = cropDetection
                return copy
            }
            return snap
        }
        let driftComparison = SourcePreFlightAnalyzer.compareAgainstSeasonBaseline(
            episodes: enrichedSnapshots,
            explicitBaselineID: request.explicitBaselineID
        )

        onProgress?(1.0, "Pre-Flight complete")
        return SourcePreFlightReport(
            episodeID: request.episodeID,
            episodeTitle: request.episodeTitle,
            probedInfo: request.probedInfo,
            cropDetection: cropDetection,
            subtitleGuidance: subtitleGuidance,
            commentaryWarnings: commentaryWarnings,
            baselineEpisodeTitle: driftComparison.baseline?.title,
            seasonDriftFindings: driftComparison.findings,
            integritySummary: integritySummary,
            contactSheet: contactSheetSummary
        )
    }

    // MARK: - Frame Luma Sampling (CropBlock)

    private static func detectCropBlock(
        source: MediaSource,
        probedInfo: ProbedMediaInfo,
        sampleCount: Int
    ) async -> CropBlockDetectionResult? {
        let durationMs = max(1_000, Int((probedInfo.durationSeconds * 1000.0).rounded()))
        let startMs = Int(Double(durationMs) * 0.08)
        let endMs = max(startMs + 500, Int(Double(durationMs) * 0.92))
        let count = max(1, sampleCount)

        var timestampsMs: [Int] = []
        if count == 1 {
            timestampsMs = [durationMs / 2]
        } else {
            let step = Double(endMs - startMs) / Double(count - 1)
            for idx in 0..<count {
                timestampsMs.append(startMs + Int((Double(idx) * step).rounded()))
            }
        }

        var samples: [LumaFrameSample] = []
        samples.reserveCapacity(count)

        let probeWidth = 320
        let aspect = probedInfo.height > 0 ? (Double(probedInfo.width) / Double(probedInfo.height)) : (16.0 / 9.0)
        let probeHeight = max(64, (Int((Double(probeWidth) / max(0.5, aspect)).rounded()) & ~1))

        for tsMs in timestampsMs {
            guard !Task.isCancelled else { return nil }
            let time = RationalTime(rawPTS: Int64(tsMs), timebase: Rational(1, 1_000))
            guard let cgImage = try? await PsychoFrameTools.captureFrame(from: source, at: time),
                  let luma = extractGrayscaleLuma(from: cgImage, targetWidth: probeWidth, targetHeight: probeHeight, timestampMs: tsMs)
            else {
                continue
            }
            samples.append(luma)
        }

        guard !samples.isEmpty else { return nil }
        return CropBlockDetector.detect(
            frames: samples,
            codedWidth: probedInfo.width,
            codedHeight: probedInfo.height,
            sampleAspectRatio: probedInfo.sampleAspectRatioValue
        )
    }

    static func extractGrayscaleLuma(
        from image: CGImage,
        targetWidth: Int,
        targetHeight: Int,
        timestampMs: Int = 0
    ) -> LumaFrameSample? {
        let w = max(2, targetWidth & ~1)
        let h = max(2, targetHeight & ~1)
        var buffer = [UInt8](repeating: 0, count: w * h)
        let space = CGColorSpaceCreateDeviceGray()
        let drawn = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: w,
                      height: h,
                      bitsPerComponent: 8,
                      bytesPerRow: w,
                      space: space,
                      bitmapInfo: CGImageAlphaInfo.none.rawValue
                  )
            else { return false }
            ctx.interpolationQuality = .low
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        return LumaFrameSample(width: w, height: h, luma: buffer, timestampMs: timestampMs)
    }

    // MARK: - MediaIntegrityScanner Wrapper

    @concurrent
    static func scanIntegrity(
        source: MediaSource,
        mode: MediaIntegrityScanMode = .demuxOnly
    ) async -> MediaIntegritySummary {
        let modeLabel = mode == .demuxOnly ? "Demux Integrity" : "Decode Integrity"
        do {
            try Task.checkCancellation()
            let report = try await PsychoFrameTools.scanMediaIntegrity(
                MediaIntegrityScanRequest(
                    source: source,
                    mode: mode,
                    maxIssues: 64,
                    discontinuityThreshold: 1.0
                )
            )
            return summarizeIntegrityReport(report, modeLabel: modeLabel)
        } catch is CancellationError {
            return MediaIntegritySummary.unavailable("Integrity scan cancelled.")
        } catch {
            return MediaIntegritySummary.unavailable("Integrity scan unavailable: \(error.localizedDescription)")
        }
    }

    static func summarizeIntegrityReport(
        _ report: MediaIntegrityReport,
        modeLabel: String
    ) -> MediaIntegritySummary {
        let errorCount = report.issueCountBySeverity[.error, default: 0]
        let warningCount = report.issueCountBySeverity[.warning, default: 0]
        let infoCount = report.issueCountBySeverity[.info, default: 0]
        let corruptCount = report.issueCountByKind[.corruptPacket, default: 0]
            + report.issueCountByKind[.corruptDecodedFrame, default: 0]
        let decodeErrCount = report.issueCountByKind[.decodeError, default: 0]
        let discontinuityCount = report.issueCountByKind[.timestampDiscontinuity, default: 0]
        let totalPackets = report.streamSummaries.reduce(0) { $0 + $1.packetCount }

        let status: MediaIntegrityStatus = if errorCount > 0 || corruptCount > 0 || decodeErrCount > 0 {
            .corrupt
        } else if warningCount > 0 || discontinuityCount > 0 {
            .warnings
        } else {
            .clean
        }

        let samples: [MediaIntegrityIssueSummary] = report.issues.prefix(12).enumerated().map { idx, issue in
            let tsMs = issue.pts.map { Int(($0.rawMilliseconds).rounded()) }
            return MediaIntegrityIssueSummary(
                id: "integrity-\(idx)-\(issue.streamIndex)-\(issue.packetIndex)",
                kind: issue.kind.rawValue,
                severity: issue.severity.rawValue,
                streamIndex: issue.streamIndex,
                mediaType: issue.mediaType,
                timestampMs: tsMs,
                detail: issue.detail
            )
        }

        let detail: String = switch status {
        case .clean:
            "Verified \(totalPackets) packets across \(report.streamSummaries.count) streams with no corruption or discontinuities."
        case .warnings:
            "\(warningCount) timing/packet warnings across \(report.streamSummaries.count) streams (\(discontinuityCount) timestamp discontinuities)."
        case .corrupt:
            "\(errorCount) stream errors (\(corruptCount) corrupt packets/frames, \(decodeErrCount) decode errors) detected."
        case .notRun, .unavailable:
            "Integrity scan did not complete."
        }

        return MediaIntegritySummary(
            status: status,
            scanModeLabel: modeLabel,
            scannedPacketCount: totalPackets,
            streamCount: report.streamSummaries.count,
            errorCount: errorCount,
            warningCount: warningCount,
            infoCount: infoCount,
            corruptPacketCount: corruptCount,
            decodeErrorCount: decodeErrCount,
            timestampDiscontinuityCount: discontinuityCount,
            sampleIssues: samples,
            detailMessage: detail
        )
    }

    // MARK: - ContactSheetGenerator Wrapper (Confined to Cache/<id>/preflight/)

    @concurrent
    static func generateContactSheet(
        source: MediaSource,
        episodeID: UUID,
        layout storageLayout: ProjectStorageLayout,
        columns: Int = 4,
        rows: Int = 3,
        tileWidth: Int = 320
    ) async -> PreFlightContactSheetSummary? {
        do {
            try Task.checkCancellation()
            let preflightDir = try storageLayout.preflightCacheDirectory(for: episodeID, create: true)
            let outputURL = preflightDir.appending(component: "contact_sheet.png", directoryHint: .notDirectory)

            let tileCount = max(1, columns * rows)
            let sheetLayout = ContactSheetLayout(
                columns: columns,
                rows: rows,
                tileWidth: tileWidth,
                tileHeight: nil,
                spacing: 4,
                margin: 8,
                headerHeight: 32,
                includeHeaderSummary: true,
                stampLabels: true
            )
            let request = ContactSheetRequest(
                source: source,
                selection: .evenlySpaced(count: tileCount),
                layout: sheetLayout
            )
            let result = try await PsychoFrameTools.exportContactSheet(request, to: outputURL)
            return PreFlightContactSheetSummary(
                imagePath: outputURL.path,
                width: result.width,
                height: result.height,
                tileCount: result.tiles.count,
                columns: columns,
                rows: rows
            )
        } catch {
            return nil
        }
    }
}
