import AppKit
import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Capture & Queue workspace: video import (drag-and-drop or Add Video…),
/// probed video/audio metadata bar, language-matched Audio Track selector,
/// and Job Queue cards.
struct CaptureQueuePage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @Environment(\.undoManager) private var undoManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: [SortDescriptor(\ExtractionJob.queueOrder, order: .forward), SortDescriptor(\ExtractionJob.createdAt, order: .forward)]) private var jobs: [ExtractionJob]
    @Query(sort: \ShowPreset.createdAt, order: .reverse) private var presets: [ShowPreset]
    @State private var isDropTargeted = false
    @State private var importTask: Task<Void, Never>?
    @State private var companionTask: Task<Void, Never>?
    @State private var softsubTask: Task<Void, Never>?

    private var filteredJobs: [ExtractionJob] {
        guard !model.searchText.isEmpty else { return jobs }
        return jobs.filter {
            $0.title.localizedStandardContains(model.searchText)
                || $0.presetName.localizedStandardContains(model.searchText)
        }
    }

    private var selectedJob: ExtractionJob? {
        if let uid = model.selectedJobUID, let match = jobs.first(where: { $0.uid == uid }) {
            return match
        }
        return jobs.first
    }

    private var readiness: (summary: ReadinessSummary, issue: EngineCheck?) {
        let job = selectedJob
        let preset = presets.first { $0.uid == job?.presetUID } ?? presets.first { $0.name == job?.presetName } ?? presets.first
        return model.pipelineReadiness(for: job, language: preset?.sourceLanguage ?? "jpn")
    }

    private var subtitleText: String {
        if model.isProbingVideo { return "Probing streams…" }
        return jobs.isEmpty ? "No jobs queued" : "\(jobs.count) \(jobs.count == 1 ? "job" : "jobs") in queue"
    }

    @ViewBuilder
    private var readinessBanner: some View {
        let (summary, issue) = readiness
        if !summary.isReady {
            let dependencies = issue?.needsDependencies ?? true
            InlineBanner(
                symbol: "exclamationmark.triangle.fill",
                title: issue?.status.badgeTitle ?? summary.bannerTitle,
                detail: issue?.detail ?? "Install or locate these tools in Settings to run extraction jobs.",
                tone: issue?.status.tone ?? .warning,
                actionTitle: dependencies ? "Open Dependencies…" : "Open Engines Settings…",
                actionHelp: "Review pipeline requirements in Settings (⌘,)"
            ) {
                model.settingsTab = dependencies ? .dependencies : .engines
                openSettings()
            }
            .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            .gridProbe("banner", area: "page")
        }
    }

    @ViewBuilder
    private var probeErrorBanner: some View {
        if let errorText = model.probeErrorMessage {
            InlineBanner(
                symbol: "exclamationmark.circle.fill",
                title: "Stream Probe Issue",
                detail: errorText,
                tone: .error,
                actionTitle: "Open Dependencies…",
                actionHelp: "Verify ffprobe in Settings > Dependencies"
            ) {
                model.settingsTab = .dependencies
                openSettings()
            }
            .gridProbe("probe-error", area: "page")
        }
    }

    @ViewBuilder
    private var extractionErrorBanner: some View {
        if let errorText = model.extractionErrorMessage, errorText != model.pipelineIssue?.detail {
            InlineBanner(
                symbol: "exclamationmark.triangle.fill",
                title: "Extraction Issue",
                detail: errorText,
                tone: .error,
                actionTitle: "Open Engines…",
                actionHelp: "Review Stage 1 engine and dependency configuration in Settings"
            ) {
                model.settingsTab = .engines
                openSettings()
            }
            .gridProbe("extract-error", area: "page")
        }
    }

    @ViewBuilder
    private var missingLinesBanner: some View {
        if let job = selectedJob, !model.isExtracting, !model.isBatchRunning,
           let notice = WorkerStage25MissingLine.notice(for: model.capturePipeline.missingLines[job.uid] ?? [], again: "Choose Ask Again")
        {
            InlineBanner(
                symbol: "text.badge.xmark",
                title: "Lines Without an Answer",
                detail: notice,
                tone: .warning,
                actionTitle: "Ask Again",
                actionHelp: "Run Stage 2.5 again for these lines only. The other lines keep their answers.",
                secondaryActionTitle: "Dismiss",
                secondaryActionHelp: "Hide this message. The lines stay as they are.",
                secondaryAction: { model.capturePipeline.missingLines[job.uid] = nil }
            ) {
                model.rerunFromStage(.stage25Enrichment, for: job.uid)
            }
            .gridProbe("missing-lines-banner", area: "page")
        }
    }

    @ViewBuilder
    private var rateLimitPausedBanner: some View {
        if let pausedMsg = model.rateLimitStatusMessage,
           let pausedUID = model.rateLimitPausedJobUID
        {
            InlineBanner(
                symbol: "pause.circle.fill",
                title: "Paused (Rate Limited)",
                detail: pausedMsg,
                tone: .warning,
                actionTitle: "Resume Now",
                actionHelp: "Resume Stage 2 from the last checkpointed contact sheet without repeating completed batches"
            ) {
                model.resumeRateLimitedExtraction(for: pausedUID)
            }
            .gridProbe("rate-limit-banner", area: "page")
        }
    }

    @ViewBuilder
    private var interruptedBatchBanner: some View {
        if let message = model.interruptedBatchBannerMessage,
           !model.interruptedBatchJobUIDs.isEmpty
        {
            InlineBanner(
                symbol: "arrow.clockwise.circle.fill",
                title: "Interrupted Batch Ready to Resume",
                detail: message,
                tone: .info,
                actionTitle: "Resume Batch",
                actionHelp: "Resume the interrupted batch queue from the last saved stage checkpoint",
                secondaryActionTitle: "Dismiss",
                secondaryActionHelp: "Discard saved batch recovery state without removing jobs",
                secondaryAction: {
                    model.dismissInterruptedBatchBanner()
                }
            ) {
                model.resumeInterruptedBatch()
            }
            .gridProbe("interrupted-batch-banner", area: "page")
        }
    }

    @ViewBuilder
    private var zgmfxNoticeBanner: some View {
        if let notice = model.zgmfxNotice {
            InlineBanner(
                symbol: notice.isError ? "exclamationmark.triangle.fill" : "shippingbox.fill",
                title: notice.isError ? ".zgmfx Bundle Failed" : ".zgmfx Project Bundle",
                detail: notice.message,
                tone: notice.isError ? .error : .ready,
                actionTitle: "Dismiss",
                actionHelp: "Dismiss this message"
            ) {
                model.zgmfxNotice = nil
            }
            .gridProbe("zgmfx-banner", area: "page")
        }
        if let archiveNotice = model.projectArchiveNotice {
            InlineBanner(
                symbol: archiveNotice.isError ? "exclamationmark.triangle.fill" : "archivebox.fill",
                title: archiveNotice.title,
                detail: archiveNotice.message,
                tone: archiveNotice.isError ? .error : .ready,
                actionTitle: "Dismiss",
                actionHelp: "Dismiss project archive status message"
            ) {
                model.projectArchiveNotice = nil
            }
            .gridProbe("project-archive-banner", area: "page")
        }
    }

    @ViewBuilder
    private var bdmvAndRelinkBanners: some View {
        if let summary = model.bdmvRemuxSummaryBanner {
            InlineBanner(
                symbol: "opticaldisc.fill",
                title: "Blu-ray Lossless Remux Ready",
                detail: summary,
                tone: .ready,
                actionTitle: "Dismiss",
                actionHelp: "Dismiss Blu-ray remux summary"
            ) {
                model.bdmvRemuxSummaryBanner = nil
            }
            .gridProbe("bdmv-remux-banner", area: "page")
        }

        if let notice = model.relinkNoticeMessage {
            InlineBanner(
                symbol: "link.circle.fill",
                title: "Media Relinked",
                detail: notice,
                tone: .ready,
                actionTitle: "Dismiss",
                actionHelp: "Dismiss relink confirmation"
            ) {
                model.relinkNoticeMessage = nil
            }
            .gridProbe("relink-notice-banner", area: "page")
        }

        if let job = selectedJob,
           let status = model.mediaStatusByJobUID[job.uid],
           !status.isHealthy
        {
            MediaRelinkBanner(
                status: status,
                target: .job(job.uid),
                showSeasonRelinkAction: true
            )
            .gridProbe("media-relink-banner", area: "page")
        } else if let missingJob = jobs.first(where: { job in
            if let status = model.mediaStatusByJobUID[job.uid] { return !status.isHealthy }
            return false
        }), let status = model.mediaStatusByJobUID[missingJob.uid] {
            MediaRelinkBanner(
                status: status,
                target: .job(missingJob.uid),
                showSeasonRelinkAction: true
            )
            .gridProbe("media-relink-banner", area: "page")
        }
    }

    private var emptyPage: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            readinessBanner
            probeErrorBanner
            SeriesOfferBanner()
            SeriesEpisodesSection(presets: presets, jobs: jobs)
            ContentUnavailableView {
                Label("No Videos Queued", systemImage: SidebarItem.captureQueue.symbol)
            } description: {
                Text("Drop videos, folders, decrypted Blu-ray BDMV folders, VobSub (.idx/.sub), VOB+IFO, or DVD VIDEO_TS here to configure zones and extract subtitles.")
            } actions: {
                VStack(spacing: Space.sm) {
                    HStack(spacing: Space.sm) {
                        Button("Add Video…") {
                            presentAddVideoPanel()
                        }
                        .buttonStyle(.borderedProminent)
                        .help("Choose one or more video or subtitle files to add to the Queue (Command-O)")

                        Button("Add Folder…") {
                            presentAddFolderPanel()
                        }
                        .buttonStyle(.bordered)
                        .help("Recursively scan a folder to batch-import videos, VobSub pairs, and DVD titles (Shift-Command-O)")

                        NewSeriesButton()
                            .buttonStyle(.bordered)
                    }

                    HStack(spacing: Space.sm) {
                        Button("Open Blu-ray Folder (BDMV)…") {
                            presentOpenBDMVPanel()
                        }
                        .buttonStyle(.bordered)
                        .help("Inspect a decrypted Blu-ray disc root, BDMV folder, or .mpls playlist to preview or remux episodes")

                        Button("Restore Archive…") {
                            model.presentRestoreProjectArchivePanel()
                        }
                        .buttonStyle(.bordered)
                        .help("Restore a SHA-256 verified .stts complete project backup into your library")

                        Button("Open CC0 Sample Project") {
                            _ = model.openBundledCC0SampleProject()
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Open Bundled CC0 Sample Project")
                        .help("Load a 100% original CC0 12-cue anime sample project offline with Character Sheet, Glossary, Translator Note, and QC demo cue")
                    }
                }
                // Two fixed-size rows fit the minimum window width without shortening a label.
                .fixedSize(horizontal: true, vertical: false)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .gridProbe("empty", area: "page")
        }
        .padding(Space.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .kitMotion(.gentle, value: readiness.summary.isReady)
    }

    var body: some View {
        Group {
            if jobs.isEmpty {
                // The files of a series can need more room than the window has.
                if SeriesEpisodesSection.hasEpisodes(presets) {
                    ScrollView { emptyPage }
                        .scrollBounceBehavior(.basedOnSize)
                        .gridArea("page")
                } else {
                    emptyPage
                        .gridArea("page")
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.lg) {
                        readinessBanner
                        probeErrorBanner
                        extractionErrorBanner
                        missingLinesBanner
                        rateLimitPausedBanner
                        interruptedBatchBanner
                        zgmfxNoticeBanner
                        bdmvAndRelinkBanners
                        SeriesOfferBanner()
                        ExtractionProgressCard()
                            .kitMotion(.gentle, value: model.isExtracting)

                        if let job = selectedJob, job.status == .completed, !job.isAIDraft, !model.isExtracting {
                            NextStepBanner(job: job)
                                .id(job.uid)
                        }

                        if let job = selectedJob,
                           !job.inputSourceKind.isBitmapSubtitle,
                           !job.bitmapSubtitleTracks.isEmpty
                        {
                            let trackCount = job.bitmapSubtitleTracks.count
                            let codecs = Set(job.bitmapSubtitleTracks.map(\.shortCodecLabel)).sorted().joined(separator: " / ")
                            InlineBanner(
                                symbol: "sparkles.tv",
                                title: "Embedded Bitmap Subtitles Detected (\(trackCount) \(codecs) \(trackCount == 1 ? "track" : "tracks"))",
                                detail: "This container already includes bitmap subtitles. Decode them directly in Bitmap Subs instead of scanning burned-in video frames.",
                                tone: .info,
                                actionTitle: "Open in Bitmap Subs",
                                actionHelp: "Switch this job to MKV Embedded Bitmap mode and open the Bitmap Subs workspace (⌘2)"
                            ) {
                                model.openJobInBitmapSubs(job.uid, undoManager: undoManager)
                            }
                            .gridProbe("embedded-bitmap-banner", area: "page")
                        }

                        if let job = selectedJob,
                           !job.inputSourceKind.isBitmapSubtitle,
                           !job.textSubtitleTracks.isEmpty
                        {
                            let trackCount = job.textSubtitleTracks.count
                            let codecs = Set(job.textSubtitleTracks.map(\.shortCodecLabel)).sorted().joined(separator: " / ")
                            InlineBanner(
                                symbol: "doc.text.magnifyingglass",
                                title: "Embedded Text Softsubs Found (\(trackCount) \(codecs) \(trackCount == 1 ? "track" : "tracks"))",
                                detail: model.softsubStatusMessage ?? "Extract clean text subtitles directly via ffmpeg without running OCR.",
                                tone: .info,
                                actionTitle: "Extract Embedded Subtitles…",
                                actionHelp: "Save the embedded text subtitle track directly to .ass or .srt via ffmpeg"
                            ) {
                                presentExtractSoftsubPanel(for: job)
                            }
                            .gridProbe("embedded-softsub-banner", area: "page")
                        }

                        if model.isBatchRunning || model.isBatchPausedRateLimited {
                            BatchQueueSectionView(
                                jobs: filteredJobs,
                                selectedJob: selectedJob
                            ) { job in
                                model.selectedJobUID = job.uid
                            }
                            .gridProbe("jobs", area: "page")
                        }

                        if model.showSeasonConsistency {
                            SeasonConsistencyPanel(jobs: jobs, presets: presets)
                                .gridProbe("season-consistency", area: "page")
                        } else if let job = selectedJob {
                            CaptureQueueStepperCard(job: job, knownJobUIDs: Set(jobs.map(\.uid)))

                            let activePreset = presets.first(where: { $0.uid == job.presetUID || $0.name == job.presetName }) ?? presets.first
                            SelectedJobMetadataCard(
                                job: job,
                                presets: presets,
                                activePreset: activePreset,
                                overlaySelection: Binding(
                                    get: { model.selectedOverlayRegion },
                                    set: { model.selectedOverlayRegion = $0 }
                                ),
                                scrubber: model.frameScrubber,
                                onScrub: { seconds, isDragging in
                                    model.scrubJob(job, to: seconds, isDragging: isDragging)
                                },
                                onStepFrame: { delta in
                                    model.stepJob(job, deltaFrames: delta)
                                },
                                onStepSeconds: { delta in
                                    model.stepJob(job, deltaSeconds: delta)
                                },
                                onCommitBottomZone: { rect in
                                    guard let presetUID = activePreset?.uid else { return }
                                    model.updateBottomZone(rect, for: presetUID, undoManager: undoManager)
                                },
                                onCommitTopZone: { rect in
                                    guard let presetUID = activePreset?.uid else { return }
                                    model.updateTopZone(rect, for: presetUID, undoManager: undoManager)
                                },
                                onCommitExclusionMask: { maskID, rect in
                                    guard let presetUID = activePreset?.uid else { return }
                                    model.updateExclusionMask(maskID, rect: rect, for: presetUID, undoManager: undoManager)
                                },
                                onToggleTopZone: {
                                    guard let presetUID = activePreset?.uid else { return }
                                    model.toggleTopZone(for: presetUID, undoManager: undoManager)
                                },
                                onAddExclusionMask: {
                                    guard let presetUID = activePreset?.uid else { return }
                                    model.addExclusionMask(for: presetUID, undoManager: undoManager)
                                },
                                onRemoveExclusionMask: { maskID in
                                    guard let presetUID = activePreset?.uid else { return }
                                    model.removeExclusionMask(maskID, for: presetUID, undoManager: undoManager)
                                },
                                onAutoDetectZones: { mode in
                                    model.autoDetectCaptureZones(for: job.uid, mode: mode, undoManager: undoManager)
                                },
                                onResetZones: {
                                    guard let presetUID = activePreset?.uid else { return }
                                    model.resetZones(for: presetUID, undoManager: undoManager)
                                },
                                onCaptureStyleSample: {
                                    guard let preset = activePreset,
                                          let frame = model.frameScrubber.currentFrame,
                                          model.frameScrubber.currentJobUID == job.uid
                                    else { return }
                                    let zoneKind: ZoneKind = (model.selectedOverlayRegion == .topZone && preset.hasTopZone)
                                        ? .top
                                        : .bottom
                                    model.captureStyleSample(
                                        from: frame,
                                        zoneKind: zoneKind,
                                        timestampSeconds: model.scrubTimestamp(for: job),
                                        for: preset.uid,
                                        undoManager: undoManager
                                    )
                                },
                                onRemoveStyleSample: { sampleID in
                                    guard let presetUID = activePreset?.uid else { return }
                                    model.removeStyleSample(id: sampleID, for: presetUID, undoManager: undoManager)
                                },
                                onSelectPreset: { preset in
                                    model.assignPreset(preset, to: job.uid, undoManager: undoManager)
                                },
                                onSelectAudioTrack: { index in
                                    model.selectAudioTrack(index, for: job.uid, manualPin: true, undoManager: undoManager)
                                },
                                onResetAudioTrackAuto: {
                                    let preset = presets.first(where: { $0.uid == job.presetUID || $0.name == job.presetName })
                                    let best = FFprobeParser.recommendedAudioTrackIndex(
                                        in: job.probedAudioTracks,
                                        preferredLanguage: preset?.sourceLanguage
                                    )
                                    model.selectAudioTrack(best, for: job.uid, manualPin: false, undoManager: undoManager)
                                },
                                onChooseDVDTitleTrack: {
                                    model.dvdPickerJobUID = job.uid
                                },
                                onAttachCompanionMedia: {
                                    presentAttachCompanionPanel(for: job.uid)
                                },
                                onDetachCompanionMedia: {
                                    model.detachCompanionMedia(from: job.uid, undoManager: undoManager)
                                },
                                onOpenInBitmapSubs: {
                                    model.openJobInBitmapSubs(job.uid, undoManager: undoManager)
                                },
                                onToggleSpotlightIndexing: { enabled in
                                    model.setSpotlightIndexingEnabled(enabled, for: job.uid, undoManager: undoManager)
                                }
                            )
                            .tracksHonorificsSource(of: job.uid)
                            .gridProbe("metadata", area: "page")
                        }

                        SeriesEpisodesSection(presets: presets, jobs: jobs)

                        if !model.isBatchRunning && !model.isBatchPausedRateLimited {
                            BatchQueueSectionView(
                                jobs: filteredJobs,
                                selectedJob: selectedJob
                            ) { job in
                                model.selectedJobUID = job.uid
                            }
                            .gridProbe("jobs", area: "page")
                        }
                    }
                    .padding(Space.margin)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .gridArea("page", scrolls: true)
                }
            }
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .strokeBorder(Palette.accent, lineWidth: 2)
                    .padding(Space.sm)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { items, _ in
            model.handleSmartDrop(urls: items, from: .captureQueue, undoManager: undoManager)
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .onChange(of: model.addVideoTriggerCount) { _, _ in
            presentAddVideoPanel()
        }
        .onChange(of: model.addFolderTriggerCount) { _, _ in
            presentAddFolderPanel()
        }
        .onChange(of: model.openBDMVTriggerCount) { _, _ in
            presentOpenBDMVPanel()
        }
        .sheet(
            isPresented: Binding(
                get: { model.pendingFolderImportURL != nil },
                set: { shown in
                    if !shown {
                        model.pendingFolderImportURL = nil
                        model.pendingFolderInitialScan = nil
                    }
                }
            )
        ) {
            if let folderURL = model.pendingFolderImportURL {
                BatchFolderImportSheet(
                    folderURL: folderURL,
                    initialScan: model.pendingFolderInitialScan
                )
                .environment(model)
                .sheetCanvas()
            }
        }
        .sheet(
            isPresented: Binding(
                get: { model.dvdPickerJobUID != nil },
                set: { shown in
                    if !shown {
                        model.dvdPickerJobUID = nil
                    }
                }
            )
        ) {
            if let uid = model.dvdPickerJobUID,
               let targetJob = jobs.first(where: { $0.uid == uid })
            {
                DVDTitlePickerSheet(job: targetJob)
                    .environment(model)
                    .sheetCanvas()
            }
        }
        .task(id: selectedJob?.uid) {
            guard !Task.isCancelled else { return }
            model.frameScrubber.cancelAll()
            if let job = selectedJob {
                model.refreshMediaStatus(for: job.uid)
                model.ensureFrameLoaded(for: job)
            }
        }
        .onDisappear {
            importTask?.cancel()
            importTask = nil
            companionTask?.cancel()
            companionTask = nil
            softsubTask?.cancel()
            softsubTask = nil
            model.frameScrubber.cancelAll()
        }
        .navigationTitle(SidebarItem.captureQueue.title)
        .navigationSubtitle(subtitleText)
        .toolbar {
            ToolbarItem(placement: .principal) {
                PipelinePresetToolbarMenu()
            }
            ToolbarSpacer(.flexible)
            ToolbarItemGroup {
                Button("Pre-Flight…", systemImage: "checklist.checked") {
                    guard let job = selectedJob else { return }
                    model.workspaceSheet = .preFlight(SourcePreFlightRequest(jobUID: job.uid))
                }
                .disabled(selectedJob == nil)
                .help("Inspect letterbox/pillarbox Crop Zones, embedded vs. hardsub guidance, commentary audio, Episode 1 season drift, packet integrity, and Contact Sheet")
                .accessibilityLabel("Source Pre-Flight")

                Button("Engine Shootout…", systemImage: "gauge.with.dots.needle.67percent") {
                    guard let job = selectedJob else { return }
                    model.openShootout(jobUID: job.uid, cue: nil)
                }
                .disabled(selectedJob == nil || (selectedJob?.cueCount ?? 0) == 0)
                .help("Compare 2+ OCR or STT engines side-by-side with exact WER, CER, normalized CER, and latency scorecards")
                .accessibilityLabel("Engine Shootout Benchmark")

                Button("Vocal Shootout…", systemImage: "waveform.badge.magnifyingglass") {
                    guard let job = selectedJob else { return }
                    model.openVocalShootout(jobUID: job.uid)
                }
                .disabled(selectedJob == nil)
                .help("Benchmark native Core ML SubRoformer and MLX vocal separators on a 30-second clip with instant A/B audition")
                .accessibilityLabel("30-Second Vocal Separation Shootout")

                Toggle(
                    "Season Consistency",
                    systemImage: "rectangle.stack.badge.person.crop",
                    isOn: Binding(
                        get: { model.showSeasonConsistency },
                        set: { model.showSeasonConsistency = $0 }
                    )
                )
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(jobs.isEmpty)
                .help("Show or hide cross-episode glossary, honorifics, font, and timing drift for the season (Shift-Command-L)")

                Menu("Project Bundle", systemImage: model.isExportingZGMFX ? "hourglass" : "shippingbox") {
                    Button("Export .zgmfx Project Bundle…", systemImage: "square.and.arrow.up") {
                        ZGMFXBundlePanels.presentExport(model: model)
                    }
                    .disabled(selectedJob == nil || model.isExportingZGMFX)
                    .help("Save the selected job's cues, karaoke state, show preset, glossary, OP/ED templates and theme signatures as a .zgmfx bundle")

                    Button("Import .zgmfx Project Bundle…", systemImage: "square.and.arrow.down") {
                        ZGMFXBundlePanels.presentImport(model: model)
                    }
                    .disabled(selectedJob == nil)
                    .help("Review a .zgmfx bundle against the selected job, then apply it as a Same Episode import or a Season Carryover")

                    Divider()

                    Button("Export Project Archive (.stts)…", systemImage: "archivebox.fill") {
                        model.openProjectArchiveExportSheet(for: selectedJob)
                    }
                    .disabled(selectedJob == nil)
                    .help("Package live cues, unsnapshotted edits, Show Preset, checkpoints, Theater QC notes, export history, and translator notes into a SHA-256 verified .stts")

                    Button("Restore Project Archive…", systemImage: "arrow.uturn.down.square") {
                        model.presentRestoreProjectArchivePanel()
                    }
                    .help("Verify SHA-256 digests and restore a complete .stts backup")

                    Divider()

                    Button("Open CC0 Sample Project", systemImage: "sparkles.rectangle.stack") {
                        _ = model.openBundledCC0SampleProject()
                    }
                    .help("Create a fresh offline copy of the 100% original CC0 sample project without touching existing projects")
                }
                .accessibilityLabel("Project Bundle and Archive")
                .help("Export or import .zgmfx bundles and SHA-256 verified .stts complete project backups")

                Button("Add Video…", systemImage: "plus") {
                    presentAddVideoPanel()
                }
                .help("Add video, VobSub (.idx/.sub), or VOB files to the Queue (Command-O)")

                Button("Add Folder…", systemImage: "folder.badge.plus") {
                    presentAddFolderPanel()
                }
                .help("Scan an entire folder to batch-import videos, VobSub pairs, and VIDEO_TS discs (Shift-Command-O)")

                NewSeriesButton()

                Button("Open Blu-ray Folder (BDMV)…", systemImage: "opticaldisc") {
                    presentOpenBDMVPanel()
                }
                .help("Open a decrypted Blu-ray disc root, BDMV folder, or .mpls playlist to preview or remux lossless .mkv episodes")

                Button(
                    (model.isExtracting || model.isBatchRunning) ? "Stop" : "Extract",
                    systemImage: (model.isExtracting || model.isBatchRunning) ? "stop.fill" : "play.fill"
                ) {
                    if model.isBatchRunning {
                        model.stopBatchQueue()
                    } else if model.isExtracting {
                        model.stopExtraction()
                    } else {
                        model.startExtractionForSelectedJob()
                    }
                }
                .disabled((jobs.isEmpty || selectedJob?.isOfflineSample == true) && !model.isExtracting && !model.isBatchRunning)
                .help(
                    (model.isExtracting || model.isBatchRunning)
                        ? "Stop the active extraction or batch queue (Command-Period)"
                        : (selectedJob?.isOfflineSample == true
                            ? "Offline sample episodes include seeded cues for review and cannot run extraction"
                            : "Run extraction for the selected job (Command-R)")
                )
            }
        }
    }

    private func presentAddVideoPanel() {
        let panel = NSOpenPanel()
        panel.title = "Add Video or Subtitle Files"
        panel.message = "Choose video files (.mkv, .mp4, .mov, .m4v, .ts, .m2ts, .avi), VobSub (.idx/.sub), or DVD (.vob/.ifo) files."
        panel.prompt = "Add to Queue"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [
            .movie,
            .mpeg4Movie,
            .quickTimeMovie,
            UTType(filenameExtension: "mkv") ?? .data,
            UTType(filenameExtension: "m2ts") ?? .data,
            UTType(filenameExtension: "ts") ?? .data,
            UTType(filenameExtension: "avi") ?? .data,
            UTType(filenameExtension: "sup") ?? .data,
            UTType(filenameExtension: "idx") ?? .data,
            UTType(filenameExtension: "sub") ?? .data,
            UTType(filenameExtension: "vob") ?? .data,
            UTType(filenameExtension: "ifo") ?? .data,
        ]
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            startImport(urls: panel.urls)
        }
    }

    private func presentAddFolderPanel() {
        let panel = NSOpenPanel()
        panel.title = "Batch Import Folder"
        panel.message = "Choose a folder containing episodes, VobSub (.idx/.sub) pairs, VOB+IFO files, a DVD VIDEO_TS folder, or a decrypted Blu-ray BDMV folder."
        panel.prompt = "Scan Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let folder = panel.url {
            importTask?.cancel()
            importTask = nil
            if let detected = BDMVLocationDetector.detect(folder) {
                model.openBDMVPlaylistPicker(url: detected.discRootURL, initialPlaylistID: detected.selectedPlaylistID)
                return
            }
            model.pendingFolderInitialScan = nil
            model.pendingFolderImportURL = folder
        }
    }

    private func presentOpenBDMVPanel() {
        let panel = NSOpenPanel()
        panel.title = "Open Blu-ray Folder (BDMV)"
        panel.message = "Choose a decrypted Blu-ray disc root folder, BDMV folder, or an individual .mpls playlist inside BDMV/PLAYLIST."
        panel.prompt = "Inspect Blu-ray"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            .folder,
            UTType(filenameExtension: "mpls") ?? .data,
        ]
        if panel.runModal() == .OK, let url = panel.url {
            model.openBDMVPlaylistPicker(url: url)
        }
    }

    private func presentAttachCompanionPanel(for jobUID: UUID) {
        let panel = NSOpenPanel()
        panel.title = "Attach Companion Video or Audio"
        panel.message = "Choose a matching episode video (.mkv, .mp4, .mov, .vob) or audio (.wav, .m4a, .flac, .ac3, .mp3) file for Audio STT cross-checking."
        panel.prompt = "Attach Media"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            .movie,
            .audio,
            .mpeg4Movie,
            .quickTimeMovie,
            UTType(filenameExtension: "mkv") ?? .data,
            UTType(filenameExtension: "vob") ?? .data,
            UTType(filenameExtension: "ac3") ?? .data,
            UTType(filenameExtension: "flac") ?? .data,
            UTType(filenameExtension: "m4a") ?? .data,
            UTType(filenameExtension: "wav") ?? .data,
        ]
        if panel.runModal() == .OK, let url = panel.url {
            companionTask?.cancel()
            companionTask = Task { [model, undoManager] in
                defer { if !Task.isCancelled { companionTask = nil } }
                await model.attachCompanionMedia(url: url, to: jobUID, undoManager: undoManager)
            }
        }
    }

    private func presentExtractSoftsubPanel(for job: ExtractionJob) {
        let tracks = job.textSubtitleTracks
        guard !tracks.isEmpty else { return }
        let recIdx = FFprobeParser.recommendedSubtitleTrackIndex(in: tracks, preferredLanguage: "eng")
        let track = tracks.first(where: { $0.subtitleIndex == recIdx }) ?? tracks[0]
        let ext = track.preferredTextExtension
        let stem = SubtitleExporter.baseFilenameStem(forVideoPath: job.sourcePath, fallbackTitle: job.title)

        let panel = NSSavePanel()
        panel.title = "Extract Embedded Subtitles"
        panel.message = "Saving \(track.displayLabel)"
        panel.prompt = "Extract"
        panel.nameFieldStringValue = "\(stem).\(ext)"
        if !job.sourcePath.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: job.sourcePath, isDirectory: false).deletingLastPathComponent()
        }
        panel.allowedContentTypes = [
            UTType(filenameExtension: ext) ?? .plainText,
            UTType(filenameExtension: "srt") ?? .plainText,
            UTType(filenameExtension: "ass") ?? .plainText,
        ]
        if panel.runModal() == .OK, let dest = panel.url {
            let uid = job.uid
            softsubTask?.cancel()
            softsubTask = Task { [model] in
                defer { if !Task.isCancelled { softsubTask = nil } }
                do {
                    let savedURL = try await model.extractEmbeddedSoftsub(track: track, from: uid, to: dest)
                    try Task.checkCancellation()
                    NSWorkspace.shared.activateFileViewerSelecting([savedURL])
                } catch {
                    guard !Task.isCancelled else { return }
                    model.extractionErrorMessage = error.localizedDescription
                }
            }
        }
    }

    private func startImport(urls: [URL]) {
        importTask?.cancel()
        importTask = Task { @MainActor [model, undoManager] in
            defer { if !Task.isCancelled { importTask = nil } }
            let files = urls
            guard !files.isEmpty, !Task.isCancelled else { return }
            if files.count == 1, let url = files.first {
                let isFolder = await BackgroundIO.run {
                    var isDir: ObjCBool = false
                    return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
                }
                guard !Task.isCancelled else { return }
                if isFolder {
                    model.pendingFolderInitialScan = nil
                    model.pendingFolderImportURL = url
                    model.offerSeriesSetup(for: [url], isFolder: true)
                    return
                }
            }
            let items = await AppModel.scanImportURLs(files, queued: model.existingQueuedPaths())
            guard !Task.isCancelled else { return }
            let newItems = items.filter { !$0.isAlreadyQueued }
            if !newItems.isEmpty {
                _ = await model.enqueueBatchItems(newItems, undoManager: undoManager)
            } else {
                _ = await model.importVideos(urls: files, undoManager: undoManager)
            }
            model.offerSeriesSetup(for: files)
        }
    }
}

