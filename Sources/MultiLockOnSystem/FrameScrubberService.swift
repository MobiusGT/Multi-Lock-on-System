import CoreGraphics
import CoreText
import Darwin
import Foundation
import ImageIO
import MultiLockOnSystemKit
import os

/// Origin of the currently rendered video preview frame.
enum FrameSourceBadge: Equatable, Sendable {
    case videoToolbox
    case software
    case preview

    var title: String {
        switch self {
        case .videoToolbox: "VideoToolbox"
        case .software: "Software"
        case .preview: "Preview Frame"
        }
    }

    var symbol: String {
        switch self {
        case .videoToolbox: "bolt.horizontal.fill"
        case .software: "cpu"
        case .preview: "film"
        }
    }
}

/// Thread-safe handle tracking active `ffmpeg`/`ffprobe` subprocesses (single or concurrent)
/// so rapid scrubbing and cancellation (`⌘.`) terminate every child immediately with SIGTERM → SIGKILL
/// escalation and zero orphaned processes.
nonisolated final class ActiveProcessBox: Sendable {
    private let lock = OSAllocatedUnfairLock<[ObjectIdentifier: Process]>(initialState: [:])

    /// Replaces any prior process(es) with `process` (used by coalesced frame scrubbing).
    func store(_ process: Process) {
        let previous = lock.withLock { state -> [Process] in
            let old = Array(state.values)
            state = [ObjectIdentifier(process): process]
            return old
        }
        for proc in previous where proc !== process {
            Self.terminateSafely(proc)
        }
    }

    /// Registers a concurrent subprocess without terminating sibling workers (used by Stage 1 parallel cue refinement).
    func register(_ process: Process) {
        lock.withLock { state in
            state[ObjectIdentifier(process)] = process
        }
    }

    func clearIfMatching(_ process: Process) {
        lock.withLock { state in
            _ = state.removeValue(forKey: ObjectIdentifier(process))
        }
    }

    func terminateAndClear() {
        let running = lock.withLock { state -> [Process] in
            let all = Array(state.values)
            state.removeAll()
            return all
        }
        for proc in running {
            Self.terminateSafely(proc)
        }
    }

    static func terminateSafely(_ process: Process) {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        process.terminate()
        // Wait briefly for graceful SIGTERM exit before escalating to SIGKILL to guarantee zero orphans.
        let deadline = Date.now.addingTimeInterval(0.15)
        while process.isRunning && Date.now < deadline {
            usleep(10_000)
        }
        if process.isRunning && pid > 0 {
            _ = Darwin.kill(pid, SIGKILL)
        }
    }
}

private struct FrameExtractResult: Sendable {
    let image: CGImage?
    let source: FrameSourceBadge?
    let error: String?
}

/// Manages coalesced, cancellable on-demand `ffmpeg` single-frame extraction off the main actor.
@MainActor
@Observable
final class FrameScrubberController {
    private(set) var currentJobUID: UUID?
    private(set) var currentFrame: CGImage?
    private(set) var renderedTimestamp: Double = 0
    private(set) var decodeSource: FrameSourceBadge?
    private(set) var isDecoding: Bool = false
    private(set) var errorMessage: String?

    /// Telemetry counters used by `SelfTest` to verify rapid scrubbing cancels stale work cleanly.
    private(set) var cancelledRequestCount: Int = 0
    private(set) var completedRequestCount: Int = 0

    private var activeTask: Task<Void, Never>?
    private var latestRequestID: UInt64 = 0
    private let activeProcess = ActiveProcessBox()

