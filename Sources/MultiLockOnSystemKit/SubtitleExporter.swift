import Foundation

/// Value-type cue payload consumed by `SRTExporter`, `ASSExporter`, and `SubtitleExporter`.
public struct ExportableSubtitleCue: Equatable, Sendable {
    public var index: Int
    public var startMs: Int
    public var endMs: Int
    public var zone: ZoneKind
    public var text: String
    public var isItalic: Bool
    public var isDualSpeaker: Bool
    public var secondaryText: String
    public var isNoise: Bool
    public var isTypeset: Bool
    public var typesetCategory: String
    public var textColorHex: String
    public var typesetBounds: NormalizedRect?
    public var speakerLabel: String
    public var hasLowTextConfidence: Bool
    public var lowTextConfidenceReason: String?
    public var hasLowTimingConfidence: Bool
    public var timingWarningReason: String?
    public var userModifiedText: Bool
    public var userModifiedTiming: Bool
    public var userApprovedText: Bool
    public var userApprovedTiming: Bool
    public var romajiComment: String?

    /// The ASS Actor column shares storage with the existing diarization label.
    public var speakerName: String? {
        get { speakerLabel.isEmpty ? nil : speakerLabel }
        set { speakerLabel = newValue ?? "" }
    }

    public init(
        index: Int,
        startMs: Int,
        endMs: Int,
        zone: ZoneKind = .bottom,
        text: String,
        isItalic: Bool = false,
        isDualSpeaker: Bool = false,
        secondaryText: String = "",
        isNoise: Bool = false,
        isTypeset: Bool = false,
        typesetCategory: String = "",
        textColorHex: String = "",
        typesetBounds: NormalizedRect? = nil,
        speakerLabel: String = "",
        hasLowTextConfidence: Bool = false,
        lowTextConfidenceReason: String? = nil,
        hasLowTimingConfidence: Bool = false,
        timingWarningReason: String? = nil,
        userModifiedText: Bool = false,
        userModifiedTiming: Bool = false,
        userApprovedText: Bool = false,
        userApprovedTiming: Bool = false,
        romajiComment: String? = nil,
        speakerName: String? = nil
    ) {
        self.index = index
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.zone = zone
        self.text = text
        self.isItalic = isItalic
        self.isDualSpeaker = isDualSpeaker
        self.secondaryText = secondaryText
        self.isNoise = isNoise
        self.isTypeset = isTypeset
        self.typesetCategory = typesetCategory
        self.textColorHex = textColorHex
        self.typesetBounds = typesetBounds
        self.speakerLabel = speakerName ?? speakerLabel
        self.hasLowTextConfidence = hasLowTextConfidence
        self.lowTextConfidenceReason = lowTextConfidenceReason
        self.hasLowTimingConfidence = hasLowTimingConfidence
        self.timingWarningReason = timingWarningReason
        self.userModifiedText = userModifiedText
        self.userModifiedTiming = userModifiedTiming
        self.userApprovedText = userApprovedText
        self.userApprovedTiming = userApprovedTiming
        self.romajiComment = romajiComment
    }
}

/// Customizable ASS v4+ styling & global timing offset options saved on `ShowPreset`
/// and overrideable in `ExportSheetView`.
public struct ASSStyleOptions: Equatable, Codable, Sendable {
    public var assFontName: String
    public var assFontSize: Int
    public var assOutlineWidth: Double
    public var assShadowDepth: Double
    public var assMarginV: Int
    public var globalTimingOffsetMs: Int

    public static let `default` = ASSStyleOptions()

    public init(
        assFontName: String = "Arial",
        assFontSize: Int = 48,
        assOutlineWidth: Double = 2.0,
        assShadowDepth: Double = 1.0,
        assMarginV: Int = 36,
        globalTimingOffsetMs: Int = 0
    ) {
        self.assFontName = assFontName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Arial" : assFontName
        self.assFontSize = min(max(12, assFontSize), 144)
        self.assOutlineWidth = min(max(0.0, assOutlineWidth), 12.0)
        self.assShadowDepth = min(max(0.0, assShadowDepth), 12.0)
        self.assMarginV = min(max(0, assMarginV), 300)
        self.globalTimingOffsetMs = globalTimingOffsetMs
    }
}

