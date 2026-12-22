import Foundation

/// Script filter applied during the fast full-episode Typeset & Missing-Text Sweep so raw in-world
/// Japanese signs can be ignored cleanly when extracting English burned-in subtitles.
public enum TypesetScriptFilter: String, CaseIterable, Identifiable, Codable, Sendable {
    case latinOnly = "latin_only"
    case anyScript = "any_script"
    case cjkOnly = "cjk_only"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .latinOnly: "Latin / English Only"
        case .anyScript: "All Scripts"
        case .cjkOnly: "CJK / Kana Only"
        }
    }
}

/// Evaluates whether a Vision OCR hit from the full-frame Typeset Sweep passes the configured script filter.
public enum TypesetSweepFilter: Sendable {
    public static func passesScriptFilter(_ text: String, filter: TypesetScriptFilter) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        var latinLetters = 0
        var cjkScalars = 0
        var digits = 0

        for scalar in trimmed.unicodeScalars {
            let v = scalar.value
            if (v >= 0x0041 && v <= 0x005A)
                || (v >= 0x0061 && v <= 0x007A)
                || (v >= 0x00C0 && v <= 0x024F)
            {
                latinLetters += 1
            } else if (v >= 0x3040 && v <= 0x30FF) // Hiragana & Katakana
                || (v >= 0x4E00 && v <= 0x9FFF)    // CJK Unified Ideographs
                || (v >= 0x3400 && v <= 0x4DBF)    // CJK Extension A
                || (v >= 0xAC00 && v <= 0xD7AF)    // Hangul Syllables
            {
                cjkScalars += 1
            } else if v >= 0x0030 && v <= 0x0039 {
                digits += 1
            }
        }

        switch filter {
        case .latinOnly:
            // Require at least 2 Latin letters so pure-CJK in-world signs and stray punctuation are ignored.
            return latinLetters >= 2
        case .cjkOnly:
            return cjkScalars >= 1
        case .anyScript:
            return (latinLetters + cjkScalars + digits) >= 2
        }
    }
}

/// One spatial text observation detected during the sparse full-frame Typeset Sweep.
public struct TypesetBoxObservation: Equatable, Sendable {
    public var timestampMs: Int
    public var text: String
    public var confidence: Double
    /// Top-left normalized full-frame screen bounds (`0.0...1.0`).
    public var boundingBox: NormalizedRect

    public init(
        timestampMs: Int,
        text: String,
        confidence: Double = 1.0,
        boundingBox: NormalizedRect
    ) {
        self.timestampMs = timestampMs
        self.text = text
        self.confidence = confidence
        self.boundingBox = boundingBox.clamped(minimum: 0.01)
    }
}

/// Compares signs found by `DynamicSignTracker` with each other and with dialogue.
public enum TypesetSweepClusterer: Sendable {
    public static func intersectionOverUnion(_ lhs: NormalizedRect, _ rhs: NormalizedRect) -> Double {
        let interLeft = max(lhs.x, rhs.x)
        let interTop = max(lhs.y, rhs.y)
        let interRight = min(lhs.maxX, rhs.maxX)
        let interBottom = min(lhs.maxY, rhs.maxY)
        let interW = max(0.0, interRight - interLeft)
        let interH = max(0.0, interBottom - interTop)
        let interArea = interW * interH
        guard interArea > 0 else { return 0 }
        let unionArea = (lhs.width * lhs.height) + (rhs.width * rhs.height) - interArea
        return unionArea > 0 ? (interArea / unionArea) : 0
    }

    /// Drops signs that repeat a Bottom or Top cue on screen at the same time, such as the upper line of a tall
    /// subtitle whose crop grew past the Bottom Zone. The same words elsewhere on the picture are a real sign.
    public static func deduplicate(
        candidates: [DynamicSign],
        against existingCues: [CachedStage1Cue]
    ) -> [DynamicSign] {
        candidates.filter { sign in
            !existingCues.contains { cue in
                guard sign.startMs <= cue.endMs + 250, sign.endMs + 250 >= cue.startMs, let area = cue.effectiveCropRect
                else { return false }
                if DynamicSignTracker.share(of: sign.bounds, inside: area) >= 0.3 { return true }
                let gap = max(sign.bounds.y, area.y) - min(sign.bounds.maxY, area.maxY)
                let text = sign.text.trimmingCharacters(in: .whitespacesAndNewlines)
                return gap < sign.bounds.height && !text.isEmpty
                    && (cue.rawText.localizedCaseInsensitiveContains(text) || CueClusterer.textSimilarity(text, cue.rawText) >= 0.55)
            }
        }
    }
}

/// Builds fast sparse 720p full-frame `ffmpeg` pipelines that black out all red Exclusion Masks via `drawbox`
/// before streaming raw RGBA into Apple Vision. The Crop Zones stay visible, because a line that is only half
/// covered reads as nonsense. `DynamicSignTracker` leaves out whatever lies in them.
public enum TypesetSweepFFmpeg: Sendable {
    public static func outputDimensions(
        codedWidth: Int,
        codedHeight: Int,
        sampleAspectRatio: String = "1:1",
        maxHeight: Int = 720
    ) -> (width: Int, height: Int) {
        let sar = FFprobeParser.parseRatio(sampleAspectRatio) ?? 1.0
        let displayW = max(2.0, Double(max(2, codedWidth)) * (abs(sar - 1.0) > 0.01 ? sar : 1.0))
        let displayH = max(2.0, Double(max(2, codedHeight)))

        let scale = displayH > Double(maxHeight) ? (Double(maxHeight) / displayH) : 1.0
        let outW = max(2, Int(floor((displayW * scale) / 2.0)) * 2)
        let outH = max(2, Int(floor((displayH * scale) / 2.0)) * 2)
        return (outW, outH)
    }

    public static func streamArguments(
        videoPath: String,
        exclusionMasks: [NormalizedRect],
        codedWidth: Int,
        codedHeight: Int,
        sampleAspectRatio: String = "1:1",
        sweepFPS: Double = 1.0,
        maxHeight: Int = 720,
        useVideoToolbox: Bool = true
    ) -> [String] {
        let clampedFPS = min(max(0.25, sweepFPS.isFinite ? sweepFPS : 1.0), 4.0)
        let fpsStr = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), clampedFPS)
        let outDims = outputDimensions(
            codedWidth: codedWidth,
            codedHeight: codedHeight,
            sampleAspectRatio: sampleAspectRatio,
            maxHeight: maxHeight
        )

        var filters: [String] = [FFmpegStage1Pipeline.onScreenFrames(at: fpsStr)]
        for zone in exclusionMasks {
            let px = CropFilterBuilder.codedPixelRect(
                for: zone,
                codedWidth: codedWidth,
                codedHeight: codedHeight
            )
            filters.append("drawbox=x=\(px.x):y=\(px.y):w=\(px.width):h=\(px.height):color=black@1.0:t=fill")
        }
        filters.append("scale=\(outDims.width):\(outDims.height)")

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
            "-vf", filters.joined(separator: ","),
            "-f", "rawvideo",
            "-pix_fmt", "rgba",
            "pipe:1",
        ])
        return args
    }
}
