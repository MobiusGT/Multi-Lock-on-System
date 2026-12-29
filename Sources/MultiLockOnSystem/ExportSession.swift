import AppKit
import MultiLockOnSystemKit
import Observation
import PsychoFrame

// MARK: - 22h Export session

/// What the Export sheet knows and does. `ExportSheetView` shows it, and keeps for itself only what is unfolded or opened
/// on top of it.
///
/// A session belongs to one opening of the sheet. What needs the app gets it as an argument, so the session never holds it.
@MainActor
@Observable
final class ExportSession {
    // MARK: What is exported

    private(set) var context: ExportContext?
    /// The change of the app that `context` shows. Export waits until it is the latest.
    private(set) var loadedRevision: UInt64?
    /// The live preset, so **Add to Show Rules** and ⌘Z re-run the analysis immediately.
    private(set) var honorificsPreset: ShowPreset?

    // MARK: Formats and destination

    var format: SubtitleExportFormat = .ass
    var includeSRT = true
    var includeASS = true
    var includeVTT = false
    var includePGSSUP = false
    var includeReleaseNotes = false
    /// **Clean Copy** for an episode without a Show Preset. A preset keeps its own.
    private(set) var cleanCopyWithoutPreset = false
    var pgsResolution: PGSResolutionPreset = .hd1080
    var pgsFrameRate: PGSFrameRate = .fps23_976
    var pgsAnimationMode: PGSAnimationMode = .auto
    var injectOPEDTemplates = true
    var includeKaraoke = true
    var styleDraft: ASSStyleOptions = .default
    var cleanup = SubtitleCleanupOptions()
    var destinationURL: URL = FileManager.default.temporaryDirectory
    private(set) var isDestinationWritable = false

    // MARK: Checks

    private(set) var preflight: ExportPreflight?
    var preExportGate = PreExportQCGate()
    private(set) var qcReport = SubtitleQCReport()
    private(set) var qcFixableCount = 0
    private(set) var hygieneReport = SubtitleHygieneReport()

    // MARK: MKV and mastering

    var alsoMuxMKV = false
    var showMuxSection = false
    var muxTrackTitle = "English (Multi Lock-on)"
    var muxLanguageCode = "eng"
    var muxIsDefault = true
    var muxIsForced = false
    var muxFontPaths: [String] = []
    var verifyMuxedMaster = true
    var includeAudioQCInVerification = false
    var masterCollectFonts = false
    var masterExcludeSystemFonts = true
    var masterHygiene = false
    var masterSnapFrames = false
    private(set) var masteringExtraMissing = false

    // MARK: 12-9b dual eng / enm honorifics and 12-20b-1 Signs & Songs Track Builder

    private(set) var honorificAnalysis: HonorificsExportAnalysis?
    private(set) var honorificCandidates: [DiscoveredHonorificCandidate] = []
    var dualHonorifics = false
    var selectedOutputTracks: Set<SubtitleOutputTrackKind> = [.englishFullDialogue]
    private(set) var trackCueOverrides: [TrackCueInclusionOverride] = []

    // MARK: S-056 Hybrid Spoiler-Free MKV Chapters

    var chapterDrafts: [ChapterDraft] = []
    var includeChaptersInMux = false
    var orderedChaptersUnlocked = false
    var showChapterThumbnails = false
    private(set) var chapterThumbnails: [ChapterThumbnailKey: NSImage] = [:]
    private(set) var activeChapterPreview: ActiveChapterPreview?
    private(set) var isDetectingVDSPChapters = false
    private(set) var isGeneratingChaptersAI = false
    private(set) var chapterAIProgressText = ""
    var chapterAIStatusMessage: String?
    var chapterAIErrorMessage: String?

    // MARK: Progress and result

    /// Follows `exportTask`, which the sheet cannot observe.
    private(set) var isExporting = false
    private(set) var pgsProgressText: String?
    private(set) var isMuxing = false
    private(set) var isVerifyingMaster = false
    private(set) var lastResult: SubtitleExportResult?
    private(set) var lastSidecars: [HonorificSidecar] = []
    private(set) var lastBuiltTrackSidecars: [BuiltTrackSidecar] = []
    private(set) var lastMastering: ExportMasteringReport?
    private(set) var muxedResult: MKVMuxResult?
    private(set) var lastVerificationReport: MasterVerificationReport?
    var showVerificationDetails = false
    var errorMessage: String?
    var muxErrorMessage: String?
    var historySaveWarning: String?

    // MARK: Tasks

