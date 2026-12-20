import CoreGraphics
import Foundation

// MARK: - 12-20b-2 Pure-Swift BT.2390 HDR-Aware Color Sampling Support

/// Source-pixel averaging window for frame color sampling.
public enum SubtitleColorSampleRadius: Int, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case point1x1 = 1
    case average3x3 = 3
    case average5x5 = 5

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .point1x1: "1×1"
        case .average3x3: "3×3"
        case .average5x5: "5×5"
        }
    }
}

/// Processing stage at which sampled pixels are averaged.
public enum SubtitleColorSamplingSpace: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case renderedOutput
    case sourceEncoded

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .renderedOutput: "Rendered SDR"
        case .sourceEncoded: "Source Encoded"
        }
    }
}

/// Radiometric vs. nonlinear averaging domain.
public enum SubtitleColorAveragingMode: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case linearLight
    case encodedValues

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .linearLight: "Linear Light"
        case .encodedValues: "Encoded"
        }
    }
}

/// Semantic warning flags surfaced when a sampled frame pixel exceeds SDR sRGB gamut or peak range.
public enum SubtitleColorWarningBadge: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case clipped
    case outOfGamut

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .clipped: "Clipped"
        case .outOfGamut: "Out of Gamut"
        }
    }

    public var helpText: String {
        switch self {
        case .clipped:
            "Sampled luminance exceeded the reference SDR white ceiling and was tone-mapped/clamped into 8-bit sRGB."
        case .outOfGamut:
            "Sampled wide-gamut (e.g. BT.2020) color fell outside the sRGB primary triangle and was mapped to the nearest reference SDR hue."
        }
    }
}

/// Pure-Swift sampled frame color converted to BT.2390 SDR-reference `#RRGGBB` and ASS `&H00BBGGRR`.
public struct SampledSubtitleColor: Equatable, Hashable, Codable, Sendable {
    /// Uppercase `#RRGGBB` sRGB reference string.
    public var srgbHex: String
    /// Opaque ASS `[V4+ Styles]` color in `&H00BBGGRR` order.
    public var assHex: String
    /// Luminance of the source sample in cd/m² (nits), when available.
    public var luminanceNits: Double?
    /// True when any source or rendered component required clamping.
    public var isClipped: Bool
    /// True when the sampled color fell outside the sRGB primary triangle.
    public var isOutOfGamut: Bool
    /// True when the source video uses an HDR transfer function (PQ / HLG).
    public var isHDRSource: Bool
    /// Concise provenance readout, e.g. `"BT.2390 SDR ref · 412 nits"`.
    public var colorProvenanceSummary: String
    public var sampleRadius: SubtitleColorSampleRadius
    public var samplingSpace: SubtitleColorSamplingSpace
    public var averagingMode: SubtitleColorAveragingMode
    public var normalizedX: Double
    public var normalizedY: Double

    public init(
        srgbHex: String,
        assHex: String,
        luminanceNits: Double? = nil,
        isClipped: Bool = false,
        isOutOfGamut: Bool = false,
        isHDRSource: Bool = false,
        colorProvenanceSummary: String? = nil,
        sampleRadius: SubtitleColorSampleRadius = .average3x3,
        samplingSpace: SubtitleColorSamplingSpace = .renderedOutput,
        averagingMode: SubtitleColorAveragingMode = .linearLight,
        normalizedX: Double = 0.5,
        normalizedY: Double = 0.5
    ) {
        let parsed = CharacterDialogueStyleOverride.parseColor(srgbHex)
            ?? ASSColor(assHex: assHex)
            ?? .solidWhite
        let canonicalSRGB = HDRColorSamplingSupport.srgbHex(from: parsed)
        let canonicalASS = ASSColor(red: parsed.red, green: parsed.green, blue: parsed.blue, alpha: 0x00).assHex
        let safeNits: Double? = if let luminanceNits, luminanceNits.isFinite, luminanceNits >= 0 {
            luminanceNits
        } else {
            nil
        }

        self.srgbHex = canonicalSRGB
        self.assHex = canonicalASS
        self.luminanceNits = safeNits
        self.isClipped = isClipped
        self.isOutOfGamut = isOutOfGamut
        self.isHDRSource = isHDRSource
        self.colorProvenanceSummary = colorProvenanceSummary ?? HDRColorSamplingSupport.formatProvenanceSummary(
            isHDRSource: isHDRSource,
            luminanceNits: safeNits
        )
        self.sampleRadius = sampleRadius
        self.samplingSpace = samplingSpace
        self.averagingMode = averagingMode
        self.normalizedX = min(1.0, max(0.0, normalizedX.isFinite ? normalizedX : 0.5))
        self.normalizedY = min(1.0, max(0.0, normalizedY.isFinite ? normalizedY : 0.5))
    }

    /// Opaque `ASSColor` ready for `ASSStyleProfile` and `CharacterDialogueStyleOverride`.
    public var assColor: ASSColor {
        ASSColor(assHex: assHex) ?? .solidWhite
    }

    /// Inline override-tag notation (`&HBBGGRR&`) for `\c` and `\3c`.
    public var assOverrideTagHex: String {
        assColor.overrideTagHex
    }

    /// Semantic warning badges for clipped or wide-gamut colors.
    public var warningBadges: [SubtitleColorWarningBadge] {
        var badges: [SubtitleColorWarningBadge] = []
        if isClipped { badges.append(.clipped) }
        if isOutOfGamut { badges.append(.outOfGamut) }
        return badges
    }

