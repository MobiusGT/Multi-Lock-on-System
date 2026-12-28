import CoreGraphics
import Foundation

/// Constructs `ffmpeg` streaming pipelines for Stage 1 cue scanning and single-timestamp cropped
/// frame extraction, always applying solid-black `drawbox` Exclusion Masks BEFORE `crop`.
public enum FFmpegStage1Pipeline: Sendable {
    /// Exact output pixel dimensions (`width`, `height`) emitted by `ffmpeg` for a cropped zone
    /// after optional SAR normalization so raw RGBA pipe reads stay frame-aligned to the byte.
    public static func outputDimensions(
        for zone: NormalizedRect,
        codedWidth: Int,
        codedHeight: Int,
        sampleAspectRatio: String = "1:1"
    ) -> (width: Int, height: Int) {
        let cropPx = CropFilterBuilder.codedPixelRect(
            for: zone,
            codedWidth: codedWidth,
            codedHeight: codedHeight
        )
        if let sar = FFprobeParser.parseRatio(sampleAspectRatio), abs(sar - 1.0) > 0.01 {
            // Matches ffmpeg expression `trunc(iw*sar/2)*2`
            let scaledW = max(2, Int(floor((Double(cropPx.width) * sar) / 2.0)) * 2)
            return (scaledW, cropPx.height)
        }
        return (cropPx.width, cropPx.height)
    }