    @ObservationIgnored var exportTask: Task<Void, Never>? { didSet { isExporting = exportTask != nil } }
    @ObservationIgnored var chapterThumbnailTask: Task<Void, Never>?
    @ObservationIgnored var chapterAITask: Task<Void, Never>?
    @ObservationIgnored var vdspChaptersTask: Task<Void, Never>?
    @ObservationIgnored var chapterPreviewLoadTask: Task<Void, Never>?
    @ObservationIgnored private let undoAnchor = NSObject()

    /// The sheet is gone. A running export removes what it only half wrote, and lets go of its own handle after that.
    func cancelAllTasks() {
        exportTask?.cancel()
        cancelChapterTasks()
    }

    private func cancelChapterTasks() {
        chapterAITask?.cancel()
        chapterAITask = nil
        isGeneratingChaptersAI = false
        chapterAIProgressText = ""
        vdspChaptersTask?.cancel()
        vdspChaptersTask = nil
        isDetectingVDSPChapters = false
        chapterThumbnailTask?.cancel()
        chapterThumbnailTask = nil
        chapterPreviewLoadTask?.cancel()
        chapterPreviewLoadTask = nil
        activeChapterPreview = nil
    }

    /// An undo manager does not keep its target alive, and a step can outlive the sheet. So the step holds the session, and
    /// the session holds the target.
    private func registerUndo(_ actionName: String, on manager: UndoManager?, step: @escaping @MainActor (UndoManager?) -> Void) {
        guard let manager else { return }
        manager.registerUndo(withTarget: undoAnchor) { [weak manager] _ in step(manager) }
        manager.setActionName(actionName)
    }
}

// MARK: - Loading

extension ExportSession {
    /// Sub Compare exports its Master track as soon as it has rows. Everywhere else the episode is exported.
    static func exportsComparison(_ model: AppModel) -> Bool {
        model.sidebar == .subCompare && !model.subCompareRows.isEmpty
    }

    /// False without anything new to show: there is nothing to export, it failed, or the app has changed again.
    func load(from model: AppModel) async -> Bool {
        let revision = model.exportRevision
        guard Self.exportsComparison(model) || model.activeExportJob() != nil else {
            context = nil
            errorMessage = nil
            loadedRevision = revision
            return false
        }
        do {
            let snapshot = try model.makeExportContext(comparison: Self.exportsComparison(model))
            var prepared = try await snapshot.prepare(container: model.container)
            if prepared.isComparison {
                prepared.options.cleanup.comparisonSources = try await SubtitleCleanupOptions.sources(
                    rows: model.subCompareRows, tracks: model.subCompareTracks
                )
            }
            guard !Task.isCancelled, revision == model.exportRevision else { return false }
            prepared.karaoke = model.karaokeMergeSnapshot()
            let preset = prepared.presetUID.flatMap { uid in model.fetchPresets().first { $0.uid == uid } }
            if receive(prepared, revision: revision, preset: preset) {
                model.chapterGenerationProcessBox.terminateTreeAndClear()
            }
            return true
        } catch is CancellationError {
            return false
        } catch {
            guard !Task.isCancelled else { return false }
            context = nil
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// True when this is another episode or comparison. Then everything chosen for the last one starts over.
    @discardableResult
    func receive(_ prepared: ExportContext, revision: UInt64, preset: ShowPreset?) -> Bool {
        honorificsPreset = preset
        let isOther = context?.id != prepared.id || context?.isComparison != prepared.isComparison
        if isOther { startOver(with: prepared) }
        if context == nil { errorMessage = nil }
        context = prepared
        loadedRevision = revision
        return isOther
    }

    private func startOver(with prepared: ExportContext) {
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
        cancelChapterTasks()
        chapterDrafts = prepared.proposeBaselineChapters()
        orderedChaptersUnlocked = false
        includeChaptersInMux = false
        chapterThumbnails.removeAll()
        chapterAIStatusMessage = nil
        chapterAIErrorMessage = nil
    }

    func checkDestination() async {
        let writable = await Self.canWrite(to: destinationURL)
        if !Task.isCancelled { isDestinationWritable = writable }
    }

    @concurrent
    private nonisolated static func canWrite(to url: URL) async -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            && isDirectory.boolValue && FileManager.default.isWritableFile(atPath: url.path)
    }
}

// MARK: - What an export writes

extension ExportSession {
    var exportsASS: Bool { format.isStandalone ? format == .ass : includeASS }
    var exportsSRT: Bool { format.isStandalone ? format == .srt : includeSRT }
    var exportsVTT: Bool { format.isStandalone ? format == .vtt : includeVTT }
    var exportsSUP: Bool { format.isStandalone ? format == .pgsSUP : includePGSSUP }
    var usesASSRendering: Bool { exportsASS || exportsSUP }
    /// S-057 karaoke merges into the exported `.ass` (and `.sup` rasterization) through `extraASSBundles`.
    var includesKaraoke: Bool { usesASSRendering && includeKaraoke && context?.karaoke != nil }
    /// SRT has no eng / enm pair of its own to analyze.
    var analyzesHonorifics: Bool { exportsASS || exportsVTT || exportsSUP }
    var muxesMKV: Bool { !format.isStandalone && (format == .mkv || alsoMuxMKV) }
    var filenameStem: String { context?.stem(for: format) ?? "subtitles" }

