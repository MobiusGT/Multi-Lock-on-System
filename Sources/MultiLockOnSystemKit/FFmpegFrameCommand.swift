import Foundation

/// Decode path used by on-demand `ffmpeg` frame extraction.
public enum FrameDecodeMode: String, CaseIterable, Codable, Sendable {
    case videoToolbox
    case software

    public var title: String {
        switch self {
        case .videoToolbox: "VideoToolbox"
        case .software: "Software"
        }
    }
}

/// Builds fast-seek `ffmpeg` single-frame JPEG extraction arguments and computes exact
/// frame-index / timestamp conversions from probed video FPS.
public enum FFmpegFrameCommand: Sendable {
    public static let defaultFallbackFPS: Double = 24.0

    /// Returns a sanitized positive FPS value.
    public static func sanitizedFPS(_ fps: Double) -> Double {
        guard fps.isFinite, fps > 0.1, fps <= 240.0 else {
            return defaultFallbackFPS
        }
        return fps
    }

    /// Exact duration of a single frame in seconds for the given probed FPS.
    public static func frameDuration(fps: Double) -> Double {
        1.0 / sanitizedFPS(fps)
    }

    /// Zero-based frame index corresponding to `seconds` at the given probed FPS.
    public static func frameIndex(atSeconds seconds: Double, fps: Double) -> Int {
        let clamped = max(0, seconds.isFinite ? seconds : 0)
        return Int((clamped * sanitizedFPS(fps)).rounded())
    }

    /// Timestamp in seconds corresponding to a zero-based frame index, clamped to `[0, duration]`.
    public static func timestamp(forFrameIndex index: Int, fps: Double, duration: Double) -> Double {
        let safeFPS = sanitizedFPS(fps)
        let raw = Double(max(0, index)) / safeFPS
        return clampTimestamp(raw, duration: duration)
    }

    /// Steps forward or backward by `deltaFrames` using integer frame-index math so repeated
    /// `+1f` / `-1f` steps never accumulate floating-point drift.
    public static func stepFrame(
        from seconds: Double,
        deltaFrames: Int,
        fps: Double,
        duration: Double
    ) -> Double {
        let currentIndex = frameIndex(atSeconds: seconds, fps: fps)
        let nextIndex = max(0, currentIndex + deltaFrames)
        let candidate = Double(nextIndex) / sanitizedFPS(fps)
        return clampTimestamp(candidate, duration: duration)
    }

    /// Steps forward or backward by `deltaSeconds`, clamped to `[0, duration]`.
    public static func stepSeconds(
        from seconds: Double,
        deltaSeconds: Double,
        duration: Double
    ) -> Double {
        let base = seconds.isFinite ? seconds : 0
        return clampTimestamp(base + deltaSeconds, duration: duration)
    }

    /// Clamps `seconds` safely into `[0, max(0, duration)]`.
    public static func clampTimestamp(_ seconds: Double, duration: Double) -> Double {
        let safeSeconds = seconds.isFinite ? seconds : 0
        let safeDuration = (duration.isFinite && duration > 0) ? duration : 0
        if safeDuration > 0 {
            return min(max(0, safeSeconds), safeDuration)
        }
        return max(0, safeSeconds)
    }

    /// Formats a timestamp as strict `HH:MM:SS.mmm` using integer millisecond rollover.
    public static func formatTimecode(_ seconds: Double) -> String {
        let clamped = max(0, seconds.isFinite ? seconds : 0)
        let totalMs = Int((clamped * 1000.0).rounded())
        let hours = totalMs / 3_600_000
        let minutes = (totalMs % 3_600_000) / 60_000
        let secs = (totalMs % 60_000) / 1_000
        let ms = totalMs % 1_000
        return String(format: "%02d:%02d:%02d.%03d", hours, minutes, secs, ms)
    }

    /// Formats a seek offset in POSIX seconds for `ffmpeg -ss`.
    public static func formattedSeekSeconds(_ seconds: Double) -> String {
        let clamped = max(0, seconds.isFinite ? seconds : 0)
        return String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), clamped)
    }

    /// Builds single-frame JPEG pipe arguments with `-ss` placed strictly BEFORE `-i`
    /// for instant keyframe seek, VideoToolbox hardware acceleration when requested,
    /// DAR-preserving scaling, and `yuvj420p` normalization for 10-bit HEVC / AV1 sources.
    public static func arguments(
        forVideoPath path: String,
        atSeconds seconds: Double,
        decodeMode: FrameDecodeMode = .videoToolbox,
        maxDimension: Int? = 1280,
        jpegQuality: Int = 3
    ) -> [String] {
        var args: [String] = [
            "-hide_banner",
            "-loglevel", "error",
        ]

        if decodeMode == .videoToolbox {
            args.append(contentsOf: ["-hwaccel", "videotoolbox"])
        }

        // Fast input seek MUST precede `-i`.
        args.append(contentsOf: [
            "-ss", formattedSeekSeconds(seconds),
            "-nostdin", "-protocol_whitelist", "file,pipe",
            "-i", path,
            "-frames:v", "1",
            "-an",
            "-sn",
            "-dn",
        ])

        var filters: [String] = []
        if let maxDimension, maxDimension > 0 {
            let clampedMax = max(64, maxDimension)
            // Normalize anamorphic SAR into square-pixel Display Aspect Ratio, then cap size.
            filters.append("scale=trunc(iw*sar/2)*2:ih")
            filters.append("scale='min(\(clampedMax),iw)':'min(\(clampedMax),ih)':force_original_aspect_ratio=decrease")
        }
        filters.append("format=yuvj420p")
        args.append(contentsOf: ["-vf", filters.joined(separator: ",")])

        let clampedQuality = min(max(jpegQuality, 2), 31)
        args.append(contentsOf: [
            "-f", "image2pipe",
            "-vcodec", "mjpeg",
            "-q:v", "\(clampedQuality)",
            "pipe:1",
        ])

        return args
    }
}
