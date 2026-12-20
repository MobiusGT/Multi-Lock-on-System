import CoreGraphics
import Foundation

// MARK: - 12-21a Full Source Pre-Flight Engine

/// Sampled 8-bit luminance plane (`0...255`, row-major `width × height`) for deterministic
/// letterbox/pillarbox matte detection without AppKit or SwiftUI dependencies.
public struct LumaFrameSample: Equatable, Sendable {
    public var width: Int
    public var height: Int
    public var luma: [UInt8]
    public var timestampMs: Int

    public init(width: Int, height: Int, luma: [UInt8], timestampMs: Int = 0) {
        self.width = max(0, width)
        self.height = max(0, height)
        self.luma = luma
        self.timestampMs = max(0, timestampMs)
    }

    public init(width: Int, height: Int, normalizedLuma: [Double], timestampMs: Int = 0) {
        self.width = max(0, width)
        self.height = max(0, height)
        self.luma = normalizedLuma.map { value in
            let clamped = value.isFinite ? min(1.0, max(0.0, value)) : 0.0
            return UInt8((clamped * 255.0).rounded())
        }
        self.timestampMs = max(0, timestampMs)
    }

    public var isValid: Bool {
        width >= 2 && height >= 2 && luma.count >= width * height
    }
}

/// Configuration for `CropBlockDetector` matte scanning (ported from `MobiusGT/CropBlock` math).
public struct CropBlockOptions: Equatable, Codable, Sendable {
    /// Maximum 8-bit luma value treated as matte/black bar (studio black ~16 + compression ringing).
    public var lumaThreshold: UInt8
    /// Fraction of pixels along a row or column that must exceed `lumaThreshold` to mark active image.
    public var activeLinePixelFraction: Double
    /// Mean frame luma below which a sampled frame is ignored as a fade-to-black / dark transition.
    public var fadeToBlackMeanThreshold: Double
    /// Minimum matte thickness as a fraction of frame dimension to report (avoids 2 px encoder edge noise).
    public var minimumBarFraction: Double
    /// Minimum matte thickness in pixels to report as a real bar.
    public var minimumBarPixels: Int

    public static let `default` = CropBlockOptions()

    public init(
        lumaThreshold: UInt8 = 24,
        activeLinePixelFraction: Double = 0.03,
        fadeToBlackMeanThreshold: Double = 10.0,
        minimumBarFraction: Double = 0.015,
        minimumBarPixels: Int = 8
    ) {
        self.lumaThreshold = lumaThreshold
        self.activeLinePixelFraction = min(max(0.005, activeLinePixelFraction), 0.5)
        self.fadeToBlackMeanThreshold = max(0.0, fadeToBlackMeanThreshold)
        self.minimumBarFraction = min(max(0.0, minimumBarFraction), 0.25)
        self.minimumBarPixels = max(2, minimumBarPixels)
    }
}

/// Detected active picture framing classification.
public enum VideoFramingKind: String, CaseIterable, Codable, Equatable, Sendable {
    case fullFrame = "full_frame"
    case letterboxed = "letterboxed"
    case pillarboxed = "pillarboxed"
    case windowboxed = "windowboxed"

    public var title: String {
        switch self {
        case .fullFrame: "Full Frame"
        case .letterboxed: "Letterboxed"
        case .pillarboxed: "Pillarboxed"
        case .windowboxed: "Windowboxed"
        }
    }
}

/// Result of multi-frame deterministic letterbox / pillarbox detection and auto crop-zone derivation.
public struct CropBlockDetectionResult: Equatable, Codable, Sendable {
    public var codedWidth: Int
    public var codedHeight: Int
    public var topBarPixels: Int
    public var bottomBarPixels: Int
    public var leftBarPixels: Int
    public var rightBarPixels: Int
    public var activePixelRect: PixelRect
    public var activeNormalizedRect: NormalizedRect
    public var activeAspectRatio: Double
    public var aspectRatioLabel: String
    public var framingKind: VideoFramingKind
    public var suggestedBottomCropZone: NormalizedRect
    public var suggestedTopCropZone: NormalizedRect
    public var sampledFrameCount: Int
    public var usedFrameCount: Int
    public var ignoredBlackFrameCount: Int

    public var hasMatteBars: Bool {
        framingKind != .fullFrame
    }

    public var activeCGRect: CGRect {
        CGRect(
            x: activePixelRect.x,
            y: activePixelRect.y,
            width: activePixelRect.width,
            height: activePixelRect.height
        )
    }

    public var matteSummary: String {
        switch framingKind {
        case .fullFrame:
            "Full frame \(activePixelRect.width)×\(activePixelRect.height) (\(aspectRatioLabel)) — no black bars detected"
        case .letterboxed:
            "Letterboxed \(aspectRatioLabel): top \(topBarPixels) px, bottom \(bottomBarPixels) px bars"
        case .pillarboxed:
            "Pillarboxed \(aspectRatioLabel): left \(leftBarPixels) px, right \(rightBarPixels) px bars"
        case .windowboxed:
            "Windowboxed \(aspectRatioLabel): T \(topBarPixels) / B \(bottomBarPixels) / L \(leftBarPixels) / R \(rightBarPixels) px"
        }
    }