    var cleanCopy: Bool { honorificsPreset?.cleanCopy ?? cleanCopyWithoutPreset }

    /// - Parameter save: Stores the change of the Show Preset. Without a preset nothing is saved.
    func setCleanCopy(_ value: Bool, save: () throws -> Void) {
        guard let preset = honorificsPreset else {
            cleanCopyWithoutPreset = value
            return
        }
        preset.cleanCopy = value
        do {
            try save()
        } catch {
            errorMessage = "Couldn’t save Clean Copy for this Show Preset. \(error.localizedDescription)"
        }
    }

    var exportCleanup: SubtitleCleanupOptions {
        var options = cleanup
        if options.stripSDH || options.mergeDuplicates {
            options.comparisonSources = context?.options.cleanup.comparisonSources
        }
        return options
    }

    /// **MKV Mux** always writes a copy of the video, so it needs at least one subtitle file to put in.
    func formatDidChange(to choice: SubtitleExportFormat) {
        alsoMuxMKV = choice == .mkv
        showMuxSection = alsoMuxMKV
        if choice == .mkv && !includeASS && !includeSRT && !includeVTT && !includePGSSUP { includeASS = true }
    }

    /// Fonts can only be attached to an MKV copy, so this turns one on.
    func attachFonts(_ paths: [String]) {
        muxFontPaths.append(contentsOf: paths)
        if format.isStandalone {
            includeASS = true
            includeSRT = false
            format = .mkv
        }
        alsoMuxMKV = true
        showMuxSection = true
    }

    var currentFilenameContext: ExportFilenameContext? {
        guard let context else { return nil }
        let stem = context.stem(for: format)
        return ExportFilenameContext(
            show: context.options.presetName.isEmpty ? context.options.title : context.options.presetName,
            episodeNumber: ExportFilenameContext.inferEpisodeNumber(from: context.options.title, fallbackStem: stem),
            group: context.options.staffCredits?.groupName ?? "",
            stem: stem
        )
    }

    var liveExportPlan: MasteringExportPlan? {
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

    func isMasteringAvailable(in model: AppModel) -> Bool {
        model.masteringReadiness.status.isReady && !masteringExtraMissing
    }

    /// Scripts merged into the exported `.ass`, checked for PlayRes / LayoutRes / border scaling parity.
    func hygieneMergePaths(in model: AppModel) -> [String] {
        var paths = injectOPEDTemplates ? (context?.templates ?? []).map(\.templatePath) : []
        if Self.exportsComparison(model), let slot = model.subCompareMergeNonDialogueSlot,
           let path = model.subCompareTracksWithNonDialogueASS.first(where: { $0.slotIndex == slot })?.sourcePath {
            paths.append(path)
        }
        return paths.filter { ["ass", "ssa"].contains(URL(fileURLWithPath: $0).pathExtension.lowercased()) }
    }
}

// MARK: - Honorifics and output tracks

extension ExportSession {
    var honorificsPolicy: HonorificsPolicy {
        honorificsPreset?.honorificsPolicy ?? context?.policy ?? .flagMismatches
    }

    var honorificsEngine: HonorificsExportEngine {
        HonorificsExportEngine(
            policy: honorificsPolicy,
            customHonorifics: honorificsPreset?.customHonorifics ?? [],
            glossary: context?.glossaryEntries ?? []
        )
    }

    var exportsDualHonorifics: Bool {
        (exportsASS || exportsVTT || exportsSUP) && dualHonorifics && honorificAnalysis?.hasHonorificVariants == true
    }

