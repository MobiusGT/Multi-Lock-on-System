import CoreGraphics
import Darwin
import Foundation
import MultiLockOnSystemKit
import PsychoFrame

// MARK: - Progress & Result Types

/// Progress snapshot emitted while streaming rasterized ASS spans into a Blu-ray `.sup` file.
nonisolated struct PGSRasterProgress: Equatable, Sendable {
    let trackLabel: String?
    let rasterizedSpans: Int
    let estimatedTotalSpans: Int?

    var message: String {
        let prefix = trackLabel.map { "\($0): " } ?? ""
        if let total = estimatedTotalSpans, total > 0 {
            let clamped = min(rasterizedSpans, total)
            return "\(prefix)Rasterized \(clamped) / \(total) spans"
        }
        return "\(prefix)Rasterized \(rasterizedSpans) \(rasterizedSpans == 1 ? "span" : "spans")"
    }
}

/// Summary returned after atomically writing a Blu-ray PGS (`.sup`) file from a rendered ASS script.
nonisolated struct PGSEncodeResult: Equatable, Sendable {
    let outputURL: URL
    let displaySetCount: Int
    let visibleFrameCount: Int
    let byteCount: Int
    let usedFrameAccurateMode: Bool
}

// MARK: - PsychoFrame v0.4.2 ASS → PGS Rasterization Bridge

