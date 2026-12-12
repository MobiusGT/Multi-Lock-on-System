import AppKit
import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Draggable exported subtitle file backed by `Transferable` so users can drag `.srt`, `.ass`,
/// or `_release_notes.md` chips straight out of the Export sheet into Finder, Aegisub, or MKVToolNix.
struct ExportedSubtitleFile: Identifiable, Hashable, Sendable, Transferable {
    let id: URL
    let fileURL: URL
    let formatLabel: String
    let symbol: String

    init(fileURL: URL, formatLabel: String, symbol: String) {
        self.id = fileURL
        self.fileURL = fileURL
        self.formatLabel = formatLabel
        self.symbol = symbol
    }

    var filename: String { fileURL.lastPathComponent }

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: \.fileURL)
        FileRepresentation(exportedContentType: .plainText) { item in
            SentTransferredFile(item.fileURL)
        }
    }
}

// MARK: - Export Sheet View

/// S-026 Export sheet (`⌘E` or toolbar Export…) supporting `.srt`, styled Aegisub `.ass`,
/// optional `<filename>_release_notes.md`, actionable read-only error recovery, Finder reveal,
/// and `Transferable` drag-out file badges.
struct ExportSheetView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var format: SubtitleExportFormat = .ass
    @State private var includeSRT: Bool = true
    @State private var includeASS: Bool = true
    @State private var includeReleaseNotes: Bool = false
    @State private var injectOPEDTemplates: Bool = true
    @State private var destinationURL: URL = FileManager.default.temporaryDirectory
    @State private var styleDraft: ASSStyleOptions = .default
    @State private var showStyleOverride: Bool = false
    @State private var qcReport: SubtitleQCReport = SubtitleQCReport()
    @State private var showQCDetails: Bool = false
    @State private var alsoMuxMKV: Bool = false
    @State private var showMuxSection: Bool = false
    @State private var muxTrackTitle: String = "English (Multi Lock-on)"
    @State private var muxLanguageCode: String = "eng"
    @State private var muxIsDefault: Bool = true
    @State private var muxIsForced: Bool = false
    @State private var cleanup = SubtitleCleanupOptions()
    @State private var showCleanup = false
    @State private var preflight: ExportPreflight?
    @State private var copiedSummary = false
    @State private var muxFontPaths: [String] = []
    @State private var isMuxing: Bool = false
    @State private var muxedResult: MKVMuxResult? = nil
    @State private var muxErrorMessage: String? = nil
    @State private var exportTask: Task<Void, Never>?
    @State private var context: ExportContext?
    @State private var loadedRevision: UInt64?
    @State private var isDestinationWritable = false
    @State private var lastResult: SubtitleExportResult? = nil
    @State private var errorMessage: String? = nil

    private var isSubCompareExport: Bool {
        model.sidebar == .subCompare && !model.subCompareRows.isEmpty
    }

    private var hasExportTarget: Bool { context != nil }
    private var exportableCueCount: Int { preflight?.cueCount ?? context?.table.exportable ?? 0 }
    private var skippedNoiseCount: Int { context?.table.noise ?? 0 }
    private var typesetCount: Int { context?.table.typeset ?? 0 }
    private var revisionCount: Int { context?.revisions.count ?? 0 }
    private var exportWidth: Int { context?.options.videoWidth ?? 1920 }
    private var exportHeight: Int { context?.options.videoHeight ?? 1080 }
    private var exportTitle: String { context?.options.title ?? "Subtitles" }
    private var filenameStem: String { context?.stem(for: format) ?? "subtitles" }
    private var muxSourceVideoURL: URL? { context?.muxSource }

    private var resolvedMkvmergePath: String? {
        model.dependencies.probes[.mkvmerge]?.executablePath
    }

    private var resolvedFFmpegPath: String? {
        model.dependencies.probes[.ffmpeg]?.executablePath
    }

    private var matchedOPEDTemplates: [MatchedChapterTemplate] { context?.templates ?? [] }

    private var opedTemplatesPopoverMessage: String {
        let items = matchedOPEDTemplates.map { match in
            "• \(match.chapter.kind.displayTitle) (\(match.chapter.formattedRange)) ← \(match.filename)"
        }
        let offsetNote = styleDraft.globalTimingOffsetMs == 0
            ? "Templates are shifted to each chapter's exact start timestamp."
            : "Templates are shifted to each chapter's start timestamp plus your \(styleDraft.globalTimingOffsetMs > 0 ? "+" : "")\(styleDraft.globalTimingOffsetMs) ms global offset."
        return "Detected MKV chapters matched to your Show Preset templates:\n\n" + items.joined(separator: "\n") + "\n\n\(offsetNote) Styles are deduplicated and merged chronologically without altering dialogue."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerSection
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: Space.lg) {
                    if hasExportTarget {
                        formatsSection
                        preflightSection
                        preExportQCSection
                        styleOverrideSection
                        if !format.isStandalone && muxSourceVideoURL != nil {
                            muxMKVSection
                        }
                        destinationSection

                        if let errorMessage {
                            errorBanner(message: errorMessage)
                        }

                        if let result = lastResult {
                            exportedFilesSection(result: result)
                        }

                        if isMuxing {
                            muxingProgressBanner
                        } else if let muxErrorMessage {
                            muxErrorBanner(message: muxErrorMessage)
                        } else if let muxedResult {
                            muxedConfirmationBanner(result: muxedResult)
                        }
                    } else if let errorMessage {
                        errorBanner(message: errorMessage)
                    } else if loadedRevision == nil {
                        ProgressView()
                    } else {
                        ContentUnavailableView(
                            "No Job Selected",
                            systemImage: "square.and.arrow.up",
                            description: Text("Add and extract a video or load tracks in Sub Compare before exporting subtitles.")
                        )
                    }
                }
                .padding(Space.xl)
            }

            Divider()
            footerBar
        }
        .frame(width: 600, height: 544) // grid: ok modal sheet proportion
        .onAppear { model.flushPendingCueEdits() }
        .task(id: model.exportRevision) { await loadContext() }
        .task(id: PreflightKey(revision: loadedRevision, style: styleDraft, cleanup: cleanup,
                               ass: exportsASS, inject: injectOPEDTemplates)) {
            preflight = nil
            copiedSummary = false
            guard let context else { return }
            do {
                try await Task.sleep(for: .milliseconds(200))
                let result = try await context.preflight(style: styleDraft, cleanup: exportCleanup, includeASS: exportsASS,
                                                         injectTemplates: injectOPEDTemplates)
                try Task.checkCancellation()
                preflight = result
            } catch is CancellationError {
                return
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        .task(id: destinationURL) {
            let writable = await Self.canWrite(to: destinationURL)
            if !Task.isCancelled { isDestinationWritable = writable }
        }
        .task(id: styleDraft.globalTimingOffsetMs) {
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            await refreshQCReport()
        }
        .interactiveDismissDisabled(exportTask != nil)
        .onDisappear { exportTask?.cancel() }
    }

    private struct PreflightKey: Equatable {
        let revision: UInt64?
        let style: ASSStyleOptions
        let cleanup: SubtitleCleanupOptions
        let ass: Bool
        let inject: Bool
    }

    private var preflightSection: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack {
                Text("Export Pre-Flight").font(.headline)
                Spacer()
                Button(copiedSummary ? "Copied" : "Copy Edit Summary", systemImage: "doc.on.doc") {
                    guard let summary = preflight?.summary, !summary.isEmpty else { return }
                    NSPasteboard.general.clearContents()
                    copiedSummary = NSPasteboard.general.setString(summary, forType: .string)
                }
                .disabled(preflight?.summary.isEmpty != false)
                .help("Copy edited cue text and adjusted cue times as a Markdown list")
            }
            if let report = preflight {
                Text("[CHECK] \(report.check) · [TIMING] \(report.timing) · \(report.templateStatus)")
                    .monospacedDigit()
                if exportsASS { fontStatus(report.fonts) }
            } else {
                Text("Checking cues and templates…").foregroundStyle(.secondary)
            }
            HStack(spacing: Space.sm) {
                Button(cleanup == .all ? "Reset Cleanup" : "Apply All Cleanup") {
                    cleanup = cleanup == .all ? .init() : .all
                }
                .help("Change only the exported copy. Original cues and approvals stay unchanged.")
                InfoPopoverButton(title: "Subtitle Cleanup", message: "Signs and translator notes are preserved. Identical cues can merge across gaps up to 500 ms when their styling, speaker, layer and review flags match.")
            }
            FullRowDisclosure("Subtitle Cleanup", collapsedTitle: cleanup == .init() ? "Subtitle Cleanup · Off" : "Subtitle Cleanup · On",
                              help: "Choose which changes to make to this export", isExpanded: $showCleanup) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Toggle("Strip hearing-impaired cues", isOn: $cleanup.stripSDH)
                        .help("Remove music marks, uppercase speaker labels and recognized sound directions")
                    Toggle("Use em dashes and smart quotes", isOn: $cleanup.normalizeTypography)
                        .help("Replace double hyphens and straight quotation marks")
                    Toggle("Collapse redundant spaces", isOn: $cleanup.collapseSpaces)
                        .help("Keep line breaks and reduce repeated spaces and tabs")
                    Toggle("Remove empty and zero-duration cues", isOn: $cleanup.removeEmptyOrZeroDuration)
                        .help("Skip cues with no text or no playback time")
                    Toggle("Merge consecutive duplicates", isOn: $cleanup.mergeDuplicates)
                        .help("Combine matching cues up to 500 ms apart, excluding animations and karaoke")
                }
                .toggleStyle(.checkbox)
            }
        }
        .controlSize(.small)
        .font(.caption)
        .padding(Space.md)
        .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.md))
    }

    private func attachFonts(_ paths: [String]) {
        muxFontPaths.append(contentsOf: paths)
        if format.isStandalone {
            includeASS = true
            includeSRT = false
            format = .mkv
        }
        alsoMuxMKV = true
        showMuxSection = true
    }

    private func fontStatus(_ fonts: [ASSFontInspector.Result]) -> some View {
        let files = Dictionary(fonts.compactMap { font in font.fileURL.map { ($0.path, font) } },
                               uniquingKeysWith: { first, _ in first })
        let guarded = files.filter(\.value.requiresOptIn)
        let remaining = Set(files.keys).subtracting(guarded.keys).subtracting(muxFontPaths)
        let warnings = Set(fonts.compactMap(\.warning)).sorted()
        return VStack(alignment: .leading, spacing: Space.xs) {
            HStack {
                Text("\(fonts.count) font faces inspected · \(muxFontPaths.count) files selected")
                    .help(fonts.map(\.face.label).joined(separator: "\n"))
                Spacer()
                Button("Collect & Attach Fonts") {
                    attachFonts(remaining.sorted())
                }
                .disabled(remaining.isEmpty || muxSourceVideoURL == nil)
                .help("Attach fonts up to 5 MB to a separate MKV copy. Select collections and larger files individually. Check redistribution rights before sharing.")
            }
            ForEach(guarded.keys.sorted(), id: \.self) { path in
                let file = URL(fileURLWithPath: path)
                let size = guarded[path]?.fileSize.map {
                    ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file)
                } ?? "Unknown size"
                Toggle(isOn: Binding(
                    get: { muxFontPaths.contains(path) },
                    set: { selected in
                        if selected { attachFonts([path]) }
                        else { muxFontPaths.removeAll { $0 == path } }
                    }
                )) {
                    HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                        Text(file.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Text("\(file.pathExtension.uppercased()) · \(size)")
                            .monospacedDigit()
                            .padding(.horizontal, Space.sm)
                            .padding(.vertical, Space.xs)
                            .background(Surface.card, in: Capsule())
                            .fixedSize()
                    }
                }
                .toggleStyle(.checkbox)
                .disabled(muxSourceVideoURL == nil)
                .help("Attach \(file.lastPathComponent) separately. Font collections and files over 5 MB are excluded from automatic collection.")
            }
            if format.isStandalone, muxSourceVideoURL != nil, !remaining.isEmpty {
                Text("Collecting fonts also enables a separate MKV copy.").foregroundStyle(.secondary)
            }
            if !warnings.isEmpty {
                Label(warnings.joined(separator: "\n"), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Surface.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func loadContext() async {
        let revision = model.exportRevision
        guard isSubCompareExport || model.activeExportJob() != nil else {
            context = nil
            errorMessage = nil
            loadedRevision = revision
            return
        }
        do {
            let snapshot = try model.makeExportContext(comparison: isSubCompareExport)
            var prepared = try await snapshot.prepare(container: model.container)
            if prepared.isComparison {
                prepared.options.cleanup.comparisonSources = try await SubtitleCleanupOptions.sources(
                    rows: model.subCompareRows, tracks: model.subCompareTracks
                )
            }
            guard !Task.isCancelled, revision == model.exportRevision else { return }
            if context?.id != prepared.id || context?.isComparison != prepared.isComparison {
                muxFontPaths.removeAll()
                destinationURL = prepared.directory ?? FileManager.default.temporaryDirectory
                includeReleaseNotes = !prepared.revisions.isEmpty
                styleDraft = prepared.options.assStyle
            }
            if context == nil { errorMessage = nil }
            context = prepared
            loadedRevision = revision
            await refreshQCReport()
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            context = nil
            errorMessage = error.localizedDescription
        }
    }

    @concurrent
    private nonisolated static func canWrite(to url: URL) async -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            && isDirectory.boolValue && FileManager.default.isWritableFile(atPath: url.path)
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(alignment: .top, spacing: Space.md) {
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.xs) {
                    Text(isSubCompareExport ? "Export Master Subtitles" : "Export Subtitles")
                        .font(.title3.weight(.semibold))
                    InfoPopoverButton(
                        title: "SRT & Styled ASS Export",
                        message: "SubRip (.srt) exports clean UTF-8 cues with <i> italics and noise excluded.\n\nASS v4+ (.ass) matches the source video's PlayResX × PlayResY and includes Default, Top (\\an8), Secondary (dual speaker), and positioned BGR-colored Typeset styles ready for Aegisub."
                    )
                }

                if hasExportTarget {
                    let typeset = typesetCount > 0 ? ", \(typesetCount) typeset" : ""
                    let detail = isSubCompareExport ? "Master Track" : "\(skippedNoiseCount) noise excluded\(typeset)"
                    Text("\(exportTitle) • \(exportWidth)×\(exportHeight) • \(exportableCueCount) cues (\(detail))")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer()
        }
        .padding(.horizontal, Space.xl)
        .padding(.vertical, Space.lg)
    }

    // MARK: - Formats

    private var formatsSection: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            Text("Output Formats")
                .font(.headline)

            VStack(alignment: .leading, spacing: Space.sm) {
                let help = "Write one English sidecar, choose multiple files, or add a subtitle track to an MKV copy."
                HStack(spacing: Space.sm) {
                    AdaptiveOptionPicker(
                        "Format",
                        options: SubtitleExportFormat.allCases.filter { $0 != .mkv || muxSourceVideoURL != nil },
                        selection: $format,
                        help: help
                    ) { option in
                        switch option {
                        case .ass: "ASS Subtitle File (.ass)"
                        case .srt: "SRT Subtitle File (.srt)"
                        case .combined: "Combined / Custom Files"
                        case .mkv: "MKV Mux (.muxed.mkv)"
                        }
                    }
                    .help(help)
                    InfoPopoverButton(title: "Export Format", message: "ASS preserves styles, placement and matching opening and ending templates. SRT keeps dialogue and basic italics. Combined lets you add release notes. MKV creates a separate video copy alongside the selected subtitles.")
                }
                .onChange(of: format) { _, choice in
                    alsoMuxMKV = choice == .mkv
                    showMuxSection = alsoMuxMKV
                    if choice == .mkv && !includeASS && !includeSRT { includeASS = true }
                }
                if format.isStandalone {
                    Text("\(filenameStem).en.\(format.rawValue)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help("\(filenameStem).en.\(format.rawValue)")
                } else {
                    formatToggleRow(
                        isOn: $includeSRT,
                        title: "SubRip (.srt)",
                        filename: "\(filenameStem).srt",
                        detail: "Universal UTF-8 subtitles with <i> italics, dual-speaker lines, and noise cues excluded.",
                        help: "Export a standard .srt file compatible with all players and muxers"
                    )

                    Divider()

                    formatToggleRow(
                        isOn: $includeASS,
                        title: "Advanced SubStation Alpha (.ass)",
                        filename: "\(filenameStem).ass",
                        detail: "Aegisub v4+ script matching \(exportWidth)×\(exportHeight) with Default, Top (\\an8), Secondary, and Typeset (\\pos + BGR color) styles.",
                        help: "Export a styled Aegisub-compatible .ass file preserving positioning, italics, dual speakers, and colored signs"
                    )
                }

                if isSubCompareExport && exportsASS && !model.subCompareTracksWithNonDialogueASS.isEmpty {
                    let mergeTracks = model.subCompareTracksWithNonDialogueASS
                    let slotOptions: [Int] = [-1] + mergeTracks.map(\.slotIndex)
                    HStack(spacing: Space.sm) {
                        AdaptiveOptionPicker(
                            "Merge Non-Dialogue Styles (Signs / OP / ED) from",
                            options: slotOptions,
                            selection: Binding(
                                get: {
                                    if let active = model.subCompareMergeNonDialogueSlot,
                                       mergeTracks.contains(where: { $0.slotIndex == active })
                                    {
                                        return active
                                    }
                                    return -1
                                },
                                set: { chosen in
                                    model.subCompareMergeNonDialogueSlot = chosen >= 0 ? chosen : nil
                                    model.persistCurrentSubCompareSession()
                                }
                            ),
                            help: "Append Sign, Typeset, OP, and ED styles and events from a loaded .ass track into the exported Master .ass"
                        ) { slot in
                            if slot < 0 {
                                return "None"
                            }
                            let count = mergeTracks.first(where: { $0.slotIndex == slot })?.nonDialogueASS?.events.count ?? 0
                            return "Track \(slot + 1) (\(count) events)"
                        }

                        InfoPopoverButton(
                            title: "Merge Non-Dialogue Styles (.ass)",
                            message: "Appends deduplicated [V4+ Styles] and merges Sign, Typeset, OP, ED, and positioned events chronologically (applying both the track's aligned offset and your global export offset) without altering Master dialogue."
                        )
                    }
                    .padding(.leading, Space.xl)
                }

                if exportsASS && !matchedOPEDTemplates.isEmpty {
                    HStack(spacing: Space.xs) {
                        Toggle("Inject Show Preset OP/ED .ass Templates (\(matchedOPEDTemplates.count))", isOn: $injectOPEDTemplates)
                            .toggleStyle(.checkbox)
                            .help("Shift attached Show Preset Opening/Ending .ass templates to detected MKV chapter timestamps and merge into exported .ass")

                        InfoPopoverButton(
                            title: "Auto-Shifted OP/ED .ass Templates",
                            message: opedTemplatesPopoverMessage
                        )
                        Spacer()
                    }
                    .padding(.leading, Space.xl)
                }

                if !format.isStandalone {
                    Divider()

                    formatToggleRow(
                        isOn: $includeReleaseNotes,
                        title: isSubCompareExport ? "Comparison & Polish Notes (_release_notes.md)" : "Translation Release Notes (_release_notes.md)",
                        filename: "\(filenameStem)_release_notes.md",
                        detail: revisionCount > 0
                            ? "Markdown summary of \(revisionCount) \(isSubCompareExport ? "track selection / AI polish note" : "approved translation revision")\(revisionCount == 1 ? "" : "s") with timestamps."
                            : "Optional Markdown summary (0 notes logged).",
                        help: "Write a companion Markdown table documenting track picks, timing overrides, or accepted translation edits"
                    )
                }
            }
            .padding(Space.md)
            .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .strokeBorder(Surface.hairline, lineWidth: 1)
            )
        }
    }

    private func formatToggleRow(
        isOn: Binding<Bool>,
        title: String,
        filename: String,
        detail: String,
        help: String
    ) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.sm) {
                    Text(title)
                        .font(.callout.weight(.medium))
                    Spacer()
                    Text(filename)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(.checkbox)
        .help(help)
    }

    // MARK: - Pre-Export Subtitle QC (S-040)

    private var preExportQCSection: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            if qcReport.isClean {
                HStack(spacing: Space.sm) {
                    StatusBadge(title: "QC Passed — 0 Issues", symbol: "checkmark.seal.fill", tone: .ready)
                    Text("Reading speed, line length, flash duration, overlaps, and punctuation look clean.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer(minLength: Space.xs)
                    InfoPopoverButton(
                        title: "Pre-Export Subtitle QC",
                        message: "Automatically checks all exportable cues for reading speed spikes (> 22 / > 28 CPS), line count (> 2 rows) and length (> 42 chars), sub-minimum flashes (< 500 ms), same-zone overlaps after timing offset, and punctuation or unclosed italic tag glitches."
                    )
                }
                .padding(Space.md)
                .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                        .strokeBorder(Surface.hairline, lineWidth: 1)
                )
            } else {
                let errCount = qcReport.errorCount
                let warnCount = qcReport.warningCount
                let summaryTitle = "Pre-Export Subtitle QC — \(errCount) \(errCount == 1 ? "Error" : "Errors") · \(warnCount) \(warnCount == 1 ? "Warning" : "Warnings")"

                VStack(alignment: .leading, spacing: Space.sm) {
                    FullRowDisclosure(
                        "Pre-Export Subtitle QC",
                        collapsedTitle: summaryTitle,
                        help: "Click anywhere on this row to expand or collapse pre-export subtitle QC findings",
                        isExpanded: $showQCDetails
                    ) {
                        HStack(spacing: Space.sm) {
                            if errCount > 0 {
                                StatusBadge(
                                    title: "\(errCount) \(errCount == 1 ? "Error" : "Errors")",
                                    symbol: "exclamationmark.octagon.fill",
                                    tone: .error
                                )
                            }
                            if warnCount > 0 {
                                StatusBadge(
                                    title: "\(warnCount) \(warnCount == 1 ? "Warning" : "Warnings")",
                                    symbol: "exclamationmark.triangle.fill",
                                    tone: .warning
                                )
                            }
                            Spacer()
                            InfoPopoverButton(
                                title: "Pre-Export Subtitle QC",
                                message: "QC checks are non-blocking: jump straight to any line to polish it, or export immediately as-is."
                            )
                        }

                        ScrollView {
                            VStack(alignment: .leading, spacing: Space.md) {
                                ForEach(qcReport.presentCategories) { category in
                                    let catIssues = qcReport.issues(in: category)
                                    VStack(alignment: .leading, spacing: Space.xs) {
                                        Label("\(category.title) (\(catIssues.count))", systemImage: category.symbol)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.secondary)

                                        ForEach(catIssues) { issue in
                                            HStack(alignment: .center, spacing: Space.sm) {
                                                Image(systemName: issue.severity.symbol)
                                                    .font(.caption)
                                                    .foregroundStyle(issue.severity == .error ? Surface.danger : Surface.warning)

                                                VStack(alignment: .leading, spacing: 2) {
                                                    HStack(spacing: Space.xs) {
                                                        Text("#\(issue.cueIndex)")
                                                            .font(.caption.weight(.semibold).monospacedDigit())
                                                        Text(issue.timecodeLabel)
                                                            .font(.caption2.monospacedDigit())
                                                            .foregroundStyle(.secondary)
                                                        Text(issue.measuredValue)
                                                            .font(.caption2.monospacedDigit().weight(.medium))
                                                            .foregroundStyle(issue.severity == .error ? Surface.danger : Surface.warning)
                                                    }
                                                    Text(issue.summary)
                                                        .font(.caption)
                                                        .foregroundStyle(.primary)
                                                }

                                                Spacer(minLength: Space.xs)

                                                Button("Jump to Line") {
                                                    jumpToQCIssue(issue)
                                                }
                                                .buttonStyle(.bordered)
                                                .controlSize(.mini)
                                                .help("Dismiss Export and select line #\(issue.cueIndex) to edit")
                                            }
                                            .padding(.horizontal, Space.sm)
                                            .padding(.vertical, Space.xs)
                                            .background(
                                                issue.severity == .error ? Surface.dangerFill : Surface.warningFill,
                                                in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                                            )
                                        }
                                    }
                                }
                            }
                        }
                        .frame(maxHeight: 220)
                    }
                }
                .padding(Space.md)
                .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                        .strokeBorder(errCount > 0 ? Surface.danger.opacity(0.45) : Surface.warning.opacity(0.45), lineWidth: 1)
                )
            }
        }
    }

    private func refreshQCReport() async {
        guard let inputs = context?.table.inputs else { return }
        let style = styleDraft
        let revision = loadedRevision
        let report = await Self.lint(inputs, style: style)
        guard !Task.isCancelled, revision == loadedRevision,
              styleDraft.globalTimingOffsetMs == style.globalTimingOffsetMs else { return }
        qcReport = report
    }

    @concurrent
    private nonisolated static func lint(_ inputs: [SubtitleQCCueInput], style: ASSStyleOptions) async -> SubtitleQCReport {
        SubtitleQCLinter.lint(cues: inputs, assStyle: style)
    }

    private func jumpToQCIssue(_ issue: SubtitleQCIssue) {
        guard exportTask == nil else { return }
        if isSubCompareExport {
            if !model.visibleSubCompareRows.contains(where: { $0.id == issue.cueID }) {
                model.subCompareFilter = .all
            }
            model.subCompareSelectedRowID = issue.cueID
            model.seekSubComparePlayer(toRowID: issue.cueID)
        } else {
            model.selectedCueUID = issue.cueID
            let isCueFlagged = model.fetchCue(uid: issue.cueID)?.isFlagged ?? false
            if model.sidebar == .flaggedReview && !isCueFlagged {
                model.sidebar = .sttCompare
            } else if model.sidebar != .flaggedReview && model.sidebar != .sttCompare {
                model.sidebar = .sttCompare
            }
        }
        dismiss()
    }

    // MARK: - Destination

    private var styleOverrideSection: some View {
        let presetStyle = context?.options.assStyle ?? .default
        let offsetText = styleDraft.globalTimingOffsetMs == 0
            ? "0 ms"
            : "\(styleDraft.globalTimingOffsetMs > 0 ? "+" : "")\(styleDraft.globalTimingOffsetMs) ms"

        return VStack(alignment: .leading, spacing: Space.sm) {
            FullRowDisclosure(
                "ASS Styling & Timing Override",
                collapsedTitle: "ASS Styling & Timing (\(styleDraft.assFontName) \(styleDraft.assFontSize) pt • \(offsetText))",
                help: "Override ASS v4+ font, outline, shadow, vertical margin, or global ±ms timing shift for this export only",
                isExpanded: $showStyleOverride
            ) {
                VStack(alignment: .leading, spacing: Space.sm) {
                    Grid(alignment: .leading, horizontalSpacing: Space.md, verticalSpacing: Space.sm) {
                        GridRow {
                            Text("Font Name")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            TextField("Arial", text: $styleDraft.assFontName)
                                .textFieldStyle(.roundedBorder)
                                .accessibilityLabel("Export ASS Font Name")
                                .help("Font family name written to the exported ASS v4+ script")
                        }

                        GridRow {
                            Text("Font Size & Margin")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            HStack(spacing: Space.md) {
                                Stepper(value: $styleDraft.assFontSize, in: 12...144, step: 2) {
                                    Text("\(styleDraft.assFontSize) pt")
                                        .font(.callout.monospacedDigit())
                                }
                                .help("ASS font size override")

                                Stepper(value: $styleDraft.assMarginV, in: 0...300, step: 4) {
                                    Text("MarginV \(styleDraft.assMarginV)")
                                        .font(.callout.monospacedDigit())
                                }
                                .help("ASS vertical margin override")
                            }
                        }

                        GridRow {
                            Text("Outline & Shadow")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            HStack(spacing: Space.md) {
                                Stepper(value: $styleDraft.assOutlineWidth, in: 0.0...12.0, step: 0.5) {
                                    Text("Outline \(String(format: "%.1f", styleDraft.assOutlineWidth))")
                                        .font(.callout.monospacedDigit())
                                }
                                .help("ASS border outline thickness override")

                                Stepper(value: $styleDraft.assShadowDepth, in: 0.0...12.0, step: 0.5) {
                                    Text("Shadow \(String(format: "%.1f", styleDraft.assShadowDepth))")
                                        .font(.callout.monospacedDigit())
                                }
                                .help("ASS drop shadow depth override")
                            }
                        }

                        GridRow {
                            Text("Timing Shift")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            HStack(spacing: Space.sm) {
                                Stepper(value: $styleDraft.globalTimingOffsetMs, in: -10000...10000, step: 50) {
                                    Text("\(styleDraft.globalTimingOffsetMs > 0 ? "+" : "")\(styleDraft.globalTimingOffsetMs) ms")
                                        .font(.callout.monospacedDigit())
                                }
                                .help("Shift all exported .srt and .ass timestamps by ±ms (clamped ≥ 0 ms)")

                                if styleDraft != presetStyle {
                                    Button("Reset to Preset") {
                                        styleDraft = presetStyle
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .help("Restore ASS styling and timing shift from the Show Preset")
                                }
                            }
                        }
                    }
                }
            }
            .padding(Space.md)
            .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .strokeBorder(Surface.hairline, lineWidth: 1)
            )
        }
    }

    // MARK: - Non-Destructive MKV Muxing (S-042)

    private var muxMKVSection: some View {
        let engineSummary = resolvedMkvmergePath != nil ? "mkvmerge" : "ffmpeg fallback"
        let collapsedTitle = alsoMuxMKV
            ? "Mux Directly into MKV (Enabled · \(engineSummary))"
            : "Mux Directly into MKV (Optional)"

        return VStack(alignment: .leading, spacing: Space.sm) {
            FullRowDisclosure(
                "Mux Directly into MKV",
                collapsedTitle: collapsedTitle,
                help: "Click anywhere on this row to configure optional non-destructive MKV muxing with subtitle flags and font attachments",
                isExpanded: $showMuxSection
            ) {
                VStack(alignment: .leading, spacing: Space.sm) {
                    HStack(spacing: Space.xs) {
                        Toggle("Also create muxed .mkv copy", isOn: $alsoMuxMKV)
                            .disabled(format == .mkv)
                            .toggleStyle(.checkbox)
                            .help("Create a separate non-destructive <name>.muxed.mkv copy alongside exported subtitles")
                        InfoPopoverButton(
                            title: "Non-Destructive MKV Muxing",
                            message: "Creates a separate <stem>.muxed.mkv file containing all original video, audio, subtitle, and chapter streams plus your newly exported subtitle track and optional attached fonts.\n\nYour original source video file is NEVER modified or overwritten."
                        )
                        Spacer()
                    }

                    if alsoMuxMKV {
                        HStack(spacing: Space.sm) {
                            if resolvedMkvmergePath != nil {
                                StatusBadge(title: "Using mkvmerge", symbol: "checkmark.circle.fill", tone: .ready)
                            } else if resolvedFFmpegPath != nil {
                                StatusBadge(title: "Using ffmpeg fallback", symbol: "info.circle", tone: .info)
                                Text("Install mkvtoolnix in Settings > Dependencies for best Matroska track flags and chapter preservation.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            } else {
                                StatusBadge(title: "No muxer installed", symbol: "exclamationmark.triangle.fill", tone: .warning)
                            }
                            Spacer(minLength: 0)
                        }

                        Grid(alignment: .leading, horizontalSpacing: Space.md, verticalSpacing: Space.sm) {
                            GridRow {
                                Text("Track Title")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                TextField("English (Multi Lock-on)", text: $muxTrackTitle)
                                    .textFieldStyle(.roundedBorder)
                                    .help("Matroska track name shown in media players (e.g. IINA, VLC, Plex)")
                            }

                            GridRow {
                                Text("Language")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                HStack(spacing: Space.md) {
                                    TextField("eng", text: $muxLanguageCode)
                                        .textFieldStyle(.roundedBorder)
                                        .frame(width: 84)
                                        .help("ISO 639-2 language code (e.g. eng, jpn, spa)")

                                    Toggle("Default track", isOn: $muxIsDefault)
                                        .toggleStyle(.checkbox)
                                        .help("Mark the new subtitle track as the default Matroska subtitle stream")

                                    Toggle("Forced track", isOn: $muxIsForced)
                                        .toggleStyle(.checkbox)
                                        .help("Mark the new subtitle track as a forced subtitle stream (signs/songs)")
                                }
                            }

                            GridRow {
                                Text("Attached Fonts")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: Space.xs) {
                                    HStack(spacing: Space.sm) {
                                        Button("Attach Fonts (.ttf / .otf)…", systemImage: "textformat") {
                                            pickFontAttachments()
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                        .help("Attach .ttf, .otf, or .ttc font files inside the muxed .mkv for styled .ass playback")

                                        if !muxFontPaths.isEmpty {
                                            Button("Clear Fonts") {
                                                muxFontPaths.removeAll()
                                            }
                                            .buttonStyle(.borderless)
                                            .controlSize(.small)
                                            .foregroundStyle(.secondary)
                                            .help("Remove all attached font files")
                                        }
                                    }

                                    if !muxFontPaths.isEmpty {
                                        VStack(alignment: .leading, spacing: Space.xs) {
                                            ForEach(muxFontPaths, id: \.self) { fontPath in
                                                HStack(spacing: Space.xs) {
                                                    Image(systemName: "doc.text")
                                                        .font(.caption2)
                                                        .foregroundStyle(.secondary)
                                                    Text(URL(fileURLWithPath: fontPath).lastPathComponent)
                                                        .font(.caption.monospaced())
                                                        .lineLimit(1)
                                                        .truncationMode(.middle)
                                                    Spacer(minLength: Space.xs)
                                                    Button {
                                                        muxFontPaths.removeAll { $0 == fontPath }
                                                    } label: {
                                                        Image(systemName: "xmark.circle.fill")
                                                            .font(.caption)
                                                            .foregroundStyle(.secondary)
                                                    }
                                                    .buttonStyle(.plain)
                                                    .help("Remove \(URL(fileURLWithPath: fontPath).lastPathComponent)")
                                                }
                                                .padding(.horizontal, Space.sm)
                                                .padding(.vertical, 2)
                                                .background(Surface.infoFill.opacity(0.45), in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        Text("Output: \(filenameStem).muxed.mkv (original source video is never modified)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(Space.md)
            .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .strokeBorder(Surface.hairline, lineWidth: 1)
            )
        }
    }

    private var muxingProgressBanner: some View {
        HStack(spacing: Space.sm) {
            ProgressView()
                .controlSize(.small)
            Text("Muxing \(filenameStem).muxed.mkv via \(resolvedMkvmergePath != nil ? "mkvmerge" : "ffmpeg")…")
                .font(.callout)
            Spacer()
            Button("Cancel") {
                exportTask?.cancel()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Cancel MKV muxing and remove any partial output file")
        }
        .padding(Space.md)
        .background(Surface.infoFill, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder(Surface.info.opacity(0.45), lineWidth: 1)
        )
    }

    private func muxErrorBanner(message: String) -> some View {
        HStack(alignment: .top, spacing: Space.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Surface.warning)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("MKV Muxing Failed (Subtitles Were Still Exported)")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Surface.warning)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .padding(Space.md)
        .background(Surface.warningFill, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder(Surface.warning.opacity(0.45), lineWidth: 1)
        )
    }

    private func muxedConfirmationBanner(result: MKVMuxResult) -> some View {
        HStack(spacing: Space.sm) {
            Image(systemName: "film.stack.fill")
                .foregroundStyle(Surface.success)
            VStack(alignment: .leading, spacing: 2) {
                Text("Muxed \(result.outputURL.lastPathComponent)")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Surface.success)
                Text(
                    "Created non-destructively via \(result.engineUsed.displayLabel)"
                        + (result.attachedFontCount > 0 ? " · \(result.attachedFontCount) font\(result.attachedFontCount == 1 ? "" : "s") attached" : "")
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Reveal in Finder", systemImage: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting([result.outputURL])
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Reveal \(result.outputURL.lastPathComponent) in Finder")
        }
        .padding(Space.md)
        .background(Surface.successFill, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder(Surface.success.opacity(0.45), lineWidth: 1)
        )
    }

    private func pickFontAttachments() {
        let panel = NSOpenPanel()
        panel.title = "Attach Subtitle Fonts (.ttf, .otf, .ttc)"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = ["ttf", "otf", "ttc"].compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK {
            for url in panel.urls where !muxFontPaths.contains(url.path) {
                muxFontPaths.append(url.path)
            }
        }
    }

    private var destinationSection: some View {
        let sourceParent = context?.writableParent
        return VStack(alignment: .leading, spacing: Space.sm) {
            Text("Destination Folder")
                .font(.headline)

            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    Image(systemName: isDestinationWritable ? "folder.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(isDestinationWritable ? Palette.accent : Surface.warning)
                    Text(destinationURL.path)
                        .font(.callout.monospaced())
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Spacer()
                }

                HStack(spacing: Space.sm) {
                    if let sourceParent {
                        Button("Beside Source Video", systemImage: "film") {
                            destinationURL = sourceParent
                            errorMessage = nil
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Export directly into the source video's folder")
                    }

                    Button("Choose Folder…", systemImage: "folder.badge.plus") {
                        pickDestinationFolder()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Select a destination folder for exported subtitle files")

                    if !isDestinationWritable {
                        Text("Read-only or unavailable")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Surface.warning)
                    }

                    Spacer()
                }
            }
            .padding(Space.md)
            .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .strokeBorder(isDestinationWritable ? Surface.hairline : Surface.warning, lineWidth: 1)
            )
        }
    }

    // MARK: - Error Banner

    private func errorBanner(message: String) -> some View {
        HStack(alignment: .top, spacing: Space.sm) {
            Image(systemName: "exclamationmark.octagon.fill")
                .foregroundStyle(Surface.danger)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Export Failed")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Surface.danger)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                Button("Choose Writable Folder…", systemImage: "folder") {
                    pickDestinationFolder()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding(.top, Space.xs)
                .help("Pick another writable folder and retry export")
            }
            Spacer()
        }
        .padding(Space.md)
        .background(Surface.dangerFill, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder(Surface.danger.opacity(0.45), lineWidth: 1)
        )
    }

    // MARK: - Exported Files & Transferable Drag-Out Chips

    private func exportedFilesSection(result: SubtitleExportResult) -> some View {
        let items = draggableItems(for: result)

        return VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                Label(
                    "Exported \(result.exportedCueCount) cues" + (result.skippedNoiseCount > 0 ? " (\(result.skippedNoiseCount) noise excluded)" : ""),
                    systemImage: "checkmark.circle.fill"
                )
                .font(.callout.weight(.semibold))
                .foregroundStyle(Surface.success)

                Spacer()

                Button("Reveal in Finder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting(result.exportedFiles)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Reveal the exported subtitle files in Finder")
            }

            Text("Drag any exported badge directly to Finder, Aegisub, or MKVToolNix:")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: Space.sm) {
                ForEach(items) { item in
                    draggableFileChip(item)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(Space.md)
        .background(Surface.successFill, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder(Surface.success.opacity(0.45), lineWidth: 1)
        )
    }

    private func draggableFileChip(_ item: ExportedSubtitleFile) -> some View {
        Button {
            NSWorkspace.shared.activateFileViewerSelecting([item.fileURL])
        } label: {
            HStack(spacing: Space.xs) {
                Image(systemName: item.symbol)
                    .foregroundStyle(Palette.accent)
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.formatLabel)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(item.filename)
                        .font(.caption.monospaced())
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Image(systemName: "line.3.horizontal")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, Space.sm)
            .padding(.vertical, Space.xs)
            .background(Surface.cardHover, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .strokeBorder(Surface.hairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .draggable(item) {
            Label(item.filename, systemImage: item.symbol)
                .padding(.horizontal, Space.sm)
                .padding(.vertical, Space.xs)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        }
        .help("Drag \(item.filename) to Finder, Aegisub, or another app — or click to reveal in Finder")
    }

    private func draggableItems(for result: SubtitleExportResult) -> [ExportedSubtitleFile] {
        var list: [ExportedSubtitleFile] = []
        if let srt = result.srtURL {
            list.append(ExportedSubtitleFile(fileURL: srt, formatLabel: "SRT", symbol: "captions.bubble"))
        }
        if let ass = result.assURL {
            list.append(ExportedSubtitleFile(fileURL: ass, formatLabel: "ASS v4+", symbol: "textformat.alt"))
        }
        if let notes = result.releaseNotesURL {
            list.append(ExportedSubtitleFile(fileURL: notes, formatLabel: "Release Notes", symbol: "doc.text"))
        }
        return list
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: Space.sm) {
            Button(lastResult == nil ? "Cancel" : "Done") {
                dismiss()
            }
            .disabled(exportTask != nil)
            .keyboardShortcut(.cancelAction)
            .help("Close the Export sheet")

            Spacer()

            Button(lastResult == nil ? "Export" : "Export Again") {
                performExport()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(exportTask != nil || loadedRevision != model.exportRevision || !hasExportTarget || (!format.isStandalone && !includeSRT && !includeASS && (!includeReleaseNotes || alsoMuxMKV)))
            .help("Write selected subtitle files to the destination folder")
        }
        .padding(.horizontal, Space.xl)
        .padding(.vertical, Space.md)
    }

    // MARK: - Actions

    private func pickDestinationFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose Export Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = destinationURL
        if panel.runModal() == .OK, let url = panel.url {
            destinationURL = url
            errorMessage = nil
        }
    }

    private var exportsASS: Bool { format.isStandalone ? format == .ass : includeASS }

    private var exportCleanup: SubtitleCleanupOptions {
        var options = cleanup
        if options.stripSDH || options.mergeDuplicates {
            options.comparisonSources = context?.options.cleanup.comparisonSources
        }
        return options
    }

    private func performExport() {
        guard exportTask == nil, model.flushPendingCueEdits(), loadedRevision == model.exportRevision,
              var request = context else { return }
        request.options.exportSRT = includeSRT
        request.options.exportASS = includeASS
        request.options.exportReleaseNotes = includeReleaseNotes
        request.options.cleanup = exportCleanup
        request.options.assStyle = styleDraft
        if request.isComparison { request.options.assStyleMerge = model.resolvedSubCompareASSStyleMerge() }

        let destination = destinationURL
        let selectedFormat = format
        let inject = exportsASS && injectOPEDTemplates
        let cache = !request.isComparison && model.autoPurgeHeavyCacheAfterExport ? model.stageCache : nil
        let muxSource = !format.isStandalone && (format == .mkv || alsoMuxMKV) ? request.muxSource : nil
        let title = muxTrackTitle
        let language = muxLanguageCode
        let defaultTrack = muxIsDefault
        let forced = muxIsForced
        let fonts = muxFontPaths
        let mkvmerge = resolvedMkvmergePath
        let ffmpeg = resolvedFFmpegPath
        let ffprobe = model.dependencies.probes[.ffprobe]?.executablePath
        exportTask = Task { [request] in
            defer {
                isMuxing = false
                exportTask = nil
            }
            do {
                let result = try await request.export(
                    to: destination, format: selectedFormat, injectTemplates: inject, purgeCache: cache
                )
                try Task.checkCancellation()
                if cache != nil { model.cacheRevision &+= 1 }
                lastResult = result
                errorMessage = nil
                muxedResult = nil
                muxErrorMessage = nil
                guard let source = muxSource, let subtitle = result.assURL ?? result.srtURL else { return }
                isMuxing = true
                let output = MKVMuxer.defaultOutputURL(
                    forSourceVideo: source, inDirectory: destination, stem: request.stem(for: selectedFormat)
                )
                let options = MKVMuxOptions(
                    trackTitle: title, languageCode: language, isDefaultTrack: defaultTrack,
                    isForcedTrack: forced, fontAttachmentPaths: fonts, outputURL: output
                )
                let muxed = try await MKVMuxer.mux(
                    sourceVideoURL: source, subtitleURL: subtitle, options: options,
                    mkvmergePath: mkvmerge, ffmpegPath: ffmpeg, ffprobePath: ffprobe
                )
                try Task.checkCancellation()
                muxedResult = muxed
            } catch MKVMuxError.cancelled, is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                if isMuxing {
                    muxErrorMessage = error.localizedDescription
                } else {
                    lastResult = nil
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
}