    var orderedSelectedOutputTracks: [SubtitleOutputTrackKind] {
        var tracks = selectedOutputTracks
        if exportsDualHonorifics {
            tracks.insert(.englishHonorifics)
        }
        let ordered = SubtitleOutputTrackKind.allCases.filter { tracks.contains($0) }
        return ordered.isEmpty ? [.englishFullDialogue] : ordered
    }

    var outputTrackCueCounts: [SubtitleOutputTrackKind: Int] {
        guard let context else { return [:] }
        return SubtitleTrackBuilderEngine.availableCueCounts(
            for: context.table.trackBuilderInputs,
            overrides: trackCueOverrides
        )
    }

    var usesCustomOutputTracks: Bool {
        orderedSelectedOutputTracks != [.englishFullDialogue] || !trackCueOverrides.isEmpty
    }

    struct HonorificsKey: Equatable {
        let revision: UInt64?
        let policy: HonorificsPolicy
        let rules: [CustomHonorificRule]
        let active: Bool
    }

    var honorificsKey: HonorificsKey {
        HonorificsKey(revision: loadedRevision, policy: honorificsPolicy,
                      rules: honorificsPreset?.customHonorifics ?? [], active: analyzesHonorifics)
    }

    func analyzeHonorifics() async {
        guard analyzesHonorifics, let context else { return }
        do {
            let found = try await ExportContext.analyzeHonorifics(context.table.honorifics, engine: honorificsEngine)
            try Task.checkCancellation()
            honorificAnalysis = found.analysis
            honorificCandidates = found.candidates
        } catch {
            return
        }
    }

    // **Dual Honorifics** and the `enm` track of the Track Builder are one choice in two places.

    func dualHonorificsDidChange(to enabled: Bool) {
        if enabled {
            if !selectedOutputTracks.contains(.englishHonorifics) {
                selectedOutputTracks.insert(.englishHonorifics)
            }
        } else if selectedOutputTracks.contains(.englishHonorifics), selectedOutputTracks.count > 1 {
            selectedOutputTracks.remove(.englishHonorifics)
        }
    }

    func outputTracksDidChange(to tracks: Set<SubtitleOutputTrackKind>) {
        let wantsHonorifics = tracks.contains(.englishHonorifics)
        if dualHonorifics != wantsHonorifics && honorificAnalysis?.hasHonorificVariants == true {
            dualHonorifics = wantsHonorifics
        }
    }

    /// Which lines go into which track is saved with the episode. A comparison keeps it only while the sheet is open.
    func setTrackOverrides(
        _ overrides: [TrackCueInclusionOverride], actionName: String, in model: AppModel, undoManager: UndoManager?
    ) {
        let previous = trackCueOverrides
        guard previous != overrides else { return }
        trackCueOverrides = overrides
        if let context, !context.isComparison {
            model.updateTrackCueInclusionOverrides(overrides, forJobUID: context.id)
        }
        registerUndo(actionName, on: undoManager) { manager in
            self.setTrackOverrides(previous, actionName: actionName, in: model, undoManager: manager)
        }
    }
}

// MARK: - Checks before the export

extension ExportSession {
    struct PreflightKey: Equatable {
        let revision: UInt64?
        let style: ASSStyleOptions
        let cleanup: SubtitleCleanupOptions
        let ass: Bool
        let inject: Bool
        let karaoke: Bool
    }

    var preflightKey: PreflightKey {
        PreflightKey(revision: loadedRevision, style: styleDraft, cleanup: cleanup,
                     ass: usesASSRendering, inject: injectOPEDTemplates, karaoke: includesKaraoke)
    }