private struct SelectedJobMetadataCard: View {
    let job: ExtractionJob
    let presets: [ShowPreset]
    let activePreset: ShowPreset?
    @Binding var overlaySelection: OverlayRegionSelection
    let scrubber: FrameScrubberController
    let onScrub: (Double, Bool) -> Void
    let onStepFrame: (Int) -> Void
    let onStepSeconds: (Double) -> Void
    let onCommitBottomZone: (NormalizedRect) -> Void
    let onCommitTopZone: (NormalizedRect) -> Void
    let onCommitExclusionMask: (UUID, NormalizedRect) -> Void
    let onToggleTopZone: () -> Void
    let onAddExclusionMask: () -> Void
    let onRemoveExclusionMask: (UUID) -> Void
    let onAutoDetectZones: (CaptureZoneScanMode) -> Void
    let onResetZones: () -> Void
    let onCaptureStyleSample: () -> Void
    let onRemoveStyleSample: (UUID) -> Void
    let onSelectPreset: (ShowPreset) -> Void
    let onSelectAudioTrack: (Int) -> Void
    let onResetAudioTrackAuto: () -> Void
    let onChooseDVDTitleTrack: () -> Void
    let onAttachCompanionMedia: () -> Void
    let onDetachCompanionMedia: () -> Void
    let onOpenInBitmapSubs: () -> Void
    let onToggleSpotlightIndexing: (Bool) -> Void

