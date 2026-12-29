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
    /// 18b: tagged as a sign, so `.ass` puts it in the plain `sign` style. Signs are on-screen text, so `isTypeset` is set too.
    public var isSign: Bool
    /// 18b: `Sign: store plaque`, written as an `.ass` `Comment:` line above the sign.
    public var signComment: String
    /// 18d: an opening, ending or karaoke line. In `.ass` it gets a style with the name of its tag.
    public var song: SongTag
    /// 18o: set on frames in STT Compare, so `.ass` shows the line on exactly these frames. Nil rounds the times as always.
    public var frameTiming: FrameTiming?
    /// 19d: timed syllables with their look. `.ass` writes them while they belong to `text`; other formats have only the text.
    public var karaoke: CueKaraoke?
    /// 20b: the line of Sub Review that it is, so a Song Block still knows it when its times change. Written only in opt-in review comments.
    public var cueID: UUID?
    public var sttOriginal: String
    public var sttRomanized: String
    public var sttEnglish: String
    public var cueLocks: CueLockFlags
    public var isBookmarked: Bool
    /// 21l (S-176): optional lossless snapshot of imported `.ass` / `.ssa` event(s). `nil` for non-imported cues.
    public var importedASS: ImportedASSCueState?
    /// 21s (S-183): optional foreign reference dialogue line (never a file path). Written only in opt-in `mls:data` review comments.
    public var foreignReferenceText: String?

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
        speakerName: String? = nil,
        isSign: Bool = false,
        signComment: String = "",
        song: SongTag = SongTag(),
        frameTiming: FrameTiming? = nil,
        karaoke: CueKaraoke? = nil,
        cueID: UUID? = nil,
        sttOriginal: String = "",
        sttRomanized: String = "",
        sttEnglish: String = "",
        cueLocks: CueLockFlags = [],
        isBookmarked: Bool = false,
        importedASS: ImportedASSCueState? = nil,
        foreignReferenceText: String? = nil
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
        self.isTypeset = isTypeset || isSign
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
        self.isSign = isSign
        self.signComment = signComment
        self.song = song
        self.frameTiming = frameTiming
        self.karaoke = karaoke
        self.cueID = cueID
        self.sttOriginal = sttOriginal
        self.sttRomanized = sttRomanized
        self.sttEnglish = sttEnglish
        self.cueLocks = cueLocks
        self.isBookmarked = isBookmarked
        self.importedASS = importedASS
        self.foreignReferenceText = foreignReferenceText
    }
}

extension ExportableSubtitleCue {
    /// The `.ass` style of a tagged song line. A sign stays a sign, also when it shows lyrics.
    var songStyleName: String? { isSign ? nil : song.label }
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

/// Configuration for writing `.srt`, `.vtt`, styled `.ass`, and optional `<stem>_release_notes.md`.
public struct SubtitleExportOptions: Equatable, Sendable {
    public var exportSRT: Bool
    public var exportASS: Bool
    /// Only the Export sheet opts in, when writing an ASS sidecar.
    public var includeReviewMetadata: Bool
    public var reviewTrack = ASSReviewMetadata.Track()
    public var exportVTT: Bool
    public var protectedInputURLs: [URL] = []
    public var exportPGSSUP: Bool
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
    /// 12-20b-1 optional per-character ASS dialogue style overrides keyed by canonical character name or alias.
    /// `nil` or empty emits zero extra styles so legacy golden fixtures stay byte-identical.
    public var speakerStyleOverrides: [String: CharacterDialogueStyleOverride]?
    /// 12-15b-1 per-show `[Script Info]` staff credits. `nil` or empty emits zero extra lines so
    /// legacy golden fixtures stay byte-identical.
    public var staffCredits: ShowStaffCredits?
    /// 12-15b-1 optional filename template and context. When nil/unconfigured, legacy MLS naming applies verbatim.
    public var filenameTemplate: ExportFilenameTemplate?
    public var filenameContext: ExportFilenameContext?
    public var assStyleMerge: ASSMergeInput?
    /// Additional shifted non-dialogue `.ass` bundles (e.g. Show Preset OP/ED templates) to merge into `.ass` export.
    public var extraASSBundles: [ASSNonDialogueBundle]
    public var cleanup: SubtitleCleanupOptions
    public var isAIDraft: Bool
    /// 12-15a Markdown appended to `<stem>_release_notes.md` (Theater QC notes). Empty adds nothing.
    public var releaseNotesAppendix = ""
    /// 12-21c-2 optional cue-attached Translator Notes. Empty or containing no `.assTopStyle` notes emits
    /// zero extra styles or dialogue lines in `ASSExporter.render` so golden `.ass` fixtures stay byte-identical.
    public var translatorNotes: [TranslatorNoteRecord] = []
    /// 19d-3a songs with an effect of their own. `ASSExporter.render` writes them after the dialogue, in place of the lines that they
    /// show, and the script takes over their size. Empty adds nothing, so golden `.ass` fixtures stay byte-identical.
    public var importedKaraoke: [ImportedKaraokeBlock] = []
    /// Episode sources displayed by an included styled song. Preserve their text without drawing it twice.
    public var commentedKaraokeCueUIDs: Set<UUID> = []
    /// 19i: lines that are not written, but that a karaoke line with a choreography has to leave time for, or takes turns with. Only for
    /// the preview of one line; an export has all of them anyway.
    public var karaokeContext: [ExportableSubtitleCue] = []
    /// 21l (S-176): preserved `[Script Info]`, `[V4+ Styles]`, and non-cue `Comment:` rows from an imported `.ass` / `.ssa`.
    /// `nil` emits zero extra lines so golden fixtures stay byte-identical.
    public var importedASSHeader: ImportedASSHeader? = nil