    public init(
        codedWidth: Int,
        codedHeight: Int,
        topBarPixels: Int,
        bottomBarPixels: Int,
        leftBarPixels: Int,
        rightBarPixels: Int,
        activePixelRect: PixelRect,
        activeNormalizedRect: NormalizedRect,
        activeAspectRatio: Double,
        aspectRatioLabel: String,
        framingKind: VideoFramingKind,
        suggestedBottomCropZone: NormalizedRect,
        suggestedTopCropZone: NormalizedRect,
        sampledFrameCount: Int,
        usedFrameCount: Int,
        ignoredBlackFrameCount: Int
    ) {
        self.codedWidth = codedWidth
        self.codedHeight = codedHeight
        self.topBarPixels = topBarPixels
        self.bottomBarPixels = bottomBarPixels
        self.leftBarPixels = leftBarPixels
        self.rightBarPixels = rightBarPixels
        self.activePixelRect = activePixelRect
        self.activeNormalizedRect = activeNormalizedRect
        self.activeAspectRatio = activeAspectRatio
        self.aspectRatioLabel = aspectRatioLabel
        self.framingKind = framingKind
        self.suggestedBottomCropZone = suggestedBottomCropZone
        self.suggestedTopCropZone = suggestedTopCropZone
        self.sampledFrameCount = sampledFrameCount
        self.usedFrameCount = usedFrameCount
        self.ignoredBlackFrameCount = ignoredBlackFrameCount
    }
}

/// Pure-Swift active-picture and matte-bar detector ported from `MobiusGT/CropBlock` principles.
public enum CropBlockDetector: Sendable {
    private struct FrameBorders {
        let top: Int
        let bottom: Int
        let left: Int
        let right: Int
    }

    /// Analyzes sampled grayscale/luma frames and returns multi-frame consensus matte measurements,
    /// even-pixel active rect, aspect ratio, and subtitle crop-zone suggestions safely inside active picture.
    public static func detect(
        frames: [LumaFrameSample],
        codedWidth: Int? = nil,
        codedHeight: Int? = nil,
        sampleAspectRatio: Double = 1.0,
        options: CropBlockOptions = .default
    ) -> CropBlockDetectionResult? {
        let validFrames = frames.filter(\.isValid)
        guard let first = validFrames.first else { return nil }

        let sampleW = first.width
        let sampleH = first.height
        let targetW = max(2, (codedWidth ?? sampleW) & ~1)
        let targetH = max(2, (codedHeight ?? sampleH) & ~1)
        let sar = (sampleAspectRatio.isFinite && sampleAspectRatio > 0) ? sampleAspectRatio : 1.0

        var borders: [FrameBorders] = []
        var ignoredBlackCount = 0

        for frame in validFrames where frame.width == sampleW && frame.height == sampleH {
            if isFadeToBlack(frame, threshold: options.fadeToBlackMeanThreshold) {
                ignoredBlackCount += 1
                continue
            }
            borders.append(measureBorders(in: frame, options: options))
        }

        // If every sampled frame was black, return full-frame fallback without cropping away picture.
        guard !borders.isEmpty else {
            return makeResult(
                codedWidth: targetW,
                codedHeight: targetH,
                topPx: 0,
                bottomPx: 0,
                leftPx: 0,
                rightPx: 0,
                sar: sar,
                sampledFrameCount: validFrames.count,
                usedFrameCount: 0,
                ignoredBlackFrameCount: ignoredBlackCount
            )
        }

        let topSample = consensusBorder(borders.map(\.top))
        let bottomSample = consensusBorder(borders.map(\.bottom))
        let leftSample = consensusBorder(borders.map(\.left))
        let rightSample = consensusBorder(borders.map(\.right))

        let scaleY = Double(targetH) / Double(sampleH)
        let scaleX = Double(targetW) / Double(sampleW)

        var topPx = alignEvenBar(Int((Double(topSample) * scaleY).rounded()), limit: targetH / 3)
        var bottomPx = alignEvenBar(Int((Double(bottomSample) * scaleY).rounded()), limit: targetH / 3)
        var leftPx = alignEvenBar(Int((Double(leftSample) * scaleX).rounded()), limit: targetW / 3)
        var rightPx = alignEvenBar(Int((Double(rightSample) * scaleX).rounded()), limit: targetW / 3)

        let minBarH = max(options.minimumBarPixels, Int((Double(targetH) * options.minimumBarFraction).rounded()))
        let minBarW = max(options.minimumBarPixels, Int((Double(targetW) * options.minimumBarFraction).rounded()))

        if topPx < minBarH { topPx = 0 }
        if bottomPx < minBarH { bottomPx = 0 }
        if leftPx < minBarW { leftPx = 0 }
        if rightPx < minBarW { rightPx = 0 }

        // Never collapse active area below 30% of coded width or height.
        if targetH - topPx - bottomPx < max(2, Int(Double(targetH) * 0.30)) {
            topPx = 0
            bottomPx = 0
        }
        if targetW - leftPx - rightPx < max(2, Int(Double(targetW) * 0.30)) {
            leftPx = 0
            rightPx = 0
        }

        return makeResult(
            codedWidth: targetW,
            codedHeight: targetH,
            topPx: topPx,
            bottomPx: bottomPx,
            leftPx: leftPx,
            rightPx: rightPx,
            sar: sar,
            sampledFrameCount: validFrames.count,
            usedFrameCount: borders.count,
            ignoredBlackFrameCount: ignoredBlackCount
        )
    }