/// Configuration for writing `.srt`, styled `.ass`, and optional `<stem>_release_notes.md`.
public struct SubtitleExportOptions: Equatable, Sendable {
    public var exportSRT: Bool
    public var exportASS: Bool
    public var exportReleaseNotes: Bool
    public var videoWidth: Int
    public var videoHeight: Int
    public var title: String
    public var presetName: String
    public var sourceLanguage: String
    public var assStyle: ASSStyleOptions
    /// 12-14a per-show `Default`/`Top`/`Secondary`/`Typeset` typography. `nil` keeps the built-in styles
    /// derived from `assStyle` byte for byte; `assStyle.globalTimingOffsetMs` applies either way.
    public var assStyleProfile: ShowPresetASSStyleProfile?
    public var assStyleMerge: ASSMergeInput?
    /// Additional shifted non-dialogue `.ass` bundles (e.g. Show Preset OP/ED templates) to merge into `.ass` export.
    public var extraASSBundles: [ASSNonDialogueBundle]
    public var cleanup: SubtitleCleanupOptions
    public var isAIDraft: Bool
    /// 12-15a Markdown appended to `<stem>_release_notes.md` (Theater QC notes). Empty adds nothing.
    public var releaseNotesAppendix = ""

    public init(
        exportSRT: Bool = true,
        exportASS: Bool = true,
        exportReleaseNotes: Bool = false,
        videoWidth: Int = 1920,
        videoHeight: Int = 1080,
        title: String = "Untitled",
        presetName: String = "",
        sourceLanguage: String = "jpn",
        assStyle: ASSStyleOptions = .default,
        assStyleProfile: ShowPresetASSStyleProfile? = nil,
        assStyleMerge: ASSMergeInput? = nil,
        extraASSBundles: [ASSNonDialogueBundle] = [],
        isAIDraft: Bool = false,
        cleanup: SubtitleCleanupOptions = .init()
    ) {
        self.exportSRT = exportSRT
        self.exportASS = exportASS
        self.exportReleaseNotes = exportReleaseNotes
        self.videoWidth = max(320, videoWidth)
        self.videoHeight = max(240, videoHeight)
        self.title = title
        self.presetName = presetName
        self.sourceLanguage = sourceLanguage
        self.assStyle = assStyle
        self.assStyleProfile = assStyleProfile
        self.assStyleMerge = assStyleMerge
        self.extraASSBundles = extraASSBundles
        self.cleanup = cleanup
        self.isAIDraft = isAIDraft
    }
}

/// Result summary returned after exporting subtitle artifacts to disk.
public struct SubtitleExportResult: Equatable, Sendable {
    public var srtURL: URL?
    public var assURL: URL?
    public var releaseNotesURL: URL?
    public var exportedCueCount: Int
    public var skippedNoiseCount: Int

    public var exportedFiles: [URL] {
        [srtURL, assURL, releaseNotesURL].compactMap { $0 }
    }

    public init(
        srtURL: URL? = nil,
        assURL: URL? = nil,
        releaseNotesURL: URL? = nil,
        exportedCueCount: Int,
        skippedNoiseCount: Int
    ) {
        self.srtURL = srtURL
        self.assURL = assURL
        self.releaseNotesURL = releaseNotesURL
        self.exportedCueCount = exportedCueCount
        self.skippedNoiseCount = skippedNoiseCount
    }
}

/// Actionable export errors surfaced directly in the Export sheet.
public enum SubtitleExportError: Error, LocalizedError, Equatable, Sendable {
    case noFormatsSelected
    case noExportableCues
    case destinationNotDirectory(String)
    case destinationNotWritable(String)
    case writeFailed(fileName: String, reason: String)

