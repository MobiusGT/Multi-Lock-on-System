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
    public static func streamArguments(
        videoPath: String,
        zone: NormalizedRect,
        exclusionMasks: [NormalizedRect],
        codedWidth: Int,
        codedHeight: Int,
        sampleAspectRatio: String = "1:1",
        sampleFPS: Double = 4.0,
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
    /// frame of the masked crop as 8-bit brightness. Frame `n` belongs to `n / fps` seconds.
    ///
    /// `frames` limits the output to those frame numbers. They must be in ascending order and apart. The video is
    /// still decoded from the start, so the numbers stay exact.
    public static func lumaStreamArguments(
        videoPath: String, zone: NormalizedRect, exclusionMasks: [NormalizedRect], codedWidth: Int, codedHeight: Int,
        sampleAspectRatio: String = "1:1", fps: Double, frames: [ClosedRange<Int>] = [], useVideoToolbox: Bool = true
    ) -> [String] {
        let size = lumaDimensions(for: zone, codedWidth: codedWidth, codedHeight: codedHeight, sampleAspectRatio: sampleAspectRatio)
        let rate = String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), fps)
        let crop = CropFilterBuilder.filterGraph(
            zone: zone, exclusionMasks: exclusionMasks, codedWidth: codedWidth, codedHeight: codedHeight,
            sampleAspectRatio: sampleAspectRatio
        )
        // New timestamps close the gaps, or ffmpeg would fill them with repeated frames.
        let selection = frames.isEmpty ? "" : "select='"
            + frames.map { "between(n,\($0.lowerBound),\($0.upperBound))" }.joined(separator: "+")
            + "',setpts=N/(\(rate)*TB),"
        return ["-hide_banner", "-loglevel", "error"] + (useVideoToolbox ? ["-hwaccel", "videotoolbox"] : []) + [
            "-nostdin", "-protocol_whitelist", "file,pipe", "-i", videoPath, "-an", "-sn", "-dn",
            "-vf", "fps=\(rate):round=near:start_time=0,\(selection)\(crop),scale=\(size.width):\(size.height):flags=area,format=gray",
            "-f", "rawvideo", "-pix_fmt", "gray", "pipe:1",
        ]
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