    /// Computes normalized bottom and top subtitle crop zones strictly inside `activeNormalizedRect`,
    /// excluding any letterbox or pillarbox matte bars.
    public static func suggestedCropZones(
        for active: NormalizedRect
    ) -> (bottom: NormalizedRect, top: NormalizedRect) {
        let box = active.clamped()

        let bottomMarginX = box.width * 0.06
        let bottomHeight = max(NormalizedRect.minimumDimension, box.height * 0.16)
        let bottomPadY = box.height * 0.03
        let bottomY = max(box.y, box.maxY - bottomHeight - bottomPadY)
        let bottom = NormalizedRect(
            x: box.x + bottomMarginX,
            y: bottomY,
            width: max(NormalizedRect.minimumDimension, box.width - bottomMarginX * 2.0),
            height: min(bottomHeight, box.maxY - bottomY)
        ).clamped()

        let topMarginX = box.width * 0.10
        let topHeight = max(NormalizedRect.minimumDimension, box.height * 0.12)
        let topPadY = box.height * 0.03
        let topY = min(box.maxY - topHeight, box.y + topPadY)
        let top = NormalizedRect(
            x: box.x + topMarginX,
            y: max(box.y, topY),
            width: max(NormalizedRect.minimumDimension, box.width - topMarginX * 2.0),
            height: min(topHeight, box.maxY - max(box.y, topY))
        ).clamped()

        return (bottom: bottom, top: top)
    }

    public static func aspectRatioLabel(for activeRatio: Double, framingKind: VideoFramingKind) -> String {
        let named: String
        if abs(activeRatio - (4.0 / 3.0)) <= 0.06 {
            named = "4:3"
        } else if abs(activeRatio - 1.50) <= 0.05 {
            named = "3:2"
        } else if abs(activeRatio - 1.66) <= 0.05 {
            named = "1.66:1"
        } else if abs(activeRatio - (16.0 / 9.0)) <= 0.06 {
            named = "16:9"
        } else if abs(activeRatio - 1.85) <= 0.06 {
            named = "1.85:1"
        } else if abs(activeRatio - 2.00) <= 0.06 {
            named = "2.00:1"
        } else if activeRatio >= 2.37 && activeRatio <= 2.45 {
            named = "2.39:1"
        } else if activeRatio >= 2.31 && activeRatio < 2.37 {
            named = "2.35:1"
        } else {
            named = String(format: "%.2f:1", activeRatio)
        }
        switch framingKind {
        case .fullFrame: return named
        case .letterboxed: return "\(named) letterboxed"
        case .pillarboxed: return "\(named) pillarboxed"
        case .windowboxed: return "\(named) windowboxed"
        }
    }

    // MARK: - Internals

    private static func isFadeToBlack(_ frame: LumaFrameSample, threshold: Double) -> Bool {
        let count = frame.width * frame.height
        guard count > 0 else { return true }
        var sum: Int = 0
        for idx in 0..<count {
            sum += Int(frame.luma[idx])
        }
        return (Double(sum) / Double(count)) < threshold
    }

    private static func measureBorders(in frame: LumaFrameSample, options: CropBlockOptions) -> FrameBorders {
        let w = frame.width
        let h = frame.height
        let threshold = options.lumaThreshold
        let minActivePerRow = max(1, Int((Double(w) * options.activeLinePixelFraction).rounded(.up)))
        let minActivePerCol = max(1, Int((Double(h) * options.activeLinePixelFraction).rounded(.up)))

        func rowIsActive(_ y: Int) -> Bool {
            let base = y * w
            var activeCount = 0
            var rowSum = 0
            for x in 0..<w {
                let v = frame.luma[base + x]
                rowSum += Int(v)
                if v > threshold {
                    activeCount += 1
                    if activeCount >= minActivePerRow { return true }
                }
            }
            return (Double(rowSum) / Double(w)) > Double(threshold)
        }

        func colIsActive(_ x: Int, yStart: Int, yEnd: Int) -> Bool {
            let span = max(1, yEnd - yStart)
            let required = max(1, min(minActivePerCol, Int((Double(span) * options.activeLinePixelFraction).rounded(.up))))
            var activeCount = 0
            var colSum = 0
            for y in yStart..<yEnd {
                let v = frame.luma[y * w + x]
                colSum += Int(v)
                if v > threshold {
                    activeCount += 1
                    if activeCount >= required { return true }
                }
            }
            return (Double(colSum) / Double(span)) > Double(threshold)
        }

        var top = 0
        while top < h && !rowIsActive(top) {
            top += 1
        }
        var bottom = 0
        while bottom < (h - top) && !rowIsActive(h - 1 - bottom) {
            bottom += 1
        }

        let activeYStart = min(top, h - 1)
        let activeYEnd = max(activeYStart + 1, h - bottom)

        var left = 0
        while left < w && !colIsActive(left, yStart: activeYStart, yEnd: activeYEnd) {
            left += 1
        }
        var right = 0
        while right < (w - left) && !colIsActive(w - 1 - right, yStart: activeYStart, yEnd: activeYEnd) {
            right += 1
        }

        return FrameBorders(top: top, bottom: bottom, left: left, right: right)
    }

    /// Low-quantile consensus across non-black frames: ignores rare single-frame flashes (border = 0)
    /// while remaining resilient to dark scenes where one edge temporarily appears black.
    private static func consensusBorder(_ rawValues: [Int]) -> Int {
        let sorted = rawValues.sorted()
        let n = sorted.count
        guard n > 0 else { return 0 }
        if n <= 2 { return sorted[0] }
        if n == 3 { return sorted[1] }
        let idx = min(n - 1, max(1, Int((Double(n) * 0.20).rounded(.down))))
        return sorted[idx]
    }

