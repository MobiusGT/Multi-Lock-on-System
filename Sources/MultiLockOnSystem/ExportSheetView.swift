import AppKit
import CoreMedia
import MultiLockOnSystemKit
import PsychoFrame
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
        FileRepresentation(exportedContentType: .data) { item in
            SentTransferredFile(item.fileURL)
        }
    }
}

// MARK: - Export Sheet View

extension SubtitleExportOptions {
    /// Called only for the final file write. Preview, preflight and batch contexts stay clean.
    mutating func configureReviewComments(exportsASS: Bool, cleanCopy: Bool, track: ASSReviewMetadata.Track) {
        includeReviewMetadata = exportsASS && !cleanCopy
        reviewTrack = track
    }
}

/// S-026 Export sheet (`⌘E` or toolbar Export…) supporting `.srt`, styled Aegisub `.ass`,
/// optional `<filename>_release_notes.md`, actionable read-only error recovery, Finder reveal,
/// and `Transferable` drag-out file badges.
struct ExportSheetView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings
    @Environment(\.undoManager) private var undoManager
    /// 12-18 the main window's undo manager, so QC Fix-It changes share one `⌘Z` history with the workspaces.
    var mainUndoManager: UndoManager? = nil
    var startInRenderedQC = false
    @State private var session = ExportSession()

    // What is unfolded or opened on top of the sheet. Nothing of it changes what is exported.
    @State private var didOpenRenderedQC = false
    @State private var showStyleOverride = false
    @State private var showQCDetails = false
    @State private var showGateQCDetails = false
    @State private var showCleanup = false
    @State private var showChaptersSection = false
    @State private var showHonorificDiscovery = false
    @State private var showMasteringSection = false
    @State private var showOutputTracksSection = false
    @State private var showCueInclusionSheet = false
    @State private var copiedSummary = false
    @State private var speakerMappingRequest: EpisodeSpeakerAssignmentRequest?
    @State private var qcFixRequest: QCFixItRequest?
    @State private var renderedQCRequest: RenderedSubtitleQCSheetRequest?
    @FocusState private var focusedField: ExportSheetField?

    private var isSubCompareExport: Bool {
        ExportSession.exportsComparison(model)
    }

    private var hasExportTarget: Bool { session.context != nil }
    private var exportableCueCount: Int { session.preflight?.cueCount ?? session.context?.table.exportable ?? 0 }
    private var skippedNoiseCount: Int { session.context?.table.noise ?? 0 }
    private var signCount: Int { session.context?.table.signs ?? 0 }
    private var revisionCount: Int { session.context?.revisions.count ?? 0 }
    private var theaterQCNoteCount: Int { session.context?.includeTheaterQCNotes == true ? session.context?.theaterQCNoteCount ?? 0 : 0 }
    private var exportWidth: Int { session.context?.options.videoWidth ?? 1920 }
    private var exportHeight: Int { session.context?.options.videoHeight ?? 1080 }
    private var exportTitle: String { session.context?.options.title ?? "Subtitles" }
    private var muxSourceVideoURL: URL? { session.context?.muxSource }

    private var resolvedMkvmergePath: String? {
        model.dependencies.probes[.mkvmerge]?.executablePath
    }

    private var resolvedFFmpegPath: String? {
        model.dependencies.probes[.ffmpeg]?.executablePath
    }

    private var matchedOPEDTemplates: [MatchedChapterTemplate] { session.context?.templates ?? [] }

    private var opedTemplatesPopoverMessage: String {
        let items = matchedOPEDTemplates.map { match in
            "• \(match.chapter.kind.displayTitle) (\(match.chapter.formattedRange)) ← \(match.filename)"
        }
        let offsetNote = session.styleDraft.globalTimingOffsetMs == 0
            ? "Templates are shifted to each chapter's exact start timestamp."
            : "Templates are shifted to each chapter's start timestamp plus your \(session.styleDraft.globalTimingOffsetMs > 0 ? "+" : "")\(session.styleDraft.globalTimingOffsetMs) ms global offset."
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
                        if session.analyzesHonorifics {
                            ExportHonorificsSection(
                                analysis: session.honorificAnalysis,
                                candidates: session.honorificCandidates,
                                policy: session.honorificsPolicy,
                                stem: session.filenameStem,
                                fileExtension: session.exportsASS ? "ass" : (session.exportsSUP ? "sup" : "vtt"),
                                filenameTemplate: session.context?.filenameTemplate,
                                filenameContext: session.currentFilenameContext,
                                canEditRules: session.honorificsPreset != nil && !session.isExporting,
                                isDualEnabled: $session.dualHonorifics,
                                showDiscovery: $showHonorificDiscovery,
                                onAddRule: addHonorificRule
                            )
                        }
                        if session.exportsASS || session.exportsSRT || session.exportsVTT || session.exportsSUP {
                            ExportOutputTracksSection(
                                cueCounts: session.outputTrackCueCounts,
                                totalCueCount: session.context?.table.trackBuilderInputs.count ?? 0,
                                overrideCount: session.trackCueOverrides.count,
                                isExporting: session.isExporting,
                                selectedTracks: $session.selectedOutputTracks,
                                isExpanded: $showOutputTracksSection,
                                onCustomizeCueInclusion: { showCueInclusionSheet = true }
                            )
                        }
                        preflightSection
                        PreExportQCGateCard(
                            gate: $session.preExportGate,
                            isExporting: session.isExporting,
                            isExpanded: $showGateQCDetails,
                            onAction: handleGateQCAction
                        )
                        preExportQCSection
                        styleOverrideSection
                        if session.exportsASS {
                            ExportMasteringSection(
                                readiness: model.masteringReadiness,
                                extraMissing: session.masteringExtraMissing,
                                hasVideo: muxSourceVideoURL != nil,
                                isMuxing: session.muxesMKV,
                                fontDirectories: session.context?.fontDirectories ?? [],
                                mergeSourceCount: session.hygieneMergePaths(in: model).count,
                                report: session.lastMastering,
                                isExpanded: $showMasteringSection,
                                collectFonts: $session.masterCollectFonts,
                                excludeSystemFonts: $session.masterExcludeSystemFonts,
                                hygiene: $session.masterHygiene,
                                snapFrames: $session.masterSnapFrames,
                                onOpenDependencies: {
                                    model.settingsTab = .dependencies
                                    openSettings()
                                }
                            )
                        }
                        if !session.format.isStandalone && muxSourceVideoURL != nil {
                            muxMKVSection
                            mkvChaptersSection
                        }
                        destinationSection

                        if let pgsProgressText = session.pgsProgressText {
                            pgsProgressBanner(message: pgsProgressText)
                        }

                        if let errorMessage = session.errorMessage {
                            errorBanner(message: errorMessage)
                        }

                        if let result = session.lastResult {
                            exportedFilesSection(result: result)
                        }

                        if session.isMuxing {
                            muxingProgressBanner
                        } else if let muxErrorMessage = session.muxErrorMessage {
                            muxErrorBanner(message: muxErrorMessage)
                        } else if let muxedResult = session.muxedResult {
                            muxedConfirmationBanner(result: muxedResult)
                        }

                        if let report = session.lastVerificationReport {
                            verificationReportBanner(report)
                        }

                        if let historySaveWarning = session.historySaveWarning {
                            InlineBanner(
                                symbol: "exclamationmark.triangle.fill",
                                title: "Export History Not Saved",
                                detail: historySaveWarning,
                                tone: .warning,
                                actionTitle: "Dismiss",
                                actionHelp: "Dismiss export history save warning"
                            ) {
                                session.historySaveWarning = nil
                            }
                        }
                    } else if let errorMessage = session.errorMessage {
                        errorBanner(message: errorMessage)
                    } else if session.loadedRevision == nil {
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
        .frame(width: LayoutMetric.sheetWide, height: 584) // grid: ok modal sheet proportion
        .noInitialFocus()
        .sheetUndoRouting(parentUndoManager: mainUndoManager)
        .onAppear { model.flushPendingCueEdits() }
        .task(id: model.exportRevision) {
            guard await session.load(from: model) else { return }
            if startInRenderedQC && !didOpenRenderedQC {
                didOpenRenderedQC = true
                openRenderedQC(initialTab: .renderedQC)
            }
            await session.refreshQCReport()
        }
        .task(id: session.preflightKey) {
            copiedSummary = false
            await session.refreshPreflight()
        }
        .task(id: session.honorificsKey) { await session.analyzeHonorifics() }
        .task(id: session.destinationURL) { await session.checkDestination() }
        .task(id: session.styleDraft.globalTimingOffsetMs) {
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            await session.refreshQCReport()
        }
        .task(id: session.preflight?.styleNames) {
            // 12-18: the missing-style check needs the rendered `[V4+ Styles]` names from pre-flight.
            guard session.preflight?.styleNames != nil else { return }
            await session.refreshQCReport()
        }
        .task(id: gateKey) { await session.refreshGate(in: model) }
        .sheet(item: $speakerMappingRequest) { request in
            EpisodeSpeakerAssignmentSheet(request: request, parentUndoManager: mainUndoManager ?? undoManager)
                .sheetCanvas()
        }
        .sheet(item: $qcFixRequest) { request in
            QCFixItSheetView(request: request) { [model, mainUndoManager, undoManager] proposals in
                model.applyQCFixes(proposals, source: request.source, undoManager: mainUndoManager ?? undoManager)
            }
            .sheetCanvas()
        }
        .sheet(item: $renderedQCRequest) { request in
            RenderedSubtitleQCSheetView(request: request)
                .sheetCanvas()
        }
        .sheet(isPresented: $showCueInclusionSheet) {
            TrackCueInclusionSheet(
                inputs: session.context?.table.trackBuilderInputs ?? [],
                overrides: session.trackCueOverrides,
                onCommitOverrides: { updated, actionName in
                    session.setTrackOverrides(updated, actionName: actionName, in: model, undoManager: undoManager ?? mainUndoManager)
                }
            )
            .sheetCanvas()
        }
        .onChange(of: session.dualHonorifics) { _, enabled in session.dualHonorificsDidChange(to: enabled) }
        .onChange(of: session.selectedOutputTracks) { _, tracks in session.outputTracksDidChange(to: tracks) }
        .interactiveDismissDisabled(session.isExporting)
        .onDisappear {
            session.cancelAllTasks()
            model.chapterGenerationProcessBox.terminateTreeAndClear()
            let player = model.chapterPreviewPlayer
            Task { await player.teardown() }
        }
    }

    private var gateKey: PreExportQCGate.Key? { session.gateKey(in: model) }

    private func openRenderedQC(initialTab: RenderedQCSheetTab) {
        guard let request = session.makeRenderedQCRequest(initialTab: initialTab, in: model) else { return }
        renderedQCRequest = request
    }

    private func addHonorificRule(_ candidate: DiscoveredHonorificCandidate, action: CustomHonorificAction) {
        guard let preset = session.honorificsPreset, !session.isExporting else { return }
        var rules = preset.customHonorifics
        guard !rules.contains(where: { CustomHonorificRule.normalizedSuffix($0.suffix).lowercased() == candidate.suffix }) else {
            return
        }
        rules.append(CustomHonorificRule(suffix: candidate.suffix, action: action, notes: "Added from Export discovery"))
        model.replaceCustomHonorifics(rules, for: preset.uid, actionName: "Add Honorific Rule", undoManager: undoManager)
    }

    private var preflightSection: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack {
                Text("Export Pre-Flight").font(.headline)
                Spacer()
                Button(copiedSummary ? "Copied" : "Copy Edit Summary", systemImage: "doc.on.doc") {
                    guard let summary = session.preflight?.summary, !summary.isEmpty else { return }
                    NSPasteboard.general.clearContents()
                    copiedSummary = NSPasteboard.general.setString(summary, forType: .string)
                }
                .disabled(session.preflight?.summary.isEmpty != false)
                .help("Copy edited cue text and adjusted cue times as a Markdown list")
            }
            if let report = session.preflight {
                Text("[CHECK] \(report.check) · [TIMING] \(report.timing) · \(report.templateStatus)")
                    .monospacedDigit()
                if session.usesASSRendering { fontStatus(report.fonts) }
            } else {
                Text("Checking cues and templates…").foregroundStyle(.secondary)
            }
            HStack(spacing: Space.sm) {
                Button(session.cleanup == .all ? "Reset Cleanup" : "Apply All Cleanup") {
                    session.cleanup = session.cleanup == .all ? .init() : .all
                }
                .help("Change only the exported copy. Original cues and approvals stay unchanged.")
                InfoPopoverButton(title: "Subtitle Cleanup", message: "Signs and translator notes are preserved. Identical cues can merge across gaps up to 500 ms when their styling, speaker, layer and review flags match.")
                if session.exportsASS {
                    Spacer(minLength: Space.xs)
                    Button("Rendered QC…", systemImage: "eye.circle") {
                        openRenderedQC(initialTab: .renderedQC)
                    }
                    .buttonStyle(.bordered)
                    .disabled(session.isExporting || session.context == nil)
                    .help("Sweep rendered libass frames for event collisions, canvas clipping, zero-pixel cues, and font fallbacks")
                    .accessibilityLabel("Open Rendered Subtitle QC")

                    Button("Font Portability…", systemImage: "textformat.alt") {
                        openRenderedQC(initialTab: .fontPortability)
                    }
                    .buttonStyle(.bordered)
                    .disabled(session.isExporting || session.context == nil)
                    .help("Simulate attachments-only playback (allowSystemFontFallback: false) vs. macOS system fonts")
                    .accessibilityLabel("Open 3-State Font Portability Simulator")

                    if session.honorificAnalysis?.hasHonorificVariants == true {
                        Button("Visual Diff (eng/enm)…", systemImage: "sparkles.rectangle.stack") {
                            openRenderedQC(initialTab: .visualDiff)
                        }
                        .buttonStyle(.bordered)
                        .disabled(session.isExporting || session.context == nil)
                        .help("Visually compare the rendered eng and enm honorifics tracks pixel-by-pixel")
                        .accessibilityLabel("Compare rendered eng and enm subtitle variants")
                    }
                }
            }
            FullRowDisclosure("Subtitle Cleanup", collapsedTitle: session.cleanup == .init() ? "Subtitle Cleanup · Off" : "Subtitle Cleanup · On",
                              help: "Choose which changes to make to this export", isExpanded: $showCleanup) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Toggle("Strip hearing-impaired cues", isOn: $session.cleanup.stripSDH)
                        .help("Remove music marks, uppercase speaker labels and recognized sound directions")
                    Toggle("Use em dashes and smart quotes", isOn: $session.cleanup.normalizeTypography)
                        .help("Replace double hyphens and straight quotation marks")
                    Toggle("Collapse redundant spaces", isOn: $session.cleanup.collapseSpaces)
                        .help("Keep line breaks and reduce repeated spaces and tabs")
                    Toggle("Remove empty and zero-duration cues", isOn: $session.cleanup.removeEmptyOrZeroDuration)
                        .help("Skip cues with no text or no playback time")
                    Toggle("Merge consecutive duplicates", isOn: $session.cleanup.mergeDuplicates)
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

    private func fontStatus(_ fonts: [ASSFontInspector.Result]) -> some View {
        let files = Dictionary(fonts.compactMap { font in font.fileURL.map { ($0.path, font) } },
                               uniquingKeysWith: { first, _ in first })
        let guarded = files.filter(\.value.requiresOptIn)
        let remaining = Set(files.keys).subtracting(guarded.keys).subtracting(session.muxFontPaths)
        let warnings = Set(fonts.compactMap(\.warning)).sorted()
        return VStack(alignment: .leading, spacing: Space.xs) {
            HStack {
                Text("\(fonts.count) font faces inspected · \(session.muxFontPaths.count) files selected")
                    .help(fonts.map(\.face.label).joined(separator: "\n"))
                Spacer()
                Button("Collect & Attach Fonts") {
                    session.attachFonts(remaining.sorted())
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
                    get: { session.muxFontPaths.contains(path) },
                    set: { selected in
                        if selected { session.attachFonts([path]) }
                        else { session.muxFontPaths.removeAll { $0 == path } }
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
            if session.format.isStandalone, muxSourceVideoURL != nil, !remaining.isEmpty {
                Text("Collecting fonts also enables a separate MKV copy.").foregroundStyle(.secondary)
            }
            if !warnings.isEmpty {
                Label(warnings.joined(separator: "\n"), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Surface.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var cleanCopy: Binding<Bool> {
        Binding { session.cleanCopy } set: { value in
            session.setCleanCopy(value) { try model.container.mainContext.save() }
        }
    }

    @ViewBuilder private var reviewOptions: some View {
        if session.exportsASS {
            Toggle("Clean Copy", isOn: cleanCopy)
                .toggleStyle(.checkbox)
                .help("Omit hidden review comments from the .ass file. Keep existing sign, Romaji and quality notes.")
            Text("Hidden Comment: lines store transcripts, Romaji, AI translations, review marks, speakers and karaoke timing. Choose Clean Copy to leave them out.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        if session.exportsSRT || session.exportsVTT {
            Text("SRT and WebVTT omit review details. Save a .zgmfx project to keep them.")
                .font(.caption)
                .foregroundStyle(.secondary)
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
                    let signs = signCount > 0 ? ", \(signCount) \(signCount == 1 ? "sign" : "signs")" : ""
                    let detail = isSubCompareExport ? "Master Track" : "\(skippedNoiseCount) noise excluded\(signs)"
                    Text("\(exportTitle) • \(exportWidth)×\(exportHeight) • \(exportableCueCount) cues (\(detail))")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer()
            if !isSubCompareExport { HonorificsSourceBadge(jobUID: model.activeExportJob()?.uid) }
        }
        .tracksHonorificsSource(of: isSubCompareExport ? nil : model.activeExportJob()?.uid)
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
                        selection: $session.format,
                        help: help
                    ) { option in
                        switch option {
                        case .ass: "ASS Subtitle File (.ass)"
                        case .srt: "SRT Subtitle File (.srt)"
                        case .vtt: "WebVTT Subtitle File (.vtt)"
                        case .pgsSUP: "Blu-ray PGS (.sup)"
                        case .combined: "Combined / Custom Files"
                        case .mkv: "MKV Mux (.muxed.mkv)"
                        }
                    }
                    .help(help)
                    InfoPopoverButton(title: "Export Format", message: "ASS preserves styles, placement, staff credits and matching opening and ending templates. SRT keeps dialogue and basic italics. WebVTT (.vtt) exports clean UTF-8 cues with <i> italics and line:10% top placement for Jellyfin and web players. Blu-ray PGS (.sup) rasterizes styled ASS bitmaps in pure Swift with BT.709 palettes and 90 kHz timing. Combined lets you pick multiple formats and release notes. MKV creates a separate video copy alongside the selected subtitles.")
                }
                .onChange(of: session.format) { _, choice in session.formatDidChange(to: choice) }
                if session.format.isStandalone {
                    let previewName = session.liveExportPlan?.previewFilenames.joined(separator: "  ·  ")
                        ?? "\(session.filenameStem).en.\(session.format.fileExtension)"
                    Text(previewName)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(previewName)
                        .accessibilityLabel("Output filename \(previewName)")
                } else {
                    formatToggleRow(
                        isOn: $session.includeSRT,
                        title: "SubRip (.srt)",
                        filename: session.liveExportPlan?.srtTarget?.filename ?? "\(session.filenameStem).srt",
                        detail: "Universal UTF-8 subtitles with <i> italics, dual-speaker lines, and noise cues excluded.",
                        help: "Export a standard .srt file compatible with all players and muxers"
                    )

                    Divider()

                    formatToggleRow(
                        isOn: $session.includeVTT,
                        title: "WebVTT (.vtt)",
                        filename: session.liveExportPlan?.vttTargets.map(\.filename).joined(separator: ", ") ?? "\(session.filenameStem).vtt",
                        detail: "Web & Jellyfin UTF-8 subtitles with <i> italics, ASS override stripping, and line:10% Top cues.",
                        help: "Export a standards-compliant WebVTT .vtt file (supports Dual eng/enm sidecars)"
                    )

                    Divider()

                    formatToggleRow(
                        isOn: $session.includeASS,
                        title: "Advanced SubStation Alpha (.ass)",
                        filename: session.liveExportPlan?.assTargets.map(\.filename).joined(separator: ", ") ?? "\(session.filenameStem).ass",
                        detail: "Aegisub v4+ script matching \(exportWidth)×\(exportHeight) with Default, Top (\\an8), Secondary, and Typeset (\\pos + BGR color) styles.",
                        help: "Export a styled Aegisub-compatible .ass file preserving positioning, italics, dual speakers, and colored signs"
                    )

                    Divider()

                    formatToggleRow(
                        isOn: $session.includePGSSUP,
                        title: "Blu-ray PGS (.sup)",
                        filename: session.liveExportPlan?.supTargets.map(\.filename).joined(separator: ", ") ?? "\(session.filenameStem).sup",
                        detail: "Pure-Swift HDMV PGS bitmap subtitles rasterized from your ASS styling with BT.709 palettes and exact 90 kHz timestamps.",
                        help: "Export Blu-ray PGS (.sup) bitmap subtitles (supports Dual eng/enm and Track Builder outputs)"
                    )
                }

                reviewOptions

                if session.exportsSUP {
                    pgsOptionsSection
                }

                if isSubCompareExport && session.usesASSRendering && !model.subCompareTracksWithNonDialogueASS.isEmpty {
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

                if session.usesASSRendering && !matchedOPEDTemplates.isEmpty {
                    HStack(spacing: Space.xs) {
                        Toggle("Inject Show Preset OP/ED .ass Templates (\(matchedOPEDTemplates.count))", isOn: $session.injectOPEDTemplates)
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

                if session.usesASSRendering, let karaoke = session.context?.karaoke {
                    karaokeMergeRow(karaoke)
                }

                if !session.format.isStandalone {
                    Divider()

                    formatToggleRow(
                        isOn: $session.includeReleaseNotes,
                        title: isSubCompareExport ? "Comparison & Polish Notes (_release_notes.md)" : "Translation Release Notes (_release_notes.md)",
                        filename: session.liveExportPlan?.releaseNotesTarget?.filename ?? "\(session.filenameStem)_release_notes.md",
                        detail: releaseNotesDetail,
                        help: "Write a companion Markdown table documenting track picks, timing overrides, or accepted translation edits"
                    )
                }

                if let tlSummary = translatorNotesSummary {
                    Divider()
                    HStack(spacing: Space.sm) {
                        Label("Cue Translator Notes", systemImage: "note.text")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        if tlSummary.assTop > 0 {
                            StatusBadge(title: "\(tlSummary.assTop) ASS Top (TLNote)", symbol: "captions.bubble", tone: .info)
                        }
                        if tlSummary.releaseNotes > 0 {
                            StatusBadge(title: "\(tlSummary.releaseNotes) Release Notes", symbol: "doc.text", tone: .ready)
                        }
                        if tlSummary.hidden > 0 {
                            StatusBadge(title: "\(tlSummary.hidden) Internal", symbol: "eye.slash", tone: .neutral)
                        }
                        Spacer()
                    }
                }

                Divider()
                HStack(spacing: Space.sm) {
                    Label("Spreadsheet Round-Trip", systemImage: "tablecells")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Export .xlsx…") {
                        if let scope = currentExportScope {
                            model.presentExportSpreadsheetPanel(scope: scope, format: .xlsx)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(session.context == nil)
                    .help("Export cues with stable UUIDs, baseline hashes, locks, and translator notes to Excel (.xlsx)")

                    Button("Export .csv…") {
                        if let scope = currentExportScope {
                            model.presentExportSpreadsheetPanel(scope: scope, format: .csv)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(session.context == nil)
                    .help("Export cues with stable UUIDs and baseline hashes to UTF-8 CSV (.csv)")

                    Button("Import Spreadsheet…") {
                        if let scope = currentExportScope {
                            dismiss()
                            model.presentImportSpreadsheetPanel(scope: scope)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(session.context == nil)
                    .help("Re-import a .csv or .xlsx file with stale-translation conflict resolution and Checkpoint Diff preview")
                }

                if let plan = session.liveExportPlan, !plan.targets.isEmpty {
                    Divider()
                    liveFilenamePreviewRow(plan)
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

    private var pgsOptionsSection: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.xs) {
                Label("Blu-ray PGS Options", systemImage: "photo.on.rectangle.angled")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                InfoPopoverButton(
                    title: "Blu-ray PGS (.sup) Rasterization",
                    message: "Renders styled ASS subtitles in pure Swift via PsychoFrame (straight RGBA8) into Blu-ray HDMV PGS bitmaps with BT.709 limited-range palettes, 2-object disjoint region splitting, and exact 90 kHz timestamps.\n\nAuto chooses fast Static Spans for standard dialogue and automatically switches to Frame-Accurate mode when \\fad, \\fade, \\move, \\t, or karaoke \\k tags are present."
                )
                Spacer(minLength: 0)
            }

            Grid(alignment: .leading, horizontalSpacing: Space.md, verticalSpacing: Space.sm) {
                GridRow {
                    Text("Resolution")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    AdaptiveOptionPicker(
                        "Resolution",
                        options: PGSResolutionPreset.allCases,
                        selection: $session.pgsResolution,
                        help: "Target PGS canvas resolution (720p, 1080p default, or 2160p UHD)"
                    ) { $0.displayLabel }
                    .disabled(session.isExporting)
                    .accessibilityLabel("PGS Canvas Resolution")
                }

                GridRow {
                    Text("Frame Rate")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    AdaptiveOptionPicker(
                        "Frame Rate",
                        options: PGSFrameRate.exportSheetCases,
                        selection: $session.pgsFrameRate,
                        help: "Blu-ray PCS frame rate and rational frame grid for animated spans"
                    ) { $0.displayLabel }
                    .disabled(session.isExporting)
                    .accessibilityLabel("PGS Frame Rate")
                }

                GridRow {
                    Text("Animated Tag Mode")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    AdaptiveOptionPicker(
                        "Animated Tag Mode",
                        options: PGSAnimationMode.allCases,
                        selection: $session.pgsAnimationMode,
                        help: "Auto detects animated ASS tags; Static Spans samples cue boundaries; Frame-Accurate steps every active video frame"
                    ) { $0.displayLabel }
                    .disabled(session.isExporting)
                    .accessibilityLabel("PGS Animated Tag Mode")
                }
            }
        }
        .padding(Space.sm)
        .background(Surface.cardHover, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                .strokeBorder(Surface.hairline, lineWidth: 1)
        )
    }

    private func pgsProgressBanner(message: String) -> some View {
        HStack(spacing: Space.sm) {
            ProgressView()
                .controlSize(.small)
            Text(message)
                .font(.callout.monospacedDigit())
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: Space.xs)
            Button("Stop") {
                session.exportTask?.cancel()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Cancel PGS bitmap rasterization and delete any partial temporary file")
            .accessibilityLabel("Stop PGS Rasterization")
        }
        .padding(Space.md)
        .background(Surface.infoFill, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder(Surface.info.opacity(0.45), lineWidth: 1)
        )
    }

    private func liveFilenamePreviewRow(_ plan: MasteringExportPlan) -> some View {
        let joined = plan.previewFilenames.joined(separator: "  ·  ")
        let isTemplated = session.context?.filenameTemplate?.isConfigured == true
        return VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.sm) {
                Label(isTemplated ? "Filename Preview (Template)" : "Filename Preview", systemImage: "doc.badge.gearshape")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: Space.xs)
                if !plan.overwritingPaths.isEmpty {
                    StatusBadge(
                        title: "Overwrites \(plan.overwritingPaths.count)",
                        symbol: "arrow.triangle.2.circlepath",
                        tone: .warning
                    )
                    .help("Existing files in the destination folder will be replaced atomically:\n" + plan.overwritingPaths.map(\.lastPathComponent).joined(separator: "\n"))
                }
                if plan.hasBlockingCollisions {
                    StatusBadge(
                        title: "Name Collision",
                        symbol: "exclamationmark.octagon.fill",
                        tone: .error
                    )
                    .help("Two planned outputs resolve to the same filename. Update your Show Preset Filename Template.")
                }
            }
            Text(joined)
                .font(.caption.monospaced())
                .foregroundStyle(.primary)
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help(plan.previewFilenames.joined(separator: "\n"))
                .accessibilityLabel("Planned output files: \(joined)")
        }
    }

    private var currentExportScope: CheckpointScope? {
        guard let context = session.context else { return nil }
        return context.isComparison ? .subCompareSession(context.id) : .job(context.id)
    }

    private var translatorNotesSummary: (assTop: Int, releaseNotes: Int, hidden: Int)? {
        guard let notes = session.context?.options.translatorNotes, !notes.isEmpty else { return nil }
        let assTop = notes.count { $0.visibility == .assTopStyle }
        let releaseNotes = notes.count { $0.visibility == .releaseNotesMarkdown }
        let hidden = notes.count { $0.visibility == .hiddenInternal }
        return (assTop, releaseNotes, hidden)
    }

    private var releaseNotesDetail: String {
        var parts: [String] = []
        if revisionCount > 0 {
            parts.append("\(revisionCount) \(isSubCompareExport ? "track selection / AI polish note" : "approved translation revision")\(revisionCount == 1 ? "" : "s")")
        }
        if let tlSummary = translatorNotesSummary, tlSummary.releaseNotes > 0 {
            parts.append("\(tlSummary.releaseNotes) translator \(tlSummary.releaseNotes == 1 ? "note" : "notes")")
        }
        if theaterQCNoteCount > 0 {
            parts.append("\(theaterQCNoteCount) Theater QC \(theaterQCNoteCount == 1 ? "note" : "notes")")
        }
        guard !parts.isEmpty else { return "Optional Markdown summary (0 notes logged)." }
        return "Markdown summary of \(parts.joined(separator: " and ")) with timestamps."
    }

    private func karaokeMergeRow(_ karaoke: KaraokeMergeSnapshot) -> some View {
        let matchesMedia = karaoke.matches(mediaPath: session.context?.mediaPath ?? "")
        let config = karaoke.tracks.first?.renderConfig ?? karaoke.config
        let detail = karaoke.tracks.count > 1 ? "\(karaoke.tracks.count) songs" : "\(config.layout.title) · \(config.tagStyle.title)"
        return VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.xs) {
                Toggle("Include Karaoke (S-057) · \(karaoke.lineCount) lines · \(detail)", isOn: $session.includeKaraoke)
                    .toggleStyle(.checkbox)
                    .help("Merge the karaoke styles and \\k events from the Karaoke workspace into the exported .ass at \(exportWidth)×\(exportHeight)")
                InfoPopoverButton(
                    title: "Include Karaoke",
                    message: "Adds all timed songs to the exported .ass. Each song keeps its own Romaji, Japanese, ruby and translation styles. Positions are rendered at this export's PlayRes, and LayoutResX and LayoutResY stay equal to PlayRes so vertical columns and \\pos scale the same in every player."
                )
                Spacer()
            }
            if !matchesMedia {
                Label(
                    "Karaoke was timed against \(karaoke.mediaTitle.isEmpty ? "other media" : karaoke.mediaTitle). Check the timing before including it.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.caption)
                .foregroundStyle(Surface.warning)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.leading, Space.xl)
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
        let errCount = session.qcReport.errorCount
        let warnCount = session.qcReport.warningCount
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)

        return VStack(alignment: .leading, spacing: Space.sm) {
            if session.qcReport.isClean {
                HStack(spacing: Space.sm) {
                    StatusBadge(title: "QC Passed — 0 Issues", symbol: "checkmark.seal.fill", tone: .ready)
                    Text("Reading speed, line length, flash duration, overlaps, and punctuation look clean.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer(minLength: Space.xs)
                    InfoPopoverButton(
                        title: "Pre-Export Subtitle QC",
                        message: "Automatically checks all exportable cues for reading speed spikes (> 22 / > 28 CPS), line count (> 2 rows) and length (> 42 chars), sub-minimum flashes (< 500 ms), same-zone overlaps after timing offset, and punctuation or unclosed italic tag glitches.\n\nAnime release checks cover leaked full-width Japanese punctuation, malformed {…} braces, styles missing from [V4+ Styles], dialogue longer than 7 s and stacked Bottom cues that can move to Top (\\an8)."
                    )
                }
            } else {
                let summaryTitle = "Pre-Export Subtitle QC — \(errCount) \(errCount == 1 ? "Error" : "Errors") · \(warnCount) \(warnCount == 1 ? "Warning" : "Warnings")"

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
                        if session.qcFixableCount > 0 {
                            Button("Review Auto-Fixes…") { openQCFixIt() }
                                .controlSize(.small)
                                .disabled(session.isExporting)
                                .help("Preview \(session.qcFixableCount) mechanical \(session.qcFixableCount == 1 ? "fix" : "fixes") with Before → After diffs. Nothing changes until you apply, and applied fixes undo in one ⌘Z step.")
                        }
                        InfoPopoverButton(
                            title: "Pre-Export Subtitle QC",
                            message: "QC checks are non-blocking: jump straight to any line to polish it, or export immediately as-is.\n\nAnime release checks also flag leaked full-width Japanese punctuation, malformed {…} braces, styles missing from [V4+ Styles], dialogue longer than 7 s and stacked Bottom cues that can move to Top (\\an8). Review Auto-Fixes… previews the mechanical fixes; nothing is fixed automatically."
                        )
                    }

                    ScrollView {
                        VStack(alignment: .leading, spacing: Space.md) {
                            ForEach(session.qcReport.presentCategories) { category in
                                let catIssues = session.qcReport.issues(in: category)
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

            HygieneFixControls(report: session.hygieneReport) { autoFixHygiene() } restore: { restoreDismissedHygiene() }
                .disabled(session.isExporting)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .gridProbe("export-hygiene", area: "", edge: "=export-hygiene")
        }
        .padding(Space.md)
        .background(Surface.card, in: shape)
        .overlay(
            shape.strokeBorder(
                session.qcReport.isClean ? Surface.hairline
                    : errCount > 0 ? Surface.danger.opacity(0.45) : Surface.warning.opacity(0.45),
                lineWidth: 1
            )
        )
    }

    /// The same fixes as in STT Compare, on the lines that this export writes.
    private func autoFixHygiene() -> HygieneFixResult {
        guard !session.isExporting, let context = session.context else { return HygieneFixResult() }
        return model.autoFixHygiene(
            in: context.isComparison ? .subCompare(sessionID: model.subCompareSessionID) : .job(context.id),
            undoManager: mainUndoManager ?? undoManager
        )
    }

    private func restoreDismissedHygiene() {
        guard !session.isExporting, let context = session.context, !context.isComparison else { return }
        model.restoreDismissedHygiene(for: context.id, undoManager: mainUndoManager ?? undoManager)
    }

    private func handleGateQCAction(_ action: PreExportQCFixAction) {
        guard !session.isExporting else { return }
        switch action {
        case .jumpToCue(let cueID, let cueIndex):
            if let cueID {
                let dummy = SubtitleQCIssue(
                    id: "gate-jump-\(cueID.uuidString)",
                    severity: .error,
                    category: .flashDuration,
                    cueIndex: cueIndex,
                    cueID: cueID,
                    timecodeLabel: "",
                    summary: "",
                    measuredValue: ""
                )
                jumpToQCIssue(dummy)
            } else {
                model.sidebar = .sttCompare
                dismiss()
            }
        case .openSpeakerMapping:
            if let context = session.context, !context.isComparison {
                speakerMappingRequest = EpisodeSpeakerAssignmentRequest(jobUID: context.id)
            } else {
                model.sidebar = .sttCompare
                dismiss()
            }
        case .openFontPortability:
            openRenderedQC(initialTab: .fontPortability)
        case .openKaraokeWorkspace:
            model.sidebar = .karaoke
            dismiss()
        }
    }

    /// 12-18 strictly manual: snapshots the live cues only when the user asks for the Fix-It preview.
    private func openQCFixIt() {
        guard !session.isExporting, let context = session.context, model.flushPendingCueEdits() else { return }
        if context.isComparison {
            qcFixRequest = QCFixItRequest(
                workspace: "Master Track", source: .subCompare(sessionID: model.subCompareSessionID),
                inputs: model.subCompareQCInputs(), globalTimingOffsetMs: session.styleDraft.globalTimingOffsetMs
            )
        } else {
            qcFixRequest = QCFixItRequest(
                workspace: context.options.title, source: .job(context.id),
                inputs: model.qcInputs(forJob: context.id), globalTimingOffsetMs: session.styleDraft.globalTimingOffsetMs
            )
        }
    }

    private func jumpToQCIssue(_ issue: SubtitleQCIssue) {
        guard !session.isExporting else { return }
        if isSubCompareExport {
            if !model.visibleSubCompareRows.contains(where: { $0.id == issue.cueID }) {
                model.subCompareFilter = .all
            }
            model.subCompareSelectedRowID = issue.cueID
            model.seekSubComparePlayer(toRowID: issue.cueID)
        } else {
            model.goToCue(issue.cueID)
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
        let presetStyle = session.context?.options.assStyle ?? .default
        // 12-14a: a Show Preset typography replaces the built-in styles, so only Timing Shift applies here.
        let typography = session.context?.options.assStyleProfile
        let styleText = typography.map { "\($0.defaultStyle.sanitizedFontName) styles" }
            ?? "\(session.styleDraft.assFontName) \(session.styleDraft.assFontSize) pt"
        let offsetText = session.styleDraft.globalTimingOffsetMs == 0
            ? "0 ms"
            : "\(session.styleDraft.globalTimingOffsetMs > 0 ? "+" : "")\(session.styleDraft.globalTimingOffsetMs) ms"

        return VStack(alignment: .leading, spacing: Space.sm) {
            FullRowDisclosure(
                "ASS Styling & Timing Override",
                collapsedTitle: "ASS Styling & Timing (\(styleText) • \(offsetText))",
                help: "Override ASS v4+ font, outline, shadow, vertical margin, or global ±ms timing shift for this export only",
                isExpanded: $showStyleOverride
            ) {
                VStack(alignment: .leading, spacing: Space.sm) {
                    if typography != nil {
                        Text("This Show Preset uses its own ASS Typography & Styles (Presets & Glossary, ⌘5). Font, size, outline, shadow and margin overrides don’t apply. Timing Shift still does.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Grid(alignment: .leading, horizontalSpacing: Space.md, verticalSpacing: Space.sm) {
                        GridRow {
                            Text("Font Name")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            TextField("Arial", text: $session.styleDraft.assFontName)
                                .textFieldStyle(.roundedBorder)
                                .focused($focusedField, equals: .fontName)
                                .accessibilityLabel("Export ASS Font Name")
                                .help("Font family name written to the exported ASS v4+ script")
                                .disabled(typography != nil)
                        }

                        GridRow {
                            Text("Font Size & Margin")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            HStack(spacing: Space.md) {
                                Stepper(value: $session.styleDraft.assFontSize, in: 12...144, step: 2) {
                                    Text("\(session.styleDraft.assFontSize) pt")
                                        .font(.callout.monospacedDigit())
                                }
                                .help("ASS font size override")

                                Stepper(value: $session.styleDraft.assMarginV, in: 0...300, step: 4) {
                                    Text("MarginV \(session.styleDraft.assMarginV)")
                                        .font(.callout.monospacedDigit())
                                }
                                .help("ASS vertical margin override")
                            }
                            .disabled(typography != nil)
                        }

                        GridRow {
                            Text("Outline & Shadow")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            HStack(spacing: Space.md) {
                                Stepper(value: $session.styleDraft.assOutlineWidth, in: 0.0...12.0, step: 0.5) {
                                    Text("Outline \(String(format: "%.1f", session.styleDraft.assOutlineWidth))")
                                        .font(.callout.monospacedDigit())
                                }
                                .help("ASS border outline thickness override")

                                Stepper(value: $session.styleDraft.assShadowDepth, in: 0.0...12.0, step: 0.5) {
                                    Text("Shadow \(String(format: "%.1f", session.styleDraft.assShadowDepth))")
                                        .font(.callout.monospacedDigit())
                                }
                                .help("ASS drop shadow depth override")
                            }
                            .disabled(typography != nil)
                        }

                        GridRow {
                            Text("Timing Shift")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            HStack(spacing: Space.sm) {
                                Stepper(value: $session.styleDraft.globalTimingOffsetMs, in: -10000...10000, step: 50) {
                                    Text("\(session.styleDraft.globalTimingOffsetMs > 0 ? "+" : "")\(session.styleDraft.globalTimingOffsetMs) ms")
                                        .font(.callout.monospacedDigit())
                                }
                                .help("Shift all exported .srt and .ass timestamps by ±ms (clamped ≥ 0 ms)")

                                if session.styleDraft != presetStyle {
                                    Button("Reset to Preset") {
                                        session.styleDraft = presetStyle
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
        let collapsedTitle = session.alsoMuxMKV
            ? "Mux Directly into MKV (Enabled · \(engineSummary))"
            : "Mux Directly into MKV (Optional)"

        return VStack(alignment: .leading, spacing: Space.sm) {
            FullRowDisclosure(
                "Mux Directly into MKV",
                collapsedTitle: collapsedTitle,
                help: "Click anywhere on this row to configure optional non-destructive MKV muxing with subtitle flags and font attachments",
                isExpanded: $session.showMuxSection
            ) {
                VStack(alignment: .leading, spacing: Space.sm) {
                    HStack(spacing: Space.xs) {
                        Toggle("Also create muxed .mkv copy", isOn: $session.alsoMuxMKV)
                            .disabled(session.format == .mkv)
                            .toggleStyle(.checkbox)
                            .help("Create a separate non-destructive <name>.muxed.mkv copy alongside exported subtitles")
                        InfoPopoverButton(
                            title: "Non-Destructive MKV Muxing",
                            message: "Creates a separate <stem>.muxed.mkv file containing all original video, audio, subtitle, and chapter streams plus your newly exported subtitle track and optional attached fonts.\n\nYour original source video file is NEVER modified or overwritten."
                        )
                        Spacer()
                    }

                    if session.alsoMuxMKV {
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

                        if session.exportsDualHonorifics {
                            Label("Dual honorifics tracks replace this track. Titles, languages and the default flag follow the honorifics plan above.",
                                  systemImage: "captions.bubble")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Grid(alignment: .leading, horizontalSpacing: Space.md, verticalSpacing: Space.sm) {
                            GridRow {
                                Text("Track Title")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                TextField("English (Multi Lock-on)", text: $session.muxTrackTitle)
                                    .textFieldStyle(.roundedBorder)
                                    .disabled(session.exportsDualHonorifics)
                                    .focused($focusedField, equals: .muxTrackTitle)
                                    .accessibilityLabel("MKV Track Title")
                                    .help("Matroska track name shown in media players (e.g. IINA, VLC, Plex)")
                            }

                            GridRow {
                                Text("Language")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                HStack(spacing: Space.md) {
                                    TextField("eng", text: $session.muxLanguageCode)
                                        .textFieldStyle(.roundedBorder)
                                        .focused($focusedField, equals: .muxLanguage)
                                        .accessibilityLabel("MKV Track Language Code")
                                        .frame(width: 84)
                                        .help("ISO 639-2 language code (e.g. eng, jpn, spa)")

                                    Toggle("Default track", isOn: $session.muxIsDefault)
                                        .toggleStyle(.checkbox)
                                        .help("Mark the new subtitle track as the default Matroska subtitle stream")

                                    Toggle("Forced track", isOn: $session.muxIsForced)
                                        .toggleStyle(.checkbox)
                                        .help("Mark the new subtitle track as a forced subtitle stream (signs/songs)")
                                }
                                .disabled(session.exportsDualHonorifics)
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

                                        if !session.muxFontPaths.isEmpty {
                                            Button("Clear Fonts") {
                                                session.muxFontPaths.removeAll()
                                            }
                                            .buttonStyle(.borderless)
                                            .controlSize(.small)
                                            .foregroundStyle(.secondary)
                                            .help("Remove all attached font files")
                                        }
                                    }

                                    if !session.muxFontPaths.isEmpty {
                                        VStack(alignment: .leading, spacing: Space.xs) {
                                            ForEach(session.muxFontPaths, id: \.self) { fontPath in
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
                                                        session.muxFontPaths.removeAll { $0 == fontPath }
                                                    } label: {
                                                        Image(systemName: "xmark.circle.fill")
                                                            .font(.caption)
                                                            .foregroundStyle(.secondary)
                                                    }
                                                    .buttonStyle(.plain)
                                                    .help("Remove \(URL(fileURLWithPath: fontPath).lastPathComponent)")
                                                    .accessibilityLabel("Remove \(URL(fileURLWithPath: fontPath).lastPathComponent)")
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

                        let mkvPreview = session.liveExportPlan?.mkvTarget?.filename ?? "\(session.filenameStem).muxed.mkv"
                        Text("Output: \(mkvPreview) (original source video is never modified)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(mkvPreview)

                        Divider()

                        VStack(alignment: .leading, spacing: Space.xs) {
                            HStack(spacing: Space.xs) {
                                Toggle("Verify Staged Master Before Promotion", isOn: $session.verifyMuxedMaster)
                                    .toggleStyle(.checkbox)
                                    .font(.callout.weight(.medium))
                                    .help("Mux to a temporary MKV, reopen and verify streams, duration, subtitle flags, font attachments, chapters, cue bounds, and rendered ASS frames before replacing any existing master")
                                InfoPopoverButton(
                                    title: "Verified Master Export",
                                    message: "Writes the MKV to a hidden staged file first, then verifies all streams, container duration, subtitle track languages (including eng and enm), default/forced flags, attached fonts, chapters, cue bounds, and representative libass renders.\n\nIf verification fails or is cancelled, the staged file is deleted and any previous master stays untouched."
                                )
                            }
                            if session.verifyMuxedMaster {
                                HStack(spacing: Space.xs) {
                                    Toggle("Include Read-Only Audio QC (EBU R128 / True Peak)", isOn: $session.includeAudioQCInVerification)
                                        .toggleStyle(.checkbox)
                                        .font(.caption)
                                        .padding(.leading, Space.xl)
                                        .help("Measure integrated LUFS, loudness range (LRA), 4× True Peak (dBTP), clipping, silence spans, and L/R balance on the staged MKV without modifying audio")
                                    InfoPopoverButton(
                                        title: "Read-Only Audio QC",
                                        message: "Runs PsychoFrame's ITU-R BS.1770 / EBU R128 analyzer on the muxed audio stream and saves LUFS, LRA, True Peak (dBTP), and channel diagnostics in the verification report. Strictly read-only — audio is never re-encoded or modified."
                                    )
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

    // MARK: - Hybrid Spoiler-Free MKV Chapters (S-056)

    private var mkvChaptersSection: some View {
        let summary = session.chapterDetectionSummary
        let countLabel = session.chapterDrafts.isEmpty ? "0 chapters" : "\(session.chapterDrafts.count) chapter\(session.chapterDrafts.count == 1 ? "" : "s")"
        let statusTag: String = {
            if session.isOrderedChapterLocked { return "Ordered Chapters Protected" }
            if session.includeChaptersInMux { return "Muxing \(countLabel)" }
            return "\(summary.badgeTitle) · \(countLabel)"
        }()

        return VStack(alignment: .leading, spacing: Space.sm) {
            FullRowDisclosure(
                "MKV Chapters (S-056)",
                collapsedTitle: "MKV Chapters (\(statusTag))",
                help: "Click anywhere on this row to inspect, rename, generate, preview, and mux spoiler-free MKV chapters",
                isExpanded: $showChaptersSection
            ) {
                VStack(alignment: .leading, spacing: Space.sm) {
                    // Status badges + contextual help
                    HStack(spacing: Space.sm) {
                        StatusBadge(
                            title: summary.badgeTitle,
                            symbol: summary.mode == .renameExisting ? "list.bullet.rectangle" : "sparkles.rectangle.stack",
                            tone: summary.mode == .renameExisting ? .info : .neutral
                        )
                        if summary.hasOrderedChapters {
                            StatusBadge(
                                title: session.orderedChaptersUnlocked ? "Ordered Chapters Unlocked" : "Ordered Chapters Protected",
                                symbol: session.orderedChaptersUnlocked ? "lock.open.fill" : "lock.shield.fill",
                                tone: .warning
                            )
                        }
                        Spacer(minLength: Space.xs)
                        InfoPopoverButton(
                            title: "Hybrid Spoiler-Free MKV Chapters",
                            message: "Detects generic chapter titles (Chapter 1, Part A, timestamps) to choose Rename vs. Generate mode automatically.\n\nPropose Baseline uses zero-AI OP/ED gaps, major scene cuts (>= 0.30), and dialogue gaps. Opt-in AI Rename/Generate creates spoiler-free titles with Unsure flags and best guesses.\n\nVerify any chapter via targeted PsychoFrame previews (First 30s / Last 30s for >= 30 s chapters, or single Preview under 30 s) before FFMETADATA1 muxing."
                        )
                    }

                    Text(summary.detailText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    // Ordered-chapter / linked-segment safety warning
                    if summary.hasOrderedChapters {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            HStack(alignment: .top, spacing: Space.sm) {
                                Image(systemName: "lock.shield.fill")
                                    .foregroundStyle(Surface.warning)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Matroska Ordered Chapters / Linked Segments Detected")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Surface.warning)
                                    Text("Chapter replacement is locked by default so linked-segment OP/ED editions are never overwritten silently.")
                                        .font(.caption)
                                        .foregroundStyle(.primary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            Toggle("Unlock chapter replacement for this export", isOn: $session.orderedChaptersUnlocked)
                                .toggleStyle(.checkbox)
                                .font(.caption)
                                .help("Allow writing custom FFMETADATA1 chapters onto a copy of this ordered-chapter MKV")
                                .onChange(of: session.orderedChaptersUnlocked) { _, unlocked in
                                    if !unlocked { session.includeChaptersInMux = false }
                                }
                        }
                        .padding(Space.sm)
                        .background(Surface.warningFill, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                .strokeBorder(Surface.warning.opacity(0.45), lineWidth: 1)
                        )
                    }

                    // Include in MKV remux toggle
                    HStack(spacing: Space.sm) {
                        Toggle("Include edited chapters in muxed .mkv (FFMETADATA1)", isOn: $session.includeChaptersInMux)
                            .toggleStyle(.checkbox)
                            .disabled(session.isOrderedChapterLocked || session.chapterDrafts.isEmpty)
                            .help("Write the verified chapter list via a temporary FFMETADATA1 file (-map_chapters) into the non-destructive .muxed.mkv copy")
                            .onChange(of: session.includeChaptersInMux) { _, enabled in
                                if enabled {
                                    session.alsoMuxMKV = true
                                }
                            }
                        Spacer(minLength: 0)
                    }

                    // Action bar (Zero-AI baseline + vDSP OP/ED + Opt-In AI + Import/Export + Add + Thumbnails)
                    VStack(alignment: .leading, spacing: Space.xs) {
                        HStack(spacing: Space.sm) {
                            Button("Propose Baseline", systemImage: "wand.and.rays") {
                                session.proposeBaselineChapters(in: model, undoManager: undoManager ?? mainUndoManager)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(session.isGeneratingChaptersAI || session.isDetectingVDSPChapters)
                            .help("Recompute zero-AI structural chapters from container OP/ED metadata, major scene cuts (>= 0.30), and dialogue gaps")

                            if session.isDetectingVDSPChapters {
                                HStack(spacing: Space.xs) {
                                    ProgressView()
                                        .controlSize(.mini)
                                    Text("Matching OP/ED…")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            } else {
                                Button("Generate From OP/ED (Zero-AI)", systemImage: "waveform.path.ecg") {
                                    session.generateChaptersFromOPED(in: model, undoManager: undoManager ?? mainUndoManager)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(session.isGeneratingChaptersAI || session.context == nil)
                                .help("Generate Prologue, Opening, Part A/B, Ending, and Preview/Epilogue markers deterministically from vDSP OP/ED theme intervals (zero AI; ⌘Z undoes)")
                                .accessibilityLabel("Generate Chapters From OP and ED without AI")
                            }

                            if session.isGeneratingChaptersAI {
                                HStack(spacing: Space.xs) {
                                    ProgressView()
                                        .controlSize(.mini)
                                    Text(session.chapterAIProgressText.isEmpty ? "Generating…" : session.chapterAIProgressText)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Button("Cancel") {
                                        session.cancelAIChapters(in: model)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                    .help("Cancel spoiler-free AI chapter generation")
                                }
                            } else {
                                let aiTitle = summary.mode == .renameExisting
                                    ? "AI Rename Spoiler-Free"
                                    : "AI Generate Spoiler-Free"
                                Button(aiTitle, systemImage: "sparkles") {
                                    session.generateChaptersWithAI(in: model)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(session.context == nil || session.isDetectingVDSPChapters)
                                .help("Opt-in single-shot AI chapter naming with strict spoiler-free guardrails and Unsure flags")
                            }
                        }

                        HStack(spacing: Space.sm) {
                            Button("Import Chapters (.txt/.xml)…", systemImage: "square.and.arrow.down") {
                                importChaptersFromFile()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(session.isGeneratingChaptersAI || session.isDetectingVDSPChapters)
                            .help("Import chapters from an OGM .txt or Matroska .xml chapter file (⌘Z undoes)")
                            .accessibilityLabel("Import Chapters from OGM text or Matroska XML file")

                            Menu {
                                Button("Export OGM Chapters (.txt)…") {
                                    exportChaptersToFile(asXML: false)
                                }
                                Button("Export Matroska Chapters (.xml)…") {
                                    exportChaptersToFile(asXML: true)
                                }
                            } label: {
                                Label("Export Chapters (.txt/.xml)…", systemImage: "square.and.arrow.up")
                            }
                            .menuStyle(.button)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(session.chapterDrafts.isEmpty || session.isGeneratingChaptersAI)
                            .help("Export the current chapter list as OGM .txt or mkvmerge-compatible Matroska .xml")
                            .accessibilityLabel("Export Chapters as OGM text or Matroska XML")

                            Button("Add Chapter", systemImage: "plus") {
                                session.appendChapter()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(session.isGeneratingChaptersAI)
                            .help("Add a new editable chapter row")

                            Spacer(minLength: Space.xs)

                            Toggle("Thumbnails", isOn: $session.showChapterThumbnails)
                                .toggleStyle(.checkbox)
                                .controlSize(.small)
                                .help("Lazily capture off-clock video-only start-frame thumbnails via PsychoFrameTools without disturbing active playback")
                                .onChange(of: session.showChapterThumbnails) { session.captureChapterThumbnails() }
                        }
                    }

                    if let chapterAIStatusMessage = session.chapterAIStatusMessage, !chapterAIStatusMessage.isEmpty {
                        HStack(spacing: Space.xs) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(Surface.success)
                            Text(chapterAIStatusMessage)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    if let chapterAIErrorMessage = session.chapterAIErrorMessage, !chapterAIErrorMessage.isEmpty {
                        HStack(alignment: .top, spacing: Space.xs) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(Surface.warning)
                            Text(chapterAIErrorMessage)
                                .font(.caption)
                                .foregroundStyle(Surface.warning)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(Space.sm)
                        .background(Surface.warningFill, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                    }

                    // Compact inline PsychoFrame chapter preview strip (active only while previewing a chapter)
                    if let active = session.activeChapterPreview {
                        ChapterPreviewStrip(
                            player: model.chapterPreviewPlayer,
                            preview: active,
                            onStop: { session.stopChapterPreview(in: model) }
                        )
                    }

                    // Editable chapter list
                    if session.chapterDrafts.isEmpty {
                        Text("No chapters yet. Click Propose Baseline, AI Generate Spoiler-Free, or Add Chapter.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, Space.xs)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: Space.xs) {
                                ForEach($session.chapterDrafts) { $chapter in
                                    let thumbKey = ChapterThumbnailKey(chapterID: chapter.id, startMs: chapter.startMs)
                                    ChapterEditorRow(
                                        chapter: $chapter,
                                        showThumbnail: session.showChapterThumbnails,
                                        thumbnail: session.chapterThumbnails[thumbKey],
                                        activePreview: session.activeChapterPreview,
                                        maxDurationMs: session.context?.effectiveDurationMs ?? 0,
                                        focus: $focusedField,
                                        onTimestampCommitted: {
                                            session.normalizeChapters()
                                            session.captureChapterThumbnails()
                                        },
                                        onPreviewFirst: { session.playChapterPreview(chapter, segment: .first30s, in: model) },
                                        onPreviewLast: { session.playChapterPreview(chapter, segment: .last30s, in: model) },
                                        onPreviewFull: { session.playChapterPreview(chapter, segment: .fullClip, in: model) },
                                        onDelete: { session.deleteChapter(id: chapter.id, in: model) }
                                    )
                                }
                            }
                        }
                        .frame(maxHeight: 260)
                    }
                }
            }
            .padding(Space.md)
            .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .strokeBorder(
                        session.isOrderedChapterLocked ? Surface.warning.opacity(0.45) : Surface.hairline,
                        lineWidth: 1
                    )
            )
        }
    }

    private func importChaptersFromFile() {
        let panel = NSOpenPanel()
        panel.title = "Import Chapters (OGM .txt or Matroska .xml)"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.plainText, .xml]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let maxDuration = session.context?.effectiveDurationMs ?? 0
        Task {
            do {
                let imported = try await BackgroundIO.run {
                    let data = try Data(contentsOf: url, options: .mappedIfSafe)
                    return try ChapterMetadataEngine.importChapters(
                        from: data,
                        pathExtension: url.pathExtension,
                        durationMs: maxDuration > 0 ? maxDuration : nil
                    )
                }
                session.replaceChapters(
                    with: imported, actionName: "Import Chapters", in: model, undoManager: undoManager ?? mainUndoManager
                )
                session.chapterAIErrorMessage = nil
                session.chapterAIStatusMessage = "Imported \(imported.count) chapter\(imported.count == 1 ? "" : "s") from \(url.lastPathComponent)."
            } catch {
                session.chapterAIErrorMessage = error.localizedDescription
            }
        }
    }

    private func exportChaptersToFile(asXML: Bool) {
        guard !session.chapterDrafts.isEmpty else { return }
        let ext = asXML ? "xml" : "txt"
        let panel = NSSavePanel()
        panel.title = asXML ? "Export Matroska Chapters (.xml)" : "Export OGM Chapters (.txt)"
        panel.allowedContentTypes = [asXML ? .xml : .plainText]
        panel.nameFieldStringValue = "\(session.filenameStem)_chapters.\(ext)"
        panel.directoryURL = session.destinationURL
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let drafts = session.chapterDrafts
        let duration = session.context?.effectiveDurationMs ?? 0
        let run = model.activity("Export Chapters", page: model.sidebar ?? .captureQueue, jobUID: session.context?.id, step: "Writing chapters…")
        _ = run.task {
            do {
                try await BackgroundIO.run {
                    let content = asXML
                        ? ChapterMetadataEngine.serializeMatroskaXMLChapters(drafts, durationMs: duration > 0 ? duration : nil)
                        : ChapterMetadataEngine.serializeOGMChapters(drafts, durationMs: duration > 0 ? duration : nil)
                    try Task.checkCancellation()
                    try Data(content.utf8).write(to: url, options: .atomic)
                }
                session.chapterAIErrorMessage = nil
                session.chapterAIStatusMessage = "Exported \(drafts.count) chapter\(drafts.count == 1 ? "" : "s") to \(url.lastPathComponent)."
            } catch {
                guard !Task.isCancelled else { return }
                run.fail(error)
                session.chapterAIErrorMessage = error.localizedDescription
            }
        }
    }

    private var muxingProgressBanner: some View {
        HStack(spacing: Space.sm) {
            ProgressView()
                .controlSize(.small)
            Text(session.isVerifyingMaster
                ? "Verifying staged MKV master before promotion…"
                : "Muxing \(session.filenameStem).muxed.mkv via \(resolvedMkvmergePath != nil ? "mkvmerge" : "ffmpeg")…")
                .font(.callout)
            Spacer()
            Button("Cancel") {
                session.exportTask?.cancel()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Cancel MKV muxing and remove any staged output file")
        }
        .padding(Space.md)
        .background(Surface.infoFill, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder(Surface.info.opacity(0.45), lineWidth: 1)
        )
    }

    private func verificationReportBanner(_ report: MasterVerificationReport) -> some View {
        let tone: StatusTone = report.passed ? .ready : .error
        let title = report.passed ? "Verified Master Passed" : "Staged Master Verification Failed (Prior Master Preserved)"
        return VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                StatusBadge(
                    title: report.passed ? "Verified" : "Failed",
                    symbol: report.passed ? "checkmark.seal.fill" : "xmark.seal.fill",
                    tone: tone
                )
                Text(report.summary)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: Space.xs)
            }
            if let audioQC = report.audioQC {
                Label("Audio QC (Read-Only): \(audioQC.compactMetricsLabel)", systemImage: "waveform.badge.magnifyingglass")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            FullRowDisclosure(
                title,
                collapsedTitle: "Verification Checks (\(report.passedCheckCount) passed · \(report.warningCheckCount) advisory · \(report.failedCheckCount) failed)",
                help: "Expand to inspect each pre-promotion verification check",
                isExpanded: $session.showVerificationDetails
            ) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(report.checks) { check in
                        HStack(alignment: .top, spacing: Space.sm) {
                            Image(systemName: check.outcome.symbol)
                                .foregroundStyle(verificationCheckForeground(check.outcome))
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(check.kind.title)
                                    .font(.caption.weight(.semibold))
                                Text(check.summary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
        }
        .padding(Space.md)
        .background(report.passed ? Surface.successFill : Surface.dangerFill, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder((report.passed ? Surface.success : Surface.danger).opacity(0.45), lineWidth: 1)
        )
    }

    private func verificationCheckForeground(_ outcome: MasterVerificationCheckOutcome) -> Color {
        switch outcome {
        case .passed: Surface.success
        case .warning: Surface.warning
        case .failed: Surface.danger
        case .skipped: .secondary
        }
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
                        + (result.muxedChapterCount > 0 ? " · \(result.muxedChapterCount) chapter\(result.muxedChapterCount == 1 ? "" : "s") written" : "")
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
            for url in panel.urls where !session.muxFontPaths.contains(url.path) {
                session.muxFontPaths.append(url.path)
            }
        }
    }

    private var destinationSection: some View {
        let sourceParent = session.context?.writableParent
        return VStack(alignment: .leading, spacing: Space.sm) {
            Text("Destination Folder")
                .font(.headline)

            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    Image(systemName: session.isDestinationWritable ? "folder.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(session.isDestinationWritable ? Palette.accent : Surface.warning)
                    Text(session.destinationURL.path)
                        .font(.callout.monospaced())
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Spacer()
                }

                HStack(spacing: Space.sm) {
                    if let sourceParent {
                        Button("Beside Source Video", systemImage: "film") {
                            session.destinationURL = sourceParent
                            session.errorMessage = nil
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

                    if !session.isDestinationWritable {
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
                    .strokeBorder(session.isDestinationWritable ? Surface.hairline : Surface.warning, lineWidth: 1)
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
        let items = draggableItems(for: result, sidecars: session.lastSidecars, builtSidecars: session.lastBuiltTrackSidecars)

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
                    NSWorkspace.shared.activateFileViewerSelecting(
                        result.exportedFiles + session.lastSidecars.map(\.url) + session.lastBuiltTrackSidecars.map(\.url)
                    )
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

    private func draggableItems(
        for result: SubtitleExportResult,
        sidecars: [HonorificSidecar],
        builtSidecars: [BuiltTrackSidecar] = []
    ) -> [ExportedSubtitleFile] {
        var list: [ExportedSubtitleFile] = []
        if let srt = result.srtURL {
            list.append(ExportedSubtitleFile(fileURL: srt, formatLabel: "SRT", symbol: "captions.bubble"))
        }
        if let vtt = result.vttURL {
            list.append(ExportedSubtitleFile(fileURL: vtt, formatLabel: "WebVTT", symbol: "captions.bubble.fill"))
        }
        if let ass = result.assURL {
            list.append(ExportedSubtitleFile(fileURL: ass, formatLabel: "ASS v4+", symbol: "textformat.alt"))
        }
        if let sup = result.supURL {
            list.append(ExportedSubtitleFile(fileURL: sup, formatLabel: "PGS (.sup)", symbol: "photo.on.rectangle.angled"))
        }
        for sidecar in sidecars {
            let label: String
            let symbol: String
            switch sidecar.fileExtension {
            case "vtt":
                label = "VTT · \(sidecar.track.languageCode)"
                symbol = "captions.bubble.fill"
            case "sup":
                label = "PGS · \(sidecar.track.languageCode)"
                symbol = "photo.on.rectangle.angled"
            default:
                label = "ASS · \(sidecar.track.languageCode)"
                symbol = "textformat.alt"
            }
            list.append(ExportedSubtitleFile(fileURL: sidecar.url, formatLabel: label, symbol: symbol))
        }
        for sidecar in builtSidecars {
            let extLabel = sidecar.fileExtension.uppercased()
            let label = "\(extLabel) · \(sidecar.track.kind.filenameTrackToken)"
            let symbol: String = switch sidecar.fileExtension {
            case "vtt": "captions.bubble.fill"
            case "srt": "captions.bubble"
            case "sup": "photo.on.rectangle.angled"
            default: "textformat.alt"
            }
            list.append(ExportedSubtitleFile(fileURL: sidecar.url, formatLabel: label, symbol: symbol))
        }
        if let notes = result.releaseNotesURL {
            list.append(ExportedSubtitleFile(fileURL: notes, formatLabel: "Release Notes", symbol: "doc.text"))
        }
        return list
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: Space.sm) {
            Button(session.lastResult == nil ? "Cancel" : "Done") {
                dismiss()
            }
            .disabled(session.isExporting)
            .keyboardShortcut(.cancelAction)
            .help("Close the Export sheet (Escape)")

            Spacer()

            Button(session.lastResult == nil ? "Export" : "Export Again") {
                session.startExport(in: model)
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(focusedField == nil ? .defaultAction : nil)
            .disabled(!session.canExport(in: model))
            .help(exportHelp)
        }
        .padding(.horizontal, Space.xl)
        .padding(.vertical, Space.md)
    }

    private var exportHelp: String {
        guard !session.preExportGate.allowsExport(of: gateKey) else { return "Write selected subtitle files to the destination folder (Return)" }
        return switch session.preExportGate.phase {
        case .notChecked, .running: "Export is ready once the Pre-Export & Karaoke QC check is done"
        case .checked, .failed: "Resolve Pre-Export & Karaoke QC errors above or enable the override checkbox to export anyway"
        }
    }

    // MARK: - Actions

    private func pickDestinationFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose Export Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = session.destinationURL
        if panel.runModal() == .OK, let url = panel.url {
            session.destinationURL = url
            session.errorMessage = nil
        }
    }

}

// MARK: - S-056 Chapter Editor & PsychoFrame Preview Subviews

/// Text fields in the Export sheet. While one is focused, Return commits it instead of triggering Export.
private enum ExportSheetField: Hashable {
    case fontName
    case muxTrackTitle
    case muxLanguage
    case chapterTitle(UUID)
    case chapterStart(UUID)
    case chapterEnd(UUID)
}

enum ChapterPreviewSegment: String, Equatable, Sendable {
    case first30s
    case last30s
    case fullClip

    var badgeLabel: String {
        switch self {
        case .first30s: "First 30s"
        case .last30s: "Last 30s"
        case .fullClip: "Preview"
        }
    }
}

struct ActiveChapterPreview: Equatable, Sendable {
    let chapterID: UUID
    let chapterTitle: String
    let segment: ChapterPreviewSegment
    let startMs: Int
    let endMs: Int
}

/// Leaf-only clock observer keeping `PlaybackClock` ticks strictly out of `ExportSheetView`.
private struct ChapterPreviewTimecodeLeaf: View {
    let clock: PlaybackClock
    let startMs: Int
    let endMs: Int
    @State private var currentMs: Int = 0

    var body: some View {
        Text("\(ChapterMetadataEngine.formatTimestampMs(currentMs)) / \(ChapterMetadataEngine.formatTimestampMs(endMs))")
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .task(id: ObjectIdentifier(clock)) {
                currentMs = startMs
                for await time in clock.ticks(every: .milliseconds(50)) {
                    let sec = time.seconds
                    if sec.isFinite, sec >= 0 {
                        currentMs = Int((sec * 1_000).rounded())
                    }
                }
            }
    }
}

/// Compact embedded `PsychoFrame` range preview stage inside the MKV Chapters disclosure.
/// A controller in preview mode (DesignKit gallery) shows `previewFrame` instead of mounting a viewport or clock.
struct ChapterPreviewStrip: View {
    let player: PsychoFramePlayerController
    let preview: ActiveChapterPreview
    var previewFrame: CGImage? = nil
    let onStop: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.sm) {
                StatusBadge(title: preview.segment.badgeLabel, symbol: "play.rectangle.fill", tone: .info)
                Text(preview.chapterTitle)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(preview.chapterTitle)
                Spacer(minLength: Space.xs)
                if player.isPreviewMode {
                    Text("\(ChapterMetadataEngine.formatTimestampMs(preview.startMs)) / \(ChapterMetadataEngine.formatTimestampMs(preview.endMs))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    ChapterPreviewTimecodeLeaf(
                        clock: player.clock,
                        startMs: preview.startMs,
                        endMs: preview.endMs
                    )
                }
                Button("Stop", systemImage: "stop.fill", action: onStop)
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Stop chapter preview playback")
            }

            ZStack {
                Surface.videoCanvas
                if player.isPreviewMode {
                    if let previewFrame {
                        Image(decorative: previewFrame, scale: 1.0)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                    }
                } else {
                    PsychoFrameViewport(controller: player.engine, onVideoRectChange: nil)
                }
                if player.isLoadingMedia {
                    ProgressView("Loading preview…")
                        .controlSize(.small)
                        .padding(.horizontal, Space.md)
                        .padding(.vertical, Space.xs)
                        .kitGlassPill()
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 148)
            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .strokeBorder(Surface.hairline, lineWidth: 1)
            )

            HStack(spacing: Space.sm) {
                PlayerHDROutputControl(controller: player)
                if let note = player.statusNote {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help(note)
                }
            }
        }
        .padding(Space.sm)
        .background(Surface.cardHover, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                .strokeBorder(Surface.hairline, lineWidth: 1)
        )
    }
}

/// Inline editable chapter row with optional lazy off-clock thumbnail, timestamp fields,
/// Unsure indicator, Confirm toggle, targeted `PsychoFrame` preview buttons, and Delete.
private struct ChapterEditorRow: View {
    @Binding var chapter: ChapterDraft
    let showThumbnail: Bool
    let thumbnail: NSImage?
    let activePreview: ActiveChapterPreview?
    let maxDurationMs: Int
    let focus: FocusState<ExportSheetField?>.Binding
    let onTimestampCommitted: () -> Void
    let onPreviewFirst: () -> Void
    let onPreviewLast: () -> Void
    let onPreviewFull: () -> Void
    let onDelete: () -> Void

    private var isPreviewingFirst: Bool {
        activePreview?.chapterID == chapter.id && activePreview?.segment == .first30s
    }

    private var isPreviewingLast: Bool {
        activePreview?.chapterID == chapter.id && activePreview?.segment == .last30s
    }

    private var isPreviewingFull: Bool {
        activePreview?.chapterID == chapter.id && activePreview?.segment == .fullClip
    }

    var body: some View {
        HStack(alignment: .center, spacing: Space.sm) {
            if showThumbnail {
                ZStack {
                    Surface.videoCanvas
                    if let thumbnail {
                        Image(nsImage: thumbnail)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: "film")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 64, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                        .strokeBorder(Surface.hairline, lineWidth: 1)
                )
                .accessibilityLabel("Start frame thumbnail for \(chapter.title)")
            }

            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.xs) {
                    TextField("Chapter title", text: Binding(
                        get: { chapter.title },
                        set: { newValue in
                            chapter.title = newValue
                            chapter.isUnsure = false
                            chapter.unsureReason = nil
                            chapter.isConfirmed = true
                        }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .focused(focus, equals: .chapterTitle(chapter.id))
                    .accessibilityLabel("Chapter Title")
                    .help("Edit chapter title inline (automatically marks chapter confirmed)")

                    if chapter.isUnsure {
                        StatusBadge(title: "Unsure", symbol: "questionmark.circle.fill", tone: .warning)
                            .help(chapter.unsureReason ?? "AI marked this title as a best guess; preview and confirm or edit.")
                    }
                }

                HStack(spacing: Space.xs) {
                    ChapterTimestampField(
                        label: "Start",
                        milliseconds: chapter.startMs,
                        maxDurationMs: maxDurationMs,
                        focus: focus,
                        field: .chapterStart(chapter.id)
                    ) { parsed in
                        chapter.startMs = parsed
                        if chapter.endMs < parsed { chapter.endMs = parsed }
                        onTimestampCommitted()
                    }
                    Text("→")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    ChapterTimestampField(
                        label: "End",
                        milliseconds: chapter.endMs,
                        maxDurationMs: maxDurationMs,
                        focus: focus,
                        field: .chapterEnd(chapter.id)
                    ) { parsed in
                        chapter.endMs = max(chapter.startMs, parsed)
                        onTimestampCommitted()
                    }
                    Text("(\(chapter.formattedDuration))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer(minLength: Space.xs)
                }
            }

            // Targeted PsychoFrame preview buttons (>= 30s: First 30s + Last 30s; < 30s: single Preview)
            HStack(spacing: Space.xs) {
                if chapter.usesSplitPreview {
                    Button(isPreviewingFirst ? "Stop" : "First 30s", systemImage: isPreviewingFirst ? "stop.fill" : "play.fill") {
                        onPreviewFirst()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Preview first 30 seconds of this chapter (\(ChapterMetadataEngine.formatTimestampMs(chapter.firstPreviewRangeMs.startMs))–\(ChapterMetadataEngine.formatTimestampMs(chapter.firstPreviewRangeMs.endMs)))")

                    Button(isPreviewingLast ? "Stop" : "Last 30s", systemImage: isPreviewingLast ? "stop.fill" : "play.fill") {
                        onPreviewLast()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Preview last 30 seconds of this chapter (\(ChapterMetadataEngine.formatTimestampMs(chapter.lastPreviewRangeMs.startMs))–\(ChapterMetadataEngine.formatTimestampMs(chapter.lastPreviewRangeMs.endMs)))")
                } else {
                    Button(isPreviewingFull ? "Stop" : "Preview", systemImage: isPreviewingFull ? "stop.fill" : "play.fill") {
                        onPreviewFull()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Preview this chapter (\(chapter.formattedStart)–\(chapter.formattedEnd))")
                }

                Button {
                    chapter.isConfirmed.toggle()
                    if chapter.isConfirmed {
                        chapter.isUnsure = false
                        chapter.unsureReason = nil
                    }
                } label: {
                    Image(systemName: chapter.isConfirmed ? "checkmark.circle.fill" : "checkmark.circle")
                        .foregroundStyle(chapter.isConfirmed ? Surface.success : .secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(chapter.isConfirmed ? "Confirmed chapter \(chapter.title)" : "Confirm chapter \(chapter.title)")
                .help(chapter.isConfirmed ? "Chapter confirmed — click to mark unconfirmed" : "Confirm chapter title and boundaries")

                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Delete chapter \(chapter.title)")
                .help("Delete this chapter")
            }
        }
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xs)
        .background(
            chapter.isUnsure ? Surface.warningFill.opacity(0.6) : Surface.cardHover,
            in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                .strokeBorder(chapter.isUnsure ? Surface.warning.opacity(0.45) : Surface.hairline, lineWidth: 1)
        )
    }
}

/// Compact monospaced timestamp editor committing `MM:SS.mmm` or `HH:MM:SS.mmm` on submit.
private struct ChapterTimestampField: View {
    let label: String
    let milliseconds: Int
    let maxDurationMs: Int
    let focus: FocusState<ExportSheetField?>.Binding
    let field: ExportSheetField
    let onCommit: (Int) -> Void

    @State private var draftText: String = ""

    var body: some View {
        TextField(label, text: $draftText)
            .textFieldStyle(.roundedBorder)
            .focused(focus, equals: field)
            .controlSize(.mini)
            .font(.caption2.monospacedDigit())
            .frame(width: 76)
            .accessibilityLabel("\(label) Timestamp")
            .help("Edit \(label.lowercased()) timestamp (MM:SS.mmm or HH:MM:SS.mmm) and press Return")
            .onAppear {
                draftText = ChapterMetadataEngine.formatTimestampMs(milliseconds)
            }
            .onChange(of: milliseconds) { _, updated in
                let formatted = ChapterMetadataEngine.formatTimestampMs(updated)
                if draftText != formatted {
                    draftText = formatted
                }
            }
            .onSubmit {
                commitDraft()
            }
    }

    private func commitDraft() {
        guard let parsed = ChapterMetadataEngine.parseTimestampMs(draftText) else {
            draftText = ChapterMetadataEngine.formatTimestampMs(milliseconds)
            return
        }
        let clamped = maxDurationMs > 0 ? min(max(0, parsed), maxDurationMs) : max(0, parsed)
        draftText = ChapterMetadataEngine.formatTimestampMs(clamped)
        if clamped != milliseconds {
            onCommit(clamped)
        }
    }
}