    private var tracks: [AudioTrackInfo] {
        job.probedAudioTracks
    }

    private var trackIndices: [Int] {
        tracks.map(\.audioIndex)
    }

    var body: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.md) {
                HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                    Text(job.title)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(job.sourcePath)
                    if let playlistLabel = job.mediaSourceDescriptor?.provenance?.playlistLabel,
                       !playlistLabel.isEmpty
                    {
                        StatusBadge(title: playlistLabel, symbol: "opticaldisc", tone: .neutral)
                            .fixedSize()
                            .help(job.mediaSourceDescriptor?.displayLabel ?? playlistLabel)
                    }
                    HonorificsSourceBadge(jobUID: job.uid)
                    Spacer()
                    TheaterQCLaunchButton(scope: .job(job.uid))
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                    if job.status == .completed {
                        EpisodeCheckpointsButton(scope: .job(job.uid))
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                    }
                    StatusBadge(
                        title: job.status.title,
                        symbol: job.status.symbol,
                        tone: job.status == .completed
                            ? .ready
                            : (job.status == .failed ? .error : (job.status == .pausedRateLimited ? .warning : .info))
                    )
                }

                if job.inputSourceKind.isBitmapSubtitle {
                    BitmapSubtitleSourceSection(
                        job: job,
                        onChooseDVDTitleTrack: onChooseDVDTitleTrack,
                        onAttachCompanionMedia: onAttachCompanionMedia,
                        onDetachCompanionMedia: onDetachCompanionMedia,
                        onOpenInBitmapSubs: onOpenInBitmapSubs
                    )
                } else {
                    HStack(spacing: Space.md) {
                        Label(job.videoCodec.uppercased(), systemImage: "film")
                        Text("•")
                        Text(job.videoResolution).monospacedDigit()
                        Text("•")
                        Text("\(String(format: "%.3f", job.frameRate)) fps").monospacedDigit()
                        Text("•")
                        Text("DAR \(job.displayAspectRatio)").monospacedDigit()
                        if job.durationSeconds > 0 {
                            Text("•")
                            Text(job.probedMediaInfo.formattedDuration).monospacedDigit()
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    VideoFrameScrubberSection(
                        job: job,
                        activePreset: activePreset,
                        overlaySelection: $overlaySelection,
                        scrubber: scrubber,
                        onScrub: onScrub,
                        onStepFrame: onStepFrame,
                        onStepSeconds: onStepSeconds,
                        onCommitBottomZone: onCommitBottomZone,
                        onCommitTopZone: onCommitTopZone,
                        onCommitExclusionMask: onCommitExclusionMask,
                        onToggleTopZone: onToggleTopZone,
                        onAddExclusionMask: onAddExclusionMask,
                        onRemoveExclusionMask: onRemoveExclusionMask,
                        onAutoDetectZones: onAutoDetectZones,
                        onResetZones: onResetZones
                    )
                    .id(job.uid)

                    if let activePreset {
                        Divider()

                        StyleSampleStripView(
                            preset: activePreset,
                            canCapture: true,
                            captureJobID: job.uid,
                            onCapture: onCaptureStyleSample,
                            onRemove: onRemoveStyleSample
                        )
                    }
                }

                Divider()

                Grid(alignment: .leading, horizontalSpacing: Space.md, verticalSpacing: Space.sm) {
                    GridRow {
                        Text("Show Preset")
                            .font(.callout)
                            .foregroundStyle(.secondary)

                        if presets.isEmpty {
                            Text("Default")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        } else {
                            let currentPreset = presets.first(where: { $0.uid == job.presetUID || $0.name == job.presetName }) ?? presets[0]
                            AdaptiveOptionPicker(
                                "Show Preset",
                                options: presets.map(\.uid),
                                selection: Binding(
                                    get: { currentPreset.uid },
                                    set: { uid in
                                        if let match = presets.first(where: { $0.uid == uid }) {
                                            onSelectPreset(match)
                                        }
                                    }
                                ),
                                help: "Assign a Show Preset to apply its source language, zones, masks, and glossary"
                            ) { uid in
                                if let match = presets.first(where: { $0.uid == uid }) {
                                    return "\(match.name) (\(match.sourceLanguage.uppercased()))"
                                }
                                return "Default"
                            }
                            .labelsHidden()
                        }
                    }

                    GridRow {
                        HStack(spacing: Space.xs) {
                            Text("Audio Track")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            InfoPopoverButton(
                                title: "Audio Track Selection",
                                message: "Multi Lock-on System probes every audio stream via ffprobe and auto-selects the primary track matching your Show Preset's source language (skipping commentary tracks). Choosing another track pins your override for this job."
                            )
                        }

                        HStack(spacing: Space.sm) {
                            if tracks.isEmpty {
                                Text(job.selectedAudioTrackLabel)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            } else {
                                AdaptiveOptionPicker(
                                    "Audio Track",
                                    options: trackIndices,
                                    selection: Binding(
                                        get: {
                                            trackIndices.contains(job.selectedAudioTrackIndex)
                                                ? job.selectedAudioTrackIndex
                                                : (trackIndices.first ?? 0)
                                        },
                                        set: { onSelectAudioTrack($0) }
                                    ),
                                    help: "Choose which audio track Stage 1.5 transcribes",
                                    closedLabel: { idx in
                                        tracks.first(where: { $0.audioIndex == idx })?.shortLabel ?? "Track \(idx + 1)"
                                    }
                                ) { idx in
                                    tracks.first(where: { $0.audioIndex == idx })?.displayLabel ?? "Track \(idx + 1)"
                                }
                                .labelsHidden()
                            }

                            StatusBadge(
                                title: job.isAudioTrackManuallyPinned ? "Pinned" : "Auto-matched",
                                symbol: job.isAudioTrackManuallyPinned ? "pin.fill" : "wand.and.stars",
                                tone: job.isAudioTrackManuallyPinned ? .info : .ready
                            )
                            .fixedSize()

                            if job.isAudioTrackManuallyPinned && tracks.count > 1 {
                                Button("Auto") {
                                    onResetAudioTrackAuto()
                                }
                                .buttonStyle(.link)
                                .controlSize(.small)
                                .help("Unpin manual audio track selection and auto-match the Show Preset language")
                            }
                        }
                    }
                    GridRow {
                        Text("Language Hint").font(.callout).foregroundStyle(.secondary)
                        EpisodeLanguageHintPicker(
                            tag: tracks.first { $0.audioIndex == job.selectedAudioTrackIndex }?.languageCode,
                            selection: Binding(
                                get: { job.sttLanguageOverrideRaw },
                                set: {
                                    job.sttLanguageOverrideRaw = $0
                                    try? job.modelContext?.save()
                                }
                            )
                        )
                    }
                    GridRow {
                        HStack(spacing: Space.xs) {
                            Text("Vocal Isolation")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            InfoPopoverButton(
                                title: "Vocal Isolation Before STT",
                                message: "Optional local pre-ASR vocal isolation to attenuate heavy BGM before Stage 1.5 transcription. Uses built-in Spectral Vocal Focus with zero downloads, or an already-installed local neural separator offline. Isolated WAVs stay in backup-excluded Cache storage."
                            )
                        }
                        AdaptiveOptionPicker(
                            "Vocal Isolation Before STT",
                            options: VocalIsolationMode.allCases,
                            selection: Binding(
                                get: { job.vocalIsolationModeOverride ?? .off },
                                set: { mode in
                                    job.vocalIsolationModeOverride = mode == .off ? nil : mode
                                    try? job.modelContext?.save()
                                }
                            ),
                            help: "Attenuate stereo BGM locally before Stage 1.5 STT (zero silent downloads; separated in Stage 1.5 cache key)"
                        ) { $0.title }
                        .labelsHidden()
                    }
                    GridRow {
                        HStack(spacing: Space.xs) {
                            Text("Spotlight")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            InfoPopoverButton(
                                title: "Index in Spotlight",
                                message: "Opt in per project to index this episode's title and subtitle cues in macOS Spotlight. Turning this off or deleting the project immediately removes all indexed items."
                            )
                        }
                        Toggle(
                            "Index in Spotlight",
                            isOn: Binding(
                                get: { job.isSpotlightIndexingEnabled },
                                set: { onToggleSpotlightIndexing($0) }
                            )
                        )
                        .toggleStyle(.checkbox)
                        .controlSize(.small)
                        .accessibilityLabel("Index in Spotlight")
                        .help("Opt in to index this project and its cues in macOS Spotlight; turning off or deleting the project removes its entries immediately")
                    }
                }
            }
        }
    }
}

