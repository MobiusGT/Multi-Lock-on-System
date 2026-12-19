import Foundation

// MARK: - 12-15a Theater QC Notes

/// What a Theater QC note is about. Titles and symbols are shown in the QC Notes drawer and composer.
public enum TheaterQCCategory: String, CaseIterable, Codable, Equatable, Identifiable, Sendable {
    case typo
    case timing
    case honorifics
    case sign
    case translation
    case other

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .typo: "Typo"
        case .timing: "Timing"
        case .honorifics: "Honorifics"
        case .sign: "Sign"
        case .translation: "Translation"
        case .other: "Other"
        }
    }

    public var symbolName: String {
        switch self {
        case .typo: "textformat.abc.dottedunderline"
        case .timing: "timer"
        case .honorifics: "person.text.rectangle"
        case .sign: "signpost.right"
        case .translation: "character.bubble"
        case .other: "ellipsis.circle"
        }
    }
}

/// One timestamped note logged while watching an episode or Sub Compare session in Theater QC.
public struct TheaterQCNote: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// Normalized zero-based playhead time the note was logged at.
    public var timestampMs: Int
    /// `SubtitleCue.uid` (job) or `SubCompareRow.id` (Sub Compare) active at `timestampMs`.
    public var cueID: UUID?
    public var cueTextSnapshot: String
    public var category: TheaterQCCategory
    public var note: String
    /// Track shown when the note was logged, for example `English (Honorifics)` or `Master`.
    public var activeTrackLabel: String
    /// `qc_frames/<file>.png` relative to the note store directory.
    public var frameSnapshotRelativePath: String?
    public var createdAt: Date
    public var isResolved: Bool

    public init(
        id: UUID = UUID(),
        timestampMs: Int,
        cueID: UUID? = nil,
        cueTextSnapshot: String = "",
        category: TheaterQCCategory = .other,
        note: String,
        activeTrackLabel: String = "",
        frameSnapshotRelativePath: String? = nil,
        createdAt: Date = .now,
        isResolved: Bool = false
    ) {
        self.id = id
        self.timestampMs = max(0, timestampMs)
        self.cueID = cueID
        self.cueTextSnapshot = cueTextSnapshot
        self.category = category
        self.note = note
        self.activeTrackLabel = activeTrackLabel
        self.frameSnapshotRelativePath = frameSnapshotRelativePath
        self.createdAt = Self.millisecondPrecision(createdAt)
        self.isResolved = isResolved
    }

    /// The note store keeps millisecond ISO 8601 dates, so notes compare equal after a reload.
    static func millisecondPrecision(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 1_000).rounded() / 1_000)
    }

    private enum CodingKeys: String, CodingKey {
        case id, timestampMs, cueID, cueTextSnapshot, category, note, activeTrackLabel
        case frameSnapshotRelativePath, createdAt, isResolved
    }

    /// Tolerates notes written by newer builds: unknown categories read as `.other`.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        timestampMs = max(0, try c.decode(Int.self, forKey: .timestampMs))
        cueID = try c.decodeIfPresent(UUID.self, forKey: .cueID)
        cueTextSnapshot = try c.decodeIfPresent(String.self, forKey: .cueTextSnapshot) ?? ""
        let rawCategory = try c.decodeIfPresent(String.self, forKey: .category) ?? ""
        category = TheaterQCCategory(rawValue: rawCategory) ?? .other
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        activeTrackLabel = try c.decodeIfPresent(String.self, forKey: .activeTrackLabel) ?? ""
        frameSnapshotRelativePath = try c.decodeIfPresent(String.self, forKey: .frameSnapshotRelativePath)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt).map(Self.millisecondPrecision) ?? .distantPast
        isResolved = try c.decodeIfPresent(Bool.self, forKey: .isResolved) ?? false
    }
}

// MARK: - Live A/B Slot Payloads

/// PsychoFrame's two live `.ass` slots: `a` is `.primary`, `b` is `.secondary`.
public enum TheaterSlotPosition: String, CaseIterable, Codable, Sendable {
    case a
    case b

    public var other: Self { self == .a ? .b : .a }
}

/// One cue's on-screen interval in a Theater slot, shifted by the export's global timing offset.
public struct TheaterQCCueSpan: Equatable, Sendable {
    /// `SubtitleCue.uid` or `SubCompareRow.id`, or nil when the source id is not a UUID.
    public var id: UUID?
    public var startMs: Int
    public var endMs: Int
    public var text: String

