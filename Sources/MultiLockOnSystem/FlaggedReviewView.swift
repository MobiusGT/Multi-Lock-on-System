import AppKit
import MultiLockOnSystemKit
import SwiftData
import SwiftUI

/// Filter buckets available in `Flagged Review`. Defaults to `.flaggedOnly`.
enum ReviewFilter: String, CaseIterable, Identifiable, Sendable {
    case flaggedOnly = "flagged_only"
    case missingProbes = "missing_probes"
    case typeset = "typeset"
    case translationQA = "translation_qa"
    case allCues = "all_cues"
    case noise = "noise"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .flaggedOnly: "Flagged Only"
        case .missingProbes: "Missing Probes"
        case .typeset: "Typeset"
        case .translationQA: "Translation QA"
        case .allCues: "All Cues"
        case .noise: "Noise"
        }
    }

    func matches(_ cue: SubtitleCue) -> Bool {
        switch self {
        case .flaggedOnly:
            cue.isFlagged
        case .missingProbes:
            cue.isMissingLineProbe && !cue.isNoise
        case .typeset:
            cue.isSign && !cue.isNoise
        case .translationQA:
            (!cue.qaSuggestion.isEmpty || !cue.qaNote.isEmpty || cue.flagReasons.contains(CueFlagReason.translationQA.rawValue)) && !cue.isNoise
        case .allCues:
            !cue.isNoise
        case .noise:
            cue.isNoise
        }
    }
}

/// S-024 Flagged-Only Review Queue with keyboard-first triage (`Return`, `↑`/`↓`, `⌘I`, `⌘⌫`, `Space`),
/// full-color cropped cue frames, always-editable Engine B text, `OCRDiffStrip`, Stage 3.5 AI QA cards,
/// and Show Glossary quick-add.
struct FlaggedReviewPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        FlaggedReviewWorkspace(jobID: model.selectedJobUID, container: model.container)
            .id(model.selectedJobUID)
    }
}