    /// Human-readable luminance label (e.g. `"412 nits"`) when `luminanceNits` is available.
    public var formattedLuminanceNits: String? {
        guard let nits = luminanceNits, nits.isFinite, nits >= 0 else { return nil }
        if nits >= 10 {
            return "\(Int(nits.rounded())) nits"
        }
        return String(format: "%.1f nits", locale: Locale(identifier: "en_US_POSIX"), nits)
    }
}

/// Pure-Swift color formatting, coordinate mapping, and HDR provenance utilities for the eyedropper.
public enum HDRColorSamplingSupport: Sendable {

    /// Formats an `ASSColor`'s RGB channels as uppercase `#RRGGBB`.
    public static func srgbHex(from color: ASSColor) -> String {
        String(format: "#%02X%02X%02X", color.red, color.green, color.blue)
    }

    /// Converts `#RRGGBB` (or `RRGGBB`) to opaque ASS `&H00BBGGRR`.
    public static func assHex(fromSRGBHex raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.hasPrefix("&"),
              let color = CharacterDialogueStyleOverride.parseColor(trimmed)
        else { return nil }
        return ASSColor(red: color.red, green: color.green, blue: color.blue, alpha: 0x00).assHex
    }

    /// Converts `&HAABBGGRR` or `&HBBGGRR` (with optional trailing `&`) to uppercase `#RRGGBB`.
    public static func srgbHex(fromASSHex raw: String) -> String? {
        guard let color = ASSColor(assHex: raw) else { return nil }
        return srgbHex(from: color)
    }

    /// True when the reported transfer function denotes HDR (PQ / SMPTE ST 2084 or HLG / ARIB STD-B67).
    public static func isHDRTransferFunction(_ transferFunction: String?) -> Bool {
        guard let raw = transferFunction?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty
        else { return false }
        return raw.contains("2084")
            || raw.contains("pq")
            || raw.contains("arib-std-b67")
            || raw.contains("hlg")
    }

    /// Builds a concise, human-readable provenance summary such as `"BT.2390 SDR ref · 412 nits"`.
    public static func formatProvenanceSummary(
        isHDRSource: Bool,
        luminanceNits: Double? = nil,
        primaries: String? = nil,
        yCbCrMatrix: String? = nil
    ) -> String {
        var parts: [String] = [isHDRSource ? "BT.2390 SDR ref" : "SDR ref"]
        if let nits = luminanceNits, nits.isFinite, nits >= 0 {
            if nits >= 10 {
                parts.append("\(Int(nits.rounded())) nits")
            } else {
                parts.append(String(format: "%.1f nits", locale: Locale(identifier: "en_US_POSIX"), nits))
            }
        }
        if let primaries = primaries?.trimmingCharacters(in: .whitespacesAndNewlines),
           !primaries.isEmpty,
           primaries.lowercased() != "unknown",
           primaries.lowercased() != "unspecified"
        {
            parts.append(primaries.uppercased())
        } else if let matrix = yCbCrMatrix?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !matrix.isEmpty,
                  matrix.lowercased() != "unknown",
                  matrix.lowercased() != "unspecified"
        {
            parts.append(matrix.uppercased())
        }
        return parts.joined(separator: " · ")
    }

    /// Computes the aspect-fit display rect for a video of `videoSize` centered inside `containerSize`.
    public static func aspectFitVideoRect(containerSize: CGSize, videoSize: CGSize) -> CGRect {
        guard containerSize.width > 0, containerSize.height > 0,
              videoSize.width > 0, videoSize.height > 0,
              containerSize.width.isFinite, containerSize.height.isFinite,
              videoSize.width.isFinite, videoSize.height.isFinite
        else { return .zero }

        let aspect = videoSize.width / videoSize.height
        let fitWidth = min(containerSize.width, containerSize.height * aspect)
        let fitHeight = min(containerSize.height, containerSize.width / aspect)
        return CGRect(
            x: (containerSize.width - fitWidth) / 2.0,
            y: (containerSize.height - fitHeight) / 2.0,
            width: fitWidth,
            height: fitHeight
        )
    }

    /// Maps a SwiftUI view click point into normalized `[0.0, 1.0]` video frame coordinates (top-left origin)
    /// across letterboxed or pillarboxed player rects.
    ///
    /// Returns `nil` when `videoContentRect` is empty or `clampOutside == false` and the click falls inside
    /// the letterbox/pillarbox bars outside the rendered video image.
    public static func normalizedVideoPoint(
        fromViewPoint point: CGPoint,
        videoContentRect: CGRect,
        clampOutside: Bool = false
    ) -> CGPoint? {
        guard !videoContentRect.isEmpty,
              videoContentRect.width > 0,
              videoContentRect.height > 0,
              point.x.isFinite,
              point.y.isFinite
        else { return nil }

        let rawX = (point.x - videoContentRect.minX) / videoContentRect.width
        let rawY = (point.y - videoContentRect.minY) / videoContentRect.height
        if !clampOutside && (rawX < 0 || rawX > 1 || rawY < 0 || rawY > 1) {
            return nil
        }
        return CGPoint(
            x: min(1.0, max(0.0, rawX)),
            y: min(1.0, max(0.0, rawY))
        )
    }
}