    public init(id: UUID?, startMs: Int, endMs: Int, text: String) {
        self.id = id
        self.startMs = startMs
        self.endMs = endMs
        self.text = text
    }
}

/// A complete `.ass` script for one live slot, plus the spans used to match the cue under the playhead.
public struct TheaterTrackSlot: Equatable, Sendable {
    public var label: String
    public var badge: String
    public var script: String
    public var cues: [TheaterQCCueSpan]

    /// `English (Honorifics) [enm]`, `Master [A]`.
    public var pillTitle: String { "\(label) [\(badge)]" }

    public init(label: String, badge: String, script: String, cues: [TheaterQCCueSpan]) {
        self.label = label
        self.badge = badge
        self.script = script
        self.cues = cues
    }
}

/// Reference track for Sub Compare's Master vs. Reference pair. Ids are `SubCompareRow.id` strings.
public struct TheaterReferenceTrack: Sendable {
    public var label: String
    public var cues: [HonorificsExportCue]

    public init(label: String, cues: [HonorificsExportCue]) {
        self.label = label
        self.cues = cues
    }
}

/// Slot A and optional Slot B payloads for PsychoFrame's dual live `.ass` slots.
///
/// Both scripts share one `SubtitleExportOptions`, so `ShowPresetASSStyleProfile` typography,
/// PlayRes/LayoutRes and any OP/ED or Karaoke merges match the export exactly.
public struct TheaterTrackSlotPair: Equatable, Sendable {
    public enum Source: String, Equatable, Sendable {
        /// `eng` (No Honorifics) vs. `enm` (Honorifics).
        case honorifics
        /// Sub Compare Master vs. one reference track.
        case masterReference
        /// One slot only.
        case single
    }

    public var source: Source
    public var a: TheaterTrackSlot
    public var b: TheaterTrackSlot?
    /// The slot shown first: `enm` when the show keeps honorifics, otherwise A.
    public var preferred: TheaterSlotPosition

    public var hasSlotB: Bool { b != nil }
    public var positions: [TheaterSlotPosition] { b == nil ? [.a] : [.a, .b] }

    public init(source: Source, a: TheaterTrackSlot, b: TheaterTrackSlot? = nil, preferred: TheaterSlotPosition = .a) {
        self.source = source
        self.a = a
        self.b = b
        self.preferred = b == nil ? .a : preferred
    }

    public func slot(_ position: TheaterSlotPosition) -> TheaterTrackSlot {
        position == .b ? (b ?? a) : a
    }

    /// Builds the pair the export would produce. Honorific variants take priority; a non-empty
    /// `reference` gives Master vs. Reference; otherwise one slot. Returns nil with nothing to show.
    public static func make(
        master: [HonorificsExportCue],
        reference: TheaterReferenceTrack? = nil,
        masterLabel: String = "Master",
        masterBadge: String = "A",
        engine: HonorificsExportEngine = .init(),
        options: SubtitleExportOptions = .init()
    ) throws -> TheaterTrackSlotPair? {
        let offset = options.assStyle.globalTimingOffsetMs
        let masterIDs = master.filter(isExportable).map(\.id)
        let analysis = try engine.analyze(master)
        try Task.checkCancellation()

        if analysis.hasHonorificVariants {
            let rendered = try analysis.renderASS(options: options)
            let slots = rendered.map { track, script in
                TheaterTrackSlot(
                    label: track.title, badge: track.languageCode, script: script,
                    cues: spans(track.cues, ids: masterIDs, offsetMs: offset)
                )
            }
            guard let first = slots.first else { return nil }
            return TheaterTrackSlotPair(
                source: .honorifics, a: first, b: slots.dropFirst().first,
                preferred: analysis.recommendedDefaultTrack == .enm ? .b : .a
            )
        }

        guard let base = analysis.tracks.first,
              let masterScript = render(base.cues, options: options) else { return nil }
        let masterSpans = spans(base.cues, ids: masterIDs, offsetMs: offset)
        try Task.checkCancellation()

        if let reference {
            let usable = reference.cues.filter(isExportable)
            if let referenceScript = render(usable.map(\.cue), options: options) {
                return TheaterTrackSlotPair(
                    source: .masterReference,
                    a: TheaterTrackSlot(label: masterLabel, badge: "A", script: masterScript, cues: masterSpans),
                    b: TheaterTrackSlot(
                        label: reference.label, badge: "B", script: referenceScript,
                        cues: spans(usable.map(\.cue), ids: usable.map(\.id), offsetMs: offset)
                    )
                )
            }
        }
        return TheaterTrackSlotPair(
            source: .single,
            a: TheaterTrackSlot(label: masterLabel, badge: masterBadge, script: masterScript, cues: masterSpans)
        )
    }