    /// Requests a single decoded video frame for `jobUID` at `timestamp`.
    /// Cancels any previous in-flight request and terminates its `ffmpeg` subprocess immediately.
    func requestFrame(
        jobUID: UUID,
        jobTitle: String,
        videoPath: String,
        timestamp: Double,
        duration: Double,
        displayAspectRatio: Double,
        ffmpegPath: String?,
        coalesceNanoseconds: UInt64 = 0
    ) {
        if let existing = activeTask {
            existing.cancel()
            cancelledRequestCount += 1
        }
        activeProcess.terminateAndClear()

        latestRequestID &+= 1
        let requestID = latestRequestID

        let clampedTime = FFmpegFrameCommand.clampTimestamp(timestamp, duration: duration)
        if currentJobUID != jobUID {
            currentJobUID = jobUID
            currentFrame = nil
            decodeSource = nil
        }
        errorMessage = nil
        isDecoding = true

        let processBox = activeProcess
        let allowSyntheticPreview = Store.isOverridden
        let safeDAR = displayAspectRatio > 0.2 && displayAspectRatio < 5.0 ? displayAspectRatio : (16.0 / 9.0)

        activeTask = Task { [weak self] in
            if coalesceNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: coalesceNanoseconds)
            }
            guard !Task.isCancelled else { return }

            let detached = Task.detached(priority: .userInitiated) {
                Self.extractFrameOffMain(
                    videoPath: videoPath,
                    jobTitle: jobTitle,
                    timestamp: clampedTime,
                    displayAspectRatio: safeDAR,
                    ffmpegPath: ffmpegPath,
                    allowSyntheticPreview: allowSyntheticPreview,
                    processBox: processBox
                )
            }
            let result = await withTaskCancellationHandler {
                await detached.value
            } onCancel: {
                detached.cancel()
                processBox.terminateAndClear()
            }

            guard let self, !Task.isCancelled, self.latestRequestID == requestID else { return }

            self.isDecoding = false
            self.activeTask = nil

            if let image = result.image {
                self.currentFrame = image
                self.renderedTimestamp = clampedTime
                self.decodeSource = result.source
                self.errorMessage = nil
                self.completedRequestCount += 1
            } else {
                self.errorMessage = result.error ?? "Unable to decode video frame."
            }
        }
    }

    func waitForIdle() async {
        while let task = activeTask {
            await task.value
        }
    }

    func cancelAll() {
        if let existing = activeTask {
            existing.cancel()
            activeTask = nil
        }
        activeProcess.terminateAndClear()
        isDecoding = false
    }

    func resetTelemetry() {
        cancelledRequestCount = 0
        completedRequestCount = 0
    }

    // MARK: - Off-Main Decoding

    private nonisolated static func extractFrameOffMain(
        videoPath: String,
        jobTitle: String,
        timestamp: Double,
        displayAspectRatio: Double,
        ffmpegPath: String?,
        allowSyntheticPreview: Bool,
        processBox: ActiveProcessBox
    ) -> FrameExtractResult {
        if Task.isCancelled {
            return FrameExtractResult(image: nil, source: nil, error: nil)
        }

        guard FileManager.default.fileExists(atPath: videoPath) else {
            if allowSyntheticPreview {
                let image = SyntheticFrameRenderer.render(
                    displayAspectRatio: displayAspectRatio,
                    timestamp: timestamp,
                    jobTitle: jobTitle
                )
                return FrameExtractResult(
                    image: image,
                    source: .preview,
                    error: image == nil ? "Could not render preview frame." : nil
                )
            }
            return FrameExtractResult(
                image: nil,
                source: nil,
                error: "Source video file was not found at \(videoPath)."
            )
        }

        guard let resolvedFFmpeg = ffmpegPath, FileManager.default.isExecutableFile(atPath: resolvedFFmpeg) else {
            return FrameExtractResult(
                image: nil,
                source: nil,
                error: "ffmpeg is missing. Install or locate ffmpeg in Settings > Dependencies."
            )
        }

        // Primary path: Apple Silicon VideoToolbox hardware decode.
        if let hwData = runFFmpeg(
            executablePath: resolvedFFmpeg,
            arguments: FFmpegFrameCommand.arguments(
                forVideoPath: videoPath,
                atSeconds: timestamp,
                decodeMode: .videoToolbox,
                maxDimension: 1280,
                jpegQuality: 3
            ),
            processBox: processBox
        ), let cgImage = decodeCGImage(from: hwData) {
            return FrameExtractResult(image: cgImage, source: .videoToolbox, error: nil)
        }

        guard !Task.isCancelled else {
            return FrameExtractResult(image: nil, source: nil, error: nil)
        }

        // Automatic software fallback for exotic codecs / 10-bit profiles / unsupported hwaccel.
        if let swData = runFFmpeg(
            executablePath: resolvedFFmpeg,
            arguments: FFmpegFrameCommand.arguments(
                forVideoPath: videoPath,
                atSeconds: timestamp,
                decodeMode: .software,
                maxDimension: 1280,
                jpegQuality: 3
            ),
            processBox: processBox
        ), let cgImage = decodeCGImage(from: swData) {
            return FrameExtractResult(image: cgImage, source: .software, error: nil)
        }

        guard !Task.isCancelled else {
            return FrameExtractResult(image: nil, source: nil, error: nil)
        }

        return FrameExtractResult(
            image: nil,
            source: nil,
            error: "ffmpeg could not decode frame at \(FFmpegFrameCommand.formatTimecode(timestamp))."
        )
    }

    private nonisolated static func runFFmpeg(
        executablePath: String,
        arguments: [String],
        processBox: ActiveProcessBox
    ) -> Data? {
        guard !Task.isCancelled else { return nil }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments

        let outPipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outPipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        processBox.store(process)
        // Drain stdout BEFORE waitUntilExit to avoid 64 KB pipe buffer deadlocks.
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        processBox.clearIfMatching(process)

        guard !Task.isCancelled, process.terminationStatus == 0, !data.isEmpty else {
            return nil
        }
        return data
    }

    private nonisolated static func decodeCGImage(from jpegData: Data) -> CGImage? {
        let cfData = jpegData as CFData
        guard let source = CGImageSourceCreateWithData(cfData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary)
    }
}