    private static func alignEvenBar(_ value: Int, limit: Int) -> Int {
        let clamped = min(max(0, value), max(0, limit))
        return clamped & ~1
    }

    private static func makeResult(
        codedWidth: Int,
        codedHeight: Int,
        topPx: Int,
        bottomPx: Int,
        leftPx: Int,
        rightPx: Int,
        sar: Double,
        sampledFrameCount: Int,
        usedFrameCount: Int,
        ignoredBlackFrameCount: Int
    ) -> CropBlockDetectionResult {
        let activeW = max(2, (codedWidth - leftPx - rightPx) & ~1)
        let activeH = max(2, (codedHeight - topPx - bottomPx) & ~1)
        let activePx = PixelRect(x: leftPx, y: topPx, width: activeW, height: activeH)
        let activeNorm = NormalizedRect(
            x: Double(leftPx) / Double(codedWidth),
            y: Double(topPx) / Double(codedHeight),
            width: Double(activeW) / Double(codedWidth),
            height: Double(activeH) / Double(codedHeight)
        ).clamped()

        let hasVerticalBars = topPx > 0 || bottomPx > 0
        let hasHorizontalBars = leftPx > 0 || rightPx > 0
        let framing: VideoFramingKind = switch (hasVerticalBars, hasHorizontalBars) {
        case (false, false): .fullFrame
        case (true, false): .letterboxed
        case (false, true): .pillarboxed
        case (true, true): .windowboxed
        }

        let activeRatio = (Double(activeW) * sar) / Double(activeH)
        let ratioLabel = aspectRatioLabel(for: activeRatio, framingKind: framing)
        let zones = suggestedCropZones(for: activeNorm)

        return CropBlockDetectionResult(
            codedWidth: codedWidth,
            codedHeight: codedHeight,
            topBarPixels: topPx,
            bottomBarPixels: bottomPx,
            leftBarPixels: leftPx,
            rightBarPixels: rightPx,
            activePixelRect: activePx,
            activeNormalizedRect: activeNorm,
            activeAspectRatio: activeRatio,
            aspectRatioLabel: ratioLabel,
            framingKind: framing,
            suggestedBottomCropZone: zones.bottom,
            suggestedTopCropZone: zones.top,
            sampledFrameCount: sampledFrameCount,
            usedFrameCount: usedFrameCount,
            ignoredBlackFrameCount: ignoredBlackFrameCount
        )
    }
}

// MARK: - Source Pre-Flight Track, Commentary, Season Drift & Integrity Models

public enum PreFlightWorkflowRecommendation: String, CaseIterable, Codable, Equatable, Sendable {
    case useEmbeddedTextTrack = "use_embedded_text_track"
    case runBitmapOCR = "run_bitmap_ocr"
    case runHardsubOCR = "run_hardsub_ocr"

    public var title: String {
        switch self {
        case .useEmbeddedTextTrack: "Use Embedded Text Track"
        case .runBitmapOCR: "Run Bitmap OCR"
        case .runHardsubOCR: "Run Hardsub OCR"
        }
    }

    public var symbol: String {
        switch self {
        case .useEmbeddedTextTrack: "doc.text.fill"
        case .runBitmapOCR: "sparkles.tv"
        case .runHardsubOCR: "viewfinder"
        }
    }
}

public struct PreFlightSubtitleGuidance: Equatable, Codable, Sendable {
    public var recommendation: PreFlightWorkflowRecommendation
    public var headline: String
    public var detail: String
    public var textTracks: [SubtitleTrackInfo]
    public var bitmapTracks: [SubtitleTrackInfo]
    public var recommendedTrack: SubtitleTrackInfo?

    public init(
        recommendation: PreFlightWorkflowRecommendation,
        headline: String,
        detail: String,
        textTracks: [SubtitleTrackInfo],
        bitmapTracks: [SubtitleTrackInfo],
        recommendedTrack: SubtitleTrackInfo?
    ) {
        self.recommendation = recommendation
        self.headline = headline
        self.detail = detail
        self.textTracks = textTracks
        self.bitmapTracks = bitmapTracks
        self.recommendedTrack = recommendedTrack
    }
}

public struct CommentaryTrackWarning: Identifiable, Equatable, Codable, Sendable {
    public var audioIndex: Int
    public var streamIndex: Int
    public var trackLabel: String
    public var reasons: [String]

    public var id: Int { audioIndex }

    public init(audioIndex: Int, streamIndex: Int, trackLabel: String, reasons: [String]) {
        self.audioIndex = audioIndex
        self.streamIndex = streamIndex
        self.trackLabel = trackLabel
        self.reasons = reasons
    }
}

public enum SeasonDriftCategory: String, CaseIterable, Codable, Equatable, Sendable {
    case resolution
    case frameRate = "frame_rate"
    case aspectOrCrop = "aspect_or_crop"
    case audioTracks = "audio_tracks"
    case subtitleTracks = "subtitle_tracks"
    case orderedChapters = "ordered_chapters"

    public var title: String {
        switch self {
        case .resolution: "Resolution"
        case .frameRate: "Frame Rate"
        case .aspectOrCrop: "Aspect / Framing"
        case .audioTracks: "Audio Tracks"
        case .subtitleTracks: "Subtitle Tracks"
        case .orderedChapters: "Ordered Chapters"
        }
    }
}

public enum SeasonDriftSeverity: String, CaseIterable, Codable, Equatable, Sendable {
    case info
    case warning
    case critical
}

