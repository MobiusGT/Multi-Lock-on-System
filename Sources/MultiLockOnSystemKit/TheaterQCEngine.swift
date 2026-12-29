import CoreGraphics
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

/// Where the exported `.ass` draws a cue. Letterbox bands and click targets both follow it.
public enum TheaterQCCuePlacement: Equatable, Sendable {
    /// `\an2` dialogue.
    case bottom
    /// `\an8` lines.
    case top
    /// A positioned sign. `x` and `y` are its normalized `\an5\pos` center.
    case sign(x: Double, y: Double)

    init(_ cue: ExportableSubtitleCue) {
        if cue.isTypeset, let bounds = cue.typesetBounds?.clamped(minimum: 0.01) {
            self = .sign(x: bounds.x + bounds.width / 2, y: bounds.y + bounds.height / 2)
        } else {
            self = cue.zone == .top ? .top : .bottom
        }
    }

    public var horizontal: Double { anchor.x }

    /// Normalized point the text gathers around.
    var anchor: CGPoint {
        switch self {
        case .bottom: CGPoint(x: 0.5, y: 0.9)
        case .top: CGPoint(x: 0.5, y: 0.08)
        case .sign(let x, let y): CGPoint(x: x, y: y)
        }
    }
}

/// One clickable line: a cue's own text, or the second speaker of a dual-speaker cue.
public struct TheaterQCCueLine: Equatable, Identifiable, Sendable {
    public struct ID: Hashable, Sendable {
        public var cueID: UUID?
        public var startMs: Int
        public var text: String
        public var isSecondary: Bool
    }

    public var cueID: UUID?
    public var startMs: Int
    public var text: String
    public var placement: TheaterQCCuePlacement
    public var isItalic: Bool
    public var isSecondary: Bool

    public var id: ID { ID(cueID: cueID, startMs: startMs, text: cueID == nil ? text : "", isSecondary: isSecondary) }
    /// The line as people read it: no override tags, real line breaks.
    public var visibleText: String { SubtitleRewrapper.visibleText(text) }
}

/// One cue's on-screen interval in a Theater slot, shifted by the export's global timing offset.
public struct TheaterQCCueSpan: Equatable, Sendable {
    /// `SubtitleCue.uid` or `SubCompareRow.id`, or nil when the source id is not a UUID.
    public var id: UUID?
    public var startMs: Int
    public var endMs: Int
    public var text: String
    /// The second speaker, only when it exports as a line of its own.
    public var secondaryText: String
    public var placement: TheaterQCCuePlacement
    public var isItalic: Bool

    public init(
        id: UUID?, startMs: Int, endMs: Int, text: String, secondaryText: String = "",
        placement: TheaterQCCuePlacement = .bottom, isItalic: Bool = false
    ) {
        self.id = id
        self.startMs = startMs
        self.endMs = endMs
        self.text = text
        self.secondaryText = secondaryText
        self.placement = placement
        self.isItalic = isItalic
    }

    /// The cue as its track exports it.
    public init(_ cue: ExportableSubtitleCue, id: UUID?, offsetMs: Int = 0) {
        self.init(
            id: id, startMs: max(0, cue.startMs + offsetMs), endMs: max(0, cue.endMs + offsetMs), text: cue.text,
            secondaryText: cue.isDualSpeaker && !cue.isTypeset && !cue.text.contains(cue.secondaryText) ? cue.secondaryText : "",
            placement: TheaterQCCuePlacement(cue), isItalic: cue.isItalic
        )
    }