    public var errorDescription: String? {
        switch self {
        case .noFormatsSelected:
            "Select at least one output format (.srt, .ass, or Release Notes) before exporting."
        case .noExportableCues:
            "There are no non-noise subtitle cues with text to export."
        case .destinationNotDirectory(let path):
            "The export destination '\(path)' is not an accessible folder. Choose a valid folder and try again."
        case .destinationNotWritable(let path):
            "Cannot write subtitle files to '\(path)' because the folder is read-only or unavailable. Choose another folder to export."
        case .writeFailed(let fileName, let reason):
            "Failed to write '\(fileName)': \(reason)"
        }
    }
}

// MARK: - SubRip (.srt) Exporter

/// Emits clean, UTF-8 SubRip (`.srt`) files with sequential indices, `HH:MM:SS,mmm` timestamps,
/// `<i>...</i>` italics, dual-speaker lines, and automatic exclusion of `isNoise` cues.
public enum SRTExporter: Sendable {
    public static func formatTimestamp(_ ms: Int) -> String {
        let clamped = max(0, SubtitleTime.clamp(ms))
        let hours = clamped / 3_600_000
        let minutes = (clamped % 3_600_000) / 60_000
        let seconds = (clamped % 60_000) / 1_000
        let millis = clamped % 1_000
        return String(format: "%02ld:%02ld:%02ld,%03ld", hours, minutes, seconds, millis)
    }

    public static func render(_ cues: [ExportableSubtitleCue], timingOffsetMs: Int = 0) -> String {
        let valid = filterAndSort(cues)
        var blocks: [String] = []
        blocks.reserveCapacity(valid.count)

        for (offset, cue) in valid.enumerated() {
            let number = offset + 1
            let shiftedStart = min(SubtitleTime.limit - 1, max(0, SubtitleTime.clamp(cue.startMs) + SubtitleTime.clamp(timingOffsetMs)))
            let shiftedEnd = max(shiftedStart + 1, SubtitleTime.clamp(cue.endMs) + SubtitleTime.clamp(timingOffsetMs))
            let start = formatTimestamp(shiftedStart)
            let end = formatTimestamp(shiftedEnd)

            var body = normalizeLineEndings(cue.text)
            let secondary = normalizeLineEndings(cue.secondaryText)
            if cue.isDualSpeaker,
               !secondary.isEmpty,
               !body.localizedCaseInsensitiveContains(secondary)
            {
                body += "\n\(secondary)"
            }

            if cue.isItalic {
                body = "<i>\(body)</i>"
            }

            blocks.append("\(number)\n\(start) --> \(end)\n\(body)")
        }

        guard !blocks.isEmpty else { return "" }
        return blocks.joined(separator: "\n\n") + "\n"
    }
}

// MARK: - Advanced SubStation Alpha (.ass) Exporter

/// Emits valid Aegisub-compatible ASS v4+ scripts (`[Script Info]`, `[V4+ Styles]`, `[Events]`)
/// with `Default`, `Top` (`\an8`), `Typeset` (category `Name`, BGR `\c&HBBGGRR&`, `\pos(x,y)`),
/// `Secondary` simultaneous speaker styling, `{\i1}` italics, and `isNoise` exclusion.
public enum ASSExporter: Sendable {
    public static let styleFormatLine = "Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding"
    public static let eventFormatLine = "Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text"

    public static func formatTimestamp(_ ms: Int) -> String {
        let clamped = max(0, SubtitleTime.clamp(ms))
        // Round to nearest centisecond cleanly so 996ms becomes +1s.00 instead of .100.
        let totalCentiseconds = (clamped + 5) / 10
        let hours = totalCentiseconds / 360_000
        let minutes = (totalCentiseconds % 360_000) / 6_000
        let seconds = (totalCentiseconds % 6_000) / 100
        let centiseconds = totalCentiseconds % 100
        return String(format: "%ld:%02ld:%02ld.%02ld", hours, minutes, seconds, centiseconds)
    }

    /// Converts an `#RRGGBB` (or `RRGGBB`) hex string into ASS BGR override color notation (`&HBBGGRR&`).
    public static func assColorCode(fromHex hex: String) -> String? {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard cleaned.count == 6,
              cleaned.allSatisfy({ $0.isHexDigit })
        else {
            return nil
        }
        let upper = cleaned.uppercased()
        let rr = upper.prefix(2)
        let gg = upper.dropFirst(2).prefix(2)
        let bb = upper.suffix(2)
        return "&H\(bb)\(gg)\(rr)&"
    }

