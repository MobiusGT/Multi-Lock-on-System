import Foundation

/// Advisory-only Stage 3.5 Translation / Idiom QA suggestion persisted to `jobs/<jobID>/stage35/qa.json`.
/// Never auto-mutates `SubtitleCue.editedText`.
public struct CachedStage35QASuggestion: Identifiable, Equatable, Codable, Sendable {
    public var id: String { cueID }
    public var cueID: String
    public var originalEnglish: String
    public var alignedSourceSTT: String
    public var suggestedRevision: String
    public var rationale: String
    public var isAIGenerated: Bool
    public var speakerLabel: String?

    public init(
        cueID: String,
        originalEnglish: String,
        alignedSourceSTT: String,
        suggestedRevision: String,
        rationale: String,
        isAIGenerated: Bool = true,
        speakerLabel: String? = nil
    ) {
        self.cueID = cueID
        self.originalEnglish = originalEnglish
        self.alignedSourceSTT = alignedSourceSTT
        self.suggestedRevision = suggestedRevision
        self.rationale = rationale
        self.isAIGenerated = isAIGenerated
        self.speakerLabel = speakerLabel
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cueID = try c.decode(String.self, forKey: .cueID)
        originalEnglish = try c.decode(String.self, forKey: .originalEnglish)
        alignedSourceSTT = try c.decodeIfPresent(String.self, forKey: .alignedSourceSTT) ?? ""
        suggestedRevision = try c.decode(String.self, forKey: .suggestedRevision)
        rationale = try c.decodeIfPresent(String.self, forKey: .rationale) ?? ""
        isAIGenerated = try c.decodeIfPresent(Bool.self, forKey: .isAIGenerated) ?? true
        speakerLabel = try c.decodeIfPresent(String.self, forKey: .speakerLabel)
    }
}

/// One user-accepted translation revision logged for `<filename>_release_notes.md`.
public struct TranslationRevisionEntry: Identifiable, Equatable, Codable, Sendable {
    public var id: UUID
    public var cueID: UUID
    public var timestampMs: Int
    public var originalText: String
    public var revisedText: String
    public var audioContext: String
    public var rationale: String
    public var recordedAt: Date

    public init(
        id: UUID = UUID(),
        cueID: UUID,
        timestampMs: Int,
        originalText: String,
        revisedText: String,
        audioContext: String,
        rationale: String,
        recordedAt: Date = Date.now
    ) {
        self.id = id
        self.cueID = cueID
        self.timestampMs = max(0, timestampMs)
        self.originalText = originalText
        self.revisedText = revisedText
        self.audioContext = audioContext
        self.rationale = rationale
        self.recordedAt = recordedAt
    }
}

/// Renders clean, diff-friendly `<filename>_release_notes.md` Markdown tables for accepted
/// translation revisions without altering verbatim rips unless the user explicitly accepts an edit.
public enum ReleaseNotesBuilder: Sendable {
    public static func releaseNotesFilename(forVideoPath videoPath: String) -> String {
        let url = URL(fileURLWithPath: videoPath)
        let stem = url.deletingPathExtension().lastPathComponent
        let safeStem = stem.isEmpty ? "subtitles" : stem
        return "\(safeStem)_release_notes.md"
    }

    public static func formatTimestamp(_ ms: Int) -> String {
        let clamped = max(0, ms)
        let hours = clamped / 3_600_000
        let minutes = (clamped % 3_600_000) / 60_000
        let seconds = (clamped % 60_000) / 1_000
        let millis = clamped % 1_000
        return String(format: "%02d:%02d:%02d.%03d", hours, minutes, seconds, millis)
    }

    public static func renderMarkdown(
        jobTitle: String,
        presetName: String = "",
        sourceLanguage: String = "jpn",
        revisions: [TranslationRevisionEntry]
    ) -> String {
        let ordered = revisions.sorted { lhs, rhs in
            if lhs.timestampMs != rhs.timestampMs { return lhs.timestampMs < rhs.timestampMs }
            return lhs.recordedAt < rhs.recordedAt
        }

        var lines: [String] = [
            "# Translation Release Notes — \(jobTitle)",
            "",
        ]
        if !presetName.isEmpty {
            lines.append("- **Show Preset:** \(presetName)")
        }
        lines.append("- **Source Audio Language:** `\(sourceLanguage)`")
        lines.append("- **Approved Translation Revisions:** \(ordered.count)")
        lines.append("")

        if ordered.isEmpty {
            lines.append("_No translation revisions were applied. Subtitles reflect verbatim OCR output._")
            lines.append("")
            return lines.joined(separator: "\n")
        }

        lines.append("| Timestamp | Original | Revised | Source Audio Context | Rationale |")
        lines.append("| --- | --- | --- | --- | --- |")

        for rev in ordered {
            let ts = "`\(formatTimestamp(rev.timestampMs))`"
            let orig = escapeCell(rev.originalText)
            let revised = escapeCell(rev.revisedText)
            let audio = escapeCell(rev.audioContext)
            let why = escapeCell(rev.rationale)
            lines.append("| \(ts) | \(orig) | \(revised) | \(audio) | \(why) |")
        }
        lines.append("")
        return lines.joined(separator: "\n")
    }

    private static func escapeCell(_ text: String) -> String {
        text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "\r\n", with: "<br>")
            .replacingOccurrences(of: "\n", with: "<br>")
    }
}