    public var lines: [TheaterQCCueLine] {
        [(text, false), (secondaryText, true)].filter { !$0.0.isEmpty }.map { text, isSecondary in
            TheaterQCCueLine(
                cueID: id, startMs: startMs, text: text, placement: placement,
                isItalic: isItalic, isSecondary: isSecondary
            )
        }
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

    /// `eng` and `enm`, or `Master` and `Reference`. Full names belong in a tooltip.
    public func shortTitle(_ position: TheaterSlotPosition) -> String {
        guard source == .masterReference else { return slot(position).badge }
        return position == .b ? "Reference" : "Master"
    }

    /// Updates one cue's shown text before its script is rendered again.
    public mutating func setText(_ text: String, cueID: UUID, isSecondary: Bool, at position: TheaterSlotPosition) {
        func update(_ slot: inout TheaterTrackSlot) {
            guard let index = slot.cues.firstIndex(where: { $0.id == cueID }) else { return }
            if isSecondary { slot.cues[index].secondaryText = text } else { slot.cues[index].text = text }
        }
        if position == .b, var slot = b {
            update(&slot)
            b = slot
        } else {
            update(&a)
        }
    }

    /// Takes a deleted cue, or one of its two speakers, out of both slots before their scripts are rendered again.
    /// A reference track keeps its own lines.
    public mutating func removeLine(cueID: UUID, isSecondary: Bool? = nil) {
        func remove(from slot: inout TheaterTrackSlot) {
            guard let index = slot.cues.firstIndex(where: { $0.id == cueID }) else { return }
            switch isSecondary {
            case nil: slot.cues.remove(at: index)
            case true?: slot.cues[index].secondaryText = ""
            case false?:
                slot.cues[index].text = slot.cues[index].secondaryText
                slot.cues[index].secondaryText = ""
            }
        }
        remove(from: &a)
        if source == .honorifics, var slot = b {
            remove(from: &slot)
            b = slot
        }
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
            TheaterQCCueSpan(cue, id: paired ? UUID(uuidString: ids[offset]) : nil, offsetMs: offsetMs)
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

    /// Every cue on screen at `ms`, in start order. End times are exclusive.
    public static func visibleCues(atMs ms: Int, in cues: [TheaterQCCueSpan]) -> [TheaterQCCueSpan] {
        cues.filter { $0.startMs <= ms && ms < $0.endMs }
    }

    /// Normalized click areas for `lines`, matched to the regions libass drew. A line without a drawn
    /// region gets an estimate at its own place, so every visible cue stays clickable.
    public static func clickAreas(for lines: [TheaterQCCueLine], rendered: [CGRect]) -> [CGRect] {
        func distance(_ rect: CGRect, _ anchor: CGPoint) -> Double {
            hypot(rect.midX - anchor.x, rect.midY - anchor.y)
        }
        var areas = [CGRect?](repeating: nil, count: lines.count)
        // Lines that share a place stack: libass keeps the first one nearest its edge.
        var groups: [(anchor: CGPoint, lines: [Int], rects: [CGRect])] = []
        for (index, line) in lines.enumerated() {
            if let group = groups.firstIndex(where: { $0.anchor == line.placement.anchor }) {
                groups[group].lines.append(index)
            } else {
                groups.append((line.placement.anchor, [index], []))
            }
        }
        for rect in rendered where !groups.isEmpty {
            let nearest = groups.indices.min { distance(rect, groups[$0].anchor) < distance(rect, groups[$1].anchor) }!
            groups[nearest].rects.append(rect)
        }
        for group in groups {
            let fromBottom = group.anchor.y > 0.5
            let rects = group.rects.sorted { fromBottom ? $0.maxY > $1.maxY : $0.minY < $1.minY }
            for (offset, rect) in rects.enumerated() {
                let line = group.lines[min(offset, group.lines.count - 1)]
                areas[line] = areas[line]?.union(rect) ?? rect
            }
        }
        return zip(lines, areas).map { line, area in
            if let area { return area }
            let rows = line.visibleText.split(whereSeparator: \.isNewline)
            let width = min(0.9, max(0.08, Double(rows.map(\.count).max() ?? 0) * 0.018))
            let height = 0.075 * Double(max(1, rows.count))
            let anchor = line.placement.anchor
            return CGRect(x: anchor.x - width / 2, y: anchor.y - height / 2, width: width, height: height)
        }
    }

    public static func formatTimestamp(_ ms: Int) -> String {
        ReleaseNotesBuilder.formatTimestamp(ms)
    }

    /// 12-21b compact `MM:SS.t` timestamp for calm transient Theater QC HUD pills (e.g. `04:12.4`).
    public static func formatTenthsTimestamp(_ ms: Int) -> String {
        let clamped = max(0, ms)
        let hours = clamped / 3_600_000
        let minutes = (clamped % 3_600_000) / 60_000
        let seconds = (clamped % 60_000) / 1_000
        let tenths = (clamped % 1_000) / 100
        if hours > 0 {
            return String(format: "%d:%02d:%02d.%d", hours, minutes, seconds, tenths)
        }
        return String(format: "%02d:%02d.%d", minutes, seconds, tenths)
    }

    /// 12-21b Replay -5 s / Skip +5 s clamped target timestamp (always `>= 0` and `<= durationMs` when known).
    public static func replayTargetMs(from currentMs: Int, deltaMs: Int = -5_000, durationMs: Int = 0) -> Int {
        var target = max(0, currentMs + deltaMs)
        if durationMs > 0 {
            target = min(target, durationMs)
        }
        return target
    }

    /// 12-21b Loop Current Cue playback bounds (`[max(0, startMs - paddingMs), endMs + paddingMs]`, clamped to duration).
    public static func loopCueBounds(
        for cue: TheaterQCCueSpan,
        paddingMs: Int = 300,
        durationMs: Int = 0
    ) -> ClosedRange<Int> {
        let pad = max(0, paddingMs)
        let start = max(0, cue.startMs - pad)
        var end = max(start + 100, cue.endMs + pad)
        if durationMs > 0 {
            end = min(end, max(start + 100, durationMs))
        }
        return start...end
    }

    /// 12-21b Pure-Swift `GameController` input-to-command mapping for Theater QC Mode.
    public static func action(for input: TheaterQCGamepadInput) -> TheaterQCGameControllerAction {
        switch input {
        case .buttonA: .playPause
        case .buttonB: .quickMarkNote
        case .buttonX: .flipTrack
        case .buttonY: .toggleLoopCue
        case .leftShoulder: .replayBack5s
        case .rightShoulder: .skipForward5s
        case .dpadLeft: .previousCueOrRange
        case .dpadRight: .nextCueOrRange
        }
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
    static func encodeDate(_ date: Date, to encoder: any Encoder) throws {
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
    static func decodeDate(from decoder: any Decoder) throws -> Date {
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

    // MARK: 12-20a-2 Persisted Viewing Progress

    public static let viewingProgressFilename = "viewing_progress.json"
    static let viewingProgressFileLimit = 4 * 1024 * 1024

    public var viewingProgressURL: URL {
        directory.appending(path: Self.viewingProgressFilename, directoryHint: .notDirectory)
    }

    /// Loads persisted Theater QC viewing progress from `Projects/<id>/theater_qc/viewing_progress.json`.
    /// Returns `nil` when absent; throws on symlinks, hard links, or traversal violations.
    public func loadViewingProgress() throws -> TheaterQCViewingProgress? {
        try prepare()
        guard SafeFiles.regular(viewingProgressURL, limit: Self.viewingProgressFileLimit, allowMissing: true) else {
            throw TheaterQCNoteStoreError.unsafeNotesFile
        }
        guard FileManager.default.fileExists(atPath: viewingProgressURL.path) else { return nil }
        let data = try SafeFiles.read(viewingProgressURL, limit: Self.viewingProgressFileLimit)
        return try JSONDecoder().decode(TheaterQCViewingProgress.self, from: data)
    }

    /// Persists Theater QC viewing progress atomically (`0o600`) under `Projects/<id>/theater_qc/`.
    /// Survives `Clear All Job Cache`.
    public func saveViewingProgress(_ progress: TheaterQCViewingProgress) throws {
        try prepare(create: true)
        guard SafeFiles.regular(viewingProgressURL, limit: Int.max, allowMissing: true) else {
            throw TheaterQCNoteStoreError.unsafeNotesFile
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(progress)
        guard data.count <= Self.viewingProgressFileLimit else {
            throw TheaterQCNoteStoreError.unsafeNotesFile
        }
        try data.write(to: viewingProgressURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: viewingProgressURL.path)
    }

    /// Removes persisted viewing progress if present. Refuses symlinks.
    public func clearViewingProgress() throws {
        try prepare()
        guard SafeFiles.regular(viewingProgressURL, limit: Self.viewingProgressFileLimit, allowMissing: true) else {
            throw TheaterQCNoteStoreError.unsafeNotesFile
        }
        guard FileManager.default.fileExists(atPath: viewingProgressURL.path) else { return }
        try FileManager.default.removeItem(at: viewingProgressURL)
    }
}

// MARK: - 12-20a-2 Theater QC 5-Mode Range Review & Persisted Viewing Progress

/// Five playback scopes for Theater QC Mode.
public enum TheaterQCReviewMode: String, CaseIterable, Codable, Equatable, Hashable, Identifiable, Sendable {
    case entireEpisode
    case changedCuesOnly
    case unresolvedIssues
    case timingChangesOnly
    case typographyChanges

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .entireEpisode: "Entire Episode"
        case .changedCuesOnly: "Changed Cues Only"
        case .unresolvedIssues: "Unresolved Issues"
        case .timingChangesOnly: "Timing Changes Only"
        case .typographyChanges: "Typography Changes"
        }
    }

    public var symbolName: String {
        switch self {
        case .entireEpisode: "film"
        case .changedCuesOnly: "doc.text.magnifyingglass"
        case .unresolvedIssues: "exclamationmark.bubble"
        case .timingChangesOnly: "timer"
        case .typographyChanges: "textformat"
        }
    }

    public var helpText: String {
        switch self {
        case .entireEpisode:
            "Play the entire episode from start to finish."
        case .changedCuesOnly:
            "Review only cues changed since the latest Verified Master, export, or selected checkpoint."
        case .unresolvedIssues:
            "Jump through open Theater QC notes and flagged cues."
        case .timingChangesOnly:
            "Review only cues whose start or end timing changed since the baseline."
        case .typographyChanges:
            "Review cues affected by changed ASS styles, zones, italics, or override tags since the baseline."
        }
    }

    public var requiresBaseline: Bool {
        switch self {
        case .changedCuesOnly, .timingChangesOnly, .typographyChanges: true
        case .entireEpisode, .unresolvedIssues: false
        }
    }
}

/// One merged playback window in a Theater QC review playlist.
public struct TheaterPlaybackRange: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String { "\(startMs)-\(endMs)" }
    public var startMs: Int
    public var endMs: Int
    public var cueIDs: [UUID]
    public var reasonSummary: String

    public var durationMs: Int { max(0, endMs - startMs) }

    public init(startMs: Int, endMs: Int, cueIDs: [UUID] = [], reasonSummary: String = "") {
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.cueIDs = cueIDs
        self.reasonSummary = reasonSummary
    }
}

/// Ordered, non-overlapping playback ranges built for the active `TheaterQCReviewMode`.
public struct TheaterQCReviewPlaylist: Equatable, Sendable {
    public var mode: TheaterQCReviewMode
    public var ranges: [TheaterPlaybackRange]
    public var baselineLabel: String?

    public init(mode: TheaterQCReviewMode, ranges: [TheaterPlaybackRange], baselineLabel: String? = nil) {
        self.mode = mode
        self.ranges = ranges
        self.baselineLabel = baselineLabel
    }

    public var isEmpty: Bool { ranges.isEmpty }
    public var totalDurationMs: Int { ranges.reduce(0) { $0 + $1.durationMs } }

    /// Concise HUD summary, e.g. `4 ranges · 0:38` or `Entire episode`.
    public var summaryText: String {
        if mode == .entireEpisode {
            return totalDurationMs > 0 ? Self.formatDuration(totalDurationMs) : "Entire episode"
        }
        guard !ranges.isEmpty else { return "0 ranges" }
        let unit = ranges.count == 1 ? "range" : "ranges"
        return "\(ranges.count) \(unit) · \(Self.formatDuration(totalDurationMs))"
    }

    public func rangeIndex(atMs ms: Int) -> Int? {
        ranges.firstIndex { ms >= $0.startMs && ms <= $0.endMs }
    }

    public func nextRange(afterMs ms: Int) -> TheaterPlaybackRange? {
        if let idx = rangeIndex(atMs: ms) {
            return idx + 1 < ranges.count ? ranges[idx + 1] : nil
        }
        return ranges.first { $0.startMs > ms }
    }

    public func previousRange(beforeMs ms: Int) -> TheaterPlaybackRange? {
        if let idx = rangeIndex(atMs: ms) {
            if ms - ranges[idx].startMs > 2_000 {
                return ranges[idx]
            }
            return idx > 0 ? ranges[idx - 1] : nil
        }
        return ranges.last { $0.endMs < ms }
    }

    public static func formatDuration(_ ms: Int) -> String {
        let totalSeconds = max(0, Int((Double(ms) / 1_000.0).rounded()))
        let hours = totalSeconds / 3_600
        let minutes = (totalSeconds % 3_600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }
}

/// Pure-Swift inputs for `TheaterQCReviewPlaylistBuilder.build(_:)`.
public struct TheaterQCReviewPlaylistInput: Equatable, Sendable {
    public var mode: TheaterQCReviewMode
    public var currentCues: [CheckpointCueSnapshot]
    public var baselineCues: [CheckpointCueSnapshot]?
    public var baselineStyleProfile: ShowPresetASSStyleProfile?
    public var currentStyleProfile: ShowPresetASSStyleProfile?
    public var baselineLabel: String?
    public var openNotes: [TheaterQCNote]
    public var flaggedCueIDs: Set<UUID>
    public var videoDurationMs: Int
    public var preRollMs: Int
    public var postRollMs: Int
    public var mergeGapMs: Int

    public init(
        mode: TheaterQCReviewMode,
        currentCues: [CheckpointCueSnapshot],
        baselineCues: [CheckpointCueSnapshot]? = nil,
        baselineStyleProfile: ShowPresetASSStyleProfile? = nil,
        currentStyleProfile: ShowPresetASSStyleProfile? = nil,
        baselineLabel: String? = nil,
        openNotes: [TheaterQCNote] = [],
        flaggedCueIDs: Set<UUID> = [],
        videoDurationMs: Int,
        preRollMs: Int = TheaterQCReviewPlaylistBuilder.defaultPreRollMs,
        postRollMs: Int = TheaterQCReviewPlaylistBuilder.defaultPostRollMs,
        mergeGapMs: Int = TheaterQCReviewPlaylistBuilder.defaultMergeGapMs
    ) {
        self.mode = mode
        self.currentCues = currentCues
        self.baselineCues = baselineCues
        self.baselineStyleProfile = baselineStyleProfile
        self.currentStyleProfile = currentStyleProfile
        self.baselineLabel = baselineLabel
        self.openNotes = openNotes
        self.flaggedCueIDs = flaggedCueIDs
        self.videoDurationMs = max(0, videoDurationMs)
        self.preRollMs = max(0, preRollMs)
        self.postRollMs = max(0, postRollMs)
        self.mergeGapMs = max(0, mergeGapMs)
    }
}

/// Pure-Swift range builder for Theater QC's 5 review modes.
/// Reuses `CheckpointDiffEngine` for diffing against Verified Masters, exports, or checkpoints.
public enum TheaterQCReviewPlaylistBuilder: Sendable {
    public static let defaultPreRollMs = 1_500
    public static let defaultPostRollMs = 1_500
    public static let defaultMergeGapMs = 2_000

    public static func build(_ input: TheaterQCReviewPlaylistInput) -> TheaterQCReviewPlaylist {
        let fallbackDuration = max(
            input.videoDurationMs,
            input.currentCues.map(\.endMs).max() ?? 0,
            (input.baselineCues ?? []).map(\.endMs).max() ?? 0
        )

        if input.mode == .entireEpisode {
            let endMs = input.videoDurationMs > 0 ? input.videoDurationMs : fallbackDuration
            let ranges = endMs > 0
                ? [TheaterPlaybackRange(startMs: 0, endMs: endMs, cueIDs: [], reasonSummary: "Entire episode")]
                : []
            return TheaterQCReviewPlaylist(mode: .entireEpisode, ranges: ranges, baselineLabel: input.baselineLabel)
        }

        struct RawSpan {
            let startMs: Int
            let endMs: Int
            let cueID: UUID?
            let reason: String
        }

        var rawSpans: [RawSpan] = []

        switch input.mode {
        case .entireEpisode:
            break

        case .unresolvedIssues:
            let cuesByID = Dictionary(uniqueKeysWithValues: input.currentCues.map { ($0.id, $0) })
            for note in input.openNotes where !note.isResolved {
                if let cid = note.cueID, let cue = cuesByID[cid] {
                    rawSpans.append(RawSpan(startMs: cue.startMs, endMs: cue.endMs, cueID: cid, reason: "Open QC note (\(note.category.title))"))
                } else {
                    rawSpans.append(RawSpan(startMs: note.timestampMs, endMs: note.timestampMs + 1_000, cueID: note.cueID, reason: "Open QC note (\(note.category.title))"))
                }
            }
            for cue in input.currentCues where input.flaggedCueIDs.contains(cue.id) {
                rawSpans.append(RawSpan(startMs: cue.startMs, endMs: cue.endMs, cueID: cue.id, reason: "Flagged cue"))
            }

        case .changedCuesOnly:
            guard let baseline = input.baselineCues else {
                return TheaterQCReviewPlaylist(mode: input.mode, ranges: [], baselineLabel: input.baselineLabel)
            }
            let diff = CheckpointDiffEngine.diff(
                baseline: baseline,
                current: input.currentCues,
                baselineStyleProfile: input.baselineStyleProfile,
                currentStyleProfile: input.currentStyleProfile
            )
            for entry in diff.changes {
                if let cur = entry.current {
                    rawSpans.append(RawSpan(startMs: cur.startMs, endMs: cur.endMs, cueID: cur.id, reason: entry.kind.title))
                } else if let base = entry.baseline {
                    rawSpans.append(RawSpan(startMs: base.startMs, endMs: base.endMs, cueID: base.id, reason: entry.kind.title))
                }
            }

        case .timingChangesOnly:
            guard let baseline = input.baselineCues else {
                return TheaterQCReviewPlaylist(mode: input.mode, ranges: [], baselineLabel: input.baselineLabel)
            }
            let diff = CheckpointDiffEngine.diff(
                baseline: baseline,
                current: input.currentCues,
                baselineStyleProfile: input.baselineStyleProfile,
                currentStyleProfile: input.currentStyleProfile
            )
            for entry in diff.changes where entry.kind == .timingChanged || entry.kind == .textAndTimingChanged {
                if let cur = entry.current {
                    rawSpans.append(RawSpan(startMs: cur.startMs, endMs: cur.endMs, cueID: cur.id, reason: "Timing changed"))
                } else if let base = entry.baseline {
                    rawSpans.append(RawSpan(startMs: base.startMs, endMs: base.endMs, cueID: base.id, reason: "Timing changed"))
                }
            }

        case .typographyChanges:
            guard let baseline = input.baselineCues else {
                return TheaterQCReviewPlaylist(mode: input.mode, ranges: [], baselineLabel: input.baselineLabel)
            }
            let diff = CheckpointDiffEngine.diff(
                baseline: baseline,
                current: input.currentCues,
                baselineStyleProfile: input.baselineStyleProfile,
                currentStyleProfile: input.currentStyleProfile
            )
            let changedRoles = changedStyleRoles(
                baseline: input.baselineStyleProfile,
                current: input.currentStyleProfile
            )
            var includedCueIDs = Set<UUID>()

            for entry in diff.entries {
                guard let cur = entry.current else { continue }
                let hasPresentationAttrChange = entry.attributeChanges.contains {
                    $0 == .italic || $0 == .zone || $0 == .typeset
                }
                let hasOverrideChange: Bool = {
                    guard let base = entry.baseline else { return !overrideBlocks(in: cur.text).isEmpty }
                    return overrideBlocks(in: base.text) != overrideBlocks(in: cur.text)
                }()
                let affectedByStyleProfile = !changedRoles.isEmpty && changedRoles.contains(role(for: cur))

                if hasPresentationAttrChange || hasOverrideChange || affectedByStyleProfile {
                    if includedCueIDs.insert(cur.id).inserted {
                        let reason = affectedByStyleProfile ? "Style profile changed" : "Typography / override changed"
                        rawSpans.append(RawSpan(startMs: cur.startMs, endMs: cur.endMs, cueID: cur.id, reason: reason))
                    }
                }
            }
        }

        guard !rawSpans.isEmpty else {
            return TheaterQCReviewPlaylist(mode: input.mode, ranges: [], baselineLabel: input.baselineLabel)
        }

        let upperBound = input.videoDurationMs > 0 ? input.videoDurationMs : (fallbackDuration + input.postRollMs)
        let expanded = rawSpans
            .map { span -> TheaterPlaybackRange in
                let start = max(0, span.startMs - input.preRollMs)
                let end = min(upperBound, max(start, span.endMs + input.postRollMs))
                return TheaterPlaybackRange(
                    startMs: start,
                    endMs: end,
                    cueIDs: span.cueID.map { [$0] } ?? [],
                    reasonSummary: span.reason
                )
            }
            .sorted { lhs, rhs in
                if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
                return lhs.endMs < rhs.endMs
            }

        var merged: [TheaterPlaybackRange] = []
        for range in expanded {
            if var last = merged.last, range.startMs - last.endMs <= input.mergeGapMs {
                last.endMs = max(last.endMs, range.endMs)
                for cid in range.cueIDs where !last.cueIDs.contains(cid) {
                    last.cueIDs.append(cid)
                }
                if !range.reasonSummary.isEmpty && !last.reasonSummary.contains(range.reasonSummary) {
                    last.reasonSummary = last.reasonSummary.isEmpty
                        ? range.reasonSummary
                        : "\(last.reasonSummary), \(range.reasonSummary)"
                }
                merged[merged.count - 1] = last
            } else {
                merged.append(range)
            }
        }

        return TheaterQCReviewPlaylist(mode: input.mode, ranges: merged, baselineLabel: input.baselineLabel)
    }

    private static func overrideBlocks(in text: String) -> [String] {
        ASSTextLexer.segments(text)
            .filter { $0.kind == .overrideBlock }
            .map(\.text)
    }

    private static func changedStyleRoles(
        baseline: ShowPresetASSStyleProfile?,
        current: ShowPresetASSStyleProfile?
    ) -> Set<ASSStyleRole> {
        guard baseline != current else { return [] }
        let baseProfile = baseline ?? .mlsDefault()
        let curProfile = current ?? .mlsDefault()
        var roles: Set<ASSStyleRole> = []
        for role in ASSStyleRole.allCases {
            if baseProfile[role] != curProfile[role] {
                roles.insert(role)
            }
        }
        return roles
    }

    private static func role(for cue: CheckpointCueSnapshot) -> ASSStyleRole {
        if cue.isTypeset { return .typeset }
        if cue.zone == .top { return .top }
        if cue.secondaryText != nil { return .secondary }
        return .default
    }
}

/// One continuous watched interval in normalized zero-based playback milliseconds.
public struct TheaterWatchedSegment: Codable, Equatable, Hashable, Sendable {
    public var startMs: Int
    public var endMs: Int

    public var durationMs: Int { max(0, endMs - startMs) }

    public init(startMs: Int, endMs: Int) {
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
    }
}

/// Persisted Theater QC viewing progress for one episode/session under `Projects/<id>/theater_qc/`.
/// Never stored in `Cache/`, never invalidates extraction caches or `MasteringFingerprint`.
public struct TheaterQCViewingProgress: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1
    public static let fullViewingThreshold: Double = 0.95

    public var schemaVersion: Int
    public var lastPositionMs: Int
    public var videoDurationMs: Int
    public var watchedSegments: [TheaterWatchedSegment]
    public var explicitlyMarkedComplete: Bool
    public var lastReviewedAtMs: Int64

    public init(
        schemaVersion: Int = TheaterQCViewingProgress.currentSchemaVersion,
        lastPositionMs: Int = 0,
        videoDurationMs: Int = 0,
        watchedSegments: [TheaterWatchedSegment] = [],
        explicitlyMarkedComplete: Bool = false,
        lastReviewedAtMs: Int64 = EpisodeCheckpoint.milliseconds(since1970: .now)
    ) {
        self.schemaVersion = schemaVersion
        self.lastPositionMs = max(0, lastPositionMs)
        self.videoDurationMs = max(0, videoDurationMs)
        self.watchedSegments = Self.coalesced(watchedSegments)
        self.explicitlyMarkedComplete = explicitlyMarkedComplete
        self.lastReviewedAtMs = lastReviewedAtMs
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, lastPositionMs, videoDurationMs, watchedSegments, explicitlyMarkedComplete, lastReviewedAtMs
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            schemaVersion: try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion,
            lastPositionMs: try c.decodeIfPresent(Int.self, forKey: .lastPositionMs) ?? 0,
            videoDurationMs: try c.decodeIfPresent(Int.self, forKey: .videoDurationMs) ?? 0,
            watchedSegments: try c.decodeIfPresent([TheaterWatchedSegment].self, forKey: .watchedSegments) ?? [],
            explicitlyMarkedComplete: try c.decodeIfPresent(Bool.self, forKey: .explicitlyMarkedComplete) ?? false,
            lastReviewedAtMs: try c.decodeIfPresent(Int64.self, forKey: .lastReviewedAtMs) ?? 0
        )
    }

    /// Total unique watched milliseconds after coalescing overlapping segments.
    public var watchedDurationMs: Int {
        Self.coalesced(watchedSegments, mergeGapMs: 0).reduce(0) { $0 + $1.durationMs }
    }

    /// Fraction of `videoDurationMs` covered by watched segments (`0...1`).
    public var watchedFraction: Double {
        guard videoDurationMs > 0 else { return explicitlyMarkedComplete ? 1.0 : 0.0 }
        return min(1.0, max(0.0, Double(watchedDurationMs) / Double(videoDurationMs)))
    }

    /// True once >= 95% of the episode has been watched or the reviewer explicitly confirmed full viewing.
    public var hasCompletedFullViewing: Bool {
        explicitlyMarkedComplete || watchedFraction >= Self.fullViewingThreshold
    }

    /// Records a playback interval and updates `lastPositionMs` & coalesced coverage.
    public mutating func recordPlayback(
        from startMs: Int,
        to endMs: Int,
        videoDurationMs durationMs: Int,
        nowMs: Int64 = EpisodeCheckpoint.milliseconds(since1970: .now)
    ) {
        if durationMs > 0 {
            self.videoDurationMs = durationMs
        }
        let clampedPos = self.videoDurationMs > 0 ? min(max(0, endMs), self.videoDurationMs) : max(0, endMs)
        self.lastPositionMs = clampedPos
        self.lastReviewedAtMs = nowMs

        let lo = max(0, min(startMs, endMs))
        let hi = self.videoDurationMs > 0 ? min(self.videoDurationMs, max(startMs, endMs)) : max(startMs, endMs)
        if hi > lo {
            watchedSegments.append(TheaterWatchedSegment(startMs: lo, endMs: hi))
            watchedSegments = Self.coalesced(watchedSegments)
        }
    }

    /// Coalesces overlapping or adjacent segments within `mergeGapMs` (default 1,000 ms).
    public static func coalesced(
        _ segments: [TheaterWatchedSegment],
        mergeGapMs: Int = 1_000
    ) -> [TheaterWatchedSegment] {
        let sorted = segments
            .filter { $0.endMs > $0.startMs }
            .sorted { lhs, rhs in
                if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
                return lhs.endMs < rhs.endMs
            }
        var result: [TheaterWatchedSegment] = []
        for seg in sorted {
            if var last = result.last, seg.startMs - last.endMs <= max(0, mergeGapMs) {
                last.endMs = max(last.endMs, seg.endMs)
                result[result.count - 1] = last
            } else {
                result.append(seg)
            }
        }
        return result
    }
}

// MARK: - 12-21b GameController Action Mapping (Pure Swift, Zero Hardware Requirement)

public enum TheaterQCGamepadInput: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case buttonA
    case buttonB
    case buttonX
    case buttonY
    case leftShoulder
    case rightShoulder
    case dpadLeft
    case dpadRight
}

public enum TheaterQCGameControllerAction: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case playPause
    case quickMarkNote
    case flipTrack
    case toggleLoopCue
    case replayBack5s
    case skipForward5s
    case previousCueOrRange
    case nextCueOrRange

    public var mappingSummary: String {
        switch self {
        case .playPause: "A: Play / Pause"
        case .quickMarkNote: "B: Quick-Mark Note"
        case .flipTrack: "X: Flip Track (eng / enm)"
        case .toggleLoopCue: "Y: Loop Current Cue"
        case .replayBack5s: "L1: Replay -5 s"
        case .skipForward5s: "R1: Skip +5 s"
        case .previousCueOrRange: "D-Pad Left: Previous Cue / Range"
        case .nextCueOrRange: "D-Pad Right: Next Cue / Range"
        }
    }
}
