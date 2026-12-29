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
    @State private var didOpenRenderedQC = false

    @State private var format: SubtitleExportFormat = .ass
    @State private var includeSRT: Bool = true
    @State private var includeASS: Bool = true
    @State private var cleanCopyWithoutPreset = false
    @State private var includeVTT: Bool = false
    @State private var includePGSSUP: Bool = false
    @State private var includeReleaseNotes: Bool = false
    @State private var pgsResolution: PGSResolutionPreset = .hd1080
    @State private var pgsFrameRate: PGSFrameRate = .fps23_976
    @State private var pgsAnimationMode: PGSAnimationMode = .auto
    @State private var pgsProgressText: String? = nil
    @State private var injectOPEDTemplates: Bool = true
    @State private var includeKaraoke: Bool = true
    @State private var destinationURL: URL = FileManager.default.temporaryDirectory
    @State private var styleDraft: ASSStyleOptions = .default
    @State private var showStyleOverride: Bool = false
    @State private var qcReport: SubtitleQCReport = SubtitleQCReport()
    @State private var showQCDetails: Bool = false
    @State private var qcFixableCount = 0
    @State private var hygieneReport = SubtitleHygieneReport()
    @State private var preExportGate = PreExportQCGate()
    @State private var showGateQCDetails = false
    @State private var speakerMappingRequest: EpisodeSpeakerAssignmentRequest?
    @State private var qcFixRequest: QCFixItRequest?
    @State private var renderedQCRequest: RenderedSubtitleQCSheetRequest?
    @State private var alsoMuxMKV: Bool = false
    @State private var showMuxSection: Bool = false
    @State private var muxTrackTitle: String = "English (Multi Lock-on)"
    @State private var muxLanguageCode: String = "eng"
    @State private var muxIsDefault: Bool = true
    @State private var muxIsForced: Bool = false
    @State private var cleanup = SubtitleCleanupOptions()
    @State private var showCleanup = false
    /// Return commits the focused field instead of triggering Export while a text field is being edited.
    @FocusState private var focusedField: ExportSheetField?
    @State private var preflight: ExportPreflight?
    @State private var copiedSummary = false
    @State private var muxFontPaths: [String] = []
    @State private var isMuxing: Bool = false
    @State private var isVerifyingMaster: Bool = false
    @State private var verifyMuxedMaster: Bool = true
    @State private var includeAudioQCInVerification: Bool = false
    @State private var muxedResult: MKVMuxResult? = nil
    @State private var lastVerificationReport: MasterVerificationReport? = nil
    @State private var showVerificationDetails: Bool = false
    @State private var historySaveWarning: String? = nil
    @State private var muxErrorMessage: String? = nil
    @State private var exportTask: Task<Void, Never>?
    @State private var context: ExportContext?
    @State private var loadedRevision: UInt64?
    @State private var isDestinationWritable = false
    @State private var lastResult: SubtitleExportResult? = nil
    @State private var errorMessage: String? = nil

    // S-056 Hybrid Spoiler-Free MKV Chapters state
    @State private var showChaptersSection: Bool = false
    @State private var includeChaptersInMux: Bool = false
    @State private var orderedChaptersUnlocked: Bool = false
    @State private var chapterDrafts: [ChapterDraft] = []
    @State private var showChapterThumbnails: Bool = false
    @State private var chapterThumbnails: [ChapterThumbnailKey: NSImage] = [:]
    @State private var chapterThumbnailTask: Task<Void, Never>?
    @State private var isGeneratingChaptersAI: Bool = false
    @State private var chapterAIProgressText: String = ""
    @State private var chapterAIStatusMessage: String? = nil
    @State private var chapterAIErrorMessage: String? = nil
    @State private var chapterAITask: Task<Void, Never>?
    @State private var isDetectingVDSPChapters: Bool = false
    @State private var vdspChaptersTask: Task<Void, Never>?
    @State private var chapterUndoAnchor = ChapterDraftUndoAnchor()
    @State private var activeChapterPreview: ActiveChapterPreview? = nil
    @State private var chapterPreviewLoadTask: Task<Void, Never>?

    // 12-9b dual eng / enm honorifics and local mastering
    @State private var honorificsPreset: ShowPreset?
    @State private var honorificAnalysis: HonorificsExportAnalysis?
    @State private var honorificCandidates: [DiscoveredHonorificCandidate] = []
    @State private var dualHonorifics = false
    @State private var showHonorificDiscovery = false
    @State private var showMasteringSection = false
    @State private var masterCollectFonts = false
    @State private var masterExcludeSystemFonts = true
    @State private var masterHygiene = false
    @State private var masterSnapFrames = false
    @State private var masteringExtraMissing = false
    @State private var lastMastering: ExportMasteringReport?
    @State private var lastSidecars: [HonorificSidecar] = []
    // 12-20b-1 Signs & Songs Track Builder state
    @State private var selectedOutputTracks: Set<SubtitleOutputTrackKind> = [.englishFullDialogue]
    @State private var trackCueOverrides: [TrackCueInclusionOverride] = []
    @State private var showOutputTracksSection = false
    @State private var showCueInclusionSheet = false
    @State private var trackOverrideUndoAnchor = TrackOverrideUndoAnchor()
    @State private var lastBuiltTrackSidecars: [BuiltTrackSidecar] = []

    private var isSubCompareExport: Bool {
        model.sidebar == .subCompare && !model.subCompareRows.isEmpty
    }

    private var hasExportTarget: Bool { context != nil }
    private var exportableCueCount: Int { preflight?.cueCount ?? context?.table.exportable ?? 0 }
    private var skippedNoiseCount: Int { context?.table.noise ?? 0 }
    private var signCount: Int { context?.table.signs ?? 0 }
    private var revisionCount: Int { context?.revisions.count ?? 0 }
    private var theaterQCNoteCount: Int { context?.includeTheaterQCNotes == true ? context?.theaterQCNoteCount ?? 0 : 0 }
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

    /// S-057 karaoke merges into the exported `.ass` (and `.sup` rasterization) through `extraASSBundles`.
    private var includesKaraoke: Bool { usesASSRendering && includeKaraoke && context?.karaoke != nil }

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
                        if exportsASS || exportsVTT || exportsSUP {
                            ExportHonorificsSection(
                                analysis: honorificAnalysis,
                                candidates: honorificCandidates,
                                policy: honorificsPolicy,
                                stem: context?.stem(for: format) ?? filenameStem,
                                fileExtension: exportsASS ? "ass" : (exportsSUP ? "sup" : "vtt"),
                                filenameTemplate: context?.filenameTemplate,
                                filenameContext: currentFilenameContext,
                                canEditRules: honorificsPreset != nil && exportTask == nil,
                                isDualEnabled: $dualHonorifics,
                                showDiscovery: $showHonorificDiscovery,
                                onAddRule: addHonorificRule
                            )
                        }
                        if exportsASS || exportsSRT || exportsVTT || exportsSUP {
                            ExportOutputTracksSection(
                                cueCounts: outputTrackCueCounts,
                                totalCueCount: context?.table.trackBuilderInputs.count ?? 0,
                                overrideCount: trackCueOverrides.count,
                                isExporting: exportTask != nil,
                                selectedTracks: $selectedOutputTracks,
                                isExpanded: $showOutputTracksSection,
                                onCustomizeCueInclusion: { showCueInclusionSheet = true }
                            )
                        }
                        preflightSection
                        PreExportQCGateCard(
                            gate: $preExportGate,
                            isExporting: exportTask != nil,
                            isExpanded: $showGateQCDetails,
                            onAction: handleGateQCAction
                        )
                        preExportQCSection
                        styleOverrideSection
                        if exportsASS {
                            ExportMasteringSection(
                                readiness: model.masteringReadiness,
                                extraMissing: masteringExtraMissing,
                                hasVideo: muxSourceVideoURL != nil,
                                isMuxing: !format.isStandalone && (format == .mkv || alsoMuxMKV),
                                fontDirectories: context?.fontDirectories ?? [],
                                mergeSourceCount: hygieneMergePaths.count,
                                report: lastMastering,
                                isExpanded: $showMasteringSection,
                                collectFonts: $masterCollectFonts,
                                excludeSystemFonts: $masterExcludeSystemFonts,
                                hygiene: $masterHygiene,
                                snapFrames: $masterSnapFrames,
                                onOpenDependencies: {
                                    model.settingsTab = .dependencies
                                    openSettings()
                                }
                            )
                        }
                        if !format.isStandalone && muxSourceVideoURL != nil {
                            muxMKVSection
                            mkvChaptersSection
                        }
                        destinationSection

                        if let pgsProgressText {
                            pgsProgressBanner(message: pgsProgressText)
                        }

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

                        if let report = lastVerificationReport {
                            verificationReportBanner(report)
                        }

                        if let historySaveWarning {
                            InlineBanner(
                                symbol: "exclamationmark.triangle.fill",
                                title: "Export History Not Saved",
                                detail: historySaveWarning,
                                tone: .warning,
                                actionTitle: "Dismiss",
                                actionHelp: "Dismiss export history save warning"
                            ) {
                                self.historySaveWarning = nil
                            }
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
        .frame(width: LayoutMetric.sheetWide, height: 584) // grid: ok modal sheet proportion
        .noInitialFocus()
        .sheetUndoRouting(parentUndoManager: mainUndoManager)
        .onAppear { model.flushPendingCueEdits() }
        .task(id: model.exportRevision) { await loadContext() }
        .task(id: PreflightKey(revision: loadedRevision, style: styleDraft, cleanup: cleanup,
                               ass: usesASSRendering, inject: injectOPEDTemplates, karaoke: includesKaraoke)) {
            preflight = nil
            preExportGate.invalidate()
            copiedSummary = false
            guard let context else { return }
            do {
                try await Task.sleep(for: .milliseconds(200))
                let result = try await context.preflight(style: styleDraft, cleanup: exportCleanup, includeASS: usesASSRendering,
                                                         injectTemplates: injectOPEDTemplates, includeKaraoke: includesKaraoke)
                try Task.checkCancellation()
                preflight = result
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
                preExportGate.fail("The export preview could not be made.", for: nil)
            }
        }
        .task(id: HonorificsKey(revision: loadedRevision, policy: honorificsPolicy,
                                rules: honorificsPreset?.customHonorifics ?? [], active: exportsASS || exportsVTT || exportsSUP)) {
            guard (exportsASS || exportsVTT || exportsSUP), let context else { return }
            do {
                let found = try await ExportContext.analyzeHonorifics(context.table.honorifics, engine: honorificsEngine)
                try Task.checkCancellation()
                honorificAnalysis = found.analysis
                honorificCandidates = found.candidates
            } catch {
                return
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
        .task(id: preflight?.styleNames) {
            // 12-18: the missing-style check needs the rendered `[V4+ Styles]` names from pre-flight.
            guard preflight?.styleNames != nil else { return }
            await refreshQCReport()
        }
        .task(id: gateKey) { await refreshPreExportGateQC() }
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
                inputs: context?.table.trackBuilderInputs ?? [],
                overrides: trackCueOverrides,
                onCommitOverrides: { updated, actionName in
                    applyTrackOverridesWithUndo(updated, actionName: actionName)
                }
            )
            .sheetCanvas()
        }
        .onChange(of: dualHonorifics) { _, enabled in
            if enabled {
                if !selectedOutputTracks.contains(.englishHonorifics) {
                    selectedOutputTracks.insert(.englishHonorifics)
                }
            } else if selectedOutputTracks.contains(.englishHonorifics), selectedOutputTracks.count > 1 {
                selectedOutputTracks.remove(.englishHonorifics)
            }
        }
        .onChange(of: selectedOutputTracks) { _, tracks in
            let wantsHonorifics = tracks.contains(.englishHonorifics)
            if dualHonorifics != wantsHonorifics && honorificAnalysis?.hasHonorificVariants == true {
                dualHonorifics = wantsHonorifics
            }
        }
        .interactiveDismissDisabled(exportTask != nil)
        .onDisappear {
            exportTask?.cancel()
            cancelChapterBackgroundWork(teardownPlayer: true)
        }
    }

    private struct HonorificsKey: Equatable {
        let revision: UInt64?
        let policy: HonorificsPolicy
        let rules: [CustomHonorificRule]
        let active: Bool
    }

    /// Live preset values, so Add to Show Rules and ⌘Z re-run the analysis immediately.
    private var honorificsPolicy: HonorificsPolicy {
        honorificsPreset?.honorificsPolicy ?? context?.policy ?? .flagMismatches
    }

    private var honorificsEngine: HonorificsExportEngine {
        HonorificsExportEngine(
            policy: honorificsPolicy,
            customHonorifics: honorificsPreset?.customHonorifics ?? [],
            glossary: context?.glossaryEntries ?? []
        )
    }

    private var exportsDualHonorifics: Bool {
        (exportsASS || exportsVTT || exportsSUP) && dualHonorifics && honorificAnalysis?.hasHonorificVariants == true
    }

    private var orderedSelectedOutputTracks: [SubtitleOutputTrackKind] {
        var tracks = selectedOutputTracks
        if exportsDualHonorifics {
            tracks.insert(.englishHonorifics)
        }
        let ordered = SubtitleOutputTrackKind.allCases.filter { tracks.contains($0) }
        return ordered.isEmpty ? [.englishFullDialogue] : ordered
    }

    private var outputTrackCueCounts: [SubtitleOutputTrackKind: Int] {
        guard let context else { return [:] }
        return SubtitleTrackBuilderEngine.availableCueCounts(
            for: context.table.trackBuilderInputs,
            overrides: trackCueOverrides
        )
    }

    private var usesCustomOutputTracks: Bool {
        orderedSelectedOutputTracks != [.englishFullDialogue] || !trackCueOverrides.isEmpty
    }

    private func applyTrackOverridesWithUndo(_ nextOverrides: [TrackCueInclusionOverride], actionName: String) {
        let previous = trackCueOverrides
        guard previous != nextOverrides else { return }
        trackCueOverrides = nextOverrides
        if let context, !context.isComparison {
            model.updateTrackCueInclusionOverrides(nextOverrides, forJobUID: context.id)
        }
        if let manager = undoManager ?? mainUndoManager {
            trackOverrideUndoAnchor.register(
                previous: previous,
                actionName: actionName,
                undoManager: manager
            ) { restored in
                applyTrackOverridesWithUndo(restored, actionName: actionName)
            }
        }
    }

    private var currentFilenameContext: ExportFilenameContext? {
        guard let context else { return nil }
        let stem = context.stem(for: format)
        return ExportFilenameContext(
            show: context.options.presetName.isEmpty ? context.options.title : context.options.presetName,
            episodeNumber: ExportFilenameContext.inferEpisodeNumber(from: context.options.title, fallbackStem: stem),
            group: context.options.staffCredits?.groupName ?? "",
            stem: stem
        )
    }

    private var liveExportPlan: MasteringExportPlan? {
        guard let context else { return nil }
        let dualTracks = exportsDualHonorifics ? (honorificAnalysis?.tracks ?? []) : []
        let plannedOutputTracks: [BuiltSubtitleTrack] = {
            guard usesCustomOutputTracks else { return [] }
            return (try? SubtitleTrackBuilderEngine.buildTracks(
                orderedSelectedOutputTracks,
                from: context.table.trackBuilderInputs,
                overrides: trackCueOverrides,
                honorificsEngine: honorificsEngine,
                honorificsPolicy: honorificsPolicy
            )) ?? []
        }()
        return context.makeExportPlan(
            directory: destinationURL,
            format: format,
            includeASS: includeASS,
            includeSRT: includeSRT,
            includeVTT: includeVTT,
            includePGSSUP: includePGSSUP,
            includeReleaseNotes: includeReleaseNotes,
            includeMKVMux: alsoMuxMKV,
            dualHonorificTracks: dualTracks,
            outputTracks: plannedOutputTracks,
            fontAttachmentPaths: muxFontPaths
        )
    }

    private var masteringAvailable: Bool {
        model.masteringReadiness.status.isReady && !masteringExtraMissing
    }

    /// Scripts merged into the exported `.ass`, checked for PlayRes / LayoutRes / border scaling parity.
    private var hygieneMergePaths: [String] {
        var paths = injectOPEDTemplates ? matchedOPEDTemplates.map(\.templatePath) : []
        if isSubCompareExport, let slot = model.subCompareMergeNonDialogueSlot,
           let path = model.subCompareTracksWithNonDialogueASS.first(where: { $0.slotIndex == slot })?.sourcePath {
            paths.append(path)
        }
        return paths.filter { ["ass", "ssa"].contains(URL(fileURLWithPath: $0).pathExtension.lowercased()) }
    }

    private func addHonorificRule(_ candidate: DiscoveredHonorificCandidate, action: CustomHonorificAction) {
        guard let preset = honorificsPreset, exportTask == nil else { return }
        var rules = preset.customHonorifics
        guard !rules.contains(where: { CustomHonorificRule.normalizedSuffix($0.suffix).lowercased() == candidate.suffix }) else {
            return
        }
        rules.append(CustomHonorificRule(suffix: candidate.suffix, action: action, notes: "Added from Export discovery"))
        model.replaceCustomHonorifics(rules, for: preset.uid, actionName: "Add Honorific Rule", undoManager: undoManager)
    }

    private struct PreflightKey: Equatable {
        let revision: UInt64?
        let style: ASSStyleOptions
        let cleanup: SubtitleCleanupOptions
        let ass: Bool
        let inject: Bool
        let karaoke: Bool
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
                if usesASSRendering { fontStatus(report.fonts) }
            } else {
                Text("Checking cues and templates…").foregroundStyle(.secondary)
            }
            HStack(spacing: Space.sm) {
                Button(cleanup == .all ? "Reset Cleanup" : "Apply All Cleanup") {
                    cleanup = cleanup == .all ? .init() : .all
                }
                .help("Change only the exported copy. Original cues and approvals stay unchanged.")
                InfoPopoverButton(title: "Subtitle Cleanup", message: "Signs and translator notes are preserved. Identical cues can merge across gaps up to 500 ms when their styling, speaker, layer and review flags match.")
                if exportsASS {
                    Spacer(minLength: Space.xs)
                    Button("Rendered QC…", systemImage: "eye.circle") {
                        openRenderedQC(initialTab: .renderedQC)
                    }
                    .buttonStyle(.bordered)
                    .disabled(exportTask != nil || context == nil)
                    .help("Sweep rendered libass frames for event collisions, canvas clipping, zero-pixel cues, and font fallbacks")
                    .accessibilityLabel("Open Rendered Subtitle QC")

                    Button("Font Portability…", systemImage: "textformat.alt") {
                        openRenderedQC(initialTab: .fontPortability)
                    }
                    .buttonStyle(.bordered)
                    .disabled(exportTask != nil || context == nil)
                    .help("Simulate attachments-only playback (allowSystemFontFallback: false) vs. macOS system fonts")
                    .accessibilityLabel("Open 3-State Font Portability Simulator")

                    if honorificAnalysis?.hasHonorificVariants == true {
                        Button("Visual Diff (eng/enm)…", systemImage: "sparkles.rectangle.stack") {
                            openRenderedQC(initialTab: .visualDiff)
                        }
                        .buttonStyle(.bordered)
                        .disabled(exportTask != nil || context == nil)
                        .help("Visually compare the rendered eng and enm honorifics tracks pixel-by-pixel")
                        .accessibilityLabel("Compare rendered eng and enm subtitle variants")
                    }
                }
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
            prepared.karaoke = model.karaokeMergeSnapshot()
            honorificsPreset = prepared.presetUID.flatMap { uid in model.fetchPresets().first { $0.uid == uid } }
            if context?.id != prepared.id || context?.isComparison != prepared.isComparison {
                cleanCopyWithoutPreset = false
                dualHonorifics = false
                honorificAnalysis = nil
                honorificCandidates = []
                lastMastering = nil
                lastSidecars = []
                lastBuiltTrackSidecars = []
                selectedOutputTracks = [.englishFullDialogue]
                trackCueOverrides = prepared.trackCueOverrides
                includeKaraoke = prepared.karaoke?.matches(mediaPath: prepared.mediaPath) ?? false
                muxFontPaths.removeAll()
                destinationURL = prepared.directory ?? FileManager.default.temporaryDirectory
                includeReleaseNotes = prepared.defaultIncludesReleaseNotes
                styleDraft = prepared.options.assStyle
                cancelChapterBackgroundWork(teardownPlayer: false)
                chapterDrafts = prepared.proposeBaselineChapters()
                orderedChaptersUnlocked = false
                includeChaptersInMux = false
                chapterThumbnails.removeAll()
                chapterAIStatusMessage = nil
                chapterAIErrorMessage = nil
                activeChapterPreview = nil
            }
            if context == nil { errorMessage = nil }
            context = prepared
            loadedRevision = revision
            if startInRenderedQC && !didOpenRenderedQC {
                didOpenRenderedQC = true
                openRenderedQC(initialTab: .renderedQC)
            }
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

    private var cleanCopy: Binding<Bool> {
        Binding {
            honorificsPreset?.cleanCopy ?? cleanCopyWithoutPreset
        } set: { value in
            guard let preset = honorificsPreset else {
                cleanCopyWithoutPreset = value
                return
            }
            preset.cleanCopy = value
            do {
                try model.container.mainContext.save()
            } catch {
                errorMessage = "Couldn’t save Clean Copy for this Show Preset. \(error.localizedDescription)"
            }
        }
    }

    @ViewBuilder private var reviewOptions: some View {
        if exportsASS {
            Toggle("Clean Copy", isOn: cleanCopy)
                .toggleStyle(.checkbox)
                .help("Omit hidden review comments from the .ass file. Keep existing sign, Romaji and quality notes.")
            Text("Hidden Comment: lines store transcripts, Romaji, AI translations, review marks, speakers and karaoke timing. Choose Clean Copy to leave them out.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        if exportsSRT || exportsVTT {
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
                        selection: $format,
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
                .onChange(of: format) { _, choice in
                    alsoMuxMKV = choice == .mkv
                    showMuxSection = alsoMuxMKV
                    if choice == .mkv && !includeASS && !includeSRT && !includeVTT && !includePGSSUP { includeASS = true }
                }
                if format.isStandalone {
                    let previewName = liveExportPlan?.previewFilenames.joined(separator: "  ·  ")
                        ?? "\(filenameStem).en.\(format.fileExtension)"
                    Text(previewName)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(previewName)
                        .accessibilityLabel("Output filename \(previewName)")
                } else {
                    formatToggleRow(
                        isOn: $includeSRT,
                        title: "SubRip (.srt)",
                        filename: liveExportPlan?.srtTarget?.filename ?? "\(filenameStem).srt",
                        detail: "Universal UTF-8 subtitles with <i> italics, dual-speaker lines, and noise cues excluded.",
                        help: "Export a standard .srt file compatible with all players and muxers"
                    )

                    Divider()

                    formatToggleRow(
                        isOn: $includeVTT,
                        title: "WebVTT (.vtt)",
                        filename: liveExportPlan?.vttTargets.map(\.filename).joined(separator: ", ") ?? "\(filenameStem).vtt",
                        detail: "Web & Jellyfin UTF-8 subtitles with <i> italics, ASS override stripping, and line:10% Top cues.",
                        help: "Export a standards-compliant WebVTT .vtt file (supports Dual eng/enm sidecars)"
                    )

                    Divider()

                    formatToggleRow(
                        isOn: $includeASS,
                        title: "Advanced SubStation Alpha (.ass)",
                        filename: liveExportPlan?.assTargets.map(\.filename).joined(separator: ", ") ?? "\(filenameStem).ass",
                        detail: "Aegisub v4+ script matching \(exportWidth)×\(exportHeight) with Default, Top (\\an8), Secondary, and Typeset (\\pos + BGR color) styles.",
                        help: "Export a styled Aegisub-compatible .ass file preserving positioning, italics, dual speakers, and colored signs"
                    )

                    Divider()

                    formatToggleRow(
                        isOn: $includePGSSUP,
                        title: "Blu-ray PGS (.sup)",
                        filename: liveExportPlan?.supTargets.map(\.filename).joined(separator: ", ") ?? "\(filenameStem).sup",
                        detail: "Pure-Swift HDMV PGS bitmap subtitles rasterized from your ASS styling with BT.709 palettes and exact 90 kHz timestamps.",
                        help: "Export Blu-ray PGS (.sup) bitmap subtitles (supports Dual eng/enm and Track Builder outputs)"
                    )
                }

                reviewOptions

                if exportsSUP {
                    pgsOptionsSection
                }

                if isSubCompareExport && usesASSRendering && !model.subCompareTracksWithNonDialogueASS.isEmpty {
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

                if usesASSRendering && !matchedOPEDTemplates.isEmpty {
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

                if usesASSRendering, let karaoke = context?.karaoke {
                    karaokeMergeRow(karaoke)
                }

                if !format.isStandalone {
                    Divider()

                    formatToggleRow(
                        isOn: $includeReleaseNotes,
                        title: isSubCompareExport ? "Comparison & Polish Notes (_release_notes.md)" : "Translation Release Notes (_release_notes.md)",
                        filename: liveExportPlan?.releaseNotesTarget?.filename ?? "\(filenameStem)_release_notes.md",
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
                    .disabled(context == nil)
                    .help("Export cues with stable UUIDs, baseline hashes, locks, and translator notes to Excel (.xlsx)")

                    Button("Export .csv…") {
                        if let scope = currentExportScope {
                            model.presentExportSpreadsheetPanel(scope: scope, format: .csv)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(context == nil)
                    .help("Export cues with stable UUIDs and baseline hashes to UTF-8 CSV (.csv)")

                    Button("Import Spreadsheet…") {
                        if let scope = currentExportScope {
                            dismiss()
                            model.presentImportSpreadsheetPanel(scope: scope)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(context == nil)
                    .help("Re-import a .csv or .xlsx file with stale-translation conflict resolution and Checkpoint Diff preview")
                }

                if let plan = liveExportPlan, !plan.targets.isEmpty {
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
                        selection: $pgsResolution,
                        help: "Target PGS canvas resolution (720p, 1080p default, or 2160p UHD)"
                    ) { $0.displayLabel }
                    .disabled(exportTask != nil)
                    .accessibilityLabel("PGS Canvas Resolution")
                }

                GridRow {
                    Text("Frame Rate")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    AdaptiveOptionPicker(
                        "Frame Rate",
                        options: PGSFrameRate.exportSheetCases,
                        selection: $pgsFrameRate,
                        help: "Blu-ray PCS frame rate and rational frame grid for animated spans"
                    ) { $0.displayLabel }
                    .disabled(exportTask != nil)
                    .accessibilityLabel("PGS Frame Rate")
                }

                GridRow {
                    Text("Animated Tag Mode")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    AdaptiveOptionPicker(
                        "Animated Tag Mode",
                        options: PGSAnimationMode.allCases,
                        selection: $pgsAnimationMode,
                        help: "Auto detects animated ASS tags; Static Spans samples cue boundaries; Frame-Accurate steps every active video frame"
                    ) { $0.displayLabel }
                    .disabled(exportTask != nil)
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
                exportTask?.cancel()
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
        let isTemplated = context?.filenameTemplate?.isConfigured == true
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
        guard let context else { return nil }
        return context.isComparison ? .subCompareSession(context.id) : .job(context.id)
    }

    private var translatorNotesSummary: (assTop: Int, releaseNotes: Int, hidden: Int)? {
        guard let notes = context?.options.translatorNotes, !notes.isEmpty else { return nil }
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
        let matchesMedia = karaoke.matches(mediaPath: context?.mediaPath ?? "")
        let config = karaoke.tracks.first?.renderConfig ?? karaoke.config
        let detail = karaoke.tracks.count > 1 ? "\(karaoke.tracks.count) songs" : "\(config.layout.title) · \(config.tagStyle.title)"
        return VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.xs) {
                Toggle("Include Karaoke (S-057) · \(karaoke.lineCount) lines · \(detail)", isOn: $includeKaraoke)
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
        let errCount = qcReport.errorCount
        let warnCount = qcReport.warningCount
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)

        return VStack(alignment: .leading, spacing: Space.sm) {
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
                        if qcFixableCount > 0 {
                            Button("Review Auto-Fixes…") { openQCFixIt() }
                                .controlSize(.small)
                                .disabled(exportTask != nil)
                                .help("Preview \(qcFixableCount) mechanical \(qcFixableCount == 1 ? "fix" : "fixes") with Before → After diffs. Nothing changes until you apply, and applied fixes undo in one ⌘Z step.")
                        }
                        InfoPopoverButton(
                            title: "Pre-Export Subtitle QC",
                            message: "QC checks are non-blocking: jump straight to any line to polish it, or export immediately as-is.\n\nAnime release checks also flag leaked full-width Japanese punctuation, malformed {…} braces, styles missing from [V4+ Styles], dialogue longer than 7 s and stacked Bottom cues that can move to Top (\\an8). Review Auto-Fixes… previews the mechanical fixes; nothing is fixed automatically."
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

            HygieneFixControls(report: hygieneReport) { autoFixHygiene() } restore: { restoreDismissedHygiene() }
                .disabled(exportTask != nil)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .gridProbe("export-hygiene", area: "", edge: "=export-hygiene")
        }
        .padding(Space.md)
        .background(Surface.card, in: shape)
        .overlay(
            shape.strokeBorder(
                qcReport.isClean ? Surface.hairline
                    : errCount > 0 ? Surface.danger.opacity(0.45) : Surface.warning.opacity(0.45),
                lineWidth: 1
            )
        )
    }

    /// The same fixes as in STT Compare, on the lines that this export writes.
    private func autoFixHygiene() -> HygieneFixResult {
        guard exportTask == nil, let context else { return HygieneFixResult() }
        return model.autoFixHygiene(
            in: context.isComparison ? .subCompare(sessionID: model.subCompareSessionID) : .job(context.id),
            undoManager: mainUndoManager ?? undoManager
        )
    }

    private func restoreDismissedHygiene() {
        guard exportTask == nil, let context, !context.isComparison else { return }
        model.restoreDismissedHygiene(for: context.id, undoManager: mainUndoManager ?? undoManager)
    }

    private func refreshQCReport() async {
        guard let inputs = context?.table.inputs else { return }
        let style = styleDraft
        let revision = loadedRevision
        let styleNames = exportsASS ? preflight?.styleNames : nil
        let (report, fixable, hygiene) = await Self.lint(inputs, style: style, styleNames: styleNames)
        guard !Task.isCancelled, revision == loadedRevision,
              styleDraft.globalTimingOffsetMs == style.globalTimingOffsetMs else { return }
        qcReport = report
        qcFixableCount = fixable
        hygieneReport = hygiene
    }

    /// What an export would write now. Nil until the preview of these settings is there.
    private var gateKey: PreExportQCGate.Key? {
        guard let preflight, context != nil else { return nil }
        let isMuxing = !format.isStandalone && (format == .mkv || alsoMuxMKV)
        return PreExportQCGate.Key(
            revision: loadedRevision,
            offsetMs: styleDraft.globalTimingOffsetMs,
            scriptHash: preflight.scriptHash,
            usesASSRendering: usesASSRendering,
            // Collect Fonts attaches what is missing during the export.
            requiresAttachedFonts: isMuxing && !(masteringAvailable && masterCollectFonts),
            fontPaths: muxFontPaths
        )
    }

    private func refreshPreExportGateQC() async {
        guard let context, let key = gateKey else { return }
        let cues: [PreExportQCCueInput] = zip(context.table.cues, context.table.inputs).map { cue, input in
            PreExportQCCueInput(id: input.id, exportable: cue)
        }
        let assScript = usesASSRendering ? preflight?.renderedASS : nil
        // SRT and VTT have the words of a song, but nothing of its effect.
        let importedBlocks = usesASSRendering ? context.options.importedKaraoke : []
        let width = context.options.videoWidth
        let height = context.options.videoHeight

        preExportGate.start()
        do {
            let report = try await PreExportQCRunner.evaluate(
                cues: cues,
                assScript: assScript,
                importedKaraokeBlocks: importedBlocks,
                globalTimingOffsetMs: key.offsetMs,
                canvasWidth: width,
                canvasHeight: height,
                fontPaths: key.fontPaths,
                requireSelfContainedFonts: key.requiresAttachedFonts,
                runStrictFontPass: assScript != nil
            )
            guard !Task.isCancelled, key == gateKey else { return }
            preExportGate.finish(report, for: key)
        } catch {
            guard !Task.isCancelled, key == gateKey else { return }
            preExportGate.fail(error.localizedDescription, for: key)
        }
    }

    private func handleGateQCAction(_ action: PreExportQCFixAction) {
        guard exportTask == nil else { return }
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
            if let context, !context.isComparison {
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

    /// Lints and counts the mechanical fixes on the same snapshot. Neither changes a cue.
    @concurrent
    private nonisolated static func lint(
        _ inputs: [SubtitleQCCueInput], style: ASSStyleOptions, styleNames: Set<String>?
    ) async -> (SubtitleQCReport, Int, SubtitleHygieneReport) {
        let report = SubtitleQCLinter.lint(cues: inputs, assStyle: style, availableStyleNames: styleNames)
        let fixable = SubtitleQCFixEngine.proposals(for: inputs, globalTimingOffsetMs: style.globalTimingOffsetMs).count
        return (report, fixable, SubtitleHygieneEngine.report(for: inputs))
    }

    /// 12-18 strictly manual: snapshots the live cues only when the user asks for the Fix-It preview.
    private func openQCFixIt() {
        guard exportTask == nil, let context, model.flushPendingCueEdits() else { return }
        if context.isComparison {
            qcFixRequest = QCFixItRequest(
                workspace: "Master Track", source: .subCompare(sessionID: model.subCompareSessionID),
                inputs: model.subCompareQCInputs(), globalTimingOffsetMs: styleDraft.globalTimingOffsetMs
            )
        } else {
            qcFixRequest = QCFixItRequest(
                workspace: context.options.title, source: .job(context.id),
                inputs: model.qcInputs(forJob: context.id), globalTimingOffsetMs: styleDraft.globalTimingOffsetMs
            )
        }
    }

    /// 12-15b-2 opens Rendered Subtitle QC, 3-State Font Portability, or eng/enm Visual Diff off-clock.
    private func openRenderedQC(initialTab: RenderedQCSheetTab) {
        guard exportTask == nil, let context else { return }
        var draftOptions = context.options
        draftOptions.assStyle = styleDraft
        draftOptions.cleanup = exportCleanup
        if context.isComparison {
            draftOptions.assStyleMerge = model.resolvedSubCompareASSStyleMerge()
        }
        if injectOPEDTemplates {
            draftOptions.extraASSBundles = context.templates.compactMap {
                ChapterHelper.loadTemplateBundle(fromPath: $0.templatePath, offsetMs: $0.chapter.startMs)
            }
        }
        let prepared = SubtitleExporter.preparedCues(context.table.cues, cleanup: exportCleanup)
        guard !prepared.isEmpty else { return }

        let primaryScript: String
        let primaryLabel: String
        var baselineScript: String? = nil
        var baselineLabel: String? = nil

        if let analysis = honorificAnalysis, analysis.hasHonorificVariants,
           let renderedTracks = try? analysis.renderASS(options: draftOptions),
           renderedTracks.count >= 2
        {
            baselineLabel = "eng (\(renderedTracks[0].track.title))"
            baselineScript = renderedTracks[0].script
            primaryLabel = "enm (\(renderedTracks[1].track.title))"
            primaryScript = renderedTracks[1].script
        } else {
            primaryLabel = context.options.title.isEmpty ? "Current ASS" : context.options.title
            primaryScript = ASSExporter.render(prepared, options: draftOptions)
        }

        renderedQCRequest = RenderedSubtitleQCSheetRequest(
            episodeTitle: context.options.title,
            primaryLabel: primaryLabel,
            primaryScript: primaryScript,
            baselineLabel: baselineLabel,
            baselineScript: baselineScript,
            canvasWidth: context.options.videoWidth,
            canvasHeight: context.options.videoHeight,
            fontAttachmentPaths: muxFontPaths,
            mediaURL: muxSourceVideoURL,
            initialTab: initialTab
        )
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
        let presetStyle = context?.options.assStyle ?? .default
        // 12-14a: a Show Preset typography replaces the built-in styles, so only Timing Shift applies here.
        let typography = context?.options.assStyleProfile
        let styleText = typography.map { "\($0.defaultStyle.sanitizedFontName) styles" }
            ?? "\(styleDraft.assFontName) \(styleDraft.assFontSize) pt"
        let offsetText = styleDraft.globalTimingOffsetMs == 0
            ? "0 ms"
            : "\(styleDraft.globalTimingOffsetMs > 0 ? "+" : "")\(styleDraft.globalTimingOffsetMs) ms"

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
                            TextField("Arial", text: $styleDraft.assFontName)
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
                            .disabled(typography != nil)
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
                            .disabled(typography != nil)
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

                        if exportsDualHonorifics {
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
                                TextField("English (Multi Lock-on)", text: $muxTrackTitle)
                                    .textFieldStyle(.roundedBorder)
                                    .disabled(exportsDualHonorifics)
                                    .focused($focusedField, equals: .muxTrackTitle)
                                    .accessibilityLabel("MKV Track Title")
                                    .help("Matroska track name shown in media players (e.g. IINA, VLC, Plex)")
                            }

                            GridRow {
                                Text("Language")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                HStack(spacing: Space.md) {
                                    TextField("eng", text: $muxLanguageCode)
                                        .textFieldStyle(.roundedBorder)
                                        .focused($focusedField, equals: .muxLanguage)
                                        .accessibilityLabel("MKV Track Language Code")
                                        .frame(width: 84)
                                        .help("ISO 639-2 language code (e.g. eng, jpn, spa)")

                                    Toggle("Default track", isOn: $muxIsDefault)
                                        .toggleStyle(.checkbox)
                                        .help("Mark the new subtitle track as the default Matroska subtitle stream")

                                    Toggle("Forced track", isOn: $muxIsForced)
                                        .toggleStyle(.checkbox)
                                        .help("Mark the new subtitle track as a forced subtitle stream (signs/songs)")
                                }
                                .disabled(exportsDualHonorifics)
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

                        let mkvPreview = liveExportPlan?.mkvTarget?.filename ?? "\(filenameStem).muxed.mkv"
                        Text("Output: \(mkvPreview) (original source video is never modified)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(mkvPreview)

                        Divider()

                        VStack(alignment: .leading, spacing: Space.xs) {
                            HStack(spacing: Space.xs) {
                                Toggle("Verify Staged Master Before Promotion", isOn: $verifyMuxedMaster)
                                    .toggleStyle(.checkbox)
                                    .font(.callout.weight(.medium))
                                    .help("Mux to a temporary MKV, reopen and verify streams, duration, subtitle flags, font attachments, chapters, cue bounds, and rendered ASS frames before replacing any existing master")
                                InfoPopoverButton(
                                    title: "Verified Master Export",
                                    message: "Writes the MKV to a hidden staged file first, then verifies all streams, container duration, subtitle track languages (including eng and enm), default/forced flags, attached fonts, chapters, cue bounds, and representative libass renders.\n\nIf verification fails or is cancelled, the staged file is deleted and any previous master stays untouched."
                                )
                            }
                            if verifyMuxedMaster {
                                HStack(spacing: Space.xs) {
                                    Toggle("Include Read-Only Audio QC (EBU R128 / True Peak)", isOn: $includeAudioQCInVerification)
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

    private var chapterDetectionSummary: ChapterDetectionSummary {
        context?.chapterDetection ?? ChapterDetectionSummary(
            mode: .generateNew,
            existingChapterCount: 0,
            genericChapterCount: 0,
            hasOrderedChapters: false
        )
    }

    private var isOrderedChapterLocked: Bool {
        chapterDetectionSummary.hasOrderedChapters && !orderedChaptersUnlocked
    }

    private var mkvChaptersSection: some View {
        let summary = chapterDetectionSummary
        let countLabel = chapterDrafts.isEmpty ? "0 chapters" : "\(chapterDrafts.count) chapter\(chapterDrafts.count == 1 ? "" : "s")"
        let statusTag: String = {
            if isOrderedChapterLocked { return "Ordered Chapters Protected" }
            if includeChaptersInMux { return "Muxing \(countLabel)" }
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
                                title: orderedChaptersUnlocked ? "Ordered Chapters Unlocked" : "Ordered Chapters Protected",
                                symbol: orderedChaptersUnlocked ? "lock.open.fill" : "lock.shield.fill",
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
                            Toggle("Unlock chapter replacement for this export", isOn: $orderedChaptersUnlocked)
                                .toggleStyle(.checkbox)
                                .font(.caption)
                                .help("Allow writing custom FFMETADATA1 chapters onto a copy of this ordered-chapter MKV")
                                .onChange(of: orderedChaptersUnlocked) { _, unlocked in
                                    if !unlocked { includeChaptersInMux = false }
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
                        Toggle("Include edited chapters in muxed .mkv (FFMETADATA1)", isOn: $includeChaptersInMux)
                            .toggleStyle(.checkbox)
                            .disabled(isOrderedChapterLocked || chapterDrafts.isEmpty)
                            .help("Write the verified chapter list via a temporary FFMETADATA1 file (-map_chapters) into the non-destructive .muxed.mkv copy")
                            .onChange(of: includeChaptersInMux) { _, enabled in
                                if enabled {
                                    alsoMuxMKV = true
                                }
                            }
                        Spacer(minLength: 0)
                    }

                    // Action bar (Zero-AI baseline + vDSP OP/ED + Opt-In AI + Import/Export + Add + Thumbnails)
                    VStack(alignment: .leading, spacing: Space.xs) {
                        HStack(spacing: Space.sm) {
                            Button("Propose Baseline", systemImage: "wand.and.rays") {
                                proposeBaselineChapters()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(isGeneratingChaptersAI || isDetectingVDSPChapters)
                            .help("Recompute zero-AI structural chapters from container OP/ED metadata, major scene cuts (>= 0.30), and dialogue gaps")

                            if isDetectingVDSPChapters {
                                HStack(spacing: Space.xs) {
                                    ProgressView()
                                        .controlSize(.mini)
                                    Text("Matching OP/ED…")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            } else {
                                Button("Generate From OP/ED (Zero-AI)", systemImage: "waveform.path.ecg") {
                                    generateChaptersFromVDSPOPED()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(isGeneratingChaptersAI || context == nil)
                                .help("Generate Prologue, Opening, Part A/B, Ending, and Preview/Epilogue markers deterministically from vDSP OP/ED theme intervals (zero AI; ⌘Z undoes)")
                                .accessibilityLabel("Generate Chapters From OP and ED without AI")
                            }

                            if isGeneratingChaptersAI {
                                HStack(spacing: Space.xs) {
                                    ProgressView()
                                        .controlSize(.mini)
                                    Text(chapterAIProgressText.isEmpty ? "Generating…" : chapterAIProgressText)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Button("Cancel") {
                                        cancelChapterAIGeneration()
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
                                    runAIChapterGeneration()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(context == nil || isDetectingVDSPChapters)
                                .help("Opt-in single-shot AI chapter naming with strict spoiler-free guardrails and Unsure flags")
                            }
                        }

                        HStack(spacing: Space.sm) {
                            Button("Import Chapters (.txt/.xml)…", systemImage: "square.and.arrow.down") {
                                importChaptersFromFile()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(isGeneratingChaptersAI || isDetectingVDSPChapters)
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
                            .disabled(chapterDrafts.isEmpty || isGeneratingChaptersAI)
                            .help("Export the current chapter list as OGM .txt or mkvmerge-compatible Matroska .xml")
                            .accessibilityLabel("Export Chapters as OGM text or Matroska XML")

                            Button("Add Chapter", systemImage: "plus") {
                                appendChapterRow()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(isGeneratingChaptersAI)
                            .help("Add a new editable chapter row")

                            Spacer(minLength: Space.xs)

                            Toggle("Thumbnails", isOn: $showChapterThumbnails)
                                .toggleStyle(.checkbox)
                                .controlSize(.small)
                                .help("Lazily capture off-clock video-only start-frame thumbnails via PsychoFrameTools without disturbing active playback")
                                .onChange(of: showChapterThumbnails) { _, enabled in
                                    if enabled {
                                        scheduleChapterThumbnailCapture()
                                    } else {
                                        chapterThumbnailTask?.cancel()
                                        chapterThumbnailTask = nil
                                    }
                                }
                        }
                    }

                    if let chapterAIStatusMessage, !chapterAIStatusMessage.isEmpty {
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

                    if let chapterAIErrorMessage, !chapterAIErrorMessage.isEmpty {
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
                    if let active = activeChapterPreview {
                        ChapterPreviewStrip(
                            player: model.chapterPreviewPlayer,
                            preview: active,
                            onStop: { stopChapterPreview() }
                        )
                    }

                    // Editable chapter list
                    if chapterDrafts.isEmpty {
                        Text("No chapters yet. Click Propose Baseline, AI Generate Spoiler-Free, or Add Chapter.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, Space.xs)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: Space.xs) {
                                ForEach($chapterDrafts) { $chapter in
                                    let thumbKey = ChapterThumbnailKey(chapterID: chapter.id, startMs: chapter.startMs)
                                    ChapterEditorRow(
                                        chapter: $chapter,
                                        showThumbnail: showChapterThumbnails,
                                        thumbnail: chapterThumbnails[thumbKey],
                                        activePreview: activeChapterPreview,
                                        maxDurationMs: context?.effectiveDurationMs ?? 0,
                                        focus: $focusedField,
                                        onTimestampCommitted: {
                                            normalizeDraftsInPlace()
                                            if showChapterThumbnails {
                                                scheduleChapterThumbnailCapture()
                                            }
                                        },
                                        onPreviewFirst: { playChapterPreview(chapter, segment: .first30s) },
                                        onPreviewLast: { playChapterPreview(chapter, segment: .last30s) },
                                        onPreviewFull: { playChapterPreview(chapter, segment: .fullClip) },
                                        onDelete: { deleteChapterRow(id: chapter.id) }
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
                        isOrderedChapterLocked ? Surface.warning.opacity(0.45) : Surface.hairline,
                        lineWidth: 1
                    )
            )
        }
    }

    private func applyChapterDraftsWithUndo(_ nextDrafts: [ChapterDraft], actionName: String) {
        let previous = chapterDrafts
        guard previous != nextDrafts else { return }
        stopChapterPreview()
        chapterDrafts = nextDrafts
        if let manager = undoManager ?? mainUndoManager {
            chapterUndoAnchor.register(
                previous: previous,
                actionName: actionName,
                undoManager: manager,
                apply: { restored in
                    applyChapterDraftsWithUndo(restored, actionName: actionName)
                }
            )
        }
        if showChapterThumbnails {
            scheduleChapterThumbnailCapture()
        }
    }

    private func proposeBaselineChapters() {
        guard let context else { return }
        let proposed = context.proposeBaselineChapters()
        applyChapterDraftsWithUndo(proposed, actionName: "Propose Baseline Chapters")
        chapterAIErrorMessage = nil
        chapterAIStatusMessage = "Proposed \(proposed.count) zero-AI baseline chapter\(proposed.count == 1 ? "" : "s")."
    }

    private func generateChaptersFromVDSPOPED() {
        guard let context, !isDetectingVDSPChapters else { return }
        stopChapterPreview()
        chapterAIErrorMessage = nil
        chapterAIStatusMessage = nil

        let durationMs = context.effectiveDurationMs
        let boundaries = context.resolvedSceneBoundaries.isEmpty ? context.sceneBoundaries : context.resolvedSceneBoundaries
        let spans = context.table.chapterCues.map { ChapterDialogueSpan(startMs: $0.startMs, endMs: $0.endMs, text: $0.text) }

        // Check if this job has saved vDSP acoustic theme signatures on its Show Preset.
        if !context.isComparison, let job = model.fetchJob(uid: context.id) {
            isDetectingVDSPChapters = true
            vdspChaptersTask?.cancel()
            let run = model.activity("Detect Chapters", page: model.sidebar ?? .captureQueue, jobUID: context.id, step: "Matching theme signatures…")
            vdspChaptersTask = run.task {
                defer {
                    if !Task.isCancelled { run.finish(error: chapterAIErrorMessage) }
                    isDetectingVDSPChapters = false
                    vdspChaptersTask = nil
                }
                let signatures = await model.storedThemeSignatures(for: job)
                if Task.isCancelled { return }
                var matches: [AcousticThemeMatch] = []
                if !signatures.isEmpty {
                    do {
                        matches = try await model.detectThemeSpans(for: job, signatures: signatures)
                    } catch is CancellationError {
                        return
                    } catch {
                        chapterAIErrorMessage = error.localizedDescription
                        return
                    }
                }
                // Fall back to existing OP/ED chapters as acoustic intervals when no vDSP signature matched.
                if matches.isEmpty {
                    matches = context.chapters.compactMap { ch in
                        switch ch.kind {
                        case .opening: AcousticThemeMatch(label: "OP", startMs: ch.startMs, endMs: ch.endMs, confidence: 1.0)
                        case .ending: AcousticThemeMatch(label: "ED", startMs: ch.startMs, endMs: ch.endMs, confidence: 1.0)
                        default: nil
                        }
                    }
                }
                guard !matches.isEmpty else {
                    chapterAIErrorMessage = "No OP/ED theme matches found. Save an OP or ED acoustic signature in Karaoke (⌘9) first, or use Propose Baseline."
                    return
                }
                let built = ChapterMetadataEngine.buildChaptersFromAcousticThemes(
                    matches: matches,
                    durationMs: durationMs,
                    sceneBoundaries: boundaries,
                    dialogueSpans: spans
                )
                applyChapterDraftsWithUndo(built, actionName: "Generate Chapters From OP/ED")
                chapterAIStatusMessage = "Generated \(built.count) zero-AI chapter\(built.count == 1 ? "" : "s") from \(matches.count) OP/ED interval\(matches.count == 1 ? "" : "s")."
            }
            return
        }

        let matches: [AcousticThemeMatch] = context.chapters.compactMap { ch in
            switch ch.kind {
            case .opening: AcousticThemeMatch(label: "OP", startMs: ch.startMs, endMs: ch.endMs, confidence: 1.0)
            case .ending: AcousticThemeMatch(label: "ED", startMs: ch.startMs, endMs: ch.endMs, confidence: 1.0)
            default: nil
            }
        }
        guard !matches.isEmpty else {
            chapterAIErrorMessage = "No OP/ED theme intervals available for this video. Use Propose Baseline or import chapters."
            return
        }
        let built = ChapterMetadataEngine.buildChaptersFromAcousticThemes(
            matches: matches,
            durationMs: durationMs,
            sceneBoundaries: boundaries,
            dialogueSpans: spans
        )
        applyChapterDraftsWithUndo(built, actionName: "Generate Chapters From OP/ED")
        chapterAIStatusMessage = "Generated \(built.count) zero-AI chapter\(built.count == 1 ? "" : "s") from OP/ED intervals."
    }

    private func importChaptersFromFile() {
        let panel = NSOpenPanel()
        panel.title = "Import Chapters (OGM .txt or Matroska .xml)"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.plainText, .xml]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let maxDuration = context?.effectiveDurationMs ?? 0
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
                applyChapterDraftsWithUndo(imported, actionName: "Import Chapters")
                chapterAIErrorMessage = nil
                chapterAIStatusMessage = "Imported \(imported.count) chapter\(imported.count == 1 ? "" : "s") from \(url.lastPathComponent)."
            } catch {
                chapterAIErrorMessage = error.localizedDescription
            }
        }
    }

    private func exportChaptersToFile(asXML: Bool) {
        guard !chapterDrafts.isEmpty else { return }
        let ext = asXML ? "xml" : "txt"
        let panel = NSSavePanel()
        panel.title = asXML ? "Export Matroska Chapters (.xml)" : "Export OGM Chapters (.txt)"
        panel.allowedContentTypes = [asXML ? .xml : .plainText]
        panel.nameFieldStringValue = "\(filenameStem)_chapters.\(ext)"
        panel.directoryURL = destinationURL
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let drafts = chapterDrafts
        let duration = context?.effectiveDurationMs ?? 0
        let run = model.activity("Export Chapters", page: model.sidebar ?? .captureQueue, jobUID: context?.id, step: "Writing chapters…")
        _ = run.task {
            do {
                try await BackgroundIO.run {
                    let content = asXML
                        ? ChapterMetadataEngine.serializeMatroskaXMLChapters(drafts, durationMs: duration > 0 ? duration : nil)
                        : ChapterMetadataEngine.serializeOGMChapters(drafts, durationMs: duration > 0 ? duration : nil)
                    try Task.checkCancellation()
                    try Data(content.utf8).write(to: url, options: .atomic)
                }
                chapterAIErrorMessage = nil
                chapterAIStatusMessage = "Exported \(drafts.count) chapter\(drafts.count == 1 ? "" : "s") to \(url.lastPathComponent)."
            } catch {
                guard !Task.isCancelled else { return }
                run.fail(error)
                chapterAIErrorMessage = error.localizedDescription
            }
        }
    }

    private func appendChapterRow() {
        let maxDur = max(context?.effectiveDurationMs ?? 0, chapterDrafts.map(\.endMs).max() ?? 0)
        let startMs: Int
        let endMs: Int
        if let last = chapterDrafts.last {
            if maxDur > last.endMs + 1_000 {
                startMs = last.endMs
                endMs = maxDur
            } else {
                let midpoint = last.startMs + max(1_000, last.durationMs / 2)
                if chapterDrafts.indices.contains(chapterDrafts.count - 1) && midpoint < last.endMs {
                    chapterDrafts[chapterDrafts.count - 1].endMs = midpoint
                    startMs = midpoint
                    endMs = last.endMs
                } else {
                    startMs = last.endMs
                    endMs = last.endMs + 30_000
                }
            }
        } else {
            startMs = 0
            endMs = max(30_000, maxDur)
        }
        chapterDrafts.append(
            ChapterDraft(
                title: "Chapter \(chapterDrafts.count + 1)",
                startMs: startMs,
                endMs: endMs,
                isConfirmed: true,
                sourceNote: "Manual"
            )
        )
        normalizeDraftsInPlace()
        if showChapterThumbnails {
            scheduleChapterThumbnailCapture()
        }
    }

    private func deleteChapterRow(id: UUID) {
        if activeChapterPreview?.chapterID == id {
            stopChapterPreview()
        }
        chapterDrafts.removeAll { $0.id == id }
        if chapterDrafts.isEmpty {
            includeChaptersInMux = false
        }
    }

    private func normalizeDraftsInPlace() {
        let maxDur = context?.effectiveDurationMs ?? 0
        chapterDrafts = ChapterMetadataEngine.normalizeChapters(
            chapterDrafts,
            durationMs: maxDur > 0 ? maxDur : nil
        )
    }

    private func runAIChapterGeneration() {
        guard let context, !isGeneratingChaptersAI else { return }
        let mode = context.chapterDetection.mode
        let seedDrafts = chapterDrafts.isEmpty ? context.proposeBaselineChapters() : chapterDrafts
        let request: ChapterGenerationRunRequest
        do {
            request = try model.makeChapterGenerationRequest(
                for: context,
                mode: mode,
                currentDrafts: seedDrafts
            )
        } catch {
            chapterAIErrorMessage = error.localizedDescription
            return
        }

        let run = model.activity("AI Chapters", page: model.sidebar ?? .captureQueue, jobUID: context.id)
        let procBox = run.workerBox()
        model.chapterGenerationProcessBox = procBox
        isGeneratingChaptersAI = true
        chapterAIErrorMessage = nil
        chapterAIStatusMessage = nil
        chapterAIProgressText = mode == .renameExisting ? "Renaming chapters…" : "Generating chapters…"

        chapterAITask?.cancel()
        chapterAITask = run.task {
            defer {
                if model.chapterGenerationProcessBox === procBox {
                    isGeneratingChaptersAI = false
                    chapterAIProgressText = ""
                    chapterAITask = nil
                }
            }
            do {
                let outcome = try await LinePolishRunner.runGenerateChapters(
                    request: request,
                    processBox: procBox
                ) { message in
                    Task { @MainActor in
                        if model.chapterGenerationProcessBox === procBox, isGeneratingChaptersAI {
                            run.report(message)
                            chapterAIProgressText = message
                        }
                    }
                }
                guard !Task.isCancelled, model.chapterGenerationProcessBox === procBox else { return }
                stopChapterPreview()
                chapterDrafts = outcome.chapters
                let unsureCount = outcome.chapters.filter(\.isUnsure).count
                let unsureNote = unsureCount > 0 ? " (\(unsureCount) flagged Unsure)" : ""
                chapterAIStatusMessage = "Prepared \(outcome.chapters.count) spoiler-free chapter\(outcome.chapters.count == 1 ? "" : "s") with \(outcome.model)\(unsureNote)."
                if showChapterThumbnails {
                    scheduleChapterThumbnailCapture()
                }
            } catch is CancellationError {
                guard model.chapterGenerationProcessBox === procBox else { return }
                chapterAIStatusMessage = "AI chapter generation cancelled."
            } catch {
                guard !Task.isCancelled, model.chapterGenerationProcessBox === procBox else { return }
                run.fail(error)
                chapterAIErrorMessage = error.localizedDescription
            }
        }
    }

    private func cancelChapterAIGeneration() {
        chapterAITask?.cancel()
        chapterAITask = nil
        model.chapterGenerationProcessBox.terminateTreeAndClear()
        isGeneratingChaptersAI = false
        chapterAIProgressText = ""
    }

    private func playChapterPreview(_ chapter: ChapterDraft, segment: ChapterPreviewSegment) {
        guard let videoURL = muxSourceVideoURL else { return }
        let range: (startMs: Int, endMs: Int) = {
            switch segment {
            case .first30s: chapter.firstPreviewRangeMs
            case .last30s: chapter.lastPreviewRangeMs
            case .fullClip: (chapter.startMs, max(chapter.startMs + 100, chapter.endMs))
            }
        }()

        let preview = ActiveChapterPreview(
            chapterID: chapter.id,
            chapterTitle: chapter.title,
            segment: segment,
            startMs: range.startMs,
            endMs: range.endMs
        )
        if activeChapterPreview == preview && model.chapterPreviewPlayer.isPlaying {
            stopChapterPreview()
            return
        }

        activeChapterPreview = preview
        chapterPreviewLoadTask?.cancel()

        let player = model.chapterPreviewPlayer
        if player.loadedVideoURL == videoURL && player.isFileLoaded {
            player.playRange(startMs: range.startMs, endMs: range.endMs, preRollMs: 0, loop: false)
            return
        }

        if player.loadedVideoURL != videoURL {
            player.openVideo(url: videoURL, initialSeekMs: range.startMs)
        }
        chapterPreviewLoadTask = Task {
            for _ in 0..<40 {
                if Task.isCancelled { return }
                if player.loadedVideoURL == videoURL && player.isFileLoaded {
                    if activeChapterPreview == preview {
                        player.playRange(startMs: range.startMs, endMs: range.endMs, preRollMs: 0, loop: false)
                    }
                    return
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private func stopChapterPreview() {
        chapterPreviewLoadTask?.cancel()
        chapterPreviewLoadTask = nil
        activeChapterPreview = nil
        model.chapterPreviewPlayer.pause()
    }

    private func scheduleChapterThumbnailCapture() {
        chapterThumbnailTask?.cancel()
        guard showChapterThumbnails, let videoURL = muxSourceVideoURL, !chapterDrafts.isEmpty else { return }
        let targets: [(key: ChapterThumbnailKey, startMs: Int)] = chapterDrafts.compactMap { chapter in
            let key = ChapterThumbnailKey(chapterID: chapter.id, startMs: chapter.startMs)
            return chapterThumbnails[key] == nil ? (key, chapter.startMs) : nil
        }
        guard !targets.isEmpty else { return }

        chapterThumbnailTask = Task {
            for target in targets {
                if Task.isCancelled { return }
                do {
                    let cgImage = try await AppModel.captureChapterThumbnail(
                        videoURL: videoURL,
                        atMs: target.startMs
                    )
                    if Task.isCancelled { return }
                    let nsImage = NSImage(
                        cgImage: cgImage,
                        size: NSSize(width: cgImage.width, height: cgImage.height)
                    )
                    chapterThumbnails[target.key] = nsImage
                } catch is CancellationError {
                    return
                } catch {
                    // Best-effort lazy thumbnail; skip failed seek cleanly without interrupting remaining rows.
                    continue
                }
            }
        }
    }

    private func cancelChapterBackgroundWork(teardownPlayer: Bool) {
        chapterAITask?.cancel()
        chapterAITask = nil
        vdspChaptersTask?.cancel()
        vdspChaptersTask = nil
        isDetectingVDSPChapters = false
        model.chapterGenerationProcessBox.terminateTreeAndClear()
        isGeneratingChaptersAI = false
        chapterAIProgressText = ""
        chapterThumbnailTask?.cancel()
        chapterThumbnailTask = nil
        chapterPreviewLoadTask?.cancel()
        chapterPreviewLoadTask = nil
        activeChapterPreview = nil
        if teardownPlayer {
            let player = model.chapterPreviewPlayer
            Task { await player.teardown() }
        }
    }

    private var muxingProgressBanner: some View {
        HStack(spacing: Space.sm) {
            ProgressView()
                .controlSize(.small)
            Text(isVerifyingMaster
                ? "Verifying staged MKV master before promotion…"
                : "Muxing \(filenameStem).muxed.mkv via \(resolvedMkvmergePath != nil ? "mkvmerge" : "ffmpeg")…")
                .font(.callout)
            Spacer()
            Button("Cancel") {
                exportTask?.cancel()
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
                isExpanded: $showVerificationDetails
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
        let items = draggableItems(for: result, sidecars: lastSidecars, builtSidecars: lastBuiltTrackSidecars)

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
                        result.exportedFiles + lastSidecars.map(\.url) + lastBuiltTrackSidecars.map(\.url)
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
            Button(lastResult == nil ? "Cancel" : "Done") {
                dismiss()
            }
            .disabled(exportTask != nil)
            .keyboardShortcut(.cancelAction)
            .help("Close the Export sheet (Escape)")

            Spacer()

            Button(lastResult == nil ? "Export" : "Export Again") {
                performExport()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(focusedField == nil ? .defaultAction : nil)
            .disabled(exportTask != nil || loadedRevision != model.exportRevision || !hasExportTarget || (!format.isStandalone && !includeSRT && !includeASS && !includeVTT && !includePGSSUP && (!includeReleaseNotes || alsoMuxMKV)) || (liveExportPlan?.hasBlockingCollisions == true) || !preExportGate.allowsExport(of: gateKey))
            .help(exportHelp)
        }
        .padding(.horizontal, Space.xl)
        .padding(.vertical, Space.md)
    }

    private var exportHelp: String {
        guard !preExportGate.allowsExport(of: gateKey) else { return "Write selected subtitle files to the destination folder (Return)" }
        return switch preExportGate.phase {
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
        panel.directoryURL = destinationURL
        if panel.runModal() == .OK, let url = panel.url {
            destinationURL = url
            errorMessage = nil
        }
    }

    private var exportsASS: Bool { format.isStandalone ? format == .ass : includeASS }
    private var exportsSRT: Bool { format.isStandalone ? format == .srt : includeSRT }
    private var exportsVTT: Bool { format.isStandalone ? format == .vtt : includeVTT }
    private var exportsSUP: Bool { format.isStandalone ? format == .pgsSUP : includePGSSUP }
    private var usesASSRendering: Bool { exportsASS || exportsSUP }

    private var exportCleanup: SubtitleCleanupOptions {
        var options = cleanup
        if options.stripSDH || options.mergeDuplicates {
            options.comparisonSources = context?.options.cleanup.comparisonSources
        }
        return options
    }

    private func performExport() {
        guard exportTask == nil, model.flushPendingCueEdits(), loadedRevision == model.exportRevision,
              preExportGate.allowsExport(of: gateKey), var request = context else { return }
        request.options.exportSRT = includeSRT
        request.options.exportASS = includeASS
        request.options.configureReviewComments(
            exportsASS: exportsASS, cleanCopy: cleanCopy.wrappedValue,
            track: .init(title: muxTrackTitle, language: muxLanguageCode, isDefault: muxIsDefault, isForced: muxIsForced)
        )
        request.options.exportVTT = includeVTT
        request.options.exportPGSSUP = includePGSSUP
        request.options.exportReleaseNotes = includeReleaseNotes
        request.options.cleanup = exportCleanup
        request.options.assStyle = styleDraft
        if request.isComparison { request.options.assStyleMerge = model.resolvedSubCompareASSStyleMerge() }

        let destination = destinationURL
        let selectedFormat = format
        let inject = usesASSRendering && injectOPEDTemplates
        let karaoke = includesKaraoke
        let activePGSOptions = PGSEncodeOptions(
            resolution: pgsResolution,
            frameRate: pgsFrameRate,
            animationMode: pgsAnimationMode,
            isForced: false
        )
        let cache = !request.isComparison && model.autoPurgeHeavyCacheAfterExport ? model.stageCache : nil
        let muxSource = !format.isStandalone && (format == .mkv || alsoMuxMKV) ? request.muxSource : nil
        let plannedMKVURL = liveExportPlan?.mkvTarget?.url
        let plannedFonts = liveExportPlan?.fontDependencies ?? []
        let title = muxTrackTitle
        let language = muxLanguageCode
        let defaultTrack = muxIsDefault
        let forced = muxIsForced
        let fonts = muxFontPaths
        let mkvmerge = resolvedMkvmergePath
        let ffmpeg = resolvedFFmpegPath
        let ffprobe = model.dependencies.probes[.ffprobe]?.executablePath
        let hasOrdered = request.hasOrderedChapters
        let allowOrderedOverwrite = orderedChaptersUnlocked
        let masteringOn = masteringAvailable
        let selectedTrackKinds = orderedSelectedOutputTracks
        let activeOverrides = trackCueOverrides
        let activeHonorificsPolicy = honorificsPolicy
        var mastering = ExportMasteringRequest(
            dualHonorifics: exportsDualHonorifics,
            honorificsEngine: honorificsEngine,
            honorificsPolicy: activeHonorificsPolicy,
            selectedOutputTracks: selectedTrackKinds,
            trackCueOverrides: activeOverrides,
            snapFrames: masteringOn && masterSnapFrames && request.muxSource != nil,
            collectFonts: masteringOn && masterCollectFonts,
            excludeSystemFonts: masterExcludeSystemFonts,
            hygiene: masteringOn && masterHygiene,
            hygieneMergePaths: hygieneMergePaths,
            includePGSSUP: exportsSUP,
            pgsOptions: activePGSOptions,
            pgsFontAttachmentPaths: fonts
        )
        if mastering.needsWorker { mastering.launch = model.makeMasteringLaunch() }
        let shouldVerifyMaster = verifyMuxedMaster
        let runAudioQC = verifyMuxedMaster && includeAudioQCInVerification
        let chaptersForMux: [ChapterDraft]? = (includeChaptersInMux && !chapterDrafts.isEmpty && (!hasOrdered || allowOrderedOverwrite))
            ? ChapterMetadataEngine.normalizeChapters(
                chapterDrafts,
                durationMs: request.effectiveDurationMs > 0 ? request.effectiveDurationMs : nil
            )
            : nil
        let run = model.activity("Export", page: request.isComparison ? .subCompare : model.sidebar ?? .captureQueue,
                                 jobUID: request.isComparison ? nil : request.id, step: "Writing subtitles…")
        exportTask = run.task { [request] in
            defer {
                isMuxing = false
                isVerifyingMaster = false
                pgsProgressText = nil
                exportTask = nil
            }
            do {
                let request = try await BackgroundIO.run { [request] in
                    try request.masteringSnapshot(table: request.table, injectTemplates: inject)
                }
                let outcome = try await request.exportMastered(
                    to: destination, format: selectedFormat, injectTemplates: false,
                    includeKaraoke: karaoke, mastering: mastering, purgeCache: cache,
                    onPGSProgress: { progress in
                        Task { @MainActor in
                            let fraction = progress.estimatedTotalSpans.flatMap { $0 > 0 ? Double(progress.rasterizedSpans) / Double($0) : nil }
                            run.report(progress.message, fraction: fraction)
                            pgsProgressText = progress.message
                        }
                    }
                )
                pgsProgressText = nil
                try Task.checkCancellation()
                if cache != nil { model.cacheRevision &+= 1 }
                let result = outcome.result
                lastResult = result
                lastSidecars = outcome.sidecars
                lastBuiltTrackSidecars = outcome.builtTrackSidecars
                lastMastering = mastering.needsWorker ? outcome.mastering : nil
                if outcome.mastering.extraMissing { masteringExtraMissing = true }
                errorMessage = nil
                muxedResult = nil
                lastVerificationReport = nil
                historySaveWarning = nil
                muxErrorMessage = nil
                var attachments = fonts
                for path in outcome.mastering.fontPaths where !attachments.contains(path) { attachments.append(path) }
                if muxSource != nil {
                    for path in outcome.mastering.fontPaths where !muxFontPaths.contains(path) { muxFontPaths.append(path) }
                }
                var writtenPaths = outcome.allWrittenURLs.map(\.path)
                var recordedFonts = plannedFonts
                for path in attachments {
                    let name = URL(fileURLWithPath: path).lastPathComponent
                    if !recordedFonts.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                        recordedFonts.append(name)
                    }
                }
                let muxTracks = outcome.assSidecars.isEmpty ? outcome.supSidecars : outcome.assSidecars
                let builtMuxSidecars: [BuiltTrackSidecar] = {
                    guard !outcome.builtTrackSidecars.isEmpty else { return [] }
                    var chosen: [BuiltTrackSidecar] = []
                    for kind in SubtitleOutputTrackKind.allCases {
                        let matching = outcome.builtTrackSidecars.filter { $0.track.kind == kind }
                        if let preferred = matching.first(where: { $0.fileExtension == "ass" })
                            ?? matching.first(where: { $0.fileExtension == "sup" })
                            ?? matching.first(where: { $0.fileExtension == "srt" })
                            ?? matching.first(where: { $0.fileExtension == "vtt" })
                        {
                            chosen.append(preferred)
                        }
                    }
                    return chosen
                }()
                let single = result.assURL ?? result.supURL ?? result.srtURL ?? result.vttURL
                let effectiveDefaultLang: String = {
                    if let def = builtMuxSidecars.first(where: { $0.track.isDefault }) {
                        return def.track.languageCode
                    }
                    if let def = muxTracks.first(where: { $0.track.isDefault }) {
                        return def.track.languageCode
                    }
                    return language
                }()
                let finalAttachments = attachments
                let outputTracksFP = MasteringOutputTracksInput(
                    selectedTracks: selectedTrackKinds,
                    overrides: activeOverrides
                )
                let computedFP = await BackgroundIO.run {
                    request.computeMasteringFingerprint(
                        dualHonorifics: !muxTracks.isEmpty || selectedTrackKinds.contains(.englishHonorifics),
                        defaultTrackLanguage: effectiveDefaultLang,
                        chapters: chaptersForMux,
                        fontAttachmentPaths: finalAttachments,
                        outputTracks: outputTracksFP
                    )
                }

                var finalVerificationStatus: ExportVerificationStatus = .unverifiedExported
                var finalVerificationReport: MasterVerificationReport? = nil

                if let source = muxSource, single != nil || !muxTracks.isEmpty || !builtMuxSidecars.isEmpty {
                    run.beginStep("Export", step: "Muxing MKV…")
                    isMuxing = true
                    let output = plannedMKVURL.map {
                        MasteringOperationsEngine.safeMKVOutputURL(
                            proposed: $0,
                            sourceVideoURL: source,
                            in: destination,
                            fallbackStem: request.stem(for: selectedFormat)
                        )
                    } ?? MKVMuxer.defaultOutputURL(
                        forSourceVideo: source, inDirectory: destination, stem: request.stem(for: selectedFormat)
                    )
                    let options = MKVMuxOptions(
                        trackTitle: title, languageCode: language, isDefaultTrack: defaultTrack,
                        isForcedTrack: forced, fontAttachmentPaths: attachments,
                        chapters: chaptersForMux, allowOrderedChapterOverwrite: allowOrderedOverwrite,
                        outputURL: output
                    )
                    let subtitleInputs: [MKVSubtitleTrackInput] = if !builtMuxSidecars.isEmpty {
                        builtMuxSidecars.map { $0.track.muxInput(url: $0.url) }
                    } else if muxTracks.isEmpty, let single {
                        [MKVSubtitleTrackInput(url: single, title: title, languageCode: language, isDefault: defaultTrack, isForced: forced)]
                    } else {
                        muxTracks.map { $0.track.muxInput(url: $0.url) }
                    }
                    do {
                        if shouldVerifyMaster {
                            let inventory = try await VerifiedMasterEngine.probeMKVWithPsychoFrame(source, ffprobePath: ffprobe)
                            let renderChecks = try await BackgroundIO.run {
                                let timestamps = VerifiedMasterEngine.representativeSampleTimestampsMs(
                                    from: request.table.cues,
                                    globalTimingOffsetMs: request.options.assStyle.globalTimingOffsetMs
                                )
                                return try ExpectedASSRenderCheck.required(outcome.assURLs, timestamps: timestamps)
                            }
                            let maxCueEndMs = request.table.cues
                                .filter { !$0.isNoise }
                                .map { max(0, $0.endMs + request.options.assStyle.globalTimingOffsetMs) }
                                .max() ?? 0
                            let expectation = MasterVerificationExpectation(
                                outputFilename: output.lastPathComponent,
                                sourceVideoInfo: request.sourceVideoInfo,
                                sourceSubtitleTracks: inventory.subtitleTracks,
                                expectedSubtitleTracks: subtitleInputs.map(ExpectedMKVSubtitleTrack.init),
                                expectedFontAttachmentFilenames: attachments.map { URL(fileURLWithPath: $0).lastPathComponent },
                                expectedChapters: chaptersForMux ?? [],
                                maxCueEndMs: maxCueEndMs,
                                assRenderChecks: renderChecks,
                                canvasWidth: request.options.videoWidth,
                                canvasHeight: request.options.videoHeight,
                                fontAttachmentPaths: attachments,
                                runAudioQC: runAudioQC
                            )
                            let (muxed, report) = try await MKVMuxer.muxAndVerify(
                                sourceVideoURL: source,
                                subtitleTracks: subtitleInputs,
                                options: options,
                                mkvmergePath: mkvmerge,
                                ffmpegPath: ffmpeg,
                                ffprobePath: ffprobe,
                                sourceHasOrderedChapters: hasOrdered
                            ) { stagedURL, _ in
                                await MainActor.run {
                                    run.report("Verifying master…")
                                    isVerifyingMaster = true
                                }
                                return try await VerifiedMasterEngine.verifyStagedMKVWithPsychoFrame(
                                    at: stagedURL,
                                    expectation: expectation,
                                    ffprobePath: ffprobe
                                )
                            }
                            try Task.checkCancellation()
                            muxedResult = muxed
                            lastVerificationReport = report
                            finalVerificationReport = report
                            finalVerificationStatus = .verified
                            writtenPaths.append(muxed.outputURL.path)
                        } else {
                            let muxed = try await MKVMuxer.mux(
                                sourceVideoURL: source,
                                subtitleTracks: subtitleInputs,
                                options: options,
                                mkvmergePath: mkvmerge,
                                ffmpegPath: ffmpeg,
                                ffprobePath: ffprobe,
                                sourceHasOrderedChapters: hasOrdered
                            )
                            try Task.checkCancellation()
                            muxedResult = muxed
                            writtenPaths.append(muxed.outputURL.path)
                        }
                    } catch let verificationError as VerifiedMasterError {
                        if let report = verificationError.report {
                            lastVerificationReport = report
                            showVerificationDetails = true
                            let failedPaths = writtenPaths
                            let finalFonts = recordedFonts
                            do {
                                _ = try await BackgroundIO.run {
                                    try request.recordExportHistory(
                                        format: .mkv,
                                        destinationPaths: failedPaths,
                                        fontDependencies: finalFonts,
                                        masteringPolicy: .standard,
                                        verificationStatus: .verificationFailed(report.summary),
                                        masteringFingerprint: computedFP.fingerprint.hex,
                                        sourceFingerprintOverride: computedFP.sourceFingerprint,
                                        verificationReport: report,
                                        masteringInputsSummary: computedFP.summary
                                    )
                                }
                                model.exportHistoryRevision &+= 1
                            } catch {
                                historySaveWarning = error.localizedDescription
                            }
                        }
                        throw verificationError
                    } catch {
                        // Subtitles were already written to disk before muxing failed; persist their export record.
                        let subtitlePaths = writtenPaths
                        let finalFonts = recordedFonts
                        do {
                            _ = try await BackgroundIO.run {
                                try request.recordExportHistory(
                                    format: selectedFormat,
                                    destinationPaths: subtitlePaths,
                                    fontDependencies: finalFonts,
                                    masteringPolicy: .standard,
                                    verificationStatus: .unverifiedExported,
                                    masteringFingerprint: computedFP.fingerprint.hex,
                                    sourceFingerprintOverride: computedFP.sourceFingerprint,
                                    masteringInputsSummary: computedFP.summary
                                )
                            }
                            model.exportHistoryRevision &+= 1
                        } catch {
                            historySaveWarning = error.localizedDescription
                        }
                        throw error
                    }
                }
                let finalPaths = writtenPaths
                let finalFonts = recordedFonts
                let recordedFormat: SubtitleExportFormat = muxedResult != nil ? .mkv : selectedFormat
                let statusToRecord = finalVerificationStatus
                let reportToRecord = finalVerificationReport
                do {
                    _ = try await BackgroundIO.run {
                        try request.recordExportHistory(
                            format: recordedFormat,
                            destinationPaths: finalPaths,
                            fontDependencies: finalFonts,
                            masteringPolicy: .standard,
                            verificationStatus: statusToRecord,
                            masteringFingerprint: computedFP.fingerprint.hex,
                            sourceFingerprintOverride: computedFP.sourceFingerprint,
                            verificationReport: reportToRecord,
                            masteringInputsSummary: computedFP.summary
                        )
                    }
                    model.exportHistoryRevision &+= 1
                } catch {
                    historySaveWarning = error.localizedDescription
                }
            } catch MKVMuxError.cancelled, VerifiedMasterError.cancelled, is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                run.fail(error)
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

/// `@MainActor` NSObject anchor for registering `UndoManager` steps on `ExportSheetView` chapter list edits.
private final class ChapterDraftUndoAnchor: NSObject {
    func register(
        previous: [ChapterDraft],
        actionName: String,
        undoManager: UndoManager,
        apply: @escaping @MainActor ([ChapterDraft]) -> Void
    ) {
        undoManager.registerUndo(withTarget: self) { _ in
            apply(previous)
        }
        undoManager.setActionName(actionName)
    }
}

/// `@MainActor` NSObject anchor for registering `⌘Z` undo steps on `TrackCueInclusionOverride` edits.
private final class TrackOverrideUndoAnchor: NSObject {
    func register(
        previous: [TrackCueInclusionOverride],
        actionName: String,
        undoManager: UndoManager,
        apply: @escaping @MainActor ([TrackCueInclusionOverride]) -> Void
    ) {
        undoManager.registerUndo(withTarget: self) { _ in
            apply(previous)
        }
        undoManager.setActionName(actionName)
    }
}

private struct ChapterThumbnailKey: Hashable, Sendable {
    let chapterID: UUID
    let startMs: Int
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
