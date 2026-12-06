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
        styleOverride: ASSStyleOptions? = nil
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
                typesetBounds: cue.typesetBounds
            )
        }

        let stem = SubtitleExporter.baseFilenameStem(
            forVideoPath: job.sourcePath,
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
            assStyle: styleOverride ?? preset?.assStyleOptions ?? .default
        )

        let result = try SubtitleExporter.export(
            cues: exportables,
            revisions: job.translationRevisions,
            stem: stem,
            to: directory,
            options: options
        )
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

    @State private var includeSRT: Bool = true
    @State private var includeASS: Bool = true
    @State private var includeReleaseNotes: Bool = false
    @State private var destinationURL: URL = FileManager.default.temporaryDirectory
    @State private var styleDraft: ASSStyleOptions = .default
    @State private var showStyleOverride: Bool = false
    @State private var lastResult: SubtitleExportResult? = nil
    @State private var errorMessage: String? = nil

    private var targetJob: ExtractionJob? {
        model.activeExportJob()
    }

    private var jobCues: [SubtitleCue] {
        guard let job = targetJob else { return [] }
        return model.fetchCues().filter { $0.jobUID == job.uid }
    }

    private var exportableCueCount: Int {
        jobCues.filter { !$0.isNoise && !$0.editedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
    }

    private var skippedNoiseCount: Int {
        jobCues.filter(\.isNoise).count
    }

    private var typesetCount: Int {
        jobCues.filter { $0.isTypeset && !$0.isNoise }.count
    }

    private var revisionCount: Int {
        targetJob?.translationRevisions.count ?? 0
    }

    private var isDestinationWritable: Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: destinationURL.path, isDirectory: &isDir)
            && isDir.boolValue
            && FileManager.default.isWritableFile(atPath: destinationURL.path)
    }

    private var filenameStem: String {
        guard let job = targetJob else { return "subtitles" }
        return SubtitleExporter.baseFilenameStem(forVideoPath: job.sourcePath, fallbackTitle: job.title)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerSection
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: Space.lg) {
                    if let job = targetJob {
                        formatsSection(job: job)
                        styleOverrideSection(job: job)
                        destinationSection(job: job)

                        if let errorMessage {
                            errorBanner(message: errorMessage)
                        }

                        if let result = lastResult {
                            exportedFilesSection(result: result)
                        }
                    } else {
                        ContentUnavailableView(
                            "No Job Selected",
                            systemImage: "square.and.arrow.up",
                            description: Text("Add and extract a video before exporting subtitles.")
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
            if let job = targetJob {
                destinationURL = model.defaultExportDirectory(for: job)
                includeReleaseNotes = !job.translationRevisions.isEmpty
                styleDraft = model.resolvedPreset(for: job)?.assStyleOptions ?? .default
            }
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(alignment: .top, spacing: Space.md) {
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.xs) {
                    Text("Export Subtitles")
                        .font(.title3.weight(.semibold))
                    InfoPopoverButton(
                        title: "SRT & Styled ASS Export",
                        message: "SubRip (.srt) exports clean UTF-8 cues with <i> italics and noise excluded.\n\nASS v4+ (.ass) matches the source video's PlayResX × PlayResY and includes Default, Top (\\an8), Secondary (dual speaker), and positioned BGR-colored Typeset styles ready for Aegisub."
                    )
                }

                if let job = targetJob {
                    Text("\(job.title) • \(job.videoWidth)×\(job.videoHeight) • \(exportableCueCount) cues (\(skippedNoiseCount) noise excluded\(typesetCount > 0 ? ", \(typesetCount) typeset" : ""))")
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

    private func formatsSection(job: ExtractionJob) -> some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            Text("Output Formats")
                .font(.headline)

            VStack(alignment: .leading, spacing: Space.sm) {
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
                    detail: "Aegisub v4+ script matching \(job.videoWidth)×\(job.videoHeight) with Default, Top (\\an8), Secondary, and Typeset (\\pos + BGR color) styles.",
                    help: "Export a styled Aegisub-compatible .ass file preserving positioning, italics, dual speakers, and colored signs"
                )

                Divider()

                formatToggleRow(
                    isOn: $includeReleaseNotes,
                    title: "Translation Release Notes (_release_notes.md)",
                    filename: "\(filenameStem)_release_notes.md",
                    detail: revisionCount > 0
                        ? "Markdown table of \(revisionCount) approved translation revision\(revisionCount == 1 ? "" : "s") with timestamps, original/revised text, and audio context."
                        : "Optional Markdown summary (0 translation revisions logged — verbatim OCR output).",
                    help: "Write a companion Markdown table documenting accepted translation edits"
                )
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

    // MARK: - Destination

    private func styleOverrideSection(job: ExtractionJob) -> some View {
        let presetStyle = model.resolvedPreset(for: job)?.assStyleOptions ?? .default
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

    private func destinationSection(job: ExtractionJob) -> some View {
        VStack(alignment: .leading, spacing: Space.sm) {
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
                    if let sourceParent = model.sourceVideoParentDirectoryIfPresent(for: job) {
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
            .keyboardShortcut(.cancelAction)
            .help("Close the Export sheet")

            Spacer()

            Button(lastResult == nil ? "Export" : "Export Again") {
                performExport()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(targetJob == nil || (!includeSRT && !includeASS && !includeReleaseNotes))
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

    private func performExport() {
        guard let job = targetJob else { return }
        do {
            let result = try model.exportJobSubtitles(
                for: job.uid,
                to: destinationURL,
                includeSRT: includeSRT,
                includeASS: includeASS,
                includeReleaseNotes: includeReleaseNotes,
                styleOverride: styleDraft
            )
            lastResult = result
            errorMessage = nil
        } catch {
            lastResult = nil
            errorMessage = error.localizedDescription
        }
    }
}