private struct BitmapSubtitleSourceSection: View {
    let job: ExtractionJob
    let onChooseDVDTitleTrack: () -> Void
    let onAttachCompanionMedia: () -> Void
    let onDetachCompanionMedia: () -> Void
    let onOpenInBitmapSubs: () -> Void

    private var trackSummary: String {
        if !job.dvdSubtitleTrackLabel.isEmpty {
            return job.dvdSubtitleTrackLabel
        }
        return String(format: "Stream 0x%02X", job.dvdSubtitleStreamID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                StatusBadge(
                    title: job.inputSourceKind.badgeTitle,
                    symbol: job.inputSourceKind.symbol,
                    tone: .info
                )
                Text(job.videoResolution)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text("•")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                Text(trackSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Open in Bitmap Subs") {
                    onOpenInBitmapSubs()
                }
                .fixedSize()
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help("Configure bitmap tracks, preview decoded cues, and inspect spatial placement in Bitmap Subs (⌘2)")
            }

            HStack(alignment: .top, spacing: Space.sm) {
                Image(systemName: "bolt.horizontal.circle.fill")
                    .foregroundStyle(Surface.success)
                VStack(alignment: .leading, spacing: 2) { // grid: ok tight summary stack
                    Text("Direct Bitmap Subtitle Pipeline — Video Frame Scan Bypassed")
                        .font(.callout.weight(.medium))
                    Text("Built-in SPU millisecond timing and (x, y) top / bottom / typeset coordinates are decoded directly into PNGs for Apple Vision (Engine A) and optional Stage 2 Vision LLM verification.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(Space.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .strokeBorder(Surface.hairline, lineWidth: 1)
            )

            if job.inputSourceKind == .vobSubPair || job.inputSourceKind == .pgsSup {
                HStack(spacing: Space.sm) {
                    Image(systemName: job.hasAudioMedia ? "waveform.circle.fill" : "waveform.slash")
                        .foregroundStyle(job.hasAudioMedia ? Palette.accent : .secondary)
                    VStack(alignment: .leading, spacing: 2) { // grid: ok tight companion caption
                        Text(
                            job.hasAudioMedia
                                ? "Paired Companion Media: \(URL(fileURLWithPath: job.companionVideoPath).lastPathComponent)"
                                : "Standalone Bitmap Mode (No Companion Video/Audio)"
                        )
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        Text(
                            job.hasAudioMedia
                                ? "Stage 1.5 Audio STT + Stage 2.5 cross-checking enabled."
                                : "Stage 1.5 / 2.5 / 3.5 audio stages skip cleanly with zero warnings."
                        )
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(job.hasAudioMedia ? "Change Media…" : "Attach Companion Video/Audio…") {
                        onAttachCompanionMedia()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Pair a companion video or audio file with this VobSub job to enable Audio STT cross-checking")

                    if job.hasAudioMedia {
                        Button("Detach", role: .destructive) {
                            onDetachCompanionMedia()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Remove the companion video/audio pairing and run in Standalone Bitmap Mode")
                    }
                }
            }
        }
    }
}

private struct VideoFrameScrubberSection: View {
    let job: ExtractionJob
    let activePreset: ShowPreset?
    @Binding var overlaySelection: OverlayRegionSelection
    @Environment(AppModel.self) private var model
    private var timestamp: Double { model.scrubTimestamp(for: job) }
    let scrubber: FrameScrubberController
    let onScrub: (Double, Bool) -> Void
    let onStepFrame: (Int) -> Void
    let onStepSeconds: (Double) -> Void
    let onCommitBottomZone: (NormalizedRect) -> Void
    let onCommitTopZone: (NormalizedRect) -> Void
    let onCommitExclusionMask: (UUID, NormalizedRect) -> Void
    let onToggleTopZone: () -> Void
    let onAddExclusionMask: () -> Void
    let onRemoveExclusionMask: (UUID) -> Void
    let onAutoDetectZones: (CaptureZoneScanMode) -> Void
    let onResetZones: () -> Void

    @State private var isDraggingSlider = false

    private var aspectRatio: CGFloat {
        let value = job.probedMediaInfo.displayAspectRatioValue
        return CGFloat(value > 0.2 && value < 5.0 ? value : (16.0 / 9.0))
    }

    private var maxDuration: Double {
        max(0.01, job.durationSeconds)
    }

    private var currentTimecode: String {
        FFmpegFrameCommand.formatTimecode(timestamp)
    }

    private var totalTimecode: String {
        FFmpegFrameCommand.formatTimecode(job.durationSeconds)
    }

    private var currentFrameNumber: Int {
        FFmpegFrameCommand.frameIndex(atSeconds: timestamp, fps: job.frameRate)
    }

    private var bottomZone: NormalizedRect {
        activePreset?.bottomZone ?? .defaultBottomZone
    }

    private var hasTopZone: Bool {
        activePreset?.hasTopZone ?? false
    }

    private var topZone: NormalizedRect {
        activePreset?.topZone ?? .defaultTopZone
    }

    private var zoneStatus: CaptureZoneDetectionStatus? {
        model.captureZoneStatus.flatMap { $0.jobUID == job.uid ? $0 : nil }
    }

    private var exclusionMasks: [ExclusionMask] {
        activePreset?.exclusionMasks ?? []
    }

    private var selectedMaskID: UUID? {
        if case .exclusionMask(let id) = overlaySelection,
           exclusionMasks.contains(where: { $0.id == id })
        {
            return id
        }
        return nil
    }

    private var selectedRegionReadout: String {
        let codedW = max(2, job.videoWidth)
        let codedH = max(2, job.videoHeight)
        switch overlaySelection {
        case .bottomZone:
            let px = CropFilterBuilder.codedPixelRect(for: bottomZone, codedWidth: codedW, codedHeight: codedH)
            return "Bottom: \(px.summary)"
        case .topZone:
            if hasTopZone {
                let px = CropFilterBuilder.codedPixelRect(for: topZone, codedWidth: codedW, codedHeight: codedH)
                return "Top (\\an8): \(px.summary)"
            }
            let px = CropFilterBuilder.codedPixelRect(for: bottomZone, codedWidth: codedW, codedHeight: codedH)
            return "Bottom: \(px.summary)"
        case .exclusionMask(let id):
            if let mask = exclusionMasks.first(where: { $0.id == id }) {
                let px = CropFilterBuilder.codedPixelRect(for: mask.rect, codedWidth: codedW, codedHeight: codedH)
                return "\(mask.label): \(px.summary)"
            }
            let px = CropFilterBuilder.codedPixelRect(for: bottomZone, codedWidth: codedW, codedHeight: codedH)
            return "Bottom: \(px.summary)"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            ZStack {
                Surface.videoCanvas

                if let cgImage = scrubber.currentFrame, scrubber.currentJobUID == job.uid {
                    Image(decorative: cgImage, scale: 1.0)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(aspectRatio, contentMode: .fit)
                        .overlay {
                            VideoCropOverlay(
                                bottomZone: bottomZone,
                                hasTopZone: hasTopZone,
                                topZone: topZone,
                                exclusionMasks: exclusionMasks,
                                codedWidth: max(2, job.videoWidth),
                                codedHeight: max(2, job.videoHeight),
                                selection: $overlaySelection,
                                onCommitBottomZone: onCommitBottomZone,
                                onCommitTopZone: onCommitTopZone,
                                onCommitExclusionMask: onCommitExclusionMask,
                                onToggleTopZone: onToggleTopZone,
                                onAddExclusionMask: onAddExclusionMask,
                                onRemoveExclusionMask: onRemoveExclusionMask
                            )
                            .disabled(activePreset == nil)
                        }
                } else if scrubber.isDecoding {
                    VStack(spacing: Space.sm) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Decoding frame…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if let error = scrubber.errorMessage {
                    VStack(spacing: Space.sm) {
                        Image(systemName: "film")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, Space.lg)
                    }
                } else {
                    Image(systemName: "film")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: LayoutMetric.videoCanvasMaxHeight)
            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .strokeBorder(Surface.hairline, lineWidth: 1)
            )
            .focusable()
            .focusEffectDisabled()
            .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
                let isShift = press.modifiers.contains(.shift)
                if press.key == .leftArrow {
                    isShift ? onStepSeconds(-1.0) : onStepFrame(-1)
                    return .handled
                }
                if press.key == .rightArrow {
                    isShift ? onStepSeconds(1.0) : onStepFrame(1)
                    return .handled
                }
                return .ignored
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Video frame canvas at \(currentTimecode), frame \(currentFrameNumber)")
            .help("Drag Crop Zones or Exclusion Masks directly on the frame; press ← or → on the background stage to step frames")

            if let error = scrubber.errorMessage, scrubber.currentFrame != nil, scrubber.currentJobUID == job.uid {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Surface.warning)
            }

            Slider(
                value: Binding(
                    get: { min(max(0, timestamp), maxDuration) },
                    set: { newValue in
                        onScrub(newValue, isDraggingSlider)
                    }
                ),
                in: 0...maxDuration,
                onEditingChanged: { editing in
                    isDraggingSlider = editing
                    if !editing {
                        onScrub(timestamp, false)
                    }
                }
            )
            .disabled(job.durationSeconds <= 0)
            .accessibilityLabel("Timeline Position")
            .accessibilityValue(currentTimecode)
            .help("Drag to scrub through video frames")

            HStack(spacing: Space.md) {
                HStack(spacing: Space.xs) {
                    Button("-1s") { onStepSeconds(-1.0) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(timestamp <= 0)
                        .accessibilityLabel("Back 1 second")
                        .help("Back 1 second (⇧←)")

                    Button("-1f") { onStepFrame(-1) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(timestamp <= 0)
                        .accessibilityLabel("Previous frame")
                        .help("Previous frame (←)")

                    Button("+1f") { onStepFrame(1) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(job.durationSeconds > 0 && timestamp >= job.durationSeconds)
                        .accessibilityLabel("Next frame")
                        .help("Next frame (→)")

                    Button("+1s") { onStepSeconds(1.0) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(job.durationSeconds > 0 && timestamp >= job.durationSeconds)
                        .accessibilityLabel("Forward 1 second")
                        .help("Forward 1 second (⇧→)")
                }
                .padding(.horizontal, Space.sm)
                .padding(.vertical, Space.xs)
                .kitGlassPill()

                HStack(spacing: Space.sm) {
                    Text("\(currentTimecode) / \(totalTimecode)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.primary)
                    Text("•")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    Text("Frame \(currentFrameNumber)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, Space.sm)
                .padding(.vertical, Space.xs)
                .kitGlassPill()

                Spacer()

                HStack(spacing: Space.xs) {
                    if let source = scrubber.decodeSource, scrubber.currentJobUID == job.uid {
                        Label(source.title, systemImage: source.symbol)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .help("Decoder used for the active frame preview")
                    }
                    InfoPopoverButton(
                        title: "Fast Frame Scrubber",
                        message: "Extracts single frames on demand via ffmpeg fast seek (-ss before -i) using VideoToolbox hardware decode on Apple Silicon with automatic software fallback for 10-bit HEVC or AV1. Without ffmpeg, the built-in decoder shows the frame. Press ←/→ to step 1 frame or ⇧←/⇧→ to jump 1 second."
                    )
                }
            }
            .kitGlassContainer(spacing: Space.sm)

            WrappingRow(spacing: Space.sm) {
                Toggle(isOn: Binding(
                    get: { hasTopZone },
                    set: { _ in onToggleTopZone() }
                )) {
                    Label("Top Zone (\\an8)", systemImage: "crop")
                }
                .toggleStyle(.button)
                .tint(KitInk.topZone)
                .controlSize(.small)
                .disabled(activePreset == nil)
                .help("Enable or disable the optional Top Zone for \\an8 upper subtitles and signs (⌘Z to undo)")

                if zoneStatus?.isRunning == true {
                    Button("Cancel Scan", systemImage: "stop.fill") {
                        model.cancelCaptureZoneDetection()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Stop reading frames and keep the current zones")
                } else {
                    Menu {
                        Button("Default Scan (Every 1 s)") { onAutoDetectZones(.standard) }
                        Button("Light Scan (Every 10 s)") { onAutoDetectZones(.light) }
                        Button("Deep Scan (Every Frame)") { onAutoDetectZones(.deep) }
                    } label: {
                        Label("Auto-Detect Zones", systemImage: "text.viewfinder")
                    } primaryAction: {
                        onAutoDetectZones(.standard)
                    }
                    .menuStyle(.button)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(activePreset == nil || job.durationSeconds <= 0)
                    .help("Fit the zones to recurring subtitles on this Mac (⌘Z to undo). Click to check one frame every second. Use the arrow for a Light Scan of one frame every 10 s, for quick looks and network drives, or a Deep Scan of every frame.")
                }

                Button {
                    onAddExclusionMask()
                } label: {
                    Label("Add Exclusion Mask", systemImage: "nosign")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(activePreset == nil)
                .help("Add a red hatched Exclusion Mask to paint out station clocks, watermarks, or channel bugs before OCR")

                if let maskID = selectedMaskID {
                    Button(role: .destructive) {
                        onRemoveExclusionMask(maskID)
                    } label: {
                        Label("Remove Mask", systemImage: "trash")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Remove the selected Exclusion Mask (⌘Z to undo)")
                }

                Button("Reset Zones") {
                    onResetZones()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(activePreset == nil)
                .help("Restore Bottom and Top Zones to default coordinates (⌘Z to undo)")
            }

            HStack(spacing: Space.sm) {
                if let zoneStatus {
                    CaptureZoneStatusLabel(phase: zoneStatus.phase)
                }

                Spacer(minLength: 0)

                HStack(spacing: Space.xs) {
                    Text(selectedRegionReadout)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help("Exact even-pixel crop or drawbox coordinates for ffmpeg")

                    InfoPopoverButton(
                        title: "Crop Zones & Exclusion Masks",
                        message: "Bottom (green) and optional Top (\\an8, dashed blue) Include Zones tell Stage 1 where to scan for burned-in subtitles. Red diagonally hatched Exclusion Masks are painted solid black via ffmpeg drawbox before cropping so broadcast clocks, channel bugs, and corner watermarks never trigger false cues. Auto-Detect Zones samples frames on this Mac and fits the zones to subtitles that recur. It runs only when you click it. It checks one frame every second. Its menu has a Light Scan of one frame every 10 seconds for quick looks and network drives, and a Deep Scan of every frame for lines that show only for a moment. Click any region and press arrow keys (⇧ for 16 px, ⌥+arrows to resize) to adjust precisely without a pointer."
                    )
                }
            }
        }
    }
}

/// Progress and result of Auto-Detect Zones, shown beside the zone readout.
private struct CaptureZoneStatusLabel: View {
    let phase: CaptureZoneDetectionStatus.Phase

    var body: some View {
        switch phase {
        case .running(let finished, let total):
            HStack(spacing: Space.sm) {
                ProgressView()
                    .controlSize(.small)
                Text("Frame \(finished.formatted()) / \(total.formatted())")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        case .found(let message):
            result(message, symbol: "checkmark.circle.fill", color: Surface.success)
        case .notFound(let message):
            result(message, symbol: "info.circle", color: .secondary)
        case .failed(let message):
            result(message, symbol: "exclamationmark.triangle.fill", color: Surface.warning)
        }
    }

    private func result(_ message: String, symbol: String, color: Color) -> some View {
        Label(message, systemImage: symbol)
            .font(.caption)
            .foregroundStyle(color)
            .lineLimit(2)
            .help(message)
    }
}

/// Summarizes a finished job and opens the workspace that needs attention next.
private struct NextStepBanner: View {
    @Environment(AppModel.self) private var model
    @Query private var cues: [SubtitleCue]
    private let job: ExtractionJob

    init(job: ExtractionJob) {
        self.job = job
        let uid = job.uid
        _cues = Query(filter: #Predicate<SubtitleCue> { $0.jobUID == uid && !$0.isNoise })
    }

    private var counts: ExtractionNextStep.Counts {
        var counts = ExtractionNextStep.Counts(cues: cues.count)
        for cue in cues {
            if cue.isFlagged { counts.flagged += 1 }
            guard !cue.sttOriginal.isEmpty || !cue.sttEnglish.isEmpty else { continue }
            counts.sttLines += 1
            guard !cue.isVerified else { continue }
            counts.sttUnverified += 1
            if cue.isMissingLineProbe || cue.flagReasons.contains(CueFlagReason.sttMeaningDivergence.rawValue) {
                counts.sttMismatches += 1
            }
        }
        return counts
    }

    var body: some View {
        if let step = ExtractionNextStep.recommend(counts, canOpenTheaterQC: model.canOpenTheaterQC(.job(job.uid))) {
            InlineBanner(
                symbol: "checkmark.circle.fill",
                title: "Next Step",
                detail: step.summary,
                tone: .ready,
                actionTitle: step.primary.title,
                actionHelp: step.primary.help,
                secondaryActionTitle: step.secondary?.title,
                secondaryActionHelp: step.secondary?.help ?? "",
                secondaryAction: step.secondary.map { action in { open(action.destination) } }
            ) {
                open(step.primary.destination)
            }
            .gridProbe("next-step", area: "page")
        }
    }

    private func open(_ destination: ExtractionNextStep.Destination) {
        // The job may be shown only because it is first in the queue. The other pages need an explicit selection.
        model.selectedJobUID = job.uid
        switch destination {
        case .sttCompare: model.sidebar = .sttCompare
        case .flaggedReview: model.sidebar = .flaggedReview
        case .theaterQC: model.openTheaterQC(scope: .job(job.uid))
        case .export: model.exportTriggerCount += 1
        }
    }
}

private struct ExtractionProgressCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.isExtracting && !model.isBatchRunning {
            SectionCard {
                VStack(alignment: .leading, spacing: Space.sm) {
                    HStack(spacing: Space.sm) {
                        Label(
                            model.activeRunningStage?.title ?? "Extracting…",
                            systemImage: "arrow.trianglehead.2.clockwise"
                        )
                        .font(.callout.weight(.semibold))
                        StatusBadge(
                            title: model.capturePipeline.formattedETA,
                            symbol: "clock.arrow.circlepath",
                            tone: .neutral
                        )
                        Spacer()
                        Text(model.extractionProgressText)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Button("Stop", systemImage: "stop.fill") {
                            model.stopExtraction()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Stop the active extraction stage immediately (Command-Period)")
                    }
                    ProgressView(value: model.extractionProgressFraction, total: 1.0)
                        .progressViewStyle(.linear)
                }
            }
            .gridProbe("extract-progress", area: "page")
        }
    }
}