    /// Builds `ffmpeg` arguments to stream masked, cropped raw `rgba` frames at `sampleFPS` over
    /// `pipe:1` for constant-memory Stage 1 scanning.
    ///
    /// When `ranges` is non-empty (21s Windowed Scan), only frames inside those ascending millisecond
    /// ranges are cropped and emitted (`-fps_mode passthrough`), printing per-frame `pts` notes to `pipe:2`
    /// in the format parsed by `LumaFrameInfoParser`.
    public static func streamArguments(
        videoPath: String,
        zone: NormalizedRect,
        exclusionMasks: [NormalizedRect],
        codedWidth: Int,
        codedHeight: Int,
        sampleAspectRatio: String = "1:1",
        sampleFPS: Double = 4.0,
        ranges: [ClosedRange<Int>] = [],
        useVideoToolbox: Bool = true
    ) -> [String] {
        let clampedFPS = min(max(0.5, sampleFPS.isFinite ? sampleFPS : 4.0), 30.0)
        let fpsString = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), clampedFPS)

        let cropChain = CropFilterBuilder.filterGraph(
            zone: zone,
            exclusionMasks: exclusionMasks,
            codedWidth: codedWidth,
            codedHeight: codedHeight,
            sampleAspectRatio: sampleAspectRatio
        )

        if ranges.isEmpty {
            // Resample FPS before drawbox/crop so skipped frames incur zero filter cost, while
            // preserving exact full-frame drawbox coordinates BEFORE crop.
            let vf = "\(onScreenFrames(at: fpsString)),\(cropChain)"

            var args: [String] = [
                "-hide_banner",
                "-loglevel", "error",
            ]
            if useVideoToolbox {
                args.append(contentsOf: ["-hwaccel", "videotoolbox"])
            }
            args.append(contentsOf: [
                "-nostdin", "-protocol_whitelist", "file,pipe",
                "-i", videoPath,
                "-an", "-sn", "-dn",
                "-vf", vf,
                "-f", "rawvideo",
                "-pix_fmt", "rgba",
                "pipe:1",
            ])
            return args
        }

        func seconds(_ ms: Int) -> String {
            String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), Double(ms) / 1_000)
        }
        let selectExpr = anyOf(ranges.map { "between(t,\(seconds($0.lowerBound)),\(seconds($0.upperBound)))" })
        let trimPrefix = ranges.last.map { "trim=end=\(seconds($0.upperBound + 1))," } ?? ""
        let vf = "\(trimPrefix)\(onScreenFrames(at: fpsString)),select='\(selectExpr)',settb=1/1000000,"
            + "metadata=mode=add:key=mls.t:value=1,metadata=mode=print:key=mls.t:file=pipe\\\\:2:direct=1,"
            + cropChain

        var args: [String] = [
            "-hide_banner",
            "-loglevel", "quiet",
        ]
        if useVideoToolbox {
            args.append(contentsOf: ["-hwaccel", "videotoolbox"])
        }
        args.append(contentsOf: [
            "-nostdin", "-protocol_whitelist", "file,pipe",
            "-i", videoPath,
            "-an", "-sn", "-dn",
            "-vf", vf,
            "-fps_mode", "passthrough",
            "-f", "rawvideo",
            "-pix_fmt", "rgba",
            "pipe:1",
        ])
        return args
    }

    /// Samples the frame that is on screen at each multiple of `1 / fps`, counted from the start of the file.
    /// ffmpeg's default rounding would hand out a frame up to half a step later than its label.
    static func onScreenFrames(at fps: String) -> String {
        "fps=\(fps):round=up:start_time=0"
    }

    /// Size of the brightness frames from `lumaStreamArguments`. Wide crops shrink to 960 px, which keeps strokes intact.
    public static func lumaDimensions(
        for zone: NormalizedRect, codedWidth: Int, codedHeight: Int, sampleAspectRatio: String = "1:1"
    ) -> (width: Int, height: Int) {
        let size = outputDimensions(for: zone, codedWidth: codedWidth, codedHeight: codedHeight, sampleAspectRatio: sampleAspectRatio)
        guard size.width > 960 else { return size }
        return (960, max(2, Int((Double(size.height) * 960 / Double(size.width)).rounded())))
    }

    /// Rate for following cue times: the video's own rate within 10 to 60 frames per second.
    public static func timingFPS(for frameRate: Double) -> Double {
        min(60, max(10, FFmpegFrameCommand.sanitizedFPS(frameRate)))
    }

    /// Builds `ffmpeg` arguments that decode the whole video once, in order and without seeking, and stream every
    /// decoded frame of the masked crop as 8-bit brightness. No frame is dropped or repeated, so files with a
    /// variable frame rate keep their own times.
    ///
    /// For each frame, ffmpeg first prints its time and how much the full picture changed to standard error, in the
    /// form that `LumaFrameInfoParser` reads.
    ///
    /// `ranges` limits the output to those times in milliseconds. They must be in ascending order and apart. The video
    /// is still decoded from the start, so the times stay exact.
    public static func lumaStreamArguments(
        videoPath: String, zone: NormalizedRect, exclusionMasks: [NormalizedRect], codedWidth: Int, codedHeight: Int,
        sampleAspectRatio: String = "1:1", frameRate: Double, ranges: [ClosedRange<Int>] = [], useVideoToolbox: Bool = true
    ) -> [String] {
        let size = lumaDimensions(for: zone, codedWidth: codedWidth, codedHeight: codedHeight, sampleAspectRatio: sampleAspectRatio)
        let crop = CropFilterBuilder.filterGraph(
            zone: zone, exclusionMasks: exclusionMasks, codedWidth: codedWidth, codedHeight: codedHeight,
            sampleAspectRatio: sampleAspectRatio
        )
        func seconds(_ ms: Int) -> String { String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), Double(ms) / 1_000) }
        // Asking for `scene` also makes the filter measure every frame it sees, including those it does not pass on.
        var conditions = ["gte(scene,0)"]
        if !ranges.isEmpty {
            conditions.append(anyOf(ranges.map { "between(t,\(seconds($0.lowerBound)),\(seconds($0.upperBound)))" }))
        }
        if frameRate > timingFPS(for: frameRate) + 0.5 {
            // Above 60 frames per second, more frames only cost time.
            conditions.append("(isnan(prev_selected_t)+gte(t-prev_selected_t,0.0155))")
        }
        return ["-hide_banner", "-loglevel", "quiet"] + (useVideoToolbox ? ["-hwaccel", "videotoolbox"] : []) + [
            "-nostdin", "-protocol_whitelist", "file,pipe", "-i", videoPath, "-an", "-sn", "-dn",
            "-vf", (ranges.last.map { "trim=end=\(seconds($0.upperBound + 1))," } ?? "")
                + "select='\(conditions.joined(separator: "*"))',settb=1/1000000,"
                + "metadata=mode=print:key=lavfi.scene_score:file=pipe\\\\:2:direct=1,"
                + "\(crop),scale=\(size.width):\(size.height):flags=area,format=gray",
            "-fps_mode", "passthrough", "-f", "rawvideo", "-pix_fmt", "gray", "pipe:1",
        ]
    }

    /// An ffmpeg expression that is true when any of `terms` is. ffmpeg rejects a flat sum of more than 100 terms.
    public static func anyOf(_ terms: [String]) -> String {
        var groups = terms
        repeat {
            groups = stride(from: 0, to: groups.count, by: 16).map { "(" + groups[$0..<min($0 + 16, groups.count)].joined(separator: "+") + ")" }
        } while groups.count > 1
        return groups.first ?? "0"
    }

    /// Builds `ffmpeg` fast-seek arguments (`-ss` before `-i`) to extract a single masked, cropped
    /// raw `rgba` frame at `timestampSeconds` (used by S-015 boundary search, temporal median, and
    /// Auto-Expand Crop re-extraction).
    public static func singleCroppedFrameArguments(
        videoPath: String,
        atSeconds seconds: Double,
        zone: NormalizedRect,
        exclusionMasks: [NormalizedRect],
        codedWidth: Int,
        codedHeight: Int,
        sampleAspectRatio: String = "1:1",
        useVideoToolbox: Bool = true
    ) -> [String] {
        let cropChain = CropFilterBuilder.filterGraph(
            zone: zone,
            exclusionMasks: exclusionMasks,
            codedWidth: codedWidth,
            codedHeight: codedHeight,
            sampleAspectRatio: sampleAspectRatio
        )

        var args: [String] = [
            "-hide_banner",
            "-loglevel", "error",
        ]
        if useVideoToolbox {
            args.append(contentsOf: ["-hwaccel", "videotoolbox"])
        }
        args.append(contentsOf: [
            "-ss", FFmpegFrameCommand.formattedSeekSeconds(seconds),
            "-nostdin", "-protocol_whitelist", "file,pipe",
            "-i", videoPath,
            "-frames:v", "1",
            "-an", "-sn", "-dn",
            "-vf", cropChain,
            "-f", "rawvideo",
            "-pix_fmt", "rgba",
            "pipe:1",
        ])
        return args
    }

    /// Builds `ffmpeg` fast-seek arguments to stream up to `maxFrames` masked, cropped raw `rgba`
    /// frames over `[startSeconds, startSeconds + durationSeconds]` in a single process invocation
    /// (used for fast boundary bracket decoding and multi-frame temporal median compositing).
    public static func croppedFrameRangeArguments(
        videoPath: String,
        startSeconds: Double,
        durationSeconds: Double,
        sampleFPS: Double? = nil,
        maxFrames: Int,
        zone: NormalizedRect,
        exclusionMasks: [NormalizedRect],
        codedWidth: Int,
        codedHeight: Int,
        sampleAspectRatio: String = "1:1",
        useVideoToolbox: Bool = true
    ) -> [String] {
        let cropChain = CropFilterBuilder.filterGraph(
            zone: zone,
            exclusionMasks: exclusionMasks,
            codedWidth: codedWidth,
            codedHeight: codedHeight,
            sampleAspectRatio: sampleAspectRatio
        )
        let vf: String
        if let sampleFPS, sampleFPS > 0 {
            let fpsStr = String(format: "%.4f", min(max(0.25, sampleFPS), 60.0))
            vf = "\(onScreenFrames(at: fpsStr)),\(cropChain)"
        } else {
            vf = cropChain
        }

        var args: [String] = [
            "-hide_banner",
            "-loglevel", "error",
        ]
        if useVideoToolbox {
            args.append(contentsOf: ["-hwaccel", "videotoolbox"])
        }
        args.append(contentsOf: [
            "-ss", FFmpegFrameCommand.formattedSeekSeconds(max(0, startSeconds)),
            "-nostdin", "-protocol_whitelist", "file,pipe",
            "-i", videoPath,
            "-t", String(format: "%.3f", max(0.05, durationSeconds)),
            "-frames:v", "\(max(1, maxFrames))",
            "-an", "-sn", "-dn",
            "-vf", vf,
            "-f", "rawvideo",
            "-pix_fmt", "rgba",
            "pipe:1",
        ])
        return args
    }

    private static let sharedSRGBColorSpace: CGColorSpace =
        CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    // MARK: - 21r Cue-Bracket Ranges, Dual-Zone Single Decode & Batched Crop Extraction

    /// Layout of two zones vertically stacked into one FFmpeg stream (`Bottom` on rows `0..<bottomHeight`,
    /// `Top` on rows `bottomHeight..<(bottomHeight + topHeight)`, right-padded to `stackWidth` when widths differ).
    public struct DualZoneStackLayout: Equatable, Sendable {
        public let bottomWidth: Int
        public let bottomHeight: Int
        public let topWidth: Int
        public let topHeight: Int

        public var stackWidth: Int { max(bottomWidth, topWidth) }
        public var stackHeight: Int { bottomHeight + topHeight }
        public var rgbaBytesPerFrame: Int { stackWidth * stackHeight * 4 }
        public var lumaBytesPerFrame: Int { stackWidth * stackHeight }

        public init(bottomWidth: Int, bottomHeight: Int, topWidth: Int, topHeight: Int) {
            self.bottomWidth = max(2, bottomWidth)
            self.bottomHeight = max(2, bottomHeight)
            self.topWidth = max(2, topWidth)
            self.topHeight = max(2, topHeight)
        }

        /// Splits one stacked raw `rgba` frame into exact Bottom and Top RGBA buffers matching individual crops.
        public func sliceRGBA(_ stacked: Data) -> (bottom: Data, top: Data) {
            let sw = stackWidth
            let bottomRowBytes = bottomWidth * 4
            let topRowBytes = topWidth * 4
            let stackRowBytes = sw * 4
            guard stacked.count >= stackRowBytes * stackHeight else {
                return (Data(), Data())
            }

            let bottomData: Data
            if bottomWidth == sw {
                let end = stacked.startIndex + bottomHeight * stackRowBytes
                bottomData = Data(stacked[stacked.startIndex..<end])
            } else {
                var out = Data(count: bottomHeight * bottomRowBytes)
                stacked.withUnsafeBytes { srcRaw in
                    out.withUnsafeMutableBytes { dstRaw in
                        guard let src = srcRaw.baseAddress, let dst = dstRaw.baseAddress else { return }
                        for row in 0..<bottomHeight {
                            memcpy(dst.advanced(by: row * bottomRowBytes), src.advanced(by: row * stackRowBytes), bottomRowBytes)
                        }
                    }
                }
                bottomData = out
            }

            let topStartOffset = bottomHeight * stackRowBytes
            let topData: Data
            if topWidth == sw {
                let start = stacked.startIndex + topStartOffset
                let end = start + topHeight * stackRowBytes
                topData = Data(stacked[start..<end])
            } else {
                var out = Data(count: topHeight * topRowBytes)
                stacked.withUnsafeBytes { srcRaw in
                    out.withUnsafeMutableBytes { dstRaw in
                        guard let src = srcRaw.baseAddress, let dst = dstRaw.baseAddress else { return }
                        for row in 0..<topHeight {
                            memcpy(
                                dst.advanced(by: row * topRowBytes),
                                src.advanced(by: topStartOffset + row * stackRowBytes),
                                topRowBytes
                            )
                        }
                    }
                }
                topData = out
            }

            return (bottomData, topData)
        }

        /// Splits one stacked raw 8-bit `gray` luma frame into exact Bottom and Top luma arrays.
        public func sliceLuma(_ stacked: [UInt8]) -> (bottom: [UInt8], top: [UInt8]) {
            let sw = stackWidth
            guard stacked.count >= sw * stackHeight else { return ([], []) }

            let bottom: [UInt8]
            if bottomWidth == sw {
                bottom = Array(stacked[0..<(bottomHeight * sw)])
            } else {
                var out = [UInt8](repeating: 0, count: bottomHeight * bottomWidth)
                stacked.withUnsafeBufferPointer { src in
                    out.withUnsafeMutableBufferPointer { dst in
                        guard let sBase = src.baseAddress, let dBase = dst.baseAddress else { return }
                        for row in 0..<bottomHeight {
                            memcpy(dBase.advanced(by: row * bottomWidth), sBase.advanced(by: row * sw), bottomWidth)
                        }
                    }
                }
                bottom = out
            }

            let topOffset = bottomHeight * sw
            let top: [UInt8]
            if topWidth == sw {
                top = Array(stacked[topOffset..<(topOffset + topHeight * sw)])
            } else {
                var out = [UInt8](repeating: 0, count: topHeight * topWidth)
                stacked.withUnsafeBufferPointer { src in
                    out.withUnsafeMutableBufferPointer { dst in
                        guard let sBase = src.baseAddress, let dBase = dst.baseAddress else { return }
                        for row in 0..<topHeight {
                            memcpy(dBase.advanced(by: row * topWidth), sBase.advanced(by: topOffset + row * sw), topWidth)
                        }
                    }
                }
                top = out
            }

            return (bottom, top)
        }
    }

    /// Computes merged ascending millisecond bracket ranges covering every cue's `SubtitleTimingRefiner`
    /// search window (`±3.5 s` padding covering `reachMs`, fade lookahead, and shot-cut tolerance) so
    /// `Stage1TimingPass` only streams luma frames around real cues instead of the entire episode.
    public static func cueTimingBracketRanges(
        for cues: [ClusteredCue],
        leadPadMs: Int = 3_500,
        trailPadMs: Int = 3_500,
        mergeGapMs: Int = 500,
        maxDurationMs: Int? = nil
    ) -> [ClosedRange<Int>] {
        guard !cues.isEmpty else { return [] }
        let safeLead = max(0, leadPadMs)
        let safeTrail = max(0, trailPadMs)
        let raw: [ClosedRange<Int>] = cues.map { cue in
            let firstSample = cue.sampleTimestampsMs.min() ?? cue.startMs
            let lastSample = cue.sampleTimestampsMs.max() ?? cue.endMs
            let low = max(0, min(cue.startBracketLowMs, min(cue.startMs, firstSample)) - safeLead)
            let rawHigh = max(cue.endBracketHighMs, max(cue.endMs, lastSample)) + safeTrail
            let high = maxDurationMs.map { max(low + 1, min(rawHigh, $0)) } ?? max(low + 1, rawHigh)
            return low...high
        }
        return mergeTimeRanges(raw, mergeGapMs: mergeGapMs)
    }

    /// Sorts and merges overlapping or closely adjacent closed millisecond ranges.
    public static func mergeTimeRanges(
        _ ranges: [ClosedRange<Int>],
        mergeGapMs: Int = 500
    ) -> [ClosedRange<Int>] {
        guard !ranges.isEmpty else { return [] }
        let gap = max(0, mergeGapMs)
        return ranges.sorted { $0.lowerBound < $1.lowerBound }.reduce(into: [ClosedRange<Int>]()) { merged, next in
            if let last = merged.last, next.lowerBound <= last.upperBound + gap {
                merged[merged.count - 1] = last.lowerBound...max(last.upperBound, next.upperBound)
            } else {
                merged.append(next)
            }
        }
    }

    /// Intersects `primary` ranges against a sorted/merged `windowRanges` mask so windowed Stage 1
    /// timing passes skip stretches outside the attached foreign dialogue brackets.
    public static func intersectTimeRanges(
        _ primary: [ClosedRange<Int>],
        with windowRanges: [ClosedRange<Int>]
    ) -> [ClosedRange<Int>] {
        guard !primary.isEmpty, !windowRanges.isEmpty else { return primary }
        let mergedWindows = mergeTimeRanges(windowRanges, mergeGapMs: 0)
        var intersected: [ClosedRange<Int>] = []
        for range in primary {
            for win in mergedWindows {
                if win.lowerBound > range.upperBound { break }
                if win.upperBound < range.lowerBound { continue }
                let low = max(range.lowerBound, win.lowerBound)
                let high = min(range.upperBound, win.upperBound)
                if high > low {
                    intersected.append(low...high)
                }
            }
        }
        return mergeTimeRanges(intersected, mergeGapMs: 0)
    }

    /// Builds single-decode `ffmpeg` arguments that crop BOTH Bottom and Top zones (after shared full-frame
    /// `drawbox` Exclusion Masks) and emit them stacked into one raw `rgba` stream over `pipe:1`.
    public static func dualZoneStreamArguments(
        videoPath: String,
        bottomZone: NormalizedRect,
        topZone: NormalizedRect,
        exclusionMasks: [NormalizedRect],
        codedWidth: Int,
        codedHeight: Int,
        sampleAspectRatio: String = "1:1",
        sampleFPS: Double = 4.0,
        ranges: [ClosedRange<Int>] = [],
        useVideoToolbox: Bool = true
    ) -> (arguments: [String], layout: DualZoneStackLayout) {
        let clampedFPS = min(max(0.5, sampleFPS.isFinite ? sampleFPS : 4.0), 30.0)
        let fpsString = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), clampedFPS)
        let bDims = outputDimensions(
            for: bottomZone, codedWidth: codedWidth, codedHeight: codedHeight, sampleAspectRatio: sampleAspectRatio
        )
        let tDims = outputDimensions(
            for: topZone, codedWidth: codedWidth, codedHeight: codedHeight, sampleAspectRatio: sampleAspectRatio
        )
        let layout = DualZoneStackLayout(
            bottomWidth: bDims.width, bottomHeight: bDims.height, topWidth: tDims.width, topHeight: tDims.height
        )

        var sharedPrefix: [String] = []
        if !ranges.isEmpty {
            func seconds(_ ms: Int) -> String {
                String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), Double(ms) / 1_000)
            }
            if let last = ranges.last {
                sharedPrefix.append("trim=end=\(seconds(last.upperBound + 1))")
            }
            sharedPrefix.append(onScreenFrames(at: fpsString))
            let selectExpr = anyOf(ranges.map { "between(t,\(seconds($0.lowerBound)),\(seconds($0.upperBound)))" })
            sharedPrefix.append("select='\(selectExpr)'")
            sharedPrefix.append("settb=1/1000000")
            sharedPrefix.append("metadata=mode=add:key=mls.t:value=1")
            sharedPrefix.append("metadata=mode=print:key=mls.t:file=pipe\\\\:2:direct=1")
        } else {
            sharedPrefix.append(onScreenFrames(at: fpsString))
        }
        for mask in exclusionMasks {
            sharedPrefix.append(CropFilterBuilder.drawboxFilter(for: mask, codedWidth: codedWidth, codedHeight: codedHeight))
        }
        sharedPrefix.append("split=2[mls_b][mls_t]")

        let sarNorm: [String] = {
            if let sar = FFprobeParser.parseRatio(sampleAspectRatio), abs(sar - 1.0) > 0.01 {
                return ["scale=trunc(iw*sar/2)*2:ih", "setsar=1"]
            }
            return []
        }()

        var bottomBranch = [CropFilterBuilder.cropFilter(for: bottomZone, codedWidth: codedWidth, codedHeight: codedHeight)] + sarNorm
        if bDims.width < layout.stackWidth {
            bottomBranch.append("pad=\(layout.stackWidth):ih:0:0:black")
        }
        var topBranch = [CropFilterBuilder.cropFilter(for: topZone, codedWidth: codedWidth, codedHeight: codedHeight)] + sarNorm
        if tDims.width < layout.stackWidth {
            topBranch.append("pad=\(layout.stackWidth):ih:0:0:black")
        }

        let filterComplex = [
            "[0:v]\(sharedPrefix.joined(separator: ","))",
            "[mls_b]\(bottomBranch.joined(separator: ","))[b]",
            "[mls_t]\(topBranch.joined(separator: ","))[t]",
            "[b][t]vstack=inputs=2[vout]",
        ].joined(separator: ";")

        var args: [String] = ["-hide_banner", "-loglevel", ranges.isEmpty ? "error" : "quiet"]
        if useVideoToolbox {
            args.append(contentsOf: ["-hwaccel", "videotoolbox"])
        }
        args.append(contentsOf: [
            "-nostdin", "-protocol_whitelist", "file,pipe",
            "-i", videoPath,
            "-an", "-sn", "-dn",
            "-filter_complex", filterComplex,
            "-map", "[vout]",
        ])
        if !ranges.isEmpty {
            args.append(contentsOf: ["-fps_mode", "passthrough"])
        }
        args.append(contentsOf: [
            "-f", "rawvideo",
            "-pix_fmt", "rgba",
            "pipe:1",
        ])
        return (args, layout)
    }

    /// Builds single-decode `ffmpeg` arguments that decode the episode once for BOTH Bottom and Top timing
    /// passes over merged cue-bracket `ranges`, emitting stacked 8-bit `gray` luma over `pipe:1` and full-frame
    /// scene-score metadata over `pipe:2`.
    public static func dualZoneLumaStreamArguments(
        videoPath: String,
        bottomZone: NormalizedRect,
        topZone: NormalizedRect,
        exclusionMasks: [NormalizedRect],
        codedWidth: Int,
        codedHeight: Int,
        sampleAspectRatio: String = "1:1",
        frameRate: Double,
        ranges: [ClosedRange<Int>] = [],
        useVideoToolbox: Bool = true
    ) -> (arguments: [String], layout: DualZoneStackLayout) {
        let bSize = lumaDimensions(
            for: bottomZone, codedWidth: codedWidth, codedHeight: codedHeight, sampleAspectRatio: sampleAspectRatio
        )
        let tSize = lumaDimensions(
            for: topZone, codedWidth: codedWidth, codedHeight: codedHeight, sampleAspectRatio: sampleAspectRatio
        )
        let layout = DualZoneStackLayout(
            bottomWidth: bSize.width, bottomHeight: bSize.height, topWidth: tSize.width, topHeight: tSize.height
        )

        func seconds(_ ms: Int) -> String {
            String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), Double(ms) / 1_000)
        }
        var conditions = ["gte(scene,0)"]
        if !ranges.isEmpty {
            conditions.append(anyOf(ranges.map { "between(t,\(seconds($0.lowerBound)),\(seconds($0.upperBound)))" }))
        }
        if frameRate > timingFPS(for: frameRate) + 0.5 {
            conditions.append("(isnan(prev_selected_t)+gte(t-prev_selected_t,0.0155))")
        }

        var sharedPrefix: [String] = []
        if let lastRange = ranges.last {
            sharedPrefix.append("trim=end=\(seconds(lastRange.upperBound + 1))")
        }
        sharedPrefix.append("select='\(conditions.joined(separator: "*"))'")
        sharedPrefix.append("settb=1/1000000")
        sharedPrefix.append("metadata=mode=print:key=lavfi.scene_score:file=pipe\\\\:2:direct=1")
        for mask in exclusionMasks {
            sharedPrefix.append(CropFilterBuilder.drawboxFilter(for: mask, codedWidth: codedWidth, codedHeight: codedHeight))
        }
        sharedPrefix.append("split=2[mls_b][mls_t]")

        let sarNorm: [String] = {
            if let sar = FFprobeParser.parseRatio(sampleAspectRatio), abs(sar - 1.0) > 0.01 {
                return ["scale=trunc(iw*sar/2)*2:ih", "setsar=1"]
            }
            return []
        }()

        var bottomBranch = [CropFilterBuilder.cropFilter(for: bottomZone, codedWidth: codedWidth, codedHeight: codedHeight)]
            + sarNorm
            + ["scale=\(bSize.width):\(bSize.height):flags=area"]
        if bSize.width < layout.stackWidth {
            bottomBranch.append("pad=\(layout.stackWidth):ih:0:0:black")
        }

        var topBranch = [CropFilterBuilder.cropFilter(for: topZone, codedWidth: codedWidth, codedHeight: codedHeight)]
            + sarNorm
            + ["scale=\(tSize.width):\(tSize.height):flags=area"]
        if tSize.width < layout.stackWidth {
            topBranch.append("pad=\(layout.stackWidth):ih:0:0:black")
        }

        let filterComplex = [
            "[0:v]\(sharedPrefix.joined(separator: ","))",
            "[mls_b]\(bottomBranch.joined(separator: ","))[b]",
            "[mls_t]\(topBranch.joined(separator: ","))[t]",
            "[b][t]vstack=inputs=2,format=gray[vout]",
        ].joined(separator: ";")

        let args = ["-hide_banner", "-loglevel", "quiet"]
            + (useVideoToolbox ? ["-hwaccel", "videotoolbox"] : [])
            + [
                "-nostdin", "-protocol_whitelist", "file,pipe", "-i", videoPath, "-an", "-sn", "-dn",
                "-filter_complex", filterComplex,
                "-map", "[vout]",
                "-fps_mode", "passthrough", "-f", "rawvideo", "-pix_fmt", "gray", "pipe:1",
            ]
        return (args, layout)
    }

    /// One cue extraction job inside a batched `compositeCrop` FFmpeg invocation.
    public struct BatchedCropExtractionSpec: Equatable, Sendable {
        public let cueIndex: Int
        public let startSeconds: Double
        public let durationSeconds: Double
        public let sampleFPS: Double?
        public let maxFrames: Int
        public let outputPath: String

        public init(
            cueIndex: Int,
            startSeconds: Double,
            durationSeconds: Double,
            sampleFPS: Double?,
            maxFrames: Int,
            outputPath: String
        ) {
            self.cueIndex = cueIndex
            self.startSeconds = max(0, startSeconds)
            self.durationSeconds = max(0.05, durationSeconds)
            self.sampleFPS = sampleFPS
            self.maxFrames = max(1, maxFrames)
            self.outputPath = outputPath
        }
    }

    /// Builds a single `ffmpeg` command that extracts 1–5 masked, cropped raw `rgba` frames for a batch of
    /// cues sharing one `zone`, using single `-ss` before each `-i` and writing each cue's frames to its
    /// own raw output file so per-cue frame counts can never drift or shift neighboring cues.
    public static func batchedCroppedFrameArguments(
        videoPath: String,
        specs: [BatchedCropExtractionSpec],
        zone: NormalizedRect,
        exclusionMasks: [NormalizedRect],
        codedWidth: Int,
        codedHeight: Int,
        sampleAspectRatio: String = "1:1",
        useVideoToolbox: Bool = true
    ) -> [String] {
        guard !specs.isEmpty else { return [] }
        let locale = Locale(identifier: "en_US_POSIX")
        let cropChain = CropFilterBuilder.filterGraph(
            zone: zone,
            exclusionMasks: exclusionMasks,
            codedWidth: codedWidth,
            codedHeight: codedHeight,
            sampleAspectRatio: sampleAspectRatio
        )

        var args: [String] = [
            "-hide_banner",
            "-loglevel", "error",
            "-nostdin",
            "-protocol_whitelist", "file,pipe",
            "-progress", "pipe:1",
        ]

        var filterParts: [String] = []
        filterParts.reserveCapacity(specs.count)

        for (i, spec) in specs.enumerated() {
            if useVideoToolbox {
                args.append(contentsOf: ["-hwaccel", "videotoolbox"])
            }
            args.append(contentsOf: [
                "-ss", FFmpegFrameCommand.formattedSeekSeconds(spec.startSeconds),
                "-i", videoPath,
            ])

            if let fps = spec.sampleFPS, fps > 0, spec.maxFrames > 1 {
                let fpsStr = String(format: "%.4f", locale: locale, min(max(0.25, fps), 60.0))
                filterParts.append("[\(i):v]\(onScreenFrames(at: fpsStr)),\(cropChain)[c\(i)]")
            } else {
                filterParts.append("[\(i):v]\(cropChain)[c\(i)]")
            }
        }

        args.append(contentsOf: ["-filter_complex", filterParts.joined(separator: ";")])

        for (i, spec) in specs.enumerated() {
            args.append(contentsOf: ["-map", "[c\(i)]", "-an", "-sn", "-dn"])
            if spec.maxFrames > 1 {
                args.append(contentsOf: ["-t", String(format: "%.3f", locale: locale, spec.durationSeconds)])
            }
            args.append(contentsOf: [
                "-frames:v", "\(spec.maxFrames)",
                "-f", "rawvideo",
                "-pix_fmt", "rgba",
                "-y", spec.outputPath,
            ])
        }

        return args
    }

    /// Constructs a full-color sRGB `CGImage` directly from a tightly packed `rgba` buffer
    /// (`width * height * 4` bytes).
    public static func makeCGImage(fromRGBA data: Data, width: Int, height: Int) -> CGImage? {
        let expectedBytes = width * height * 4
        guard width > 0, height > 0, data.count >= expectedBytes else { return nil }
        let slice = data.count == expectedBytes ? data : data.prefix(expectedBytes)
        guard let provider = CGDataProvider(data: slice as CFData) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: sharedSRGBColorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }
}