    /// Makes the preview of what an export writes. Export stays closed until it and its check are done.
    func refreshPreflight() async {
        preflight = nil
        preExportGate.invalidate()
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

    func refreshQCReport() async {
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

    /// Lints and counts the mechanical fixes on the same snapshot. Neither changes a cue.
    @concurrent
    private nonisolated static func lint(
        _ inputs: [SubtitleQCCueInput], style: ASSStyleOptions, styleNames: Set<String>?
    ) async -> (SubtitleQCReport, Int, SubtitleHygieneReport) {
        let report = SubtitleQCLinter.lint(cues: inputs, assStyle: style, availableStyleNames: styleNames)
        let fixable = SubtitleQCFixEngine.proposals(for: inputs, globalTimingOffsetMs: style.globalTimingOffsetMs).count
        return (report, fixable, SubtitleHygieneEngine.report(for: inputs))
    }

    /// What an export would write now. Nil until the preview of these settings is there.
    func gateKey(in model: AppModel) -> PreExportQCGate.Key? {
        guard let preflight, context != nil else { return nil }
        return PreExportQCGate.Key(
            revision: loadedRevision,
            offsetMs: styleDraft.globalTimingOffsetMs,
            scriptHash: preflight.scriptHash,
            usesASSRendering: usesASSRendering,
            // Collect Fonts attaches what is missing during the export.
            requiresAttachedFonts: muxesMKV && !(isMasteringAvailable(in: model) && masterCollectFonts),
            fontPaths: muxFontPaths
        )
    }

    func refreshGate(in model: AppModel) async {
        guard let context, let key = gateKey(in: model) else { return }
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
            guard !Task.isCancelled, key == gateKey(in: model) else { return }
            preExportGate.finish(report, for: key)
        } catch {
            guard !Task.isCancelled, key == gateKey(in: model) else { return }
            preExportGate.fail(error.localizedDescription, for: key)
        }
    }

    /// 12-15b-2 Rendered Subtitle QC, 3-State Font Portability, or eng/enm Visual Diff off-clock.
    func makeRenderedQCRequest(initialTab: RenderedQCSheetTab, in model: AppModel) -> RenderedSubtitleQCSheetRequest? {
        guard !isExporting, let context else { return nil }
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
        guard !prepared.isEmpty else { return nil }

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

        return RenderedSubtitleQCSheetRequest(
            episodeTitle: context.options.title,
            primaryLabel: primaryLabel,
            primaryScript: primaryScript,
            baselineLabel: baselineLabel,
            baselineScript: baselineScript,
            canvasWidth: context.options.videoWidth,
            canvasHeight: context.options.videoHeight,
            fontAttachmentPaths: muxFontPaths,
            mediaURL: context.muxSource,
            initialTab: initialTab
        )
    }
}

// MARK: - Chapters

extension ExportSession {
    var chapterDetectionSummary: ChapterDetectionSummary {
        context?.chapterDetection ?? ChapterDetectionSummary(
            mode: .generateNew,
            existingChapterCount: 0,
            genericChapterCount: 0,
            hasOrderedChapters: false
        )
    }

    var isOrderedChapterLocked: Bool {
        chapterDetectionSummary.hasOrderedChapters && !orderedChaptersUnlocked
    }

    /// One ⌘Z step.
    func replaceChapters(
        with drafts: [ChapterDraft], actionName: String, in model: AppModel, undoManager: UndoManager?
    ) {
        let previous = chapterDrafts
        guard previous != drafts else { return }
        stopChapterPreview(in: model)
        chapterDrafts = drafts
        registerUndo(actionName, on: undoManager) { manager in
            self.replaceChapters(with: previous, actionName: actionName, in: model, undoManager: manager)
        }
        captureChapterThumbnails()
    }

    func proposeBaselineChapters(in model: AppModel, undoManager: UndoManager?) {
        guard let context else { return }
        let proposed = context.proposeBaselineChapters()
        replaceChapters(with: proposed, actionName: "Propose Baseline Chapters", in: model, undoManager: undoManager)
        chapterAIErrorMessage = nil
        chapterAIStatusMessage = "Proposed \(proposed.count) zero-AI baseline chapter\(proposed.count == 1 ? "" : "s")."
    }

    func appendChapter() {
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
        normalizeChapters()
        captureChapterThumbnails()
    }

    func deleteChapter(id: UUID, in model: AppModel) {
        if activeChapterPreview?.chapterID == id {
            stopChapterPreview(in: model)
        }
        chapterDrafts.removeAll { $0.id == id }
        if chapterDrafts.isEmpty {
            includeChaptersInMux = false
        }
    }

    func normalizeChapters() {
        let maxDur = context?.effectiveDurationMs ?? 0
        chapterDrafts = ChapterMetadataEngine.normalizeChapters(
            chapterDrafts,
            durationMs: maxDur > 0 ? maxDur : nil
        )
    }