/// Off-`@MainActor`, cancellable async service bridging `PsychoFrameTools.rasterizeASSBitmaps(_:)`
/// (`.straightRGBA8`, `cropToTightBounds: true`, `activeRegions`, exact `RationalTime`) to MLS's
/// pure-Swift `PGSStreamEncoder` with atomic `.sup` writes and automatic temp cleanup.
nonisolated enum ASSRasterToPGSService: Sendable {
    private static let supportedFontExtensions: Set<String> = ["ttf", "otf", "ttc", "otc"]

    /// Resolves `ASSFontSource` attachments from explicit font file paths and search directories.
    static func collectFontSources(
        fontPaths: [String] = [],
        fontDirectories: [String] = []
    ) -> [ASSFontSource] {
        let fm = FileManager.default
        var sources: [ASSFontSource] = []
        var seenFiles = Set<String>()
        var seenDirs = Set<String>()

        for path in fontPaths {
            let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let url = URL(fileURLWithPath: trimmed)
            let canonical = url.standardizedFileURL.path.lowercased()
            guard seenFiles.insert(canonical).inserted,
                  supportedFontExtensions.contains(url.pathExtension.lowercased()),
                  isRegularFile(url, limit: 64 * 1024 * 1024),
                  let data = try? Data(contentsOf: url, options: .mappedIfSafe),
                  !data.isEmpty
            else { continue }
            sources.append(.data(name: url.lastPathComponent, data: data))
        }

        for dirPath in fontDirectories {
            let trimmed = dirPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let url = URL(fileURLWithPath: trimmed, isDirectory: true)
            let canonical = url.standardizedFileURL.path.lowercased()
            var isDir: ObjCBool = false
            guard seenDirs.insert(canonical).inserted,
                  fm.fileExists(atPath: url.path, isDirectory: &isDir),
                  isDir.boolValue
            else { continue }
            sources.append(.directory(url))
        }

        return sources
    }

    /// Resolves whether a script should use `.distinctRenderedSpans(frameRate:)` or `.distinctEventSpans`.
    static func shouldUseFrameAccurateMode(
        for script: String,
        mode: PGSAnimationMode
    ) -> Bool {
        switch mode {
        case .auto:
            PGSScriptAnimationDetector.containsAnimatedTags(script)
        case .staticSpans:
            false
        case .frameAccurate:
            true
        }
    }

    /// Converts a `PsychoFrame` `RationalTime` directly into exact 90 kHz PGS ticks using overflow-safe integer math.
    static func pts90k(from time: RationalTime) throws -> UInt32 {
        try PGSStreamEncoder.pts90k(value: time.value, timescale: time.timescale)
    }

    /// Converts one `ASSRasterizedBitmapFrame` from `PsychoFrame` into a pure-Swift `PGSRasterInputFrame`.
    static func makeInputFrame(
        from frame: ASSRasterizedBitmapFrame,
        isForced: Bool
    ) throws -> PGSRasterInputFrame {
        let startPts = try pts90k(from: frame.startTime)
        let endPts = try frame.endTime.map { try pts90k(from: $0) }
        guard frame.canvasSize.width > 0,
              frame.canvasSize.height > 0,
              frame.canvasSize.width <= PGSStreamEncoder.maxCanvasWidth,
              frame.canvasSize.height <= PGSStreamEncoder.maxCanvasHeight
        else {
            throw PGSEncoderError.canvasExceedsBluRayLimit(
                width: frame.canvasSize.width,
                height: frame.canvasSize.height
            )
        }
        let canvasW = UInt16(frame.canvasSize.width)
        let canvasH = UInt16(frame.canvasSize.height)

        if frame.isEmpty {
            return PGSRasterInputFrame.empty(
                startPts90k: startPts,
                endPts90k: endPts,
                canvasWidth: canvasW,
                canvasHeight: canvasH
            )
        }

        let px = Int(frame.placementRect.origin.x.rounded(.down))
        let py = Int(frame.placementRect.origin.y.rounded(.down))
        guard px >= 0, py >= 0,
              px + frame.width <= frame.canvasSize.width,
              py + frame.height <= frame.canvasSize.height,
              frame.width > 0, frame.height > 0
        else {
            throw PGSEncoderError.invalidFrameGeometry(
                reason: "Rasterized placement (\(px),\(py)) \(frame.width)×\(frame.height) outside canvas \(canvasW)×\(canvasH)."
            )
        }

        let regions: [(x: UInt16, y: UInt16, width: UInt16, height: UInt16)] = frame.activeRegions.compactMap { rect in
            let rx = max(0, Int(rect.origin.x.rounded(.down)))
            let ry = max(0, Int(rect.origin.y.rounded(.down)))
            let rw = min(frame.canvasSize.width - rx, Int(rect.size.width.rounded(.up)))
            let rh = min(frame.canvasSize.height - ry, Int(rect.size.height.rounded(.up)))
            guard rw > 0, rh > 0 else { return nil }
            return (x: UInt16(rx), y: UInt16(ry), width: UInt16(rw), height: UInt16(rh))
        }

        return PGSRasterInputFrame(
            startPts90k: startPts,
            endPts90k: endPts,
            canvasWidth: canvasW,
            canvasHeight: canvasH,
            placementX: UInt16(px),
            placementY: UInt16(py),
            width: UInt16(frame.width),
            height: UInt16(frame.height),
            activeRegions: regions,
            isEmpty: false,
            straightRGBA8: frame.rgbaData,
            bytesPerRow: frame.bytesPerRow,
            isForced: isForced
        )
    }

    /// Streams rasterized `.straightRGBA8` frames from `PsychoFrameTools.rasterizeASSBitmaps(_:)` through
    /// `PGSStreamEncoder` and atomically writes the finished Blu-ray `.sup` file (`0o644`).
    @concurrent
    static func encodeASSToSUP(
        script: String,
        outputURL: URL,
        protecting inputs: [URL] = [],
        options: PGSEncodeOptions = PGSEncodeOptions(),
        fontSources: [ASSFontSource] = [],
        allowSystemFontFallback: Bool = true,
        trackLabel: String? = nil,
        onProgress: (@Sendable (PGSRasterProgress) -> Void)? = nil
    ) async throws -> PGSEncodeResult {
        try Task.checkCancellation()

        try ExportFileSafety.validate([outputURL], protecting: inputs)
        let fm = FileManager.default
        let directory = outputURL.deletingLastPathComponent()
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: directory.path, isDirectory: &isDir), isDir.boolValue else {
            throw SubtitleExportError.destinationNotDirectory(directory.path)
        }
        guard fm.isWritableFile(atPath: directory.path) else {
            throw SubtitleExportError.destinationNotWritable(directory.path)
        }
        guard isRegularFile(outputURL, limit: Int.max, allowMissing: true) else {
            throw SubtitleExportError.writeFailed(
                fileName: outputURL.lastPathComponent,
                reason: "Choose a regular file or a new name."
            )
        }

        let useFrameAccurate = shouldUseFrameAccurateMode(for: script, mode: options.animationMode)
        let sampleTimes: ASSSampleTimes = if useFrameAccurate {
            .distinctRenderedSpans(
                frameRate: RationalTime(
                    value: options.frameRate.numerator,
                    timescale: options.frameRate.denominator
                )
            )
        } else {
            .distinctEventSpans
        }
        let estimatedTotal: Int? = useFrameAccurate
            ? nil
            : max(0, PGSScriptAnimationDetector.estimateDistinctEventSpanCount(script))

        let request = ASSBitmapRasterizationRequest(
            script: .string(script),
            canvasSize: VideoSize(width: options.resolution.width, height: options.resolution.height),
            fonts: fontSources,
            times: sampleTimes,
            cropToTightBounds: true,
            pixelFormat: .straightRGBA8,
            allowSystemFontFallback: allowSystemFontFallback,
            configuration: PsychoFramePlayerController.makeBatchInspectionConfiguration()
        )

        let frames = PsychoFrameTools.rasterizeASSBitmaps(request).map {
            try makeInputFrame(from: $0, isForced: options.isForced)
        }
        return try await writeFrames(frames, to: outputURL, protecting: inputs, frameRate: options.frameRate,
                                     useFrameAccurate: useFrameAccurate, estimatedTotal: estimatedTotal,
                                     trackLabel: trackLabel, onProgress: onProgress)
    }

    static func writeFrames<Frames: AsyncSequence>(
        _ frames: Frames, to outputURL: URL, protecting inputs: [URL] = [],
        frameRate: PGSFrameRate = .fps23_976, useFrameAccurate: Bool = false,
        estimatedTotal: Int? = nil, trackLabel: String? = nil,
        onProgress: (@Sendable (PGSRasterProgress) -> Void)? = nil
    ) async throws -> PGSEncodeResult where Frames.Element == PGSRasterInputFrame {
        let fm = FileManager.default
        let directory = outputURL.deletingLastPathComponent()
        try ExportFileSafety.validate([outputURL], protecting: inputs)
        let tempURL = directory.appending(
            path: ".\(outputURL.lastPathComponent).\(UUID().uuidString).sup.tmp",
            directoryHint: .notDirectory
        )
        var promoted = false
        defer {
            if !promoted {
                try? fm.removeItem(at: tempURL)
            }
        }

        guard fm.createFile(atPath: tempURL.path, contents: nil, attributes: [.posixPermissions: 0o644]) else {
            throw SubtitleExportError.destinationNotWritable(directory.path)
        }

        let fileHandle = try FileHandle(forWritingTo: tempURL)
        var handleClosed = false
        defer {
            if !handleClosed {
                try? fileHandle.close()
            }
        }

        var encoder = PGSStreamEncoder(frameRate: frameRate)
        var totalBytes = 0
        var processedSpans = 0

        onProgress?(PGSRasterProgress(
            trackLabel: trackLabel,
            rasterizedSpans: 0,
            estimatedTotalSpans: estimatedTotal
        ))

        for try await inputFrame in frames {
            try Task.checkCancellation()
            let chunk = try encoder.append(inputFrame)
            if !chunk.isEmpty {
                try fileHandle.write(contentsOf: chunk)
                totalBytes += chunk.count
            }
            processedSpans += 1
            onProgress?(PGSRasterProgress(
                trackLabel: trackLabel,
                rasterizedSpans: processedSpans,
                estimatedTotalSpans: estimatedTotal
            ))
        }

        try Task.checkCancellation()
        let trailing = try encoder.finish()
        if !trailing.isEmpty {
            try fileHandle.write(contentsOf: trailing)
            totalBytes += trailing.count
        }
        guard totalBytes > 0, try fileHandle.seekToEnd() == UInt64(totalBytes) else {
            throw PGSEncoderError.noVisibleSubtitles
        }
        try fileHandle.close()
        handleClosed = true

        try Task.checkCancellation()
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: tempURL.path)

        try ExportFileSafety.validate([outputURL], protecting: inputs)
        if fm.fileExists(atPath: outputURL.path) {
            _ = try fm.replaceItemAt(outputURL, withItemAt: tempURL)
        } else {
            try fm.moveItem(at: tempURL, to: outputURL)
        }
        promoted = true

        return PGSEncodeResult(
            outputURL: outputURL,
            displaySetCount: encoder.emittedDisplaySetCount,
            visibleFrameCount: encoder.emittedVisibleFrameCount,
            byteCount: totalBytes,
            usedFrameAccurateMode: useFrameAccurate
        )
    }

    private static func isRegularFile(_ url: URL, limit: Int, allowMissing: Bool = false) -> Bool {
        var info = stat()
        if lstat(url.path, &info) != 0 {
            return allowMissing && errno == ENOENT
        }
        let isReg = (info.st_mode & S_IFMT) == S_IFREG
        return isReg && info.st_nlink == 1 && info.st_size >= 0 && info.st_size <= Int64(limit)
    }
}