    /// Same rule as the honorifics engine: noise and blank text never export.
    private static func isExportable(_ input: HonorificsExportCue) -> Bool {
        !input.cue.isNoise && !input.cue.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func render(_ cues: [ExportableSubtitleCue], options: SubtitleExportOptions) -> String? {
        let prepared = SubtitleExporter.preparedCues(cues, cleanup: options.cleanup)
        return prepared.isEmpty ? nil : ASSExporter.render(prepared, options: options)
    }

    /// Track cues mirror the exportable inputs in order, so ids pair up by position.
    private static func spans(_ cues: [ExportableSubtitleCue], ids: [String], offsetMs: Int) -> [TheaterQCCueSpan] {
        let paired = cues.count == ids.count
        return cues.enumerated().map { offset, cue in
            TheaterQCCueSpan(
                id: paired ? UUID(uuidString: ids[offset]) : nil,
                startMs: max(0, cue.startMs + offsetMs),
                endMs: max(0, cue.endMs + offsetMs),
                text: cue.text
            )
        }
        .sorted { $0.startMs == $1.startMs ? $0.endMs < $1.endMs : $0.startMs < $1.startMs }
    }
}

// MARK: - Cue Matching & Release Notes Formatting

public enum TheaterQCEngine {
    /// A note logged just before a cue appears or just after it clears still belongs to it.
    public static let matchToleranceMs = 250
    /// Flag reason added to a job cue when a QC note sends it to Flagged Review.
    public static let flagReason = "Theater QC"
    public static let markdownHeading = "## Theater QC Notes"

    /// The cue on screen at `ms`, or the nearest cue within `toleranceMs`. Among overlapping cues the
    /// most recently started one wins. End times are exclusive, so a boundary belongs to the next cue.
    public static func matchActiveCue(
        atMs ms: Int,
        in cues: [TheaterQCCueSpan],
        toleranceMs: Int = matchToleranceMs
    ) -> TheaterQCCueSpan? {
        var best: (span: TheaterQCCueSpan, distance: Int)?
        for span in cues {
            let end = max(span.startMs, span.endMs)
            let distance = if ms < span.startMs {
                span.startMs - ms
            } else if ms < end {
                0
            } else {
                ms - end + 1
            }
            guard distance <= max(0, toleranceMs) else { continue }
            if let current = best {
                let closer = distance < current.distance
                let laterStart = distance == 0 && current.distance == 0 && span.startMs > current.span.startMs
                guard closer || laterStart else { continue }
            }
            best = (span, distance)
        }
        return best?.span
    }

    public static func formatTimestamp(_ ms: Int) -> String {
        ReleaseNotesBuilder.formatTimestamp(ms)
    }

    /// A `## Theater QC Notes` Markdown table for `<filename>_release_notes.md`, in timestamp order.
    /// Returns an empty string when no note qualifies, so appending it changes nothing.
    public static func formatMarkdownSection(notes: [TheaterQCNote], includeResolved: Bool = true) -> String {
        let selected = notes
            .filter { includeResolved || !$0.isResolved }
            .sorted { $0.timestampMs == $1.timestampMs ? $0.createdAt < $1.createdAt : $0.timestampMs < $1.timestampMs }
        guard !selected.isEmpty else { return "" }

        let resolved = selected.count(where: \.isResolved)
        var lines = [markdownHeading, ""]
        lines.append(
            resolved > 0
                ? "- **QC Notes:** \(selected.count) (\(resolved) resolved)"
                : "- **Open QC Notes:** \(selected.count)"
        )
        lines.append("")
        lines.append("| Timestamp | Category | Track | Cue | Note |")
        lines.append("| --- | --- | --- | --- | --- |")
        for note in selected {
            let category = note.isResolved ? "\(note.category.title) (Resolved)" : note.category.title
            let cue = escapeCell(clipped(note.cueTextSnapshot))
            let cells = [
                "`\(formatTimestamp(note.timestampMs))`",
                category,
                escapeCell(note.activeTrackLabel).nonEmpty ?? "—",
                cue.nonEmpty ?? "—",
                escapeCell(note.note).nonEmpty ?? "—",
            ]
            lines.append("| " + cells.joined(separator: " | ") + " |")
        }
        lines.append("")
        return lines.joined(separator: "\n")
    }