    public init(
        exportSRT: Bool = true,
        exportASS: Bool = true,
        exportVTT: Bool = false,
        exportPGSSUP: Bool = false,
        exportReleaseNotes: Bool = false,
        videoWidth: Int = 1920,
        videoHeight: Int = 1080,
        title: String = "Untitled",
        presetName: String = "",
        sourceLanguage: String = "jpn",
        assStyle: ASSStyleOptions = .default,
        assStyleProfile: ShowPresetASSStyleProfile? = nil,
        speakerStyleOverrides: [String: CharacterDialogueStyleOverride]? = nil,
        staffCredits: ShowStaffCredits? = nil,
        filenameTemplate: ExportFilenameTemplate? = nil,
        filenameContext: ExportFilenameContext? = nil,
        assStyleMerge: ASSMergeInput? = nil,
        extraASSBundles: [ASSNonDialogueBundle] = [],
        isAIDraft: Bool = false,
        cleanup: SubtitleCleanupOptions = .init(),
        translatorNotes: [TranslatorNoteRecord] = [],
        includeReviewMetadata: Bool = false,
        commentedKaraokeCueUIDs: Set<UUID> = []
    ) {
        self.exportSRT = exportSRT
        self.exportASS = exportASS
        self.includeReviewMetadata = includeReviewMetadata
        self.commentedKaraokeCueUIDs = commentedKaraokeCueUIDs
        self.exportVTT = exportVTT
        self.exportPGSSUP = exportPGSSUP
        self.exportReleaseNotes = exportReleaseNotes
        self.videoWidth = max(320, videoWidth)
        self.videoHeight = max(240, videoHeight)
        self.title = title
        self.presetName = presetName
        self.sourceLanguage = sourceLanguage
        self.assStyle = assStyle
        self.assStyleProfile = assStyleProfile
        self.speakerStyleOverrides = speakerStyleOverrides
        self.staffCredits = staffCredits
        self.filenameTemplate = filenameTemplate
        self.filenameContext = filenameContext
        self.assStyleMerge = assStyleMerge
        self.extraASSBundles = extraASSBundles
        self.cleanup = cleanup
        self.isAIDraft = isAIDraft
        self.translatorNotes = translatorNotes
    }
}

/// Result summary returned after exporting subtitle artifacts to disk.
public struct SubtitleExportResult: Equatable, Sendable {
    public var srtURL: URL?
    public var assURL: URL?
    public var vttURL: URL?
    public var supURL: URL?
    public var releaseNotesURL: URL?
    public var exportedCueCount: Int
    public var skippedNoiseCount: Int

    public var exportedFiles: [URL] {
        [srtURL, assURL, vttURL, supURL, releaseNotesURL].compactMap { $0 }
    }