    func generateChaptersFromOPED(in model: AppModel, undoManager: UndoManager?) {
        guard let context, !isDetectingVDSPChapters else { return }
        stopChapterPreview(in: model)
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
            vdspChaptersTask = run.task { [self] in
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
                replaceChapters(with: built, actionName: "Generate Chapters From OP/ED", in: model, undoManager: undoManager)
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
        replaceChapters(with: built, actionName: "Generate Chapters From OP/ED", in: model, undoManager: undoManager)
        chapterAIStatusMessage = "Generated \(built.count) zero-AI chapter\(built.count == 1 ? "" : "s") from OP/ED intervals."
    }

    func generateChaptersWithAI(in model: AppModel) {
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
        chapterAITask = run.task { [self] in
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
                        if model.chapterGenerationProcessBox === procBox, self.isGeneratingChaptersAI {
                            run.report(message)
                            self.chapterAIProgressText = message
                        }
                    }
                }
                guard !Task.isCancelled, model.chapterGenerationProcessBox === procBox else { return }
                stopChapterPreview(in: model)
                chapterDrafts = outcome.chapters
                let unsureCount = outcome.chapters.filter(\.isUnsure).count
                let unsureNote = unsureCount > 0 ? " (\(unsureCount) flagged Unsure)" : ""
                chapterAIStatusMessage = "Prepared \(outcome.chapters.count) spoiler-free chapter\(outcome.chapters.count == 1 ? "" : "s") with \(outcome.model)\(unsureNote)."
                captureChapterThumbnails()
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

    func cancelAIChapters(in model: AppModel) {
        chapterAITask?.cancel()
        chapterAITask = nil
        model.chapterGenerationProcessBox.terminateTreeAndClear()
        isGeneratingChaptersAI = false
        chapterAIProgressText = ""
    }

    func playChapterPreview(_ chapter: ChapterDraft, segment: ChapterPreviewSegment, in model: AppModel) {
        guard let videoURL = context?.muxSource else { return }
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
            stopChapterPreview(in: model)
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
        chapterPreviewLoadTask = Task { [self] in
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

    func stopChapterPreview(in model: AppModel) {
        chapterPreviewLoadTask?.cancel()
        chapterPreviewLoadTask = nil
        activeChapterPreview = nil
        model.chapterPreviewPlayer.pause()
    }

    /// Fills in the pictures that are missing while **Thumbnails** is on, and ends the run when it is off.
    func captureChapterThumbnails() {
        chapterThumbnailTask?.cancel()
        chapterThumbnailTask = nil
        guard showChapterThumbnails, let videoURL = context?.muxSource, !chapterDrafts.isEmpty else { return }
        let targets: [(key: ChapterThumbnailKey, startMs: Int)] = chapterDrafts.compactMap { chapter in
            let key = ChapterThumbnailKey(chapterID: chapter.id, startMs: chapter.startMs)
            return chapterThumbnails[key] == nil ? (key, chapter.startMs) : nil
        }
        guard !targets.isEmpty else { return }

        chapterThumbnailTask = Task { [self] in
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
}

// MARK: - Export

extension ExportSession {
    /// Whether **Export** can be pressed: something to write, no name twice, and the check done for the latest change.
    func canExport(in model: AppModel) -> Bool {
        let writesFile = format.isStandalone || includeSRT || includeASS || includeVTT || includePGSSUP || (includeReleaseNotes && !alsoMuxMKV)
        return !isExporting && context != nil && loadedRevision == model.exportRevision && writesFile
            && liveExportPlan?.hasBlockingCollisions != true && preExportGate.allowsExport(of: gateKey(in: model))
    }

    func startExport(in model: AppModel) {
        guard !isExporting, model.flushPendingCueEdits(), loadedRevision == model.exportRevision,
              preExportGate.allowsExport(of: gateKey(in: model)), var request = context else { return }
        request.options.exportSRT = includeSRT
        request.options.exportASS = includeASS
        request.options.configureReviewComments(
            exportsASS: exportsASS, cleanCopy: cleanCopy,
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
        let muxSource = muxesMKV ? request.muxSource : nil
        let plannedMKVURL = liveExportPlan?.mkvTarget?.url
        let plannedFonts = liveExportPlan?.fontDependencies ?? []
        let title = muxTrackTitle
        let language = muxLanguageCode
        let defaultTrack = muxIsDefault
        let forced = muxIsForced
        let fonts = muxFontPaths
        let mkvmerge = model.dependencies.probes[.mkvmerge]?.executablePath
        let ffmpeg = model.dependencies.probes[.ffmpeg]?.executablePath
        let ffprobe = model.dependencies.probes[.ffprobe]?.executablePath
        let hasOrdered = request.hasOrderedChapters
        let allowOrderedOverwrite = orderedChaptersUnlocked
        let masteringOn = isMasteringAvailable(in: model)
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
            hygieneMergePaths: hygieneMergePaths(in: model),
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
        exportTask = run.task { [self, request] in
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
                            self.pgsProgressText = progress.message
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
                                    self.isVerifyingMaster = true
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

struct ChapterThumbnailKey: Hashable, Sendable {
    let chapterID: UUID
    let startMs: Int
}