    public static func render(
        _ cues: [ExportableSubtitleCue],
        options: SubtitleExportOptions = SubtitleExportOptions()
    ) -> String {
        let playResX = max(320, options.videoWidth)
        let playResY = max(240, options.videoHeight)
        let scale = Double(playResY) / 1080.0
        let styleCfg = options.assStyle
        let safeFontName = sanitizeHeaderField(styleCfg.assFontName).replacingOccurrences(of: ",", with: " ")

        let defaultFontSize = max(14, Int((Double(styleCfg.assFontSize) * scale).rounded()))
        let topFontSize = max(13, Int((Double(styleCfg.assFontSize) * 0.90 * scale).rounded()))
        let typesetFontSize = max(13, Int((Double(styleCfg.assFontSize) * 0.86 * scale).rounded()))
        let outline = String(format: "%.1f", max(0.0, styleCfg.assOutlineWidth * scale))
        let shadow = String(format: "%.1f", max(0.0, styleCfg.assShadowDepth * scale))
        let marginLR = max(16, Int((64.0 * scale).rounded()))
        let marginV = max(0, Int((Double(styleCfg.assMarginV) * scale).rounded()))
        let secondaryMarginV = max(marginV + defaultFontSize + 10, Int((Double(styleCfg.assMarginV + styleCfg.assFontSize + 16) * scale).rounded()))

        let safeTitle = sanitizeHeaderField(options.title.isEmpty ? "Untitled" : options.title)

        // `LayoutResX/Y` always mirror `PlayResX/Y` so libass 0.17+ scales the master and every merged
        // `assStyleMerge` / `extraASSBundles` package (which leave `[Script Info]` untouched) identically.
        var lines: [String] = [
            "[Script Info]",
            "; Script generated by Multi Lock-on System",
        ]
        if options.isAIDraft {
            lines.append("; DRAFT: AI-generated starting point — review and edit before sharing")
        }
        lines += [
            "Title: \(safeTitle)",
            "ScriptType: v4.00+",
            "WrapStyle: 0",
            "ScaledBorderAndShadow: yes",
            "YCbCr Matrix: TV.709",
            "PlayResX: \(playResX)",
            "PlayResY: \(playResY)",
            "LayoutResX: \(playResX)",
            "LayoutResY: \(playResY)",
            "",
            "[V4+ Styles]",
            styleFormatLine,
        ]
        let profile = options.assStyleProfile
        if let profile {
            lines += profile.styleLines(playResY: playResY)
        } else {
            lines += [
                "Style: Default,\(safeFontName),\(defaultFontSize),&H00FFFFFF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,\(outline),\(shadow),2,\(marginLR),\(marginLR),\(marginV),1",
                "Style: Top,\(safeFontName),\(topFontSize),&H00FFFFFF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,\(outline),\(shadow),8,\(marginLR),\(marginLR),\(marginV),1",
                "Style: Typeset,\(safeFontName),\(typesetFontSize),&H00FFFFFF,&H000000FF,&H00000000,&H64000000,-1,0,0,0,100,100,0,0,1,\(outline),0,5,\(marginLR),\(marginLR),\(marginV),1",
                "Style: Secondary,\(safeFontName),\(defaultFontSize),&H00E8F4FF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,\(outline),\(shadow),2,\(marginLR),\(marginLR),\(secondaryMarginV),1",
            ]
        }
        lines += ["", "[Events]", eventFormatLine]
        // A profile's default `\blur` leads each generated override block, so explicit cue tags still win.
        func blurTags(_ role: ASSStyleRole) -> [String] {
            profile?.blurTag(for: role, playResY: playResY).map { [$0] } ?? []
        }

        let timingOffset = styleCfg.globalTimingOffsetMs
        let valid = filterAndSort(cues)
        for cue in valid {
            let shiftedStart = min(SubtitleTime.limit - 10, max(0, SubtitleTime.clamp(cue.startMs) + SubtitleTime.clamp(timingOffset)))
            let shiftedEnd = max(shiftedStart + 10, SubtitleTime.clamp(cue.endMs) + SubtitleTime.clamp(timingOffset))
            let start = formatTimestamp(shiftedStart)
            let end = formatTimestamp(shiftedEnd)

            let style = cue.isTypeset ? "Typeset" : (cue.zone == .top ? "Top" : "Default")
            let actorName = sanitizeEventName(cue.speakerLabel)
            let comment = "Comment: 0,\(start),\(end),\(style),"
            if cue.hasLowTextConfidence && !(cue.userModifiedText || cue.userApprovedText) {
                let reason = escapeASSText(cue.lowTextConfidenceReason ?? "")
                lines.append("\(comment)\(actorName),0,0,0,[CHECK],\(reason.isEmpty ? "Low text confidence." : reason)")
            }
            if cue.hasLowTimingConfidence && !(cue.userModifiedTiming || cue.userApprovedTiming) {
                let reason = escapeASSText(cue.timingWarningReason ?? "")
                lines.append("\(comment)\(actorName),0,0,0,[TIMING],\(reason.isEmpty ? "Low timing confidence." : reason)")
            }
            if let romaji = cue.romajiComment.map(escapeASSText), !romaji.isEmpty {
                lines.append("\(comment)Romaji,0,0,0,,\(romaji)")
            }

            if cue.isTypeset {
                let categoryName = sanitizeEventName(
                    cue.typesetCategory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? "sign"
                        : cue.typesetCategory
                )
                var tags = blurTags(.typeset)
                if let bounds = cue.typesetBounds {
                    let clamped = bounds.clamped()
                    let centerX = Int(((clamped.x + clamped.width / 2.0) * Double(playResX)).rounded())
                    let centerY = Int(((clamped.y + clamped.height / 2.0) * Double(playResY)).rounded())
                    tags.append("\\an5")
                    tags.append("\\pos(\(centerX),\(centerY))")
                } else if cue.zone == .top {
                    tags.append("\\an8")
                }
                if let assColor = assColorCode(fromHex: cue.textColorHex) {
                    tags.append("\\c\(assColor)")
                }
                if cue.isItalic {
                    tags.append("\\i1")
                }
                let prefix = tags.isEmpty ? "" : "{\(tags.joined())}"
                let text = escapeASSText(cue.text)
                // S-038: signs are not spoken, so the speaker label never overwrites the Typeset category in Name.
                lines.append("Dialogue: 1,\(start),\(end),Typeset,\(categoryName),0,0,0,,\(prefix)\(text)")
                continue
            }

            var tags = blurTags(cue.zone == .top ? .top : .default)
            if cue.zone == .top {
                tags.append("\\an8")
            }
            if cue.isItalic {
                tags.append("\\i1")
            }
            let prefix = tags.isEmpty ? "" : "{\(tags.joined())}"

            if cue.isDualSpeaker {
                let (primaryLine, secondaryLine) = splitDualSpeakerLines(
                    primaryText: cue.text,
                    secondaryText: cue.secondaryText
                )
                lines.append("Dialogue: 0,\(start),\(end),\(style),\(actorName),0,0,0,,\(prefix)\(escapeASSText(primaryLine))")
                if let secondaryLine, !secondaryLine.isEmpty {
                    let secondaryTags = blurTags(.secondary) + (cue.isItalic ? ["\\i1"] : [])
                    let secondaryPrefix = secondaryTags.isEmpty ? "" : "{\(secondaryTags.joined())}"
                    lines.append("Dialogue: 1,\(start),\(end),Secondary,Speaker2,0,0,0,,\(secondaryPrefix)\(escapeASSText(secondaryLine))")
                }
            } else {
                lines.append("Dialogue: 0,\(start),\(end),\(style),\(actorName),0,0,0,,\(prefix)\(escapeASSText(cue.text))")
            }
        }

        var rendered = lines.joined(separator: "\n") + "\n"
        if let mergeInput = options.assStyleMerge, !mergeInput.package.isEmpty {
            rendered = ASSStyleMerger.merge(
                renderedMasterASS: rendered,
                input: mergeInput,
                globalTimingOffsetMs: timingOffset
            )
        }
        for bundle in options.extraASSBundles where !bundle.isEmpty {
            rendered = ASSStyleMerger.merge(
                renderedMasterASS: rendered,
                input: ASSMergeInput(package: bundle, trackOffsetMs: 0, fpsScaleFactor: 1.0),
                globalTimingOffsetMs: timingOffset
            )
        }
        return rendered
    }