    public init(
        srtURL: URL? = nil,
        assURL: URL? = nil,
        vttURL: URL? = nil,
        supURL: URL? = nil,
        releaseNotesURL: URL? = nil,
        exportedCueCount: Int,
        skippedNoiseCount: Int
    ) {
        self.srtURL = srtURL
        self.assURL = assURL
        self.vttURL = vttURL
        self.supURL = supURL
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
            "Select at least one output format (.srt, .vtt, .ass, .sup, or Release Notes) before exporting."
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

// MARK: - 19z Cues of a plain text file

/// The cues of an `.srt` or `.vtt` file in the order of their times. A cue that shows the same text at the same place while
/// another one is still there makes that one longer. One that starts when the other ends is a second one, as somebody wrote it.
struct PlainSubtitleCues {
    struct Entry {
        var startMs: Int
        var endMs: Int
        var isTop: Bool
        var body: String
    }

    private struct Key: Hashable {
        var body: String
        var isTop: Bool
    }

    private(set) var entries: [Entry] = []
    /// The last entry of each text and place. It is always the one that ends last.
    private var latest: [Key: Int] = [:]
    private let offsetMs: Int

    init(offsetMs: Int, capacity: Int) {
        self.offsetMs = SubtitleTime.clamp(offsetMs)
        entries.reserveCapacity(capacity)
    }

    /// - Parameter cue: Not before the one that was added last.
    mutating func add(_ cue: ExportableSubtitleCue, body: String, isTop: Bool) {
        guard !body.isEmpty else { return }
        let start = min(SubtitleTime.limit - 1, max(0, SubtitleTime.clamp(cue.startMs) + offsetMs))
        let end = max(start + 1, SubtitleTime.clamp(cue.endMs) + offsetMs)
        let key = Key(body: body, isTop: isTop)
        if let index = latest[key], entries[index].endMs > start {
            entries[index].endMs = max(entries[index].endMs, end)
        } else {
            latest[key] = entries.count
            entries.append(Entry(startMs: start, endMs: end, isTop: isTop, body: body))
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
        render(entries(of: cues, timingOffsetMs: timingOffsetMs))
    }

    static func entries(of cues: [ExportableSubtitleCue], timingOffsetMs: Int) -> [PlainSubtitleCues.Entry] {
        let valid = filterAndSort(cues)
        var plain = PlainSubtitleCues(offsetMs: timingOffsetMs, capacity: valid.count)
        for cue in valid {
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
            // The place of a line is lost in `.srt`, so the same text at the top is the same cue.
            plain.add(cue, body: body, isTop: false)
        }
        return plain.entries
    }

    static func render(_ entries: [PlainSubtitleCues.Entry]) -> String {
        guard !entries.isEmpty else { return "" }
        var blocks: [String] = []
        blocks.reserveCapacity(entries.count)
        for (offset, entry) in entries.enumerated() {
            let number = offset + 1
            let start = formatTimestamp(entry.startMs)
            let end = formatTimestamp(entry.endMs)
            blocks.append("\(number)\n\(start) --> \(end)\n\(entry.body)")
        }
        return blocks.joined(separator: "\n\n") + "\n"
    }
}

// MARK: - WebVTT (.vtt) Exporter (12-15b-1)

/// Emits valid UTF-8 WebVTT (`.vtt`) files for Jellyfin and web players:
/// - `WEBVTT` header
/// - `HH:MM:SS.mmm --> HH:MM:SS.mmm` cue ranges
/// - `line:10%` cue settings for `Top` (`\an8`) cues
/// - Strips ASS `{...}` override blocks cleanly while mapping `{\i1}`/`{\i0}` to `<i>...</i>`
///   and `\N`/`\n` to newlines.
public enum VTTExporter: Sendable {
    public static func formatTimestamp(_ ms: Int) -> String {
        let clamped = max(0, SubtitleTime.clamp(ms))
        let hours = clamped / 3_600_000
        let minutes = (clamped % 3_600_000) / 60_000
        let seconds = (clamped % 60_000) / 1_000
        let millis = clamped % 1_000
        return String(format: "%02ld:%02ld:%02ld.%03ld", hours, minutes, seconds, millis)
    }

    public static func render(_ cues: [ExportableSubtitleCue], timingOffsetMs: Int = 0) -> String {
        render(entries(of: cues, timingOffsetMs: timingOffsetMs))
    }

    static func entries(of cues: [ExportableSubtitleCue], timingOffsetMs: Int) -> [PlainSubtitleCues.Entry] {
        let valid = filterAndSort(cues)
        var plain = PlainSubtitleCues(offsetMs: timingOffsetMs, capacity: valid.count)
        for cue in valid {
            let primary = convertText(cue.text, defaultItalic: cue.isItalic)
            var isTop = cue.zone == .top || primary.hasTopAlignment
            var body = primary.text

            let trimmedSecondary = cue.secondaryText.trimmingCharacters(in: .whitespacesAndNewlines)
            if cue.isDualSpeaker, !trimmedSecondary.isEmpty {
                let secondary = convertText(cue.secondaryText, defaultItalic: cue.isItalic)
                if !secondary.text.isEmpty,
                   !body.localizedCaseInsensitiveContains(secondary.text)
                {
                    body = body.isEmpty ? secondary.text : "\(body)\n\(secondary.text)"
                    isTop = isTop || secondary.hasTopAlignment
                }
            }

            plain.add(cue, body: body, isTop: isTop)
        }
        return plain.entries
    }

    static func render(_ entries: [PlainSubtitleCues.Entry]) -> String {
        guard !entries.isEmpty else { return "WEBVTT\n" }
        var blocks: [String] = []
        blocks.reserveCapacity(entries.count)
        for entry in entries {
            let start = formatTimestamp(entry.startMs)
            let end = formatTimestamp(entry.endMs)
            let settings = entry.isTop ? " line:10%" : ""
            blocks.append("\(start) --> \(end)\(settings)\n\(entry.body)")
        }
        return "WEBVTT\n\n" + blocks.joined(separator: "\n\n") + "\n"
    }

    /// Strips ASS `{...}` override blocks while mapping `{\i1}` / `{\i0}` to `<i>...</i>`,
    /// `\N` / `\n` to newlines, `\h` to space, and detecting `\an8` top alignment.
    static func convertText(_ raw: String, defaultItalic: Bool) -> (text: String, hasTopAlignment: Bool) {
        let unified = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var out = ""
        out.reserveCapacity(unified.count + 8)
        var hasTop = false
        var hasExplicitItalicTag = false
        var italicOpen = false

        var idx = unified.startIndex
        while idx < unified.endIndex {
            let ch = unified[idx]
            if ch == "\\" {
                let next = unified.index(after: idx)
                if next < unified.endIndex {
                    let esc = unified[next]
                    switch esc {
                    case "N", "n":
                        out.append("\n")
                        idx = unified.index(after: next)
                        continue
                    case "h":
                        out.append(" ")
                        idx = unified.index(after: next)
                        continue
                    case "{", "}":
                        out.append(esc)
                        idx = unified.index(after: next)
                        continue
                    default:
                        break
                    }
                }
            }

            if ch == "{" {
                // Find matching '}' with parenthesis awareness so \t(...) doesn't prematurely close.
                var depth = 0
                var scan = unified.index(after: idx)
                var closeIdx: String.Index?
                while scan < unified.endIndex {
                    let c = unified[scan]
                    if c == "(" { depth += 1 }
                    else if c == ")" { depth = max(0, depth - 1) }
                    else if c == "}" && depth == 0 {
                        closeIdx = scan
                        break
                    }
                    scan = unified.index(after: scan)
                }
                if let close = closeIdx {
                    let block = unified[unified.index(after: idx)..<close]
                    let parsed = parseOverrideBlock(block)
                    if parsed.isTop { hasTop = true }
                    if let italicChange = parsed.italicState {
                        hasExplicitItalicTag = true
                        if italicChange && !italicOpen {
                            out.append("<i>")
                            italicOpen = true
                        } else if !italicChange && italicOpen {
                            out.append("</i>")
                            italicOpen = false
                        }
                    }
                    idx = unified.index(after: close)
                    continue
                }
            }

            // Escape WebVTT special characters in literal text segments.
            switch ch {
            case "&": out.append("&amp;")
            case "<": out.append("&lt;")
            case ">": out.append("&gt;")
            default:
                if !CharacterSet.controlCharacters.contains(ch.unicodeScalars.first!) || ch == "\n" {
                    out.append(ch)
                } else {
                    out.append(" ")
                }
            }
            idx = unified.index(after: idx)
        }

        if italicOpen {
            out.append("</i>")
        }

        let cleanedLines = out
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        var body = cleanedLines.joined(separator: "\n")
        if defaultItalic && !hasExplicitItalicTag && !body.isEmpty {
            body = "<i>\(body)</i>"
        }
        return (body, hasTop)
    }

    private static func parseOverrideBlock(_ block: Substring) -> (italicState: Bool?, isTop: Bool) {
        let lower = block.lowercased()
        var italicState: Bool?
        var isTop = false
        var scan = lower.startIndex
        while scan < lower.endIndex {
            guard lower[scan] == "\\" else {
                scan = lower.index(after: scan)
                continue
            }
            let afterSlash = lower.index(after: scan)
            guard afterSlash < lower.endIndex else { break }
            let rest = lower[afterSlash...]
            if rest.hasPrefix("i1") {
                let afterTag = lower.index(afterSlash, offsetBy: 2)
                if afterTag == lower.endIndex || !lower[afterTag].isNumber {
                    italicState = true
                }
            } else if rest.hasPrefix("i0") {
                let afterTag = lower.index(afterSlash, offsetBy: 2)
                if afterTag == lower.endIndex || !lower[afterTag].isNumber {
                    italicState = false
                }
            } else if rest.hasPrefix("an8") || rest.hasPrefix("an7") || rest.hasPrefix("an9") {
                let afterTag = lower.index(afterSlash, offsetBy: 3)
                if afterTag == lower.endIndex || !lower[afterTag].isNumber {
                    isTop = true
                }
            } else if rest.hasPrefix("r") {
                let afterTag = lower.index(afterSlash, offsetBy: 1)
                if afterTag == lower.endIndex || lower[afterTag] == "\\" || lower[afterTag] == "}" {
                    italicState = false
                }
            }
            scan = afterSlash
        }
        return (italicState, isTop)
    }
}

// MARK: - Advanced SubStation Alpha (.ass) Exporter

/// Emits valid Aegisub-compatible ASS v4+ scripts (`[Script Info]`, `[V4+ Styles]`, `[Events]`)
/// with `Default`, `Top` (`\an8`), `Typeset` (category `Name`, BGR `\c&HBBGGRR&`, `\pos(x,y)`),
/// `Secondary` simultaneous speaker styling, `{\i1}` italics, and `isNoise` exclusion.
public enum ASSExporter: Sendable {
    public static let styleFormatLine = "Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding"
    public static let eventFormatLine = "Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text"
    /// 18b: the style of cues tagged as signs. It looks like `Default`, so signs can be selected and styled in Aegisub.
    public static let signStyleName = "sign"

    /// 18d: the styles of the song tags in use, in a fixed order. They look like `Default` until someone styles them.
    static func songStyleNames(in cues: [ExportableSubtitleCue]) -> [String] {
        let used = Set(cues.compactMap(\.songStyleName))
        return SongSection.allCases.flatMap { section in
            [true, false].compactMap { SongTag(section: section, isKaraoke: $0).label }
        }.filter(used.contains)
    }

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

    /// The size of the script and the margins of its lines.
    static func frame(_ options: SubtitleExportOptions) -> (playResX: Int, playResY: Int, layoutResX: Int, layoutResY: Int, marginLR: Int, marginV: Int) {
        let width = max(320, options.videoWidth), height = max(240, options.videoHeight)
        var frame = (playResX: width, playResY: height, layoutResX: width, layoutResY: height, marginLR: 0, marginV: 0)
        if let song = options.importedKaraoke.first?.resolution {
            (frame.playResX, frame.playResY) = song.playRes
            // Without a size for its layout, the song was made for the shape of the video.
            (frame.layoutResX, frame.layoutResY) = song.layoutRes.x > 0 ? song.layoutRes : song.playRes.x * height == song.playRes.y * width ? song.playRes : (width, height)
        } else if let header = options.importedASSHeader, let rx = header.playResX, let ry = header.playResY, rx > 0, ry > 0 {
            frame.playResX = rx
            frame.playResY = ry
            frame.layoutResX = (header.layoutResX ?? 0) > 0 ? (header.layoutResX ?? rx) : rx
            frame.layoutResY = (header.layoutResY ?? 0) > 0 ? (header.layoutResY ?? ry) : ry
        }
        let scale = Double(frame.playResY) / 1080
        frame.marginLR = max(16, Int((64.0 * scale).rounded()))
        frame.marginV = max(0, Int((Double(options.assStyle.assMarginV) * scale).rounded()))
        return frame
    }

    public static func render(
        _ cues: [ExportableSubtitleCue],
        options: SubtitleExportOptions = SubtitleExportOptions(),
        speakerStyleOverrides: [String: CharacterDialogueStyleOverride]? = nil
    ) -> String {
        let (playResX, playResY, layoutResX, layoutResY, marginLR, marginV) = frame(options)
        let scale = Double(playResY) / 1080.0
        let styleCfg = options.assStyle
        let safeFontName = sanitizeHeaderField(styleCfg.assFontName).replacingOccurrences(of: ",", with: " ")

        let defaultFontSize = max(14, Int((Double(styleCfg.assFontSize) * scale).rounded()))
        let topFontSize = max(13, Int((Double(styleCfg.assFontSize) * 0.90 * scale).rounded()))
        let typesetFontSize = max(13, Int((Double(styleCfg.assFontSize) * 0.86 * scale).rounded()))
        let outline = String(format: "%.1f", max(0.0, styleCfg.assOutlineWidth * scale))
        let shadow = String(format: "%.1f", max(0.0, styleCfg.assShadowDepth * scale))
        let secondaryMarginV = max(marginV + defaultFontSize + 10, Int((Double(styleCfg.assMarginV + styleCfg.assFontSize + 16) * scale).rounded()))

        let safeTitle = sanitizeHeaderField(options.title.isEmpty ? "Untitled" : options.title)
        let songs = options.importedKaraoke
        var commented = options.commentedKaraokeCueUIDs
        // Song blocks already emit their matching sources. Catch UUIDs whose edited text no longer matches.
        for song in songs where !song.shownEffects.isEmpty {
            commented.formUnion(song.lines.compactMap(\.sourceCueID))
        }
        let valid = filterAndSort(songs.isEmpty ? cues : ImportedKaraokeExport.uncovered(cues, by: songs))

        // 12-20b-1 Speaker-Aware Subtitle Styling:
        // Resolve extra `[V4+ Styles]` lines ONLY for characters with a non-empty override who actually
        // appear in exported dialogue cues (leaving Signs/Typeset, Top, Secondary, and Karaoke untouched).
        let effectiveSpeakerMap = speakerStyleOverrides ?? options.speakerStyleOverrides ?? [:]
        let resolvedSpeakers = resolveSpeakerStyles(
            for: valid,
            overrides: effectiveSpeakerMap,
            baseStyle: options.assStyleProfile?.defaultStyle ?? ShowPresetASSStyleProfile.mlsDefault(from: styleCfg).defaultStyle,
            playResY: playResY
        )
        let taggedStyles = (valid.contains(where: \.isSign) ? [signStyleName] : []) + songStyleNames(in: valid.filter { $0.shownKaraoke == nil })
        let karaokeStyles = CueKaraokeStyles(valid, playResX: playResX, playResY: playResY, marginLR: marginLR, marginV: marginV)

        // `LayoutResX/Y` always mirror `PlayResX/Y` so libass 0.17+ scales the master and every merged
        // `assStyleMerge` / `extraASSBundles` package (which leave `[Script Info]` untouched) identically.
        var lines: [String]
        let profile = options.assStyleProfile
        let plainStyle = "\(safeFontName),\(defaultFontSize),&H00FFFFFF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,\(outline),\(shadow),2,\(marginLR),\(marginLR),\(marginV),1"
        let songLines: ImportedKaraokeExport?
        if let importedHeader = options.importedASSHeader {
            lines = ["[Script Info]"]
            var hasScriptType = false
            var hasPlayResX = false
            var hasPlayResY = false
            for infoLine in importedHeader.scriptInfoLines {
                let lower = infoLine.lowercased()
                if lower.hasPrefix("scripttype:") {
                    hasScriptType = true
                    lines.append("ScriptType: v4.00+")
                    continue
                }
                if lower.hasPrefix("playresx:") { hasPlayResX = true }
                if lower.hasPrefix("playresy:") { hasPlayResY = true }
                lines.append(infoLine)
            }
            if !hasScriptType { lines.append("ScriptType: v4.00+") }
            if !hasPlayResX { lines.append("PlayResX: \(playResX)") }
            if !hasPlayResY { lines.append("PlayResY: \(playResY)") }
            lines += ["", "[V4+ Styles]", styleFormatLine]

            var emittedStylesLower = Set<String>()
            func appendStyleIfNew(_ styleLine: String) {
                guard styleLine.lowercased().hasPrefix("style:") else { return }
                let afterColon = styleLine.dropFirst(6)
                let rawName = afterColon.prefix { $0 != "," }.trimmingCharacters(in: .whitespaces)
                guard !rawName.isEmpty, emittedStylesLower.insert(rawName.lowercased()).inserted else { return }
                lines.append(styleLine)
            }
            for styleLine in importedHeader.styleLines {
                appendStyleIfNew(styleLine)
            }
            let baseStyles: [String] = profile?.styleLines(playResY: playResY) ?? [
                "Style: Default,\(plainStyle)",
                "Style: Top,\(safeFontName),\(topFontSize),&H00FFFFFF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,\(outline),\(shadow),8,\(marginLR),\(marginLR),\(marginV),1",
                "Style: Typeset,\(safeFontName),\(typesetFontSize),&H00FFFFFF,&H000000FF,&H00000000,&H64000000,-1,0,0,0,100,100,0,0,1,\(outline),0,5,\(marginLR),\(marginLR),\(marginV),1",
                "Style: Secondary,\(safeFontName),\(defaultFontSize),&H00E8F4FF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,\(outline),\(shadow),2,\(marginLR),\(marginLR),\(secondaryMarginV),1",
            ]
            for styleLine in baseStyles { appendStyleIfNew(styleLine) }
            for name in taggedStyles {
                appendStyleIfNew(
                    profile?.defaultStyle.styleLine(name: name, scale: ShowPresetASSStyleProfile.scale(forPlayResY: playResY))
                        ?? "Style: \(name),\(plainStyle)"
                )
            }
            for styleLine in karaokeStyles.lines { appendStyleIfNew(styleLine) }
            for styleLine in resolvedSpeakers.styleLines { appendStyleIfNew(styleLine) }
            let visibleTLNotes = TranslatorNotesExporter.visibleASSNotes(from: options.translatorNotes)
            if !visibleTLNotes.isEmpty {
                appendStyleIfNew(
                    TranslatorNotesExporter.assStyleLine(
                        baseStyle: styleCfg,
                        styleProfile: profile,
                        playResY: playResY
                    )
                )
            }
            songLines = songs.isEmpty ? nil : ImportedKaraokeExport(songs, after: lines)
            for styleLine in songLines?.styles ?? [] { appendStyleIfNew(styleLine) }
            lines += ["", "[Events]", eventFormatLine]
        } else {
            lines = [
                "[Script Info]",
                "; Script generated by Multi Lock-on System",
            ]
            if options.isAIDraft {
                lines.append("; DRAFT: AI-generated starting point — review and edit before sharing")
            }
            lines.append("Title: \(safeTitle)")
            if let creditLines = options.staffCredits?.assScriptInfoLines, !creditLines.isEmpty {
                lines += creditLines
            }
            lines += [
                "ScriptType: v4.00+",
                "WrapStyle: 0",
                "ScaledBorderAndShadow: yes",
                "YCbCr Matrix: TV.709",
                "PlayResX: \(playResX)",
                "PlayResY: \(playResY)",
                "LayoutResX: \(layoutResX)",
                "LayoutResY: \(layoutResY)",
                "",
                "[V4+ Styles]",
                styleFormatLine,
            ]
            if let profile {
                lines += profile.styleLines(playResY: playResY)
            } else {
                lines += [
                    "Style: Default,\(plainStyle)",
                    "Style: Top,\(safeFontName),\(topFontSize),&H00FFFFFF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,\(outline),\(shadow),8,\(marginLR),\(marginLR),\(marginV),1",
                    "Style: Typeset,\(safeFontName),\(typesetFontSize),&H00FFFFFF,&H000000FF,&H00000000,&H64000000,-1,0,0,0,100,100,0,0,1,\(outline),0,5,\(marginLR),\(marginLR),\(marginV),1",
                    "Style: Secondary,\(safeFontName),\(defaultFontSize),&H00E8F4FF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,\(outline),\(shadow),2,\(marginLR),\(marginLR),\(secondaryMarginV),1",
                ]
            }
            for name in taggedStyles {
                lines.append(
                    profile?.defaultStyle.styleLine(name: name, scale: ShowPresetASSStyleProfile.scale(forPlayResY: playResY))
                        ?? "Style: \(name),\(plainStyle)"
                )
            }
            lines += karaokeStyles.lines
            if !resolvedSpeakers.styleLines.isEmpty {
                lines += resolvedSpeakers.styleLines
            }
            let visibleTLNotes = TranslatorNotesExporter.visibleASSNotes(from: options.translatorNotes)
            if !visibleTLNotes.isEmpty {
                lines.append(
                    TranslatorNotesExporter.assStyleLine(
                        baseStyle: styleCfg,
                        styleProfile: profile,
                        playResY: playResY
                    )
                )
            }
            songLines = songs.isEmpty ? nil : ImportedKaraokeExport(songs, after: lines)
            lines += songLines?.styles ?? []
            lines += ["", "[Events]", eventFormatLine]
        }
        let visibleTLNotes = TranslatorNotesExporter.visibleASSNotes(from: options.translatorNotes)
        // A profile's default `\blur` leads each generated override block, so explicit cue tags still win.
        func blurTags(_ role: ASSStyleRole) -> [String] {
            profile?.blurTag(for: role, playResY: playResY).map { [$0] } ?? []
        }

        let timingOffset = styleCfg.globalTimingOffsetMs
        func times(of cue: ExportableSubtitleCue) -> (ownStartMs: Int, startMs: Int, endMs: Int) {
            let startMs = cue.frameTiming?.assStartMs(at: cue.startMs) ?? cue.startMs
            let endMs = cue.frameTiming?.assEndMs(at: cue.endMs) ?? cue.endMs
            let shiftedStart = min(SubtitleTime.limit - 10, max(0, SubtitleTime.clamp(startMs) + SubtitleTime.clamp(timingOffset)))
            return (startMs, shiftedStart, max(shiftedStart + 10, SubtitleTime.clamp(endMs) + SubtitleTime.clamp(timingOffset)))
        }
        // 19i: nil unless a line has a choreography.
        let staging = KaraokeCueStaging(valid, context: options.karaokeContext, songs: songs, length: karaokeStyles.length) { cue in
            let times = times(of: cue)
            return (KaraokeEngine.centiseconds(times.startMs) * 10, KaraokeEngine.centiseconds(times.endMs) * 10)
        }
        if options.includeReviewMetadata {
            lines.append(ASSReviewMetadata.header(options))
        }
        if let preservedComments = options.importedASSHeader?.preservedComments, !preservedComments.isEmpty {
            let offset = SubtitleTime.clamp(timingOffset)
            for preserved in preservedComments {
                if preserved.isTemplate || offset == 0 {
                    lines.append(preserved.line)
                } else {
                    lines.append(preserved.line(offsetMs: offset, style: preserved.style))
                }
            }
        }
        let firstEvent = lines.count
        // 20e: lines that are above the scene of their own already.
        var staged: Set<Int> = []
        // 21i: when one line has particles, all texts of the file are above them.
        let hasParticles = songs.contains(where: \.hasParticles) || valid.enumerated().contains { offset, cue in
            cue.shownKaraoke?.animation.drawsParticles(at: staging?.entries[offset]?.place ?? .alone) == true
        }
        for (cueOffset, cue) in valid.enumerated() {
            // All branches, including signs and animated lines, finish here. Layer shifts below
            // never affect the identity of an event.
            let first = lines.count
            let covered = cue.cueID.map(commented.contains) == true
            defer {
                if options.includeReviewMetadata {
                    let comments = ASSReviewMetadata.comments(for: cue, ordinal: cueOffset, lines: lines[first...], covered: covered)
                    lines += comments
                }
            }
            let (startMs, shiftedStart, shiftedEnd) = times(of: cue)
            let start = formatTimestamp(shiftedStart)
            let end = formatTimestamp(shiftedEnd)

            let karaoke = cue.shownKaraoke
            let style: String = if cue.isSign {
                signStyleName
            } else if let karaoke {
                karaokeStyles.name(of: karaoke.style)
            } else if let song = cue.songStyleName {
                song
            } else if cue.isTypeset {
                "Typeset"
            } else if cue.zone == .top {
                "Top"
            } else {
                resolvedSpeakers.styleByCueOffset[cueOffset] ?? "Default"
            }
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

            let signComment = cue.isSign ? escapeASSText(cue.signComment.trimmingCharacters(in: .whitespacesAndNewlines)) : ""
            if !signComment.isEmpty {
                lines.append("\(comment)\(actorName),0,0,0,[SIGN],\(signComment)")
            }

            if covered {
                let source = cue.importedASS?.events.first
                let name = source?.style ?? style
                let actor = actorName.isEmpty ? source?.actor ?? "" : actorName
                lines.append("Comment: 0,\(start),\(end),\(name),\(actor),0,0,0,,\(escapeASSText(cue.text))")
                continue
            }

            // 21l (S-176): emit lossless original ASS event(s) for unedited or minimally edited imported lines.
            if let imported = cue.importedASS,
               let preservedDialogue = imported.renderedDialogueLines(
                   for: cue,
                   shiftedStartMs: shiftedStart,
                   shiftedEndMs: shiftedEnd,
                   timingOffsetMs: SubtitleTime.clamp(timingOffset),
                   escapeText: escapeASSText
               )
            {
                lines += preservedDialogue
                continue
            }

            if cue.isTypeset {
                let categoryName = sanitizeEventName(
                    cue.typesetCategory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? "sign"
                        : cue.typesetCategory
                )
                // A tagged sign keeps its place on screen, but gets no color or blur.
                var tags = cue.isSign ? [] : blurTags(.typeset)
                if let bounds = cue.typesetBounds {
                    let clamped = bounds.clamped(minimum: 0.01)
                    let centerX = Int(((clamped.x + clamped.width / 2.0) * Double(playResX)).rounded())
                    let centerY = Int(((clamped.y + clamped.height / 2.0) * Double(playResY)).rounded())
                    tags.append("\\an5")
                    tags.append("\\pos(\(centerX),\(centerY))")
                } else if cue.zone == .top {
                    tags.append("\\an8")
                }
                if !cue.isSign, let assColor = assColorCode(fromHex: cue.textColorHex) {
                    tags.append("\\c\(assColor)")
                }
                if cue.isItalic {
                    tags.append("\\i1")
                }
                let prefix = tags.isEmpty ? "" : "{\(tags.joined())}"
                let text = escapeASSText(cue.text)
                // S-038: signs are not spoken, so the speaker label never overwrites the Typeset category in Name.
                lines.append("Dialogue: 1,\(start),\(end),\(style),\(categoryName),0,0,0,,\(prefix)\(text)")
                continue
            }

            // The blur of a profile belongs to its own styles. A karaoke style has a glow instead.
            var tags = karaoke == nil ? blurTags(cue.zone == .top ? .top : .default) : []
            if cue.zone == .top {
                tags.append("\\an8")
            }
            if cue.isItalic {
                tags.append("\\i1")
            }
            if let karaoke {
                // The event may start a moment before the line, on its first frame. The syllables stay where they are.
                let lead = max(0, karaoke.leadCs + (SubtitleTime.clamp(cue.startMs) - SubtitleTime.clamp(startMs) + 5) / 10), first = lines.count
                defer { if hasParticles ? !karaoke.animation.isEmpty : karaoke.animation.staged != nil { staged.formUnion(first..<lines.count) } }
                lines += karaoke.animation.isEmpty ? karaokeStyles.events(
                    karaoke, start: start, end: end, actor: actorName, tags: tags, leadCs: lead, playResY: playResY, escape: escapeASSSyllable
                ) : karaokeStyles.animatedEvents(
                    karaoke, startCs: KaraokeEngine.centiseconds(shiftedStart), endCs: KaraokeEngine.centiseconds(shiftedEnd), actor: actorName,
                    isTop: cue.zone == .top, isItalic: cue.isItalic, leadCs: lead, entry: staging?.entries[cueOffset],
                    isOverParticles: hasParticles, escape: escapeASSSyllable
                )
                continue
            }
            if let entry = staging?.entries[cueOffset], let choreography = entry.companion, let styleLine = lines.first(where: { $0.hasPrefix("Style: \(style),") }),
               let events = karaokeStyles.companionEvents(
                   choreography, entry, text: cue.text, styleLine: styleLine, tags: tags, startCs: KaraokeEngine.centiseconds(shiftedStart),
                   endCs: KaraokeEngine.centiseconds(shiftedEnd), actor: actorName, isOverParticles: hasParticles, escape: escapeASSText
               ) {
                if hasParticles { staged.formUnion(lines.count..<lines.count + events.count) }
                lines += events
                continue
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

        if !visibleTLNotes.isEmpty {
            lines += TranslatorNotesExporter.assDialogueLines(
                notes: visibleTLNotes,
                timingOffsetMs: timingOffset,
                blurTag: profile?.blurTag(for: .top, playResY: playResY)
            )
        }

        // 20e: no text of the script is behind a scene, such as the translation of a sung line or a sign.
        let room = KaraokeLayerOrder.room(hasStage: valid.contains { $0.shownKaraoke?.animation.staged != nil } || songs.contains(where: \.hasScene), hasParticles: hasParticles)
        if room > 0 {
            for number in firstEvent..<lines.count where !staged.contains(number) && lines[number].hasPrefix("Dialogue: ") {
                let rest = lines[number].dropFirst("Dialogue: ".count), layer = rest.prefix { $0 != "," }
                if let layer = Int(layer) { lines[number] = "Dialogue: \(layer + room)" + rest.drop { $0 != "," } }
            }
        }

        lines += songLines?.eventLines(offsetMs: SubtitleTime.clamp(timingOffset)) ?? []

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

    /// Keeps the spaces around a syllable, which are the spaces between the words of the line.
    private static func escapeASSSyllable(_ text: String) -> String {
        text.components(separatedBy: .newlines)
            .map { $0.components(separatedBy: .controlCharacters).joined(separator: " ") }
            .joined(separator: "\\N")
            .replacingOccurrences(of: "{", with: "\\{")
            .replacingOccurrences(of: "}", with: "\\}")
    }

    private static func sanitizeHeaderField(_ text: String) -> String {
        text.components(separatedBy: CharacterSet.controlCharacters.union(.newlines))
            .joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    static func sanitizeEventName(_ text: String) -> String {
        sanitizeHeaderField(text)
            .replacingOccurrences(of: ",", with: "_")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private struct ResolvedSpeakerStyles {
        let styleLines: [String]
        let styleByCueOffset: [Int: String]
    }

    private static func resolveSpeakerStyles(
        for cues: [ExportableSubtitleCue],
        overrides: [String: CharacterDialogueStyleOverride],
        baseStyle: ASSStyleDefinition,
        playResY: Int
    ) -> ResolvedSpeakerStyles {
        let activeEntries: [(key: String, lowerKey: String, override: CharacterDialogueStyleOverride)] = overrides
            .compactMap { rawKey, override in
                let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, !override.isEmpty else { return nil }
                return (trimmed, trimmed.lowercased(), override)
            }
            .sorted { $0.key < $1.key }
        guard !activeEntries.isEmpty else {
            return ResolvedSpeakerStyles(styleLines: [], styleByCueOffset: [:])
        }

        var exactLookup: [String: (key: String, override: CharacterDialogueStyleOverride)] = [:]
        var lowerLookup: [String: (key: String, override: CharacterDialogueStyleOverride)] = [:]
        for entry in activeEntries {
            exactLookup[entry.key] = (entry.key, entry.override)
            if lowerLookup[entry.lowerKey] == nil {
                lowerLookup[entry.lowerKey] = (entry.key, entry.override)
            }
        }

        // First pass: find which matched keys actually appear on eligible dialogue cues.
        var matchedKeyByOffset: [Int: String] = [:]
        var usedKeys: [String: CharacterDialogueStyleOverride] = [:]
        for (offset, cue) in cues.enumerated() {
            guard !cue.isTypeset, cue.zone != .top, cue.songStyleName == nil else { continue }
            let actor = cue.speakerLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !actor.isEmpty else { continue }
            if let hit = exactLookup[actor] ?? lowerLookup[actor.lowercased()] {
                matchedKeyByOffset[offset] = hit.key
                usedKeys[hit.key] = hit.override
            }
        }
        guard !usedKeys.isEmpty else {
            return ResolvedSpeakerStyles(styleLines: [], styleByCueOffset: [:])
        }

        // Assign deterministic, collision-free ASS style names to used keys only.
        let sortedUsedKeys = usedKeys.keys.sorted()
        var assignedNameByKey: [String: String] = [:]
        var reservedNames: Set<String> = ["default", "top", "typeset", "secondary"]
        if cues.contains(where: \.isSign) { reservedNames.insert(signStyleName) }
        reservedNames.formUnion(songStyleNames(in: cues).map { $0.lowercased() })
        for key in sortedUsedKeys {
            let baseName = CharacterDialogueStyleOverride.sanitizedASSStyleName(forCharacterName: key)
            var candidate = baseName
            var suffix = 2
            while reservedNames.contains(candidate.lowercased()) {
                candidate = "\(baseName)_\(suffix)"
                suffix += 1
            }
            reservedNames.insert(candidate.lowercased())
            assignedNameByKey[key] = candidate
        }

        let scale = ShowPresetASSStyleProfile.scale(forPlayResY: playResY)
        let styleLines: [String] = sortedUsedKeys
            .compactMap { key -> (name: String, line: String)? in
                guard let styleName = assignedNameByKey[key], let override = usedKeys[key] else { return nil }
                let resolved = override.resolvedStyleDefinition(over: baseStyle)
                return (styleName, resolved.styleLine(name: styleName, scale: scale))
            }
            .sorted { $0.name < $1.name }
            .map(\.line)

        var styleByOffset: [Int: String] = [:]
        styleByOffset.reserveCapacity(matchedKeyByOffset.count)
        for (offset, key) in matchedKeyByOffset {
            if let styleName = assignedNameByKey[key] {
                styleByOffset[offset] = styleName
            }
        }
        return ResolvedSpeakerStyles(styleLines: styleLines, styleByCueOffset: styleByOffset)
    }
}

// MARK: - Unified File Exporter

public enum SubtitleExportFormat: String, CaseIterable, Codable, Sendable {
    case ass, srt, vtt, pgsSUP, combined, mkv

    public var isStandalone: Bool {
        self == .ass || self == .srt || self == .vtt || self == .pgsSUP
    }

    public var fileExtension: String {
        switch self {
        case .ass: "ass"
        case .srt: "srt"
        case .vtt: "vtt"
        case .pgsSUP: "sup"
        case .combined: "ass"
        case .mkv: "mkv"
        }
    }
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

    /// How many cues the longest of the written files has. `.srt` and `.vtt` can have fewer than `prepared`, because the same text
    /// at the same time is one cue there.
    /// - Parameter drawsASS: Whether `.ass` or `.sup` is written, which have every cue.
    public static func writtenCueCount(
        _ prepared: [ExportableSubtitleCue], drawsASS: Bool, srt: Bool, vtt: Bool, timingOffsetMs: Int = 0
    ) -> Int {
        guard !drawsASS, srt || vtt else { return prepared.count }
        return max(
            srt ? SRTExporter.entries(of: prepared, timingOffsetMs: timingOffsetMs).count : 0,
            vtt ? VTTExporter.entries(of: prepared, timingOffsetMs: timingOffsetMs).count : 0
        )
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
            options.exportVTT = format == .vtt
            options.exportReleaseNotes = false
        }
        if options.isAIDraft {
            options.exportSRT = false
            options.exportVTT = false
            options.exportReleaseNotes = false
        }
        guard options.exportSRT || options.exportASS || options.exportVTT || options.exportReleaseNotes else {
            throw SubtitleExportError.noFormatsSelected
        }

        let exportable = preparedCues(cues, cleanup: options.cleanup)
        try Task.checkCancellation()
        let skippedNoiseCount = cues.filter(\.isNoise).count
        if (options.exportSRT || options.exportASS || options.exportVTT) && exportable.isEmpty {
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

        let cleanedStem = safeStem(stem)
        func targetURL(ext: String, isReleaseNotes: Bool = false) -> URL {
            var ctx = options.filenameContext ?? ExportFilenameContext(
                show: options.presetName.isEmpty ? options.title : options.presetName,
                episodeNumber: ExportFilenameContext.inferEpisodeNumber(from: options.title, fallbackStem: cleanedStem),
                group: options.staffCredits?.groupName ?? "",
                lang: format.isStandalone ? "en" : "",
                track: "English",
                stem: cleanedStem,
                ext: ext,
                isStandalone: format.isStandalone,
                isReleaseNotes: isReleaseNotes
            )
            ctx.stem = cleanedStem
            ctx.ext = ext
            ctx.isStandalone = format.isStandalone
            ctx.isReleaseNotes = isReleaseNotes
            if format.isStandalone && ctx.lang.isEmpty { ctx.lang = "en" }
            let template = options.filenameTemplate ?? ExportFilenameTemplate()
            return template.resolveURL(in: directory, context: ctx)
        }

        let outputs = [
            options.exportSRT ? targetURL(ext: "srt") : nil,
            options.exportASS ? targetURL(ext: "ass") : nil,
            options.exportVTT ? targetURL(ext: "vtt") : nil,
            options.exportReleaseNotes ? targetURL(ext: "md", isReleaseNotes: true) : nil,
        ].compactMap { $0 }
        try ExportFileSafety.validate(outputs, protecting: options.protectedInputURLs)

        var srtURL: URL?
        var assURL: URL?
        var vttURL: URL?
        var notesURL: URL?

        if options.exportSRT {
            let target = targetURL(ext: "srt")
            let content = SRTExporter.render(exportable, timingOffsetMs: options.assStyle.globalTimingOffsetMs)
            try writeUTF8(content, to: target, directoryPath: directory.path, protecting: options.protectedInputURLs)
            srtURL = target
        }

        if options.exportASS {
            let target = targetURL(ext: "ass")
            let content = ASSExporter.render(exportable, options: options)
            try writeUTF8(content, to: target, directoryPath: directory.path, protecting: options.protectedInputURLs)
            assURL = target
        }

        if options.exportVTT {
            let target = targetURL(ext: "vtt")
            let content = VTTExporter.render(exportable, timingOffsetMs: options.assStyle.globalTimingOffsetMs)
            try writeUTF8(content, to: target, directoryPath: directory.path, protecting: options.protectedInputURLs)
            vttURL = target
        }

        if options.exportReleaseNotes {
            let target = targetURL(ext: "md", isReleaseNotes: true)
            let baseNotes = ReleaseNotesBuilder.renderMarkdown(
                jobTitle: options.title,
                presetName: options.presetName,
                sourceLanguage: options.sourceLanguage,
                revisions: revisions
            )
            let withTranslatorNotes = TheaterQCEngine.appendSection(
                TranslatorNotesExporter.renderReleaseNotesMarkdown(notes: options.translatorNotes),
                to: baseNotes
            )
            let content = TheaterQCEngine.appendSection(
                options.releaseNotesAppendix,
                to: withTranslatorNotes
            )
            try writeUTF8(content, to: target, directoryPath: directory.path, protecting: options.protectedInputURLs)
            notesURL = target
        }

        return SubtitleExportResult(
            srtURL: srtURL,
            assURL: assURL,
            vttURL: vttURL,
            releaseNotesURL: notesURL,
            exportedCueCount: writtenCueCount(
                exportable, drawsASS: options.exportASS, srt: options.exportSRT, vtt: options.exportVTT,
                timingOffsetMs: options.assStyle.globalTimingOffsetMs
            ),
            skippedNoiseCount: skippedNoiseCount
        )
    }

    /// Atomic UTF-8 write with the regular-file guard and writable-folder error mapping used by every export.
    public static func writeUTF8(_ string: String, to url: URL, directoryPath: String, protecting inputs: [URL] = []) throws {
        try ExportFileSafety.validate([url], protecting: inputs)
        do {
            let staged = url.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).tmp")
            try Data(string.utf8).write(to: staged, options: .withoutOverwriting)
            defer { try? FileManager.default.removeItem(at: staged) }
            try ExportFileSafety.validate([url], protecting: inputs)
            guard rename(staged.path, url.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        } catch is CancellationError {
            throw CancellationError()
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