public struct SeasonBaselineEpisodeSnapshot: Identifiable, Equatable, Codable, Sendable {
    public var id: UUID
    public var title: String
    public var episodeNumber: Int?
    public var probedInfo: ProbedMediaInfo
    public var cropDetection: CropBlockDetectionResult?

    public init(
        id: UUID = UUID(),
        title: String,
        episodeNumber: Int? = nil,
        probedInfo: ProbedMediaInfo,
        cropDetection: CropBlockDetectionResult? = nil
    ) {
        self.id = id
        self.title = title
        self.episodeNumber = episodeNumber
        self.probedInfo = probedInfo
        self.cropDetection = cropDetection
    }
}

public struct SeasonBaselineDriftFinding: Identifiable, Equatable, Codable, Sendable {
    public var id: String
    public var episodeID: UUID
    public var episodeTitle: String
    public var category: SeasonDriftCategory
    public var severity: SeasonDriftSeverity
    public var summary: String
    public var baselineValue: String
    public var episodeValue: String

    public init(
        id: String,
        episodeID: UUID,
        episodeTitle: String,
        category: SeasonDriftCategory,
        severity: SeasonDriftSeverity,
        summary: String,
        baselineValue: String,
        episodeValue: String
    ) {
        self.id = id
        self.episodeID = episodeID
        self.episodeTitle = episodeTitle
        self.category = category
        self.severity = severity
        self.summary = summary
        self.baselineValue = baselineValue
        self.episodeValue = episodeValue
    }
}

public enum MediaIntegrityStatus: String, CaseIterable, Codable, Equatable, Sendable {
    case notRun = "not_run"
    case clean
    case warnings
    case corrupt
    case unavailable

    public var title: String {
        switch self {
        case .notRun: "Not Scanned"
        case .clean: "Clean"
        case .warnings: "Timing / Packet Warnings"
        case .corrupt: "Corruption Detected"
        case .unavailable: "Unavailable"
        }
    }
}

public struct MediaIntegrityIssueSummary: Identifiable, Equatable, Codable, Sendable {
    public var id: String
    public var kind: String
    public var severity: String
    public var streamIndex: Int
    public var mediaType: String
    public var timestampMs: Int?
    public var detail: String

    public init(
        id: String = UUID().uuidString,
        kind: String,
        severity: String,
        streamIndex: Int,
        mediaType: String,
        timestampMs: Int? = nil,
        detail: String
    ) {
        self.id = id
        self.kind = kind
        self.severity = severity
        self.streamIndex = streamIndex
        self.mediaType = mediaType
        self.timestampMs = timestampMs
        self.detail = detail
    }
}

public struct MediaIntegritySummary: Equatable, Codable, Sendable {
    public var status: MediaIntegrityStatus
    public var scanModeLabel: String
    public var scannedPacketCount: Int
    public var streamCount: Int
    public var errorCount: Int
    public var warningCount: Int
    public var infoCount: Int
    public var corruptPacketCount: Int
    public var decodeErrorCount: Int
    public var timestampDiscontinuityCount: Int
    public var sampleIssues: [MediaIntegrityIssueSummary]
    public var detailMessage: String

    public static func unavailable(_ reason: String) -> MediaIntegritySummary {
        MediaIntegritySummary(
            status: .unavailable,
            scanModeLabel: "Demux Integrity",
            scannedPacketCount: 0,
            streamCount: 0,
            errorCount: 0,
            warningCount: 0,
            infoCount: 0,
            corruptPacketCount: 0,
            decodeErrorCount: 0,
            timestampDiscontinuityCount: 0,
            sampleIssues: [],
            detailMessage: reason
        )
    }

    public init(
        status: MediaIntegrityStatus,
        scanModeLabel: String,
        scannedPacketCount: Int,
        streamCount: Int,
        errorCount: Int,
        warningCount: Int,
        infoCount: Int,
        corruptPacketCount: Int,
        decodeErrorCount: Int,
        timestampDiscontinuityCount: Int,
        sampleIssues: [MediaIntegrityIssueSummary],
        detailMessage: String
    ) {
        self.status = status
        self.scanModeLabel = scanModeLabel
        self.scannedPacketCount = scannedPacketCount
        self.streamCount = streamCount
        self.errorCount = errorCount
        self.warningCount = warningCount
        self.infoCount = infoCount
        self.corruptPacketCount = corruptPacketCount
        self.decodeErrorCount = decodeErrorCount
        self.timestampDiscontinuityCount = timestampDiscontinuityCount
        self.sampleIssues = sampleIssues
        self.detailMessage = detailMessage
    }
}

/// Metadata for a Contact Sheet PNG saved strictly inside backup-excluded `Cache/<id>/preflight/`.
public struct PreFlightContactSheetSummary: Equatable, Codable, Sendable {
    public var imagePath: String
    public var width: Int
    public var height: Int
    public var tileCount: Int
    public var columns: Int
    public var rows: Int
    public var generatedAt: Date

    public init(
        imagePath: String,
        width: Int,
        height: Int,
        tileCount: Int,
        columns: Int,
        rows: Int,
        generatedAt: Date = Date()
    ) {
        self.imagePath = imagePath
        self.width = width
        self.height = height
        self.tileCount = tileCount
        self.columns = columns
        self.rows = rows
        self.generatedAt = generatedAt
    }
}