    static func splitDualSpeakerLines(
        primaryText: String,
        secondaryText: String
    ) -> (String, String?) {
        let normalizedPrimary = normalizeLineEndings(primaryText)
        let normalizedSecondary = normalizeLineEndings(secondaryText)

        if !normalizedSecondary.isEmpty,
           !normalizedPrimary.localizedCaseInsensitiveContains(normalizedSecondary)
        {
            return (normalizedPrimary, normalizedSecondary)
        }

        let splitLines = normalizedPrimary
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if splitLines.count >= 2 {
            let first = splitLines[0]
            let rest = splitLines.dropFirst().joined(separator: "\n")
            return (first, rest)
        }

        return (normalizedPrimary, normalizedSecondary.isEmpty ? nil : normalizedSecondary)
    }

    private static func escapeASSText(_ text: String) -> String {
        normalizeLineEndings(text)
            .replacingOccurrences(of: "{", with: "\\{")
            .replacingOccurrences(of: "}", with: "\\}")
            .replacingOccurrences(of: "\n", with: "\\N")
    }

    private static func sanitizeHeaderField(_ text: String) -> String {
        text.components(separatedBy: CharacterSet.controlCharacters.union(.newlines))
            .joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    private static func sanitizeEventName(_ text: String) -> String {
        sanitizeHeaderField(text)
            .replacingOccurrences(of: ",", with: "_")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Unified File Exporter

public enum SubtitleExportFormat: String, CaseIterable, Sendable {
    case ass, srt, combined, mkv

    public var isStandalone: Bool { self == .ass || self == .srt }
}

/// Coordinates atomic UTF-8 export of `.srt`, styled `.ass`, and optional `<stem>_release_notes.md`,
/// with explicit read-only destination validation and actionable errors.
public enum SubtitleExporter: Sendable {
    public static func baseFilenameStem(forVideoPath videoPath: String, fallbackTitle: String) -> String {
        let rawStem = videoPath.isEmpty ? "" : URL(fileURLWithPath: videoPath).deletingPathExtension().lastPathComponent
        return safeStem(rawStem.isEmpty ? fallbackTitle : rawStem)
    }

    static func safeStem(_ stem: String) -> String {
        let safeStem = stem
            .replacingOccurrences(of: "\0", with: "_")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return safeStem.isEmpty ? "subtitles" : safeStem
    }

    public static func preparedCues(_ cues: [ExportableSubtitleCue], cleanup: SubtitleCleanupOptions) -> [ExportableSubtitleCue] {
        SubtitleCleanupEngine.clean(filterAndSort(cues), options: cleanup)
    }

    /// Write exactly one English sidecar without release notes or remuxing.
    public static func exportStandalone(
        cues: [ExportableSubtitleCue],
        stem: String,
        to directory: URL,
        format: SubtitleExportFormat = .ass,
        options: SubtitleExportOptions = SubtitleExportOptions()
    ) throws -> SubtitleExportResult {
        guard format.isStandalone else { throw SubtitleExportError.noFormatsSelected }
        return try export(cues: cues, stem: stem, to: directory, options: options, format: format)
    }

    public static func export(
        cues: [ExportableSubtitleCue],
        revisions: [TranslationRevisionEntry] = [],
        stem: String,
        to directory: URL,
        options: SubtitleExportOptions = SubtitleExportOptions(),
        format: SubtitleExportFormat = .combined
    ) throws -> SubtitleExportResult {
        var options = options
        if format.isStandalone {
            options.exportASS = format == .ass
            options.exportSRT = format == .srt
            options.exportReleaseNotes = false
        }
        if options.isAIDraft {
            options.exportSRT = false
            options.exportReleaseNotes = false
        }
        guard options.exportSRT || options.exportASS || options.exportReleaseNotes else {
            throw SubtitleExportError.noFormatsSelected
        }

        let exportable = preparedCues(cues, cleanup: options.cleanup)
        try Task.checkCancellation()
        let skippedNoiseCount = cues.filter(\.isNoise).count
        if (options.exportSRT || options.exportASS) && exportable.isEmpty {
            throw SubtitleExportError.noExportableCues
        }

        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: directory.path, isDirectory: &isDir), isDir.boolValue else {
            throw SubtitleExportError.destinationNotDirectory(directory.path)
        }
        guard fm.isWritableFile(atPath: directory.path) else {
            throw SubtitleExportError.destinationNotWritable(directory.path)
        }

        let finalStem = safeStem(stem) + (format.isStandalone ? ".en" : "")

        var srtURL: URL?
        var assURL: URL?
        var notesURL: URL?

        if options.exportSRT {
            let target = directory.appending(path: "\(finalStem).srt", directoryHint: .notDirectory)
            let content = SRTExporter.render(exportable, timingOffsetMs: options.assStyle.globalTimingOffsetMs)
            try writeUTF8(content, to: target, directoryPath: directory.path)
            srtURL = target
        }

        if options.exportASS {
            let target = directory.appending(path: "\(finalStem).ass", directoryHint: .notDirectory)
            let content = ASSExporter.render(exportable, options: options)
            try writeUTF8(content, to: target, directoryPath: directory.path)
            assURL = target
        }

        if options.exportReleaseNotes {
            let target = directory.appending(path: "\(finalStem)_release_notes.md", directoryHint: .notDirectory)
            let content = TheaterQCEngine.appendSection(
                options.releaseNotesAppendix,
                to: ReleaseNotesBuilder.renderMarkdown(
                    jobTitle: options.title,
                    presetName: options.presetName,
                    sourceLanguage: options.sourceLanguage,
                    revisions: revisions
                )
            )
            try writeUTF8(content, to: target, directoryPath: directory.path)
            notesURL = target
        }

        return SubtitleExportResult(
            srtURL: srtURL,
            assURL: assURL,
            releaseNotesURL: notesURL,
            exportedCueCount: exportable.count,
            skippedNoiseCount: skippedNoiseCount
        )
    }

    /// Atomic UTF-8 write with the regular-file guard and writable-folder error mapping used by every export.
    public static func writeUTF8(_ string: String, to url: URL, directoryPath: String) throws {
        guard SafeFiles.regular(url, limit: Int.max, allowMissing: true) else {
            throw SubtitleExportError.writeFailed(fileName: url.lastPathComponent, reason: "Choose a regular file or a new name.")
        }
        do {
            try string.write(to: url, atomically: true, encoding: .utf8)
        } catch let error as NSError {
            if error.domain == NSCocoaErrorDomain &&
                (error.code == NSFileWriteNoPermissionError || error.code == NSFileWriteVolumeReadOnlyError)
            {
                throw SubtitleExportError.destinationNotWritable(directoryPath)
            }
            if error.domain == NSPOSIXErrorDomain &&
                (error.code == Int(EACCES) || error.code == Int(EROFS) || error.code == Int(EPERM))
            {
                throw SubtitleExportError.destinationNotWritable(directoryPath)
            }
            throw SubtitleExportError.writeFailed(
                fileName: url.lastPathComponent,
                reason: error.localizedDescription
            )
        }
    }
}

// MARK: - Shared Helpers

private func filterAndSort(_ cues: [ExportableSubtitleCue]) -> [ExportableSubtitleCue] {
    cues
        .filter { !$0.isNoise && !normalizeLineEndings($0.text).isEmpty }
        .sorted { lhs, rhs in
            if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
            if lhs.endMs != rhs.endMs { return lhs.endMs < rhs.endMs }
            return lhs.index < rhs.index
        }
}

private func normalizeLineEndings(_ text: String) -> String {
    text.components(separatedBy: .newlines)
        .map { $0.components(separatedBy: .controlCharacters).joined(separator: " ").trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
        .joined(separator: "\n")
}
