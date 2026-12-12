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

// MARK: - AppModel Export Helpers

extension AppModel {
    /// Resolves the target job for export (selected job if it has cues, else first job with cues).
    func activeExportJob() -> ExtractionJob? {
        let jobs = fetchJobs()
        let cues = fetchCues()
        if let selectedUID = selectedJobUID,
           let job = jobs.first(where: { $0.uid == selectedUID }),
           cues.contains(where: { $0.jobUID == job.uid })
        {
            return job
        }
        if let jobWithCues = jobs.first(where: { job in cues.contains(where: { $0.jobUID == job.uid }) }) {
            return jobWithCues
        }
        if let selectedUID = selectedJobUID {
            return jobs.first(where: { $0.uid == selectedUID })
        }
        return jobs.first
    }

    /// Returns the source video's parent folder if it exists on disk.
    func sourceVideoParentDirectoryIfPresent(for job: ExtractionJob) -> URL? {
        guard !job.sourcePath.isEmpty else { return nil }
        let parent = URL(fileURLWithPath: job.sourcePath).deletingLastPathComponent()
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: parent.path, isDirectory: &isDir),
              isDir.boolValue
        else { return nil }
        return parent
    }

    /// Resolves the initial export folder: beside the source video when accessible, otherwise Downloads.
    func defaultExportDirectory(for job: ExtractionJob) -> URL {
        if let parent = sourceVideoParentDirectoryIfPresent(for: job) {
            return parent
        }
        return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
    }

    /// Exports `.srt`, styled `.ass`, and optional `<stem>_release_notes.md` for `jobUID` into `directory`.
    @discardableResult
    func exportJobSubtitles(
        for jobUID: UUID,
        to directory: URL,
        includeSRT: Bool = true,
        includeASS: Bool = true,
        includeReleaseNotes: Bool = false,
        styleOverride: ASSStyleOptions? = nil,
        extraASSBundles: [ASSNonDialogueBundle] = [],
        format: SubtitleExportFormat = .combined
    ) throws -> SubtitleExportResult {
        guard let job = fetchJobs().first(where: { $0.uid == jobUID }) else {
            throw SubtitleExportError.noExportableCues
        }
        let jobCues = fetchCues().filter { $0.jobUID == jobUID }
        let preset = fetchPresets().first(where: { $0.uid == job.presetUID })

        let exportables = jobCues.map { cue in
            ExportableSubtitleCue(
                index: cue.index,
                startMs: cue.startMs,
                endMs: cue.endMs,
                zone: cue.zoneRaw == "top" ? .top : .bottom,
                text: cue.editedText,
                isItalic: cue.isItalic,
                isDualSpeaker: cue.isDualSpeaker,
                secondaryText: cue.secondaryText,
                isNoise: cue.isNoise,
                isTypeset: cue.isTypeset,
                typesetCategory: cue.typesetCategory,
                textColorHex: cue.textColorHex,
                typesetBounds: cue.typesetBounds,
                speakerLabel: cue.sttSpeakerLabel
            )
        }

        let stem = SubtitleExporter.baseFilenameStem(
            forVideoPath: format.isStandalone ? job.effectiveMediaPath : job.sourcePath,
            fallbackTitle: job.title
        )
        let options = SubtitleExportOptions(
            exportSRT: includeSRT,
            exportASS: includeASS,
            exportReleaseNotes: includeReleaseNotes,
            videoWidth: job.videoWidth,
            videoHeight: job.videoHeight,
            title: job.title,
            presetName: job.presetName,
            sourceLanguage: preset?.sourceLanguage ?? "jpn",
            assStyle: styleOverride ?? preset?.assStyleOptions ?? .default,
            extraASSBundles: extraASSBundles
        )

        let result: SubtitleExportResult
        if format.isStandalone {
            result = try SubtitleExporter.exportStandalone(
                cues: exportables, stem: stem, to: directory, format: format, options: options
            )
        } else {
            result = try SubtitleExporter.export(
                cues: exportables, revisions: job.translationRevisions, stem: stem, to: directory,
                options: options, format: format
            )
        }
        if autoPurgeHeavyCacheAfterExport {
            _ = stageCache.purgeHeavyCache(for: jobUID)
            cacheRevision &+= 1
        }
        return result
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
    @State private var muxFontPaths: [String] = []
    @State private var isMuxing: Bool = false
    @State private var muxedResult: MKVMuxResult? = nil
    @State private var muxErrorMessage: String? = nil
    @State private var muxTask: Task<Void, Never>? = nil
    @State private var lastResult: SubtitleExportResult? = nil
    @State private var errorMessage: String? = nil

    private var isSubCompareExport: Bool {
        model.sidebar == .subCompare && !model.subCompareRows.isEmpty
    }

    private var targetJob: ExtractionJob? {
        isSubCompareExport ? nil : model.activeExportJob()
    }

    private var hasExportTarget: Bool {
        isSubCompareExport || targetJob != nil
    }

    private var jobCues: [SubtitleCue] {
        guard let job = targetJob else { return [] }
        return model.fetchCues().filter { $0.jobUID == job.uid }
    }

    private var exportableCueCount: Int {
        if isSubCompareExport {
            return model.makeSubCompareExportableCues().count
        }
        return jobCues.filter { !$0.isNoise && !$0.editedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
    }

    private var skippedNoiseCount: Int {
        isSubCompareExport ? 0 : jobCues.filter(\.isNoise).count
    }

    private var typesetCount: Int {
        isSubCompareExport ? 0 : jobCues.filter { $0.isTypeset && !$0.isNoise }.count
    }

    private var revisionCount: Int {
        if isSubCompareExport {
            return model.makeSubCompareReleaseNoteEntries().count
        }
        return targetJob?.translationRevisions.count ?? 0
    }

    private var exportWidth: Int {
        isSubCompareExport ? model.subCompareVideoWidth : (targetJob?.videoWidth ?? 1920)
    }

    private var exportHeight: Int {
        isSubCompareExport ? model.subCompareVideoHeight : (targetJob?.videoHeight ?? 1080)
    }

    private var exportTitle: String {
        isSubCompareExport ? model.subCompareSessionTitle : (targetJob?.title ?? "Subtitles")
    }

    private var isDestinationWritable: Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: destinationURL.path, isDirectory: &isDir)
            && isDir.boolValue
            && FileManager.default.isWritableFile(atPath: destinationURL.path)
    }

    private var filenameStem: String {
        if isSubCompareExport {
            return SubtitleExporter.baseFilenameStem(
                forVideoPath: model.subCompareVideoURL?.path ?? (format.isStandalone ? "" : model.subCompareTracks.compactMap(\.sourcePath).first ?? ""),
                fallbackTitle: model.subCompareSessionTitle.isEmpty ? "master_subtitles" : (format.isStandalone ? model.subCompareSessionTitle : "\(model.subCompareSessionTitle)_master")
            )
        }
        guard let job = targetJob else { return "subtitles" }
        return SubtitleExporter.baseFilenameStem(forVideoPath: format.isStandalone ? job.effectiveMediaPath : job.sourcePath, fallbackTitle: job.title)
    }

    private var muxSourceVideoURL: URL? {
        if isSubCompareExport {
            if let url = model.subCompareVideoURL, FileManager.default.fileExists(atPath: url.path) {
                return url
            }
            return nil
        }
        if let path = targetJob?.effectiveMediaPath,
           !path.isEmpty,
           FileManager.default.fileExists(atPath: path)
        {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    private var resolvedMkvmergePath: String? {
        model.dependencies.probes[.mkvmerge]?.executablePath
    }

    private var resolvedFFmpegPath: String? {
        model.dependencies.probes[.ffmpeg]?.executablePath
    }

    private var activeExportPreset: ShowPreset? {
        if isSubCompareExport {
            return model.resolvedSubComparePreset()
        }
        if let job = targetJob {
            return model.resolvedPreset(for: job)
        }
        return nil
    }

    private var activeExportChapters: [MediaChapter] {
        isSubCompareExport ? model.subCompareChapters : (targetJob?.probedChapters ?? [])
    }

    private var matchedOPEDTemplates: [MatchedChapterTemplate] {
        guard let preset = activeExportPreset else { return [] }
        return ChapterHelper.matchedTemplates(
            chapters: activeExportChapters,
            openingTemplatePath: preset.openingTemplateASSPath,
            endingTemplatePath: preset.endingTemplateASSPath
        )
    }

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
        .onAppear {
            if isSubCompareExport {
                destinationURL = model.defaultSubCompareExportDirectory()
                includeReleaseNotes = !model.makeSubCompareReleaseNoteEntries().isEmpty
                styleDraft = model.resolvedSubComparePreset()?.assStyleOptions ?? .default
            } else if let job = targetJob {
                destinationURL = model.defaultExportDirectory(for: job)
                includeReleaseNotes = !job.translationRevisions.isEmpty
                styleDraft = model.resolvedPreset(for: job)?.assStyleOptions ?? .default
            }
            refreshQCReport()
        }
        .onChange(of: styleDraft.globalTimingOffsetMs) { _, _ in
            refreshQCReport()
        }
        .interactiveDismissDisabled(isMuxing)
        .onDisappear {
            muxTask?.cancel()
        }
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

    private func refreshQCReport() {
        let inputs: [SubtitleQCCueInput]
        if isSubCompareExport {
            inputs = model.subCompareRows.map { row in
                SubtitleQCCueInput(
                    id: row.id,
                    index: row.rowIndex,
                    startMs: row.masterStartMs,
                    endMs: row.masterEndMs,
                    zone: row.masterIsTopZone ? .top : .bottom,
                    text: row.masterText,
                    isTypeset: false,
                    isNoise: false
                )
            }
        } else {
            inputs = jobCues.map { cue in
                SubtitleQCCueInput(
                    id: cue.uid,
                    index: cue.index,
                    startMs: cue.startMs,
                    endMs: cue.endMs,
                    zone: cue.zoneRaw == "top" ? .top : .bottom,
                    text: cue.editedText,
                    isTypeset: cue.isTypeset,
                    isNoise: cue.isNoise
                )
            }
        }
        qcReport = SubtitleQCLinter.lint(cues: inputs, assStyle: styleDraft)
    }

    private func jumpToQCIssue(_ issue: SubtitleQCIssue) {
        guard !isMuxing else { return }
        if isSubCompareExport {
            if !model.visibleSubCompareRows.contains(where: { $0.id == issue.cueID }) {
                model.subCompareFilter = .all
            }
            model.subCompareSelectedRowID = issue.cueID
            model.seekSubComparePlayer(toRowID: issue.cueID)
        } else {
            model.selectedCueUID = issue.cueID
            let isCueFlagged = jobCues.first(where: { $0.uid == issue.cueID })?.isFlagged ?? false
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
        let presetStyle: ASSStyleOptions = if isSubCompareExport {
            model.resolvedSubComparePreset()?.assStyleOptions ?? .default
        } else if let job = targetJob {
            model.resolvedPreset(for: job)?.assStyleOptions ?? .default
        } else {
            .default
        }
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
                muxTask?.cancel()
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
        let sourceParent: URL? = if isSubCompareExport {
            model.subCompareVideoURL?.deletingLastPathComponent()
        } else if let job = targetJob {
            model.sourceVideoParentDirectoryIfPresent(for: job)
        } else {
            nil
        }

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
                    if let sourceParent, FileManager.default.isWritableFile(atPath: sourceParent.path) {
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
            .disabled(isMuxing)
            .keyboardShortcut(.cancelAction)
            .help("Close the Export sheet")

            Spacer()

            Button(lastResult == nil ? "Export" : "Export Again") {
                performExport()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(isMuxing || !hasExportTarget || (!format.isStandalone && !includeSRT && !includeASS && (!includeReleaseNotes || alsoMuxMKV)))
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

    private func performExport() {
        guard !isMuxing else { return }
        do {
            let extraBundles: [ASSNonDialogueBundle] = (exportsASS && injectOPEDTemplates && !matchedOPEDTemplates.isEmpty)
                ? ChapterHelper.loadMatchedTemplateBundles(
                    chapters: activeExportChapters,
                    openingTemplatePath: activeExportPreset?.openingTemplateASSPath,
                    endingTemplatePath: activeExportPreset?.endingTemplateASSPath
                )
                : []

            let result: SubtitleExportResult
            if isSubCompareExport {
                result = try model.exportSubCompareMaster(
                    to: destinationURL,
                    includeSRT: includeSRT,
                    includeASS: includeASS,
                    includeReleaseNotes: includeReleaseNotes,
                    styleOverride: styleDraft,
                    extraASSBundles: extraBundles,
                    format: format
                )
            } else if let job = targetJob {
                result = try model.exportJobSubtitles(
                    for: job.uid,
                    to: destinationURL,
                    includeSRT: includeSRT,
                    includeASS: includeASS,
                    includeReleaseNotes: includeReleaseNotes,
                    styleOverride: styleDraft,
                    extraASSBundles: extraBundles,
                    format: format
                )
            } else {
                return
            }
            lastResult = result
            errorMessage = nil
            muxedResult = nil
            muxErrorMessage = nil

            if !format.isStandalone && (format == .mkv || alsoMuxMKV),
               let sourceVideo = muxSourceVideoURL,
               let subtitleURL = result.assURL ?? result.srtURL
            {
                let outputURL = MKVMuxer.defaultOutputURL(
                    forSourceVideo: sourceVideo,
                    inDirectory: destinationURL,
                    stem: filenameStem
                )
                let options = MKVMuxOptions(
                    trackTitle: muxTrackTitle,
                    languageCode: muxLanguageCode,
                    isDefaultTrack: muxIsDefault,
                    isForcedTrack: muxIsForced,
                    fontAttachmentPaths: muxFontPaths,
                    outputURL: outputURL
                )
                let mkvmergePath = resolvedMkvmergePath
                let ffmpegPath = resolvedFFmpegPath

                isMuxing = true
                muxTask = Task {
                    defer {
                        isMuxing = false
                        muxTask = nil
                    }
                    do {
                        let muxRes = try await MKVMuxer.mux(
                            sourceVideoURL: sourceVideo,
                            subtitleURL: subtitleURL,
                            options: options,
                            mkvmergePath: mkvmergePath,
                            ffmpegPath: ffmpegPath
                        )
                        muxedResult = muxRes
                        muxErrorMessage = nil
                    } catch MKVMuxError.cancelled, is CancellationError {
                        return
                    } catch {
                        muxErrorMessage = error.localizedDescription
                    }
                }
            }
        } catch {
            lastResult = nil
            errorMessage = error.localizedDescription
        }
    }
}