/// Aggregated Full Source Pre-Flight diagnostic report for one episode (plus optional Episode 1 drift).
public struct SourcePreFlightReport: Equatable, Codable, Sendable {
    public var episodeID: UUID
    public var episodeTitle: String
    public var probedInfo: ProbedMediaInfo
    public var cropDetection: CropBlockDetectionResult?
    public var subtitleGuidance: PreFlightSubtitleGuidance
    public var commentaryWarnings: [CommentaryTrackWarning]
    public var baselineEpisodeTitle: String?
    public var seasonDriftFindings: [SeasonBaselineDriftFinding]
    public var integritySummary: MediaIntegritySummary
    public var contactSheet: PreFlightContactSheetSummary?
    public var generatedAt: Date

    public init(
        episodeID: UUID,
        episodeTitle: String,
        probedInfo: ProbedMediaInfo,
        cropDetection: CropBlockDetectionResult? = nil,
        subtitleGuidance: PreFlightSubtitleGuidance,
        commentaryWarnings: [CommentaryTrackWarning],
        baselineEpisodeTitle: String? = nil,
        seasonDriftFindings: [SeasonBaselineDriftFinding] = [],
        integritySummary: MediaIntegritySummary = .unavailable("Not scanned"),
        contactSheet: PreFlightContactSheetSummary? = nil,
        generatedAt: Date = Date()
    ) {
        self.episodeID = episodeID
        self.episodeTitle = episodeTitle
        self.probedInfo = probedInfo
        self.cropDetection = cropDetection
        self.subtitleGuidance = subtitleGuidance
        self.commentaryWarnings = commentaryWarnings
        self.baselineEpisodeTitle = baselineEpisodeTitle
        self.seasonDriftFindings = seasonDriftFindings
        self.integritySummary = integritySummary
        self.contactSheet = contactSheet
        self.generatedAt = generatedAt
    }
}

// MARK: - SourcePreFlightAnalyzer

public enum SourcePreFlightAnalyzer: Sendable {
    private static let commentaryTitleKeywords: [String] = [
        "commentary", "director", "cast", "staff", "making", "interview",
        "descriptive", "audio description", "ad ", "(ad)",
        "コメンタリー", "副音声", "解説", "オーディオコメンタリー",
    ]

    /// Recommends embedded softsub extraction, bitmap OCR (PGS/VobSub), or hardsub OCR
    /// based on probed subtitle tracks.
    public static func analyzeSubtitleGuidance(
        for info: ProbedMediaInfo,
        preferredLanguage: String? = "eng"
    ) -> PreFlightSubtitleGuidance {
        let textTracks = info.textSubtitleTracks
        let bitmapTracks = info.bitmapSubtitleTracks

        if !textTracks.isEmpty {
            let bestIdx = FFprobeParser.recommendedSubtitleTrackIndex(in: textTracks, preferredLanguage: preferredLanguage)
            let best = textTracks.first { $0.subtitleIndex == bestIdx } ?? textTracks.first
            let codecs = Set(textTracks.map(\.shortCodecLabel)).sorted().joined(separator: " / ")
            return PreFlightSubtitleGuidance(
                recommendation: .useEmbeddedTextTrack,
                headline: "Embedded Text Subtitles Available (\(textTracks.count) \(codecs))",
                detail: "Extract clean text subtitles directly instead of running OCR. Bitmap tracks (\(bitmapTracks.count)) and video OCR can be skipped unless translating signs.",
                textTracks: textTracks,
                bitmapTracks: bitmapTracks,
                recommendedTrack: best
            )
        }

        if !bitmapTracks.isEmpty {
            let bestIdx = FFprobeParser.recommendedSubtitleTrackIndex(in: bitmapTracks, preferredLanguage: preferredLanguage)
            let best = bitmapTracks.first { $0.subtitleIndex == bestIdx } ?? bitmapTracks.first
            let codecs = Set(bitmapTracks.map(\.shortCodecLabel)).sorted().joined(separator: " / ")
            return PreFlightSubtitleGuidance(
                recommendation: .runBitmapOCR,
                headline: "Embedded Bitmap Subtitles Found (\(bitmapTracks.count) \(codecs))",
                detail: "Decode \(codecs) bitmaps directly in Bitmap Subs (⌘2) for exact timestamps and crisp alpha crops rather than scanning hardsubbed video frames.",
                textTracks: [],
                bitmapTracks: bitmapTracks,
                recommendedTrack: best
            )
        }

        return PreFlightSubtitleGuidance(
            recommendation: .runHardsubOCR,
            headline: "No Embedded Subtitle Tracks — Hardsub OCR Path",
            detail: "No embedded text or bitmap tracks were detected in this container. Configure Crop Zones inside the active picture and run Stage 1 Hardsub OCR.",
            textTracks: [],
            bitmapTracks: [],
            recommendedTrack: nil
        )
    }