private struct FlaggedReviewWorkspace: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Environment(\.openWindow) private var openWindow
    @State private var lines: EpisodeLines
    @State private var index = CueReviewIndex(keepsEdits: true)
    @State private var chip: ReviewChip?
    @State private var showWaveform = false
    @State private var search = ""
    @State private var qcFixableCount = 0
    @State private var pageWidth: CGFloat = LayoutMetric.windowDefaultWidth
    @State private var speakerAssignmentRequest: EpisodeSpeakerAssignmentRequest?

    init(jobID: UUID?, container: ModelContainer) {
        _lines = State(initialValue: EpisodeLines(jobUID: jobID, container: container))
    }

    private var activeJobCues: [SubtitleCue] { lines.cues }

    @State private var fullFrameImage: CGImage? = nil
    @State private var missingFullFrame: MissingFrame?
    @State private var fullFrameCue: SubtitleCue?
    @FocusState private var isEditorFocused: Bool

    private var isNarrow: Bool { pageWidth < LayoutMetric.compactPageWidth }
    /// A line may be deleted just before the index rebuilds. Its fields can’t be read any more.
    private var filteredCues: [SubtitleCue] { index.visible.filter { $0.modelContext != nil } }
    private var rewrapJobUID: UUID? { selectedCue?.jobUID ?? model.selectedJobUID ?? activeJobCues.first?.jobUID }
    private var selectedCue: SubtitleCue? {
        guard let uid = model.selectedCueUID, let position = index.positions[uid] else { return nil }
        let cue = index.visible[position]
        return cue.modelContext == nil ? nil : cue
    }

    private func refresh(rebuild: Bool = false) {
        if rebuild { index.rebuild(activeJobCues) }
        index.refresh(filter: model.reviewFilter, search: search, chip: chip)
        let previous = model.flaggedReviewRows
        model.flaggedReviewRows = index.visible.map(\.uid)
        if let uid = model.selectedCueUID {
            guard index.positions[uid] == nil else { return }
            // A new filter can have no rows in common with the old one. Use episode order
            // while the selected cue exists and the previous row order after a deletion.
            let order = activeJobCues.contains { $0.uid == uid } ? activeJobCues.map(\.uid) : previous
            if let place = order.firstIndex(of: uid) {
                if let neighbor = order.dropFirst(place + 1).first(where: { index.positions[$0] != nil })
                    ?? order.prefix(place).last(where: { index.positions[$0] != nil }) {
                    model.selectedCueUID = neighbor
                    return
                }
            }
        }
        if model.selectedCueUID != index.visible.first?.uid { model.selectedCueUID = index.visible.first?.uid }
    }

    private func changeFilter() {
        // Finish any pending typing burst against the previous list before starting a new one.
        if let cue = selectedCue, index.isBehind(cue) { index.rebuild(activeJobCues) }
        index.resetKept()
        refresh()
    }

    private var subtitleText: String {
        if activeJobCues.isEmpty { return "No cues loaded" }
        let flaggedCount = index.buckets[.flaggedOnly, default: 0]
        let verifiedCount = index.verified
        return "\(flaggedCount) flagged • \(verifiedCount)/\(activeJobCues.count) verified"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            filterHeaderBar
                .overlay(alignment: .bottom) { Divider() }

            if !activeJobCues.isEmpty {
                CueReviewToolbar(counts: index.counts, selection: $chip, showWaveform: $showWaveform) {
                    model.isFindReplacePresented = true
                }
                if showWaveform, let cue = selectedCue {
                    CueWaveformPanel(cue: cue, neighbors: index.neighbors[cue.uid] ?? [])
                        .padding(.horizontal, Space.margin)
                        .padding(.vertical, Space.sm)
                }
                if model.showReviewContextRail {
                    FlaggedContextRail(cues: activeJobCues, selectedID: selectedCue?.uid) { targetUID in
                        if index.positions[targetUID] == nil {
                            chip = nil
                            model.reviewFilter = .allCues
                        }
                        model.selectedCueUID = targetUID
                    }
                }
            }

            if let term = model.pendingGlossaryApplyTerm,
               model.pendingGlossaryApplyCount > 0,
               model.pendingGlossaryApplyJobUID == (selectedCue?.jobUID ?? model.selectedJobUID ?? activeJobCues.first?.jobUID)
            {
                let count = model.pendingGlossaryApplyCount
                InlineBanner(
                    symbol: "book.closed.fill",
                    title: "Saved “\(term)” to Show Glossary",
                    detail: "\(count) matching \(count == 1 ? "cue" : "cues") in this episode can be normalized to “\(term)” (atomic ⌘Z undo).",
                    tone: .info,
                    actionTitle: "Apply to \(count) Matching \(count == 1 ? "Cue" : "Cues")",
                    actionHelp: "Apply canonical spelling “\(term)” across all \(count) matching cues in this episode (⌘Z to undo)",
                    secondaryActionTitle: "Dismiss",
                    secondaryActionHelp: "Keep existing cue text unchanged",
                    secondaryAction: {
                        model.dismissPendingGlossaryApply()
                    }
                ) {
                    _ = model.applyPendingGlossaryTermToEpisode(undoManager: undoManager)
                }
                .padding(.horizontal, Space.margin)
                .padding(.vertical, Space.sm)
                .overlay(alignment: .bottom) { Divider() }
            }

            if let jobUID = rewrapJobUID, let count = model.ignoredNoiseCounts[jobUID] {
                SeriesNoticeBanners(notices: [.ignoredNoise(count) {
                    model.ignoredNoiseCounts[jobUID] = nil
                } show: {
                    chip = nil
                    model.searchText = ""
                    model.reviewFilter = .noise
                }])
            }

            if let jobUID = rewrapJobUID, !index.nearDuplicates.isEmpty {
                NearDuplicateBanner(found: index.nearDuplicates, noun: "cue", isShowingLines: chip == .nearDuplicate) {
                    if chip == .nearDuplicate {
                        chip = nil
                    } else {
                        model.reviewFilter = .allCues
                        model.searchText = ""
                        chip = .nearDuplicate
                    }
                } combine: {
                    model.combineNearDuplicateCues(for: jobUID, undoManager: undoManager)
                    index.setNearDuplicates([])
                    if chip == .nearDuplicate { chip = nil }
                }
            }

            if let jobUID = rewrapJobUID,
               let mediaStatus = model.mediaStatusByJobUID[jobUID],
               !mediaStatus.isHealthy
            {
                MediaRelinkBanner(
                    status: mediaStatus,
                    target: .job(jobUID),
                    showSeasonRelinkAction: true
                )
                .padding(.horizontal, Space.margin)
                .padding(.vertical, Space.sm)
                .overlay(alignment: .bottom) { Divider() }
            }

            if activeJobCues.isEmpty {
                emptyNoCuesView
            } else if filteredCues.isEmpty {
                emptyFilterStateView
            } else {
                HStack(alignment: .top, spacing: 0) {
                    cueListPane
                        .frame(
                            minWidth: LayoutMetric.reviewListMinWidth,
                            idealWidth: isNarrow ? LayoutMetric.reviewListMinWidth : 296,
                            maxWidth: isNarrow ? LayoutMetric.reviewListMinWidth : 332
                        )
                        .overlay(alignment: .trailing) { Divider() }
                    if let cue = selectedCue {
                        FlaggedReviewDetail(
                            cue: cue, index: index, activeJobCues: activeJobCues, isNarrow: isNarrow,
                            isEditorFocused: $isEditorFocused, openFullFramePreview: openFullFramePreview
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // A zero minimum makes this frame report the width the window offers, not what its rows ask for.
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pageWidth = $0 }
        .gridArea("page")
        .findReplaceSheet(source: rewrapJobUID.map(CueRewriteSource.job)) { uid in
            if !filteredCues.contains(where: { $0.uid == uid }) {
                chip = nil
                model.reviewFilter = .allCues
            }
            model.selectedCueUID = uid
        }
        .kitMotion(.smooth, value: showWaveform)
        .background { ReviewKeyMonitor(tab: .flaggedReview, handle: triage) }
        .onChange(of: activeJobCues, initial: true) { refresh(rebuild: true) }
        .background {
            FlaggedReviewChanges(index: index, selected: selectedCue) {
                refresh(rebuild: true)
            } onSearch: { query in
                guard search != query else { return }
                search = query
                refresh()
            }
        }
        .onChange(of: chip) { changeFilter() }
        .task(id: rewrapJobUID) {
            if let uid = rewrapJobUID {
                model.refreshMediaStatus(for: uid)
            }
        }
        .navigationTitle(SidebarItem.flaggedReview.title)
        .navigationSubtitle(subtitleText)
        .toolbar {
            ToolbarItem(placement: .principal) {
                PipelinePresetToolbarMenu()
            }
            ToolbarSpacer(.flexible)
            // 18f: only as many items as fit. macOS draws its own overflow button without an arrow here, and it hid Run Cleanup
            // and Export.
            ToolbarItemGroup {
                if !isNarrow { frequentTools }
                Menu {
                    if isNarrow {
                        frequentTools
                        Divider()
                    }
                    moreTools
                } label: {
                    Label("More Tools", systemImage: "ellipsis.circle")
                }
                .disabled(activeJobCues.isEmpty)
                .help("Show the other tools for this episode, such as Coverage & SDH, Re-Extract Selection and Spreadsheet")

                if let jobUID = selectedCue?.jobUID ?? model.selectedJobUID {
                    Button {
                        model.runStage3Cleanup(for: jobUID, polishesTiming: true)
                    } label: {
                        Label("Run Cleanup", systemImage: "wand.and.stars")
                    }
                    .disabled(activeJobCues.isEmpty)
                    .help("Clean up the text, compare OCR readings and polish timing by extending short cues and closing small gaps")
                }

                Button("Export…", systemImage: "square.and.arrow.up") {
                    model.exportTriggerCount += 1
                }
                .disabled(activeJobCues.isEmpty)
                .help("Export .srt, styled .ass, and optional release notes (Command-E)")
            }
        }
        .onDisappear {
            model.flushPendingCueEdits()
            model.audioClipPlayer.stop()
            model.voiceClipAudition.stop()
        }
        .onChange(of: isEditorFocused) { _, focused in
            if !focused { model.flushPendingCueEdits() }
        }
        .onChange(of: model.reviewFilter) { changeFilter() }
        .onKeyPress(.upArrow) {
            guard !isEditorFocused else { return .ignored }
            return triage(.step(-1)) ? .handled : .ignored
        }
        .onKeyPress(.downArrow) {
            guard !isEditorFocused else { return .ignored }
            return triage(.step(1)) ? .handled : .ignored
        }
        .sheet(item: $speakerAssignmentRequest) { request in
            EpisodeSpeakerAssignmentSheet(request: request, parentUndoManager: undoManager)
                .sheetCanvas()
        }
        .onChange(of: selectedCue?.uid) { _, _ in
            if let cue = selectedCue {
                model.syncPopOutVideoPlayer(toMs: cue.startMs, activeCueText: cue.editedText)
            }
        }
        .task(id: QCFixCountKey(jobUID: rewrapJobUID, revision: model.exportRevision)) {
            // 12-18: counts fixable QC findings for the toolbar entry. Counting never changes a cue.
            guard let jobUID = rewrapJobUID else {
                qcFixableCount = 0
                return
            }
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            let inputs = activeJobCues.filter { $0.jobUID == jobUID }.map(SubtitleQCCueInput.init(record:))
            let count = await QCFixItCounter.count(inputs)
            if !Task.isCancelled { qcFixableCount = count }
        }
        .task(id: QCFixCountKey(jobUID: rewrapJobUID, revision: model.exportRevision)) {
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            let jobUID = rewrapJobUID
            guard await index.findNearDuplicates(in: activeJobCues.filter { $0.jobUID == jobUID }) else { return }
            if index.nearDuplicates.isEmpty, chip == .nearDuplicate, index.visible.isEmpty { chip = nil }
            refresh()
        }
        .sheet(item: $fullFrameCue) { cue in
            fullFrameSheetContent
                .task(id: ReviewFrameRequest(cue)) {
                    let uid = cue.uid
                    let job = cue.jobUID
                    let start = cue.startMs
                    let end = cue.endMs
                    (fullFrameImage, missingFullFrame) = (nil, nil)
                    let image = await model.loadFullFrame(for: cue)
                    let missing = image == nil ? await model.missingFrame(for: cue) : nil
                    guard !Task.isCancelled, job == cue.jobUID, start == cue.startMs, end == cue.endMs,
                          fullFrameCue?.uid == uid else { return }
                    (fullFrameImage, missingFullFrame) = (image, missing)
                }
                .sheetCanvas()
        }
    }

    // MARK: - Toolbar

    /// The tools with a toolbar button of their own while the page is wide. A narrow page has them in **More Tools**.
    @ViewBuilder
    private var frequentTools: some View {
        SmartRewrapToolbarButton(isDisabled: activeJobCues.isEmpty || rewrapJobUID == nil) {
            guard let jobUID = rewrapJobUID else { return }
            model.openRewrap(for: .job(jobUID))
        }

        Button {
            model.showReviewContextRail.toggle()
        } label: {
            Label("Context Rail", systemImage: "list.bullet.indent")
        }
        .disabled(activeJobCues.isEmpty)
        .help("Show or hide the surrounding-cue Context Rail (2 previous + active + 2 next lines)")

        if let jobUID = rewrapJobUID,
           let mediaSource = model.theaterQCMediaSource(for: .job(jobUID))
        {
            Button("Pop Out Monitor", systemImage: "display") {
                let jobTitle = model.fetchJob(uid: jobUID)?.title ?? SidebarItem.flaggedReview.title
                model.preparePopOutVideoPlayer(
                    title: jobTitle,
                    source: mediaSource,
                    initialSeekMs: selectedCue?.startMs,
                    activeCueText: selectedCue?.editedText
                )
                openWindow(id: AppWindowID.popOutMonitor)
            }
            .help("Open the Multi-Monitor Pop-Out Video Player on a second display")
        }

        if qcFixableCount > 0, let jobUID = rewrapJobUID {
            QCFixItToolbarButton(fixableCount: qcFixableCount) {
                model.openQCFixes(for: .job(jobUID))
            }
        }

        TheaterQCLaunchButton(scope: rewrapJobUID.map(TheaterQCScope.job), isDisabled: activeJobCues.isEmpty)

        EpisodeCheckpointsButton(scope: rewrapJobUID.map(CheckpointScope.job), isDisabled: activeJobCues.isEmpty)
    }

    @ViewBuilder
    private var moreTools: some View {
        if let jobUID = rewrapJobUID, model.hasDiarizedSpeakers(for: jobUID, in: index) {
            EpisodeSpeakersToolbarButton(isDisabled: activeJobCues.isEmpty) {
                model.flushPendingCueEdits()
                speakerAssignmentRequest = EpisodeSpeakerAssignmentRequest(jobUID: jobUID)
            }
        }

        if let jobUID = rewrapJobUID {
            RawSignTranslateToolbarButton(isDisabled: activeJobCues.isEmpty) {
                model.openRawSigns(for: .job(jobUID), playhead: selectedCue?.startMs)
            }

            Button("Coverage & SDH…", systemImage: "chart.bar.doc.horizontal") {
                model.openCoverage(for: .job(jobUID))
            }
            .disabled(activeJobCues.isEmpty)
            .help("Inspect synchronized 7-lane subtitle coverage, Timing Heatmap, Broadcast CC (.scc / ARIB), and on-device SoundAnalysis SDH")
            .accessibilityLabel("Coverage and SDH Inspector")

            Button("Re-Extract Selection…", systemImage: "arrow.trianglehead.2.clockwise.rotate.90") {
                let cue = selectedCue ?? filteredCues.first ?? activeJobCues.first
                model.openReextraction(jobUID: jobUID, cue: cue)
            }
            .disabled(activeJobCues.isEmpty)
            .help("Re-run targeted OCR, frame recapture, temporal median, audio slice STT, or QA on selected cues with Before → After preview and atomic ⌘Z apply")
            .accessibilityLabel("Re-Extract Selection")

            Button("Engine Shootout…", systemImage: "gauge.with.dots.needle.67percent") {
                model.openShootout(jobUID: jobUID, cue: selectedCue)
            }
            .disabled(activeJobCues.isEmpty)
            .help("Compare 2+ OCR or STT engines side-by-side with exact WER, CER, normalized CER, and latency scorecards")
            .accessibilityLabel("Engine Shootout Benchmark")

            Menu("Spreadsheet", systemImage: "tablecells") {
                Button("Export Spreadsheet (.xlsx)…", systemImage: "tablecells.badge.ellipsis") {
                    model.presentExportSpreadsheetPanel(scope: .job(jobUID), format: .xlsx)
                }
                Button("Export Spreadsheet (.csv)…", systemImage: "doc.plaintext") {
                    model.presentExportSpreadsheetPanel(scope: .job(jobUID), format: .csv)
                }
                Divider()
                Button("Import Spreadsheet (.csv / .xlsx)…", systemImage: "square.and.arrow.down") {
                    model.presentImportSpreadsheetPanel(scope: .job(jobUID))
                }
            }
            .disabled(activeJobCues.isEmpty)
            .help("Export or re-import .csv / .xlsx spreadsheets with stale-translation conflict resolution and atomic ⌘Z diff apply")
            .accessibilityLabel("Spreadsheet round-trip menu")
        }
    }

    private struct QCFixCountKey: Equatable {
        let jobUID: UUID?
        let revision: UInt64
    }

    // MARK: - Filter Header Bar

    private var filterHeaderBar: some View {
        WrappingRow(spacing: Space.xs) {
            ForEach(ReviewFilter.allCases) { filter in
                let count = index.buckets[filter, default: 0]
                let isSelected = model.reviewFilter == filter
                Button {
                    model.reviewFilter = filter
                } label: {
                    HStack(spacing: Space.xs) {
                        Text(filter.title)
                            .font(.callout.weight(isSelected ? .semibold : .regular))
                        Text("\(count)")
                            .font(.caption.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(isSelected ? Palette.accentText : .secondary)
                    }
                    .padding(.horizontal, Space.md)
                    .padding(.vertical, Space.xs)
                    .background(
                        isSelected ? Palette.accentSoft : Surface.card,
                        in: Capsule()
                    )
                    .overlay(
                        Capsule().strokeBorder(
                            isSelected ? Palette.accent : Surface.hairline,
                            lineWidth: 1
                        )
                    )
                }
                .buttonStyle(.plain)
                .kitMotion(.snappy, value: isSelected)
                .help("Show \(filter.title.lowercased()) cues (\(count))")
            }

            if !index.resolved.isEmpty {
                Button("Clear Resolved (\(index.resolved.count))") {
                    index.clearResolved()
                    refresh()
                }
                .controlSize(.small)
                .help("Hide resolved cues in these results. Their edits are kept.")
            }

            HonorificsSourceBadge(jobUID: rewrapJobUID)
                .rowTrailing()

            clearCuesButton
                .rowTrailing()
        }
        .tracksHonorificsSource(of: rewrapJobUID)
        .gridProbe("review-filter", area: "page")
        .padding(.horizontal, Space.margin)
        .padding(.vertical, Space.md)
    }

    private var clearCuesButton: some View {
        let jobUID = rewrapJobUID
        let cues = activeJobCues.filter { $0.jobUID == jobUID }
        let locked = cues.count { !$0.cueLocks.permits(structural: true) }
        let isBusy = model.isExtracting && model.extractionJobUID == jobUID
        let kept = locked == 0 ? "" : " \(locked) locked \(locked == 1 ? "cue stays" : "cues stay"). Unlock \(locked == 1 ? "it" : "them") first to clear everything."
        let help = if isBusy {
            "Wait for this episode’s extraction to finish"
        } else if !cues.isEmpty && locked == cues.count {
            "Every cue is locked. Unlock the cues you want to clear."
        } else {
            "Delete this episode’s cues (⌘Z to undo)"
        }
        return ClearContentsButton(
            "Clear Cues", isDisabled: isBusy || locked == cues.count, help: help,
            message: "This deletes \(cues.count - locked) of this episode’s \(cues.count) cues, with their edits and approvals.\(kept) The video and the episode stay in the Queue. ⌘Z brings the cues back."
        ) {
            if let jobUID { model.clearCues(for: jobUID, undoManager: undoManager) }
        }
    }

    // MARK: - Left Cue List

    private var cueListPane: some View {
        let selectedID = selectedCue?.uid
        let picked = model.lineSelection.ids
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(filteredCues, id: \.uid) { cue in
                        ReviewCueRow(
                            cue: cue,
                            isSelected: selectedID == cue.uid || picked.contains(cue.uid),
                            isNearDuplicate: index.nearDuplicateIDs.contains(cue.uid),
                            isResolved: index.resolved.contains(cue.uid),
                            onSelect: {
                                model.clickCue(cue.uid, in: filteredCues.map(\.uid))
                            }
                        )
                        .id(cue.uid)
                        .contextMenu {
                            Button("Verify") {
                                model.verifyCueAndAdvance(
                                    uid: cue.uid,
                                    visibleCueUIDs: filteredCues.map(\.uid),
                                    undoManager: undoManager
                                )
                            }
                            Button(cue.isNoise ? "Unmark Noise" : "Mark as Noise") {
                                model.toggleNoise(uid: cue.uid, undoManager: undoManager)
                            }
                            .disabled(!cue.cueLocks.permits(structural: true))
                            Divider()
                            Button("Split Cue") {
                                model.splitCue(uid: cue.uid, undoManager: undoManager)
                            }
                            let count = picked.contains(cue.uid) ? picked.count : 1
                            Button(CombineLinesCopy.title(selected: count)) {
                                model.combineLines(at: cue.uid, undoManager: undoManager)
                            }
                            .disabled(count > 1 && model.combineIssue(in: activeJobCues) != nil)
                            MarkSongButtons { model.markSelectionAsSong($0, at: cue.uid, undoManager: undoManager) }
                            Divider()
                            Button("Delete", role: .destructive) {
                                model.deleteCue(uid: cue.uid, undoManager: undoManager)
                            }
                        }
                    }
                }
                .padding(Space.md)
            }
            .onChange(of: selectedID) { _, id in
                if let id { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }
}

/// A typing burst invalidates the index once. Wait here for a pause without making the page
/// observe every character. Selection changes, verification and noise bypass the wait.
private struct FlaggedReviewChanges: View {
    @Environment(AppModel.self) private var model
    let index: CueReviewIndex
    let selected: SubtitleCue?
    let refresh: () -> Void
    let onSearch: (String) -> Void

    var body: some View {
        Color.clear.task(id: model.searchText) {
            let query = model.searchText
            if !query.isEmpty {
                do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
            }
            onSearch(query)
        }
        .task(id: index.revision) {
            guard index.revision > 0 else { return }
            if let cue = selected, cue.modelContext != nil, model.pendingCueEdit?.uid == cue.uid, index.isBehind(cue) {
                var text = cue.editedText
                let uid = cue.uid
                while model.pendingCueEdit?.uid == uid {
                    do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
                    guard cue.modelContext != nil, cue.editedText != text else { break }
                    text = cue.editedText
                }
            }
            refresh()
        }
    }
}

private struct FlaggedContextRail: View {
    let cues: [SubtitleCue]
    let selectedID: UUID?
    let select: (UUID) -> Void

    var body: some View {
        let center = cues.firstIndex { $0.uid == selectedID }
        let start = max(0, (center ?? 0) - 2)
        let end = min(cues.count, (center ?? 2) + 3)
        let items = cues[start..<end].map {
            ReviewContextRailCue(
                id: $0.uid, index: $0.index, startMs: $0.startMs, endMs: $0.endMs,
                text: $0.editedText, speakerLabel: $0.sttSpeakerLabel,
                locks: $0.cueLocks, isSelected: $0.uid == selectedID
            )
        }
        ReviewContextRailView(items: items, onSelect: select)
            .padding(.horizontal, Space.margin)
            .padding(.vertical, Space.sm)
    }
}

private struct FlaggedReviewDetail: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let cue: SubtitleCue
    let index: CueReviewIndex
    let activeJobCues: [SubtitleCue]
    let isNarrow: Bool
    let isEditorFocused: FocusState<Bool>.Binding
    let openFullFramePreview: (SubtitleCue) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.lg) {
                // Header: Cue index, timestamps, confidence, Verify & Next primary CTA
                AdaptiveRow(wraps: isNarrow) {
                    Text("#\(String(format: "%03d", cue.index))")
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                    Text(cue.formattedTimeRange)
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)

                    ReviewBookmarkButton(marked: cue.isBookmarked) {
                        model.toggleCueBookmark(uid: cue.uid, undoManager: undoManager)
                    }
                    CueLockControls(
                        locks: cue.cueLocks,
                        onToggleTextLock: { model.toggleCueTextLock(uid: cue.uid, undoManager: undoManager) },
                        onToggleTimingLock: { model.toggleCueTimingLock(uid: cue.uid, undoManager: undoManager) }
                    )
                    TranslatorNoteCueButton(
                        projectID: cue.jobUID,
                        cueID: cue.uid,
                        startMs: cue.startMs,
                        endMs: cue.endMs,
                        cueIndex: cue.index,
                        customUndoManager: undoManager
                    )
                    if let reason = cue.reviewSignReason { ReviewSignTag(reason: reason) }

                    if cue.zoneRaw == "top" {
                        StatusBadge(title: "Top", symbol: "arrow.up.to.line", tone: .info)
                            .accessibilityLabel(LineMark.top.help)
                            .help(LineMark.top.help)
                    }
                    if cue.wasEscalated {
                        let modelLabel = (cue.escalatedByModel?.isEmpty == false)
                            ? cue.escalatedByModel!
                            : "fallback model"
                        StatusBadge(title: "Escalated", symbol: "arrow.up.forward.circle.fill", tone: .info)
                            .help("Re-verified by \(modelLabel) via Stage 2 low-confidence escalation")
                    }
                    if cue.isVerified {
                        StatusBadge(title: "Verified", symbol: "checkmark.circle.fill", tone: .ready)
                    }

                    if !isNarrow { Spacer(minLength: Space.sm) }

                    Button {
                        model.toggleAudioClip(for: cue)
                    } label: {
                        let playing = model.audioClipPlayer.playingCueUID == cue.uid && model.audioClipPlayer.isPlaying
                        Label(
                            playing ? "Stop Clip" : "Play Audio",
                            systemImage: playing ? "stop.fill" : "play.fill"
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Play audio clip for this cue's timestamp range")

                    Button {
                        model.verifyCueAndAdvance(
                            uid: cue.uid,
                            visibleCueUIDs: model.flaggedReviewRows,
                            undoManager: undoManager
                        )
                    } label: {
                        Label("Verify & Next", systemImage: "checkmark.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .keyboardShortcut(.return, modifiers: [.command])
                    .help("Accept this subtitle and advance to the next flagged cue (⌘Return)")
                }

                // Reason badges + Quick Add to Show Glossary for Unknown Terms
                let isNearDuplicate = index.nearDuplicateIDs.contains(cue.uid)
                if !cue.flagReasons.isEmpty || isNearDuplicate {
                    let unknownTerms = model.unknownTermsForCue(cue)
                    VStack(alignment: .leading, spacing: Space.sm) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: Space.xs) {
                                ForEach(cue.shownFlagReasons, id: \.self) { rawReason in
                                    let parsed = CueFlagReason(reason: rawReason)
                                    StatusBadge(
                                        title: rawReason,
                                        symbol: parsed?.symbol ?? "exclamationmark.triangle.fill",
                                        tone: badgeTone(for: parsed)
                                    )
                                }
                                if isNearDuplicate {
                                    StatusBadge(title: "Near-Duplicate", symbol: "square.on.square", tone: .info)
                                        .help("Nearly the same text as the cue before or after it. Combine them, or approve the text to keep both")
                                }
                            }
                        }

                        if !unknownTerms.isEmpty {
                            HStack(spacing: Space.sm) {
                                Text("Unknown:")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                ForEach(unknownTerms.prefix(4), id: \.self) { term in
                                    Button {
                                        model.addTermToActiveJobGlossary(
                                            term,
                                            for: cue.jobUID,
                                            undoManager: undoManager
                                        )
                                    } label: {
                                        Label("Add “\(term)” to Show Glossary", systemImage: "plus.circle")
                                            .font(.caption.weight(.medium))
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                    .help("Save “\(term)” to the active Show Preset glossary so future episodes recognize it")
                                }
                            }
                        }
                    }
                }

                // 1. Full-Color Cropped Cue Frame (Click for Full Frame)
                SectionCard {
                    VStack(alignment: .leading, spacing: Space.sm) {
                        HStack {
                            Label("Cropped Subtitle Frame", systemImage: "photo")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                openFullFramePreview(cue)
                            } label: {
                                Label("Full Frame", systemImage: "arrow.up.left.and.arrow.down.right")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                            .help("Inspect the full video frame at this cue's timestamp")
                        }

                        ZStack {
                            Surface.videoCanvas
                            CachedCropImage(request: model.cropRequest(for: cue), fallbackCue: cue) {
                                Text("Preview unavailable").font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, maxHeight: 112)
                        }
                        .frame(maxWidth: .infinity, minHeight: 72, maxHeight: 120)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                .strokeBorder(Surface.hairline, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            openFullFramePreview(cue)
                        }
                        .help("Click to inspect the full frame at \(SubtitleCue.formatMs(cue.startMs))")
                    }
                }

                // 2. Always-Editable Final Text Field + Live CPS + Quick Toggles
                let review = KitCueReviewControls(reviewing: cue, model: model, undoManager: undoManager)
                SectionCard {
                    VStack(alignment: .leading, spacing: Space.md) {
                        HStack(alignment: .firstTextBaseline) {
                            Label("Final Subtitle Text", systemImage: "text.cursor")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            let cps = computeCPS(text: cue.editedText, startMs: cue.startMs, endMs: cue.endMs)
                            Text("\(cue.editedText.count) chars • \(String(format: "%.1f", cps)) CPS")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(cue.reviewSignReason == nil && cps > 22 ? Surface.warning : .secondary)

                            RenderedWidthOverflowPill(report: model.renderedWidthReport(for: cue))

                            let isDrawing = model.isCueVectorDrawing(cue)
                            Button {
                                model.openDialoguePolisher(forCueUID: cue.uid)
                            } label: {
                                Label("Polish Line", systemImage: "sparkles")
                                    .font(.caption.weight(.medium))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(isDrawing)
                            .help(
                                isDrawing
                                    ? "Disabled for \\p[1-9] vector drawing cues"
                                    : "Open the Single-Line AI Dialogue Polisher with surrounding context and Show Glossary (⇧⌘P)"
                            )
                        }

                        TextField(
                            "Subtitle text",
                            text: Binding(
                                get: { cue.editedText },
                                set: { newValue in
                                    model.updateText(
                                        of: cue, newText: newValue, logReleaseNoteIfTracked: false,
                                        rationale: "Manual translation edit", undoManager: undoManager
                                    )
                                }
                            ),
                            axis: .vertical
                        )
                        .textFieldStyle(.roundedBorder)
                        .font(cue.isItalic ? .body.italic() : .body)
                        .lineLimit(2...5)
                        .focused(isEditorFocused)
                        .onSubmit { model.flushPendingCueEdits() }
                        .help("Edit final subtitle text directly (supports multi-line text and ⌘Z undo)")

                        if cue.isDualSpeaker {
                            TextField(
                                "Secondary speaker line (optional)",
                                text: Binding(
                                    get: { cue.secondaryText },
                                    set: { newValue in
                                        model.updateCueSecondaryText(uid: cue.uid, newText: newValue, undoManager: undoManager)
                                    }
                                )
                            )
                            .textFieldStyle(.roundedBorder)
                            .font(.callout)
                            .onSubmit { model.flushPendingCueEdits() }
                            .onDisappear { model.flushPendingCueEdits() }
                            .help("Second simultaneous speaker line exported to Secondary ASS style")
                        }

                        review

                        // Quick Cue Formatting Toggles. Both rows wrap at any width, so no label is cut off.
                        AdaptiveRow(wraps: true) {
                            quickToggleButton(
                                title: "Italic",
                                symbol: "italic",
                                isActive: cue.isItalic,
                                help: "Toggle italic formatting (⌘I)"
                            ) {
                                model.selectedCueUID = cue.uid
                                model.toggleSelectedCueItalic(undoManager: undoManager)
                            }

                            quickToggleButton(
                                title: "Top",
                                symbol: "arrow.up.to.line",
                                isActive: cue.zoneRaw == "top",
                                help: "\(LineMark.top.help) (⇧⌘T)"
                            ) {
                                model.selectedCueUID = cue.uid
                                model.toggleSelectedCueTopZone(undoManager: undoManager)
                            }

                            quickToggleButton(
                                title: "Sign",
                                symbol: cue.isTaggedSign ? "signpost.right.fill" : "signpost.right",
                                isActive: cue.isTaggedSign,
                                tone: .sign,
                                help: !cue.cueLocks.canMutateText ? "Unlock the text to change the sign tag"
                                    : cue.isTaggedSign ? "Remove Sign Tag" : "Mark as Sign — onscreen text / typesetting"
                            ) {
                                model.setCueSign(!cue.isTaggedSign, uid: cue.uid, undoManager: undoManager)
                            }
                            .disabled(!cue.cueLocks.canMutateText)

                            quickToggleButton(
                                title: "Dual Speaker",
                                symbol: "person.2",
                                isActive: cue.isDualSpeaker,
                                help: "Toggle simultaneous dual-speaker separation (⇧⌘D)"
                            ) {
                                model.selectedCueUID = cue.uid
                                model.toggleSelectedCueDualSpeaker(undoManager: undoManager)
                            }

                            quickToggleButton(
                                title: "Typeset",
                                symbol: "textformat.alt",
                                isActive: cue.isTypeset,
                                help: "Mark as styled sign / title card for ASS Typeset export"
                            ) {
                                model.toggleCueTypeset(uid: cue.uid, undoManager: undoManager)
                            }
                        }

                        // Cue Actions
                        AdaptiveRow(wraps: true) {
                            Button {
                                model.openSplit(cue)
                            } label: {
                                Label("Split Cue…", systemImage: "scissors")
                                    .font(.caption)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help("Preview an ASS-tag & scene-cut-aware split of this cue (⌘Z undoable)")

                            CombineLinesButton(
                                selectedCount: model.lineSelection.ids.count,
                                issue: model.combineIssue(in: activeJobCues)
                            ) {
                                model.combineLines(at: cue.uid, undoManager: undoManager)
                            }
                            .buttonStyle(.bordered)

                            Menu {
                                MarkSongButtons { model.markSelectionAsSong($0, at: cue.uid, undoManager: undoManager) }
                            } label: {
                                Label("OP / ED", systemImage: "music.note")
                                    .font(.caption)
                            }
                            .menuStyle(.button)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .fixedSize()
                            .help("Save this line, or every selected line, as the season’s OP or ED")

                            Button {
                                model.toggleNoise(uid: cue.uid, undoManager: undoManager)
                            } label: {
                                Label(cue.isNoise ? "Restore" : "Noise", systemImage: "eye.slash")
                                    .font(.caption)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(!cue.cueLocks.permits(structural: true))
                            .help(model.noiseHelp(for: cue))

                            Button(role: .destructive) {
                                model.deleteCue(uid: cue.uid, undoManager: undoManager)
                            } label: {
                                Label("Delete", systemImage: "trash")
                                    .font(.caption)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .keyboardShortcut(.delete, modifiers: [.command])
                            .help("Delete cue (⌘⌫, undoable with ⌘Z)")
                        }
                    }
                }
                .kitConfidenceOutline(review.confidence)

                if let memoryHit = model.seasonMemoryLookup(for: cue, in: activeJobCues) {
                    SeasonMemorySuggestionCard(
                        lookup: memoryHit.result,
                        currentText: cue.editedText,
                        onApply: { text in
                            model.applySeasonTranslationMemorySuggestion(
                                text,
                                toCueUID: cue.uid,
                                undoManager: undoManager
                            )
                        },
                        onDismiss: { match in
                            model.dismissTranslationMemorySuggestion(
                                sourceText: memoryHit.query.sourceText,
                                translatedText: match.entry.translatedText,
                                for: memoryHit.presetUID,
                                undoManager: undoManager
                            )
                        }
                    )
                }

                if !cue.engineBText.isEmpty || cue.flagReasons.contains(CueFlagReason.ocrMismatch.rawValue) {
                    FlaggedOCRPicker(cue: cue, index: index)
                }

                // 4. Optional Stage 3.5 AI QA Suggestion Card (Advisory Only — explicit Accept Revision)
                if !cue.qaSuggestion.isEmpty || !cue.qaNote.isEmpty {
                    let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    VStack(alignment: .leading, spacing: Space.sm) {
                        HStack(alignment: .center, spacing: Space.sm) {
                            StatusBadge(
                                title: "AI Translation QA",
                                symbol: "sparkles",
                                tone: .info
                            )
                            Text("Advisory only — never auto-applied")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if !cue.qaSuggestion.isEmpty {
                                Button("Accept Revision") {
                                    _ = model.acceptQASuggestion(for: cue.uid, in: cue.jobUID, undoManager: undoManager)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .help("Apply this AI-suggested revision and record it in _release_notes.md")
                            }
                        }

                        if !cue.qaSuggestion.isEmpty {
                            Text(cue.qaSuggestion)
                                .font(.body.weight(.medium))
                                .foregroundStyle(.primary)
                        }

                        let reasonText = cue.qaFlagReason.isEmpty ? cue.qaNote : cue.qaFlagReason
                        if !reasonText.isEmpty {
                            Text(reasonText)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }

                        if !cue.sttOriginal.isEmpty {
                            Text("Audio STT: \(cue.sttOriginal)" + (cue.sttEnglish.isEmpty ? "" : " — “\(cue.sttEnglish)”"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(Space.lg)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Surface.infoFill, in: shape)
                    .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
                }
            }
            .gridProbe("review-detail", area: "page", edge: nil)
            .padding(Space.margin)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    // MARK: - Helpers

    private func quickToggleButton(
        title: String,
        symbol: String,
        isActive: Bool,
        tone: StatusTone? = nil,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.caption.weight(isActive ? .semibold : .regular))
                .foregroundStyle(isActive ? tone?.foreground ?? Palette.accentText : .primary)
                .padding(.horizontal, Space.sm)
                .padding(.vertical, Space.xs)
                .background(isActive ? tone?.fill ?? Palette.accentSoft : Surface.card, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .strokeBorder(isActive ? tone?.foreground ?? Palette.accent : Surface.hairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .help(help)
    }

    private func badgeTone(for reason: CueFlagReason?) -> StatusTone {
        switch reason {
        case .sourceHardsubOrNoise, .clippedText: .error
        case .missedLineProbe, .translationQA, .typeset: .info
        default: .warning
        }
    }

    private func computeCPS(text: String, startMs: Int, endMs: Int) -> Double {
        let sec = max(0.25, Double(max(1, endMs - startMs)) / 1000.0)
        let visibleChars = text.replacingOccurrences(of: "\n", with: "").count
        return Double(visibleChars) / sec
    }
}

extension FlaggedReviewWorkspace {
    // MARK: - Empty States & Full-Frame Sheet

    private var emptyNoCuesView: some View {
        ContentUnavailableView {
            Label("No Cues to Review", systemImage: SidebarItem.flaggedReview.symbol)
        } description: {
            Text("Extract a video in Capture & Queue to review flagged subtitles here.")
        } actions: {
            Button("Go to Capture & Queue") {
                model.sidebar = .captureQueue
            }
            .buttonStyle(.borderedProminent)
            .help("Switch to Capture & Queue to add media and run extraction (⌘1)")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(Space.margin)
        .gridProbe("empty", area: "page")
    }

    private var emptyFilterStateView: some View {
        ContentUnavailableView {
            Label(
                chip == nil && search.isEmpty && model.reviewFilter == .flaggedOnly ? "All Flagged Cues Verified" : "No Matching Cues",
                systemImage: chip == nil && search.isEmpty && model.reviewFilter == .flaggedOnly ? "checkmark.seal" : "line.3.horizontal.decrease.circle"
            )
        } description: {
            Text(
                chip == nil && search.isEmpty && model.reviewFilter == .flaggedOnly
                    ? "Every flagged cue has been reviewed. Switch to All Cues or export your subtitles."
                    : "No cues match the current filter or search query."
            )
        } actions: {
            HStack(spacing: Space.sm) {
                if model.reviewFilter != .allCues {
                    Button("Show All Cues") {
                        model.reviewFilter = .allCues
                    }
                    .buttonStyle(.bordered)
                    .help("Switch filter to display every non-noise cue in this episode")
                }
                Button("Export…") {
                    model.exportTriggerCount += 1
                }
                .buttonStyle(.borderedProminent)
                .help("Export .srt, styled .ass, and optional release notes (⌘E)")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(Space.margin)
        .gridProbe("verified", area: "page")
    }

    private var fullFrameSheetContent: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack {
                if let cue = fullFrameCue {
                    Text("Cue #\(String(format: "%03d", cue.index)) — \(cue.formattedTimeRange)")
                        .font(.headline)
                        .monospacedDigit()
                }
                Spacer()
                Button("Done") {
                    fullFrameCue = nil
                }
                .keyboardShortcut(.escape, modifiers: [])
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help("Close full-frame preview sheet (Escape)")
            }

            ZStack {
                Surface.videoCanvas
                if let fullFrameImage {
                    Image(decorative: fullFrameImage, scale: 1.0)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                } else if let missingFullFrame {
                    MissingFramePanel(frame: missingFullFrame)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(missingFullFrame.summary)
                } else {
                    ProgressView("Loading full frame…")
                }
            }
            .frame(minWidth: 640, minHeight: 360)
            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        }
        .padding(Space.lg)
    }

    private func triage(_ key: ReviewKey) -> Bool {
        guard let cue = selectedCue else { return false }
        switch key {
        case .step(let delta): model.selectedCueUID = index.step(from: cue.uid, by: delta)
        case .play:
            let window = SubtitleTimingAuditEngine.previewWindow(rangeMs: cue.startMs...max(cue.startMs, cue.endMs))
            model.toggleAudioClip(for: cue, window: window.startMs...window.endMs)
        case .text:
            if !cue.userApprovedText { model.toggleCueTextApproval(uid: cue.uid, undoManager: undoManager) }
        case .timing:
            if !cue.userApprovedTiming { model.toggleCueTimingApproval(uid: cue.uid, undoManager: undoManager) }
        case .bookmark: model.toggleCueBookmark(uid: cue.uid, undoManager: undoManager)
        case .edit: isEditorFocused = true
        case .verify: return false
        default: return false
        }
        return true
    }

    private func openFullFramePreview(for cue: SubtitleCue) {
        (fullFrameImage, missingFullFrame) = (nil, nil)
        fullFrameCue = cue
    }
}

private struct FlaggedOCRPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let cue: SubtitleCue
    let index: CueReviewIndex

    var body: some View {
        let engines = model.engines.configuration
        // Bitmap capture always uses Vision. Older cues have no per-run model ID except for escalation.
        let bitmap = model.fetchJob(uid: cue.jobUID)?.inputSourceKind.isBitmapSubtitle == true
        let first = bitmap ? Stage1Engine.appleVision : engines.stage1Engine
        let second = [cue.escalatedByModel, engines.stage2Model].compactMap { $0 }
            .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? engines.stage2Engine.title
        OCRDiffStrip(
            engineAText: cue.engineAText, engineBText: cue.engineBText,
            first: EngineDisplayName(first.title), second: EngineDisplayName(second),
            canChoose: cue.cueLocks.canMutateText
        ) { text in
            if model.adoptOCRText(text, for: cue.uid, undoManager: undoManager) {
                index.keep(cue.uid)
            }
        }
    }
}

private struct ReviewCueRow: View {
    @Environment(\.appearsActive) private var appearsActive
    let cue: SubtitleCue
    let isSelected: Bool
    let isNearDuplicate: Bool
    let isResolved: Bool
    let onSelect: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        let stroke: Color = isSelected ? (appearsActive ? Palette.accent : Surface.hairline) : Surface.hairline.opacity(0.6)
        let reasons = cue.shownFlagReasons

        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.xs) {
                    Text("#\(String(format: "%03d", cue.index))")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Text(SubtitleCue.formatMs(cue.startMs))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Spacer()
                    if isNearDuplicate { NearDuplicateMark() }
                    if cue.isBookmarked { Image(systemName: "bookmark.fill").foregroundStyle(Palette.accentText) }
                    if isResolved {
                        Image(systemName: "checkmark.circle").foregroundStyle(Surface.quietText)
                    } else if cue.isVerified {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(Surface.success)
                    } else if let firstReason = reasons.first {
                        let parsed = CueFlagReason(reason: firstReason)
                        Image(systemName: parsed?.symbol ?? "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(Surface.warning)
                    }
                }

                Text(cue.editedText.isEmpty ? "(empty)" : cue.editedText)
                    .font(.callout)
                    .foregroundStyle(cue.isNoise ? .secondary : .primary)
                    .lineLimit(2)

                if isResolved {
                    Text("Resolved")
                        .font(.caption)
                        .foregroundStyle(Surface.quietText)
                } else if let primaryReason = reasons.first {
                    Text(reasons.count > 1 ? "\(primaryReason) +\(reasons.count - 1)" : primaryReason)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if isSelected { shape.fill(appearsActive ? Palette.accentSoft : Surface.card) }
            }
            .overlay(shape.strokeBorder(stroke, lineWidth: isSelected ? 1.5 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