/// Renders a crisp, deterministic CoreGraphics test video frame in seed/snapshot runs when the
/// mock sample file path does not exist on disk. Never used when a real video file exists.
enum SyntheticFrameRenderer {
    nonisolated static func render(
        displayAspectRatio: Double,
        timestamp: Double,
        jobTitle: String
    ) -> CGImage? {
        let height = 540
        let width = max(320, min(1280, Int((Double(height) * displayAspectRatio).rounded()) & ~1))
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        let w = CGFloat(width)
        let h = CGFloat(height)

        // Deep studio twilight scene gradient.
        let colors = [
            CGColor(srgbRed: 0.05, green: 0.08, blue: 0.14, alpha: 1.0),
            CGColor(srgbRed: 0.09, green: 0.14, blue: 0.23, alpha: 1.0),
            CGColor(srgbRed: 0.06, green: 0.10, blue: 0.17, alpha: 1.0),
        ] as CFArray
        if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 0.55, 1.0]) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: w * 0.5, y: h),
                end: CGPoint(x: w * 0.5, y: 0),
                options: []
            )
        }

        // Subtle orbital horizon glow and reticle arcs (slight phase shift with timestamp).
        let phase = CGFloat((timestamp.truncatingRemainder(dividingBy: 60.0)) / 60.0)
        let center = CGPoint(x: w * (0.48 + phase * 0.04), y: h * 0.54)
        let glowColors = [
            CGColor(srgbRed: 0.18, green: 0.52, blue: 0.44, alpha: 0.26),
            CGColor(srgbRed: 0.10, green: 0.24, blue: 0.36, alpha: 0.0),
        ] as CFArray
        if let radial = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
            ctx.drawRadialGradient(
                radial,
                startCenter: center,
                startRadius: 12,
                endCenter: center,
                endRadius: h * 0.55,
                options: []
            )
        }

        // Subtle architectural horizon and perspective grid lines.
        ctx.setStrokeColor(CGColor(srgbRed: 0.45, green: 0.68, blue: 0.78, alpha: 0.14))
        ctx.setLineWidth(1.0)
        let horizonY = h * 0.34
        ctx.move(to: CGPoint(x: 0, y: horizonY))
        ctx.addLine(to: CGPoint(x: w, y: horizonY))
        ctx.strokePath()

        ctx.setStrokeColor(CGColor(srgbRed: 0.38, green: 0.78, blue: 0.62, alpha: 0.18))
        ctx.setLineWidth(1.5)
        ctx.addArc(center: center, radius: h * 0.24, startAngle: 0.2, endAngle: .pi * 1.85, clockwise: false)
        ctx.strokePath()

        // Simulated broadcast station clock in top-right (natural Exclusion Mask target).
        let clockBox = CGRect(x: w - 120, y: h - 52, width: 96, height: 32)
        ctx.setFillColor(CGColor(srgbRed: 0.02, green: 0.03, blue: 0.05, alpha: 0.65))
        ctx.fill(clockBox)
        drawText(
            "CH-04 01:42",
            in: ctx,
            centerX: clockBox.midX,
            baselineY: clockBox.minY + 9,
            fontSize: 13,
            weight: .semibold,
            fill: CGColor(srgbRed: 0.86, green: 0.90, blue: 0.96, alpha: 0.88),
            outline: nil
        )

        // Simulated Top (\an8) note caption.
        drawText(
            "ORBITAL RELAY — SECTOR 07",
            in: ctx,
            centerX: w * 0.5,
            baselineY: h * 0.885,
            fontSize: 17,
            weight: .semibold,
            fill: CGColor(srgbRed: 0.92, green: 0.96, blue: 1.0, alpha: 0.94),
            outline: CGColor(srgbRed: 0.02, green: 0.03, blue: 0.06, alpha: 0.9)
        )

        // Simulated burned-in bottom fansub dialogue (switches cleanly by timestamp).
        let lines = [
            "All targeting relays are online.",
            "I'll lock on to the upper array.",
            "Hold fire until Veda confirms.",
            "Ptolemaios entering low orbit.",
        ]
        let lineIndex = max(0, Int(timestamp / 20.0)) % lines.count
        let subtitleLine = jobTitle.contains("02")
            ? "Lock-on calibration standing by."
            : lines[lineIndex]
        drawText(
            subtitleLine,
            in: ctx,
            centerX: w * 0.5,
            baselineY: h * 0.115,
            fontSize: 28,
            weight: .bold,
            fill: CGColor(srgbRed: 0.98, green: 0.99, blue: 1.0, alpha: 0.98),
            outline: CGColor(srgbRed: 0.03, green: 0.04, blue: 0.07, alpha: 0.95)
        )

        return ctx.makeImage()
    }

    private nonisolated static func drawText(
        _ text: String,
        in ctx: CGContext,
        centerX: CGFloat,
        baselineY: CGFloat,
        fontSize: CGFloat,
        weight: FontWeight,
        fill: CGColor,
        outline: CGColor?
    ) {
        let fontName: CFString = switch weight {
        case .semibold: "HelveticaNeue-Medium" as CFString
        case .bold: "HelveticaNeue-Bold" as CFString
        }
        let font = CTFontCreateWithName(fontName, fontSize, nil)

        if let outline {
            let strokeAttrs: [NSAttributedString.Key: Any] = [
                kCTFontAttributeName as NSAttributedString.Key: font,
                kCTStrokeColorAttributeName as NSAttributedString.Key: outline,
                kCTStrokeWidthAttributeName as NSAttributedString.Key: 6.0,
            ]
            let strokeLine = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: strokeAttrs))
            let bounds = CTLineGetBoundsWithOptions(strokeLine, [])
            ctx.textPosition = CGPoint(x: centerX - bounds.width / 2.0, y: baselineY)
            CTLineDraw(strokeLine, ctx)
        }

        let fillAttrs: [NSAttributedString.Key: Any] = [
            kCTFontAttributeName as NSAttributedString.Key: font,
            kCTForegroundColorAttributeName as NSAttributedString.Key: fill,
        ]
        let fillLine = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: fillAttrs))
        let bounds = CTLineGetBoundsWithOptions(fillLine, [])
        ctx.textPosition = CGPoint(x: centerX - bounds.width / 2.0, y: baselineY)
        CTLineDraw(fillLine, ctx)
    }

    private enum FontWeight {
        case semibold
        case bold
    }
}