    /// Flags likely director/cast commentary or descriptive audio tracks so users avoid running Stage 1.5 STT on them.
    public static func detectCommentaryTracks(
        in tracks: [AudioTrackInfo],
        preferredSourceLanguage: String? = nil
    ) -> [CommentaryTrackWarning] {
        guard !tracks.isEmpty else { return [] }

        let primaryTrack: AudioTrackInfo = {
            let idx = FFprobeParser.recommendedAudioTrackIndex(in: tracks, preferredLanguage: preferredSourceLanguage)
            return tracks.first { $0.audioIndex == idx } ?? tracks[0]
        }()

        var warnings: [CommentaryTrackWarning] = []
        for track in tracks {
            var reasons: [String] = []

            if track.isCommentary {
                reasons.append("Flagged as commentary in stream metadata or disposition")
            }

            let titleLower = (track.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !titleLower.isEmpty {
                for keyword in commentaryTitleKeywords where titleLower.contains(keyword) {
                    let message = "Stream title matches “\(keyword.trimmingCharacters(in: .whitespaces))”"
                    if !reasons.contains(message) {
                        reasons.append(message)
                    }
                    break
                }
            }

            // Secondary same-language downmix (e.g., 2.0 stereo next to 5.1/7.1 main mix) is frequently a commentary track.
            if track.audioIndex != primaryTrack.audioIndex,
               !track.isDefault,
               ISO639Language.matches(track.languageCode, primaryTrack.languageCode),
               primaryTrack.channels >= 6,
               track.channels <= 2
            {
                reasons.append("Secondary \(channelSummary(track.channels)) track alongside main \(channelSummary(primaryTrack.channels)) \(ISO639Language.canonical(primaryTrack.languageCode) ?? "primary") mix")
            }

            // Multiple non-default tracks of the same language where a later track has no clear main title.
            if track.audioIndex != primaryTrack.audioIndex,
               !track.isDefault,
               reasons.isEmpty,
               ISO639Language.matches(track.languageCode, primaryTrack.languageCode),
               track.channels == 1,
               primaryTrack.channels >= 2
            {
                reasons.append("Mono secondary track in same language as stereo/surround main track")
            }

            if !reasons.isEmpty {
                warnings.append(
                    CommentaryTrackWarning(
                        audioIndex: track.audioIndex,
                        streamIndex: track.streamIndex,
                        trackLabel: track.displayLabel,
                        reasons: reasons
                    )
                )
            }
        }
        return warnings
    }

    /// Compares every episode against Episode 1 (the season baseline) for resolution, FPS,
    /// SAR/aspect/crop framing, audio tracks, subtitle tracks, and ordered chapters.
    public static func compareAgainstSeasonBaseline(
        episodes: [SeasonBaselineEpisodeSnapshot],
        explicitBaselineID: UUID? = nil
    ) -> (baseline: SeasonBaselineEpisodeSnapshot?, findings: [SeasonBaselineDriftFinding]) {
        guard !episodes.isEmpty else { return (nil, []) }

        let baseline: SeasonBaselineEpisodeSnapshot = {
            if let explicitBaselineID, let match = episodes.first(where: { $0.id == explicitBaselineID }) {
                return match
            }
            if let ep1 = episodes.first(where: { $0.episodeNumber == 1 }) {
                return ep1
            }
            return episodes[0]
        }()

        let baseInfo = baseline.probedInfo
        let baseRes = "\(baseInfo.width)×\(baseInfo.height)"
        let baseFraming = framingSummary(info: baseInfo, crop: baseline.cropDetection)
        let baseAudioSigs = audioSignatures(for: baseInfo.audioTracks)
        let baseSubSummary = subtitleLayoutSummary(for: baseInfo.subtitleTracks)

        var findings: [SeasonBaselineDriftFinding] = []

        for episode in episodes where episode.id != baseline.id {
            let info = episode.probedInfo
            let epLabel = shortEpisodeLabel(episode)

            // 1. Resolution drift
            let epRes = "\(info.width)×\(info.height)"
            if epRes != baseRes {
                findings.append(
                    SeasonBaselineDriftFinding(
                        id: "\(episode.id.uuidString)-resolution",
                        episodeID: episode.id,
                        episodeTitle: episode.title,
                        category: .resolution,
                        severity: .warning,
                        summary: "\(epLabel) resolution changes from \(baseRes) to \(epRes)",
                        baselineValue: baseRes,
                        episodeValue: epRes
                    )
                )
            }

            // 2. Frame rate / VFR drift
            let fpsDelta = abs(info.frameRate - baseInfo.frameRate)
            if fpsDelta > 0.05 || info.isVariableFrameRate != baseInfo.isVariableFrameRate {
                let baseFPS = formatFPS(baseInfo.frameRate, vfr: baseInfo.isVariableFrameRate)
                let epFPS = formatFPS(info.frameRate, vfr: info.isVariableFrameRate)
                findings.append(
                    SeasonBaselineDriftFinding(
                        id: "\(episode.id.uuidString)-fps",
                        episodeID: episode.id,
                        episodeTitle: episode.title,
                        category: .frameRate,
                        severity: .warning,
                        summary: "\(epLabel) frame rate differs (\(baseFPS) → \(epFPS))",
                        baselineValue: baseFPS,
                        episodeValue: epFPS
                    )
                )
            }

            // 3. SAR / aspect ratio / CropBlock active framing drift
            let epFraming = framingSummary(info: info, crop: episode.cropDetection)
            let sarMismatch = abs(info.sampleAspectRatioValue - baseInfo.sampleAspectRatioValue) > 0.02
            let aspectMismatch = abs(activeAspect(info: info, crop: episode.cropDetection) - activeAspect(info: baseInfo, crop: baseline.cropDetection)) > 0.08
            let framingKindMismatch: Bool = {
                guard let bCrop = baseline.cropDetection, let eCrop = episode.cropDetection else { return false }
                return bCrop.framingKind != eCrop.framingKind
            }()
            if sarMismatch || aspectMismatch || framingKindMismatch {
                findings.append(
                    SeasonBaselineDriftFinding(
                        id: "\(episode.id.uuidString)-framing",
                        episodeID: episode.id,
                        episodeTitle: episode.title,
                        category: .aspectOrCrop,
                        severity: .critical,
                        summary: "\(epLabel) switches from \(baseFraming) to \(epFraming)",
                        baselineValue: baseFraming,
                        episodeValue: epFraming
                    )
                )
            }

            // 4. Audio track drift (missing language/channel mix or count change)
            let epAudioSigs = audioSignatures(for: info.audioTracks)
            let missingAudio = baseAudioSigs.filter { !epAudioSigs.contains($0) }
            if !missingAudio.isEmpty {
                let missingText = missingAudio.joined(separator: ", ")
                findings.append(
                    SeasonBaselineDriftFinding(
                        id: "\(episode.id.uuidString)-audio-missing",
                        episodeID: episode.id,
                        episodeTitle: episode.title,
                        category: .audioTracks,
                        severity: .critical,
                        summary: "\(epLabel) missing \(missingText) track",
                        baselineValue: baseAudioSigs.joined(separator: " + "),
                        episodeValue: epAudioSigs.isEmpty ? "No audio tracks" : epAudioSigs.joined(separator: " + ")
                    )
                )
            } else if info.audioTracks.count != baseInfo.audioTracks.count {
                findings.append(
                    SeasonBaselineDriftFinding(
                        id: "\(episode.id.uuidString)-audio-count",
                        episodeID: episode.id,
                        episodeTitle: episode.title,
                        category: .audioTracks,
                        severity: .info,
                        summary: "\(epLabel) has \(info.audioTracks.count) audio tracks vs. \(baseInfo.audioTracks.count) in baseline",
                        baselineValue: "\(baseInfo.audioTracks.count) tracks",
                        episodeValue: "\(info.audioTracks.count) tracks"
                    )
                )
            }

            // 5. Subtitle track layout drift
            let epSubSummary = subtitleLayoutSummary(for: info.subtitleTracks)
            if epSubSummary != baseSubSummary {
                findings.append(
                    SeasonBaselineDriftFinding(
                        id: "\(episode.id.uuidString)-subtitles",
                        episodeID: episode.id,
                        episodeTitle: episode.title,
                        category: .subtitleTracks,
                        severity: .warning,
                        summary: "\(epLabel) subtitle track layout differs (\(baseSubSummary) → \(epSubSummary))",
                        baselineValue: baseSubSummary,
                        episodeValue: epSubSummary
                    )
                )
            }

            // 6. Ordered chapters drift
            if info.hasOrderedChapters != baseInfo.hasOrderedChapters {
                findings.append(
                    SeasonBaselineDriftFinding(
                        id: "\(episode.id.uuidString)-ordered-chapters",
                        episodeID: episode.id,
                        episodeTitle: episode.title,
                        category: .orderedChapters,
                        severity: .warning,
                        summary: info.hasOrderedChapters
                            ? "\(epLabel) uses Matroska ordered chapters while baseline does not"
                            : "\(epLabel) does not use ordered chapters like baseline",
                        baselineValue: baseInfo.hasOrderedChapters ? "Ordered" : "Standard",
                        episodeValue: info.hasOrderedChapters ? "Ordered" : "Standard"
                    )
                )
            }
        }

        return (baseline, findings)
    }

    // MARK: - Formatting Helpers

    private static func shortEpisodeLabel(_ episode: SeasonBaselineEpisodeSnapshot) -> String {
        if let num = episode.episodeNumber, num > 0 {
            return String(format: "E%02d", num)
        }
        return episode.title
    }

    private static func activeAspect(info: ProbedMediaInfo, crop: CropBlockDetectionResult?) -> Double {
        if let crop { return crop.activeAspectRatio }
        return info.visibleAspectRatio
    }

    private static func framingSummary(info: ProbedMediaInfo, crop: CropBlockDetectionResult?) -> String {
        if let crop {
            return crop.aspectRatioLabel
        }
        let dar = info.displayAspectRatioValue
        return CropBlockDetector.aspectRatioLabel(for: dar, framingKind: .fullFrame)
    }

    private static func channelSummary(_ channels: Int) -> String {
        switch channels {
        case 1: "1.0"
        case 2: "2.0"
        case 6: "5.1"
        case 8: "7.1"
        default: "\(channels)ch"
        }
    }

    private static func audioSignatures(for tracks: [AudioTrackInfo]) -> [String] {
        tracks.filter { !$0.isCommentary }.map { track in
            let lang = track.languageCode.map { ISO639Language.displayName(for: $0) } ?? "Undetermined"
            return "\(lang) \(channelSummary(track.channels))"
        }
    }

    private static func subtitleLayoutSummary(for tracks: [SubtitleTrackInfo]) -> String {
        guard !tracks.isEmpty else { return "None (Hardsub)" }
        let textCount = tracks.filter(\.isTextSoftsub).count
        let bitmapCount = tracks.filter(\.isBitmap).count
        var parts: [String] = []
        if textCount > 0 { parts.append("\(textCount) text") }
        if bitmapCount > 0 { parts.append("\(bitmapCount) bitmap") }
        if parts.isEmpty { parts.append("\(tracks.count) other") }
        return parts.joined(separator: " + ")
    }

    private static func formatFPS(_ fps: Double, vfr: Bool) -> String {
        let formatted = String(format: "%.3f fps", fps)
        return vfr ? "\(formatted) (VFR)" : formatted
    }
}