    /// Appends `section` after one blank line. An empty section returns `markdown` unchanged.
    public static func appendSection(_ section: String, to markdown: String) -> String {
        guard !section.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return markdown }
        var base = markdown
        if !base.isEmpty, !base.hasSuffix("\n") { base += "\n" }
        if !base.isEmpty, !base.hasSuffix("\n\n") { base += "\n" }
        return base + section
    }

    /// Mirrors `ReleaseNotesBuilder` cell escaping so a pipe or newline cannot break the table.
    static func escapeCell(_ text: String) -> String {
        text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "\r\n", with: "<br>")
            .replacingOccurrences(of: "\n", with: "<br>")
            .replacingOccurrences(of: "\r", with: "<br>")
    }

    private static func clipped(_ text: String, limit: Int = 120) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        return String(trimmed.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

// MARK: - Per-Job / Per-Session Note Store

public enum TheaterQCNoteStoreError: Error, Equatable, LocalizedError, Sendable {
    case unsafeFrameFilename(String)
    case invalidPNG
    case unsafeNotesFile

    public var errorDescription: String? {
        switch self {
        case .unsafeFrameFilename(let name): "“\(name)” isn’t a safe frame grab filename."
        case .invalidPNG: "The frame grab isn’t a valid PNG image."
        case .unsafeNotesFile: "The QC notes file isn’t a regular file."
        }
    }
}

/// Atomic JSON persistence for one job's or Sub Compare session's Theater QC notes, with frame grabs in
/// `qc_frames/`. Jobs and sessions share the Projects/<id>/ layout.
public struct TheaterQCNoteStore: Equatable, Sendable {
    public static let notesFilename = "theater_qc_notes.json"
    public static let framesFolderName = "qc_frames"
    static let notesFileLimit = 16 * 1024 * 1024
    static let frameFileLimit = 25 * 1024 * 1024

    public let directory: URL
    private let project: ProjectStorageLayout.Project?

    public init(directory: URL) {
        self.directory = directory
        self.project = nil
    }

    init(project: ProjectStorageLayout.Project) {
        self.project = project
        self.directory = project.path(.theaterQC)
    }

    public static func forJob(_ jobUID: UUID, rootDirectory: URL) -> Self {
        ProjectStorageLayout(baseURL: rootDirectory).project(jobUID).theaterQC
    }

    public static func forSubCompareSession(_ sessionID: UUID, rootDirectory: URL) -> Self {
        ProjectStorageLayout(baseURL: rootDirectory).project(sessionID).theaterQC
    }

    public var notesURL: URL { directory.appending(path: Self.notesFilename, directoryHint: .notDirectory) }
    public var framesDirectory: URL { project?.path(.frames) ?? directory.appending(path: Self.framesFolderName, directoryHint: .isDirectory) }

    private func prepare(frames: Bool = false, create: Bool = false) throws {
        if let project {
            _ = try project.directory(for: frames ? .frames : .theaterQC, create: create)
        } else {
            try ProjectStorageLayout.checkDirectory(frames ? framesDirectory : directory, create: create)
        }
    }

    // MARK: Notes

    /// Notes in timestamp order. A missing file is an empty list.
    public func load() throws -> [TheaterQCNote] {
        try prepare()
        guard SafeFiles.regular(notesURL, limit: Self.notesFileLimit, allowMissing: true) else {
            throw TheaterQCNoteStoreError.unsafeNotesFile
        }
        guard FileManager.default.fileExists(atPath: notesURL.path) else { return [] }
        let data = try SafeFiles.read(notesURL, limit: Self.notesFileLimit)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom(Self.decodeDate)
        return Self.ordered(try decoder.decode([TheaterQCNote].self, from: data))
    }

    /// Writes every note atomically (owner read/write only).
    public func save(_ notes: [TheaterQCNote]) throws {
        try prepare(create: true)
        guard SafeFiles.regular(notesURL, limit: Int.max, allowMissing: true) else {
            throw TheaterQCNoteStoreError.unsafeNotesFile
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .custom(Self.encodeDate)
        try encoder.encode(Self.ordered(notes)).write(to: notesURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: notesURL.path)
    }

    /// Load, transform and save in one step. Returns the saved notes.
    @discardableResult
    public func update(_ transform: ([TheaterQCNote]) -> [TheaterQCNote]) throws -> [TheaterQCNote] {
        let next = Self.ordered(transform(try load()))
        try save(next)
        return next
    }

    /// Inserts `note`, replacing any note with the same id.
    @discardableResult
    public func append(_ note: TheaterQCNote) throws -> [TheaterQCNote] {
        try update { $0.filter { $0.id != note.id } + [note] }
    }

    @discardableResult
    public func delete(id: UUID) throws -> [TheaterQCNote] {
        try update { $0.filter { $0.id != id } }
    }

    @discardableResult
    public func setResolved(_ resolved: Bool, id: UUID) throws -> [TheaterQCNote] {
        try update { notes in
            notes.map { note in
                var copy = note
                if copy.id == id { copy.isResolved = resolved }
                return copy
            }
        }
    }

    private static let dateStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    /// Writes the rounded millisecond explicitly: ISO 8601 formatting truncates, so `.123` stored as
    /// `.12299…` would otherwise reload as `.122`.
    private static func encodeDate(_ date: Date, to encoder: any Encoder) throws {
        let total = Int64((date.timeIntervalSince1970 * 1_000).rounded())
        var (seconds, millis) = total.quotientAndRemainder(dividingBy: 1_000)
        if millis < 0 {
            seconds -= 1
            millis += 1_000
        }
        let whole = Date(timeIntervalSince1970: Double(seconds)).formatted(Date.ISO8601FormatStyle())
        var container = encoder.singleValueContainer()
        guard whole.hasSuffix("Z") else { return try container.encode(date.formatted(dateStyle)) }
        try container.encode(whole.dropLast() + "." + String(format: "%03lld", millis) + "Z")
    }

    /// Reads millisecond ISO 8601 dates, and whole-second ones written by hand.
    private static func decodeDate(from decoder: any Decoder) throws -> Date {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        if let date = try? dateStyle.parse(raw) { return date }
        if let date = try? Date.ISO8601FormatStyle().parse(raw) { return date }
        throw DecodingError.dataCorruptedError(in: container, debugDescription: "“\(raw)” isn’t an ISO 8601 date.")
    }

    public static func ordered(_ notes: [TheaterQCNote]) -> [TheaterQCNote] {
        notes.sorted { $0.timestampMs == $1.timestampMs ? $0.createdAt < $1.createdAt : $0.timestampMs < $1.timestampMs }
    }

    // MARK: Frame Grabs

    /// `qc_<timestampMs>_<noteID>.png`.
    public static func frameFilename(noteID: UUID, timestampMs: Int) -> String {
        "qc_\(max(0, timestampMs))_\(noteID.uuidString).png"
    }

    /// Plain ASCII names ending in `.png`, with no separators, parent references or hidden files.
    public static func isSafeFrameFilename(_ filename: String) -> Bool {
        guard filename.count <= 128, !filename.hasPrefix("."), !filename.contains(".."),
              filename.lowercased().hasSuffix(".png") else { return false }
        return filename.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || "._-".unicodeScalars.contains(scalar))
        }
    }

    /// Resolves `qc_frames/<file>.png` inside this store, or nil for anything that could escape it.
    public func frameURL(relativePath: String) -> URL? {
        let parts = relativePath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, parts[0] == Self.framesFolderName, Self.isSafeFrameFilename(parts[1]) else { return nil }
        guard (try? prepare(frames: true)) != nil,
              let file = SafeFiles.child(framesDirectory, filename: parts[1], extensions: ["png"]),
              SafeFiles.regular(file, limit: Self.frameFileLimit, allowMissing: true) else { return nil }
        return file
    }

    /// The file name part of a validated relative frame path.
    public func frameFilename(relativePath: String) -> String? {
        frameURL(relativePath: relativePath)?.lastPathComponent
    }

    /// Writes PNG bytes to `qc_frames/<filename>` atomically and returns the relative path to store.
    @discardableResult
    public func writeFrame(pngData: Data, filename: String) throws -> String {
        guard Self.isSafeFrameFilename(filename) else { throw TheaterQCNoteStoreError.unsafeFrameFilename(filename) }
        guard pngData.count <= Self.frameFileLimit,
              pngData.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) else {
            throw TheaterQCNoteStoreError.invalidPNG
        }
        try prepare(frames: true, create: true)
        let relative = "\(Self.framesFolderName)/\(filename)"
        guard let url = frameURL(relativePath: relative),
              SafeFiles.regular(url, limit: Int.max, allowMissing: true) else {
            throw TheaterQCNoteStoreError.unsafeFrameFilename(filename)
        }
        try pngData.write(to: url, options: .atomic)
        return relative
    }

    /// Removes a frame grab. Unsafe or missing paths are ignored.
    public func removeFrame(relativePath: String) {
        guard let url = frameURL(relativePath: relativePath),
              SafeFiles.regular(url, limit: Self.frameFileLimit) else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
