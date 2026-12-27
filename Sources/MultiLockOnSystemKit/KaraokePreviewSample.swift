import CoreGraphics
import Foundation

// MARK: - 19g The line on the cards of the gallery

/// One second and a half of `Ka-ra-o-ke` with a preset and colors. The same sample is always the same script, so its pictures are
/// drawn once and kept under its name.
public struct KaraokePreviewSample: Hashable, Sendable {
    public static let durationMs = 1_500
    public static let frameCount = 12
    public static let frameMs = durationMs / frameCount
    /// In the middle of a beat, with the line fully there.
    public static let restFrame = 6
    /// Pixels of a picture.
    public static let tileWidth = 320
    public static let tileHeight = 90
    /// Of the video that the pictures are cut out of.
    public static let videoWidth = 1_280
    public static let videoHeight = 720
    /// Another number draws all pictures again, after a change of what an effect looks like.
    static let version = 24

    public let name: String
    public let fill: KaraokeTagStyle
    public let animation: KaraokeAnimation
    /// Only the colors count. All samples have the same letters.
    public let palette: KaraokeColorPalette

    /// - Parameter palette: Nil for the colors that the preset was saved with, or else those of the app, with shapes in their own.
    public init(_ preset: KaraokeAnimationPreset, fill: KaraokeTagStyle = .kf, palette: KaraokeColorPalette? = nil) {
        let palette = palette ?? preset.palette
        (name, self.fill) = (preset.name, preset.fill ?? fill)
        var colors = palette ?? KaraokeColorPalette(of: KaraokeStyle(), particles: preset.animation.particles, backdrop: preset.animation.backdrop)
        colors.name = ""
        (animation, self.palette) = (palette?.color(preset.animation) ?? preset.animation, colors)
    }

    /// Seconds. A picture shows the middle of its time.
    public static var frameTimes: [Double] { (0..<frameCount).map { (Double($0) + 0.5) * Double(frameMs) / 1_000 } }

    /// The part of the video on the picture, around the middle.
    public static var region: CGRect {
        CGRect(x: (videoWidth - tileWidth) / 2, y: (videoHeight - tileHeight) / 2, width: tileWidth, height: tileHeight)
    }

    public var script: String {
        // 21f: keep preview text at steady size 60 even for Rising Gauge and Line Scenes; wide scene art extends cleanly past preview edges.
        // 19h: the animation has its colors already. The shapes around a syllable and behind it can have different ones.
        let style = palette.color(KaraokeStyle(name: "Preview", fontSize: 60, isBold: true)).animated(animation)
        // The third syllable is in its middle when the picture at rest is taken.
        // 19r: it is held for an impact that waits for held ones.
        let lengths = animation.bounceImpact?.trigger == .heldSyllables ? [20, 20, 40, 20] : [25, 25, 25, 25]
        let karaoke = CueKaraoke(leadCs: 19, syllables: zip(["Ka-", "ra-", "o-", "ke"], lengths).map { .init(text: $0, durationCs: $1) }, tagStyle: fill, style: style)
        let cue = ExportableSubtitleCue(index: 1, startMs: 0, endMs: Self.durationMs, text: karaoke.text, karaoke: karaoke)
        let styles = CueKaraokeStyles([cue], playResX: Self.videoWidth, playResY: Self.videoHeight, marginLR: 0, marginV: 0)
        // 19i: a choreography gets the time around the syllables, so the sample is as long as the others.
        let isStaged = animation.choreography != nil, start = isStaged ? karaoke.leadCs : 0, end = isStaged ? karaoke.durationCs : Self.durationMs / 10
        var place = KaraokeLinePlace(gapBeforeMs: 2 * start * 10 + KaraokeLineChoreography.clearanceMs, gapAfterMs: 2 * (Self.durationMs - end * 10) + KaraokeLineChoreography.clearanceMs)
        // 19n: as if other lines were sung right before it and after it, and another text at the same time.
        if let transition = animation.choreography?.transition, transition.handoffMode != .none {
            let partner = transition.handoffMode == .sharedLetters ? "Ko-ko-ro-e" : ""
            (place.handoffBefore, place.handoffAfter) = (KaraokeLineHandoff(config: transition, gapMs: start * 10, partnerText: partner), KaraokeLineHandoff(config: transition, gapMs: 260, partnerText: partner))
        }
        place.pair = animation.choreography?.pairedFX.flatMap { $0.isEmpty ? nil : KaraokeTrackPair(config: $0, isSecond: false) }
        let events = styles.animatedEvents(
            karaoke, startCs: start, endCs: end, actor: "", isTop: false, isItalic: false, leadCs: karaoke.leadCs - start, isCentered: true, entry: .init(place: place), escape: { $0 }
        )
        return ([
            "[Script Info]", "ScriptType: v4.00+", "PlayResX: \(Self.videoWidth)", "PlayResY: \(Self.videoHeight)", "LayoutResX: \(Self.videoWidth)",
            "LayoutResY: \(Self.videoHeight)", "ScaledBorderAndShadow: yes", "WrapStyle: 2", "", "[V4+ Styles]",
            "Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding",
        ] + styles.lines + ["", "[Events]", "Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text"] + events)
            .joined(separator: "\n") + "\n"
    }

    /// `falling-sakura-1f2e3d4c5b6a7988`: the preset, and a number for everything that the pictures depend on.
    public var folderName: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let look = (try? encoder.encode(animation)).map { String(decoding: $0, as: UTF8.self) } ?? "", colors = (try? encoder.encode(palette)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        let hash = KaraokeDice.seed("\(Self.version)|\(fill.rawValue)|\(look)|\(colors)")
        let words = name.lowercased().split { !$0.isASCII || !($0.isLetter || $0.isNumber) }.joined(separator: "-").prefix(40)
        return (words.isEmpty ? "preset" : words) + "-" + String(format: "%016llx", hash)
    }
}
