import AppKit
import MultiLockOnSystemKit
import SwiftData
import SwiftUI

/// Display mode toggle for `STT Compare` workspace.
enum STTCompareLayoutMode: String, CaseIterable, Identifiable, Sendable {
    case cards = "cards"
    case splitTable = "split_table"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cards: "4-Layer Cards"
        case .splitTable: "Compact Split Table"
        }
    }

    var symbol: String {
        switch self {
        case .cards: "rectangle.stack"
        case .splitTable: "tablecells"
        }
    }
}

/// S-025 Dedicated 4-Layer STT Compare & Inline Edit Workspace:
/// - Toggleable 4-Layer Aligned Cards or Compact Split Table
/// - Individual toolbar pills for Original STT, Romanized STT, and English STT layers
/// - Multi-track search (`⌘F`) across OCR + all 3 STT tracks simultaneously
struct STTComparePage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        STTCompareWorkspace(jobID: model.selectedJobUID)
            .id(model.selectedJobUID)
    }
}

/// 17b: starts the episode's audio comparison over. Subtitles, edits, locks and exports stay as they are.
private struct ClearSTTResultsButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let jobUID: UUID?
    let cues: [SubtitleCue]
    @State private var hasCache = false
    @State private var isConfirming = false

    var body: some View {
        let isBusy = jobUID != nil && model.extractionJobUID == jobUID
        Button("Clear STT Results", systemImage: "trash") { isConfirming = true }
            .controlSize(.small)
            .fixedSize()
            .disabled(jobUID == nil || isBusy || !(hasCache || cues.contains(where: \.hasSTTResults)))
            .help(
                isBusy
                    ? "Wait for this episode’s extraction to finish"
                    : "Clear this episode’s transcripts, mismatches and cached audio transcription. Subtitles stay."
            )
            .task(id: CacheKey(jobUID: jobUID, revision: model.cacheRevision)) {
                guard let jobUID else {
                    hasCache = false
                    return
                }
                let cache = model.stageCache
                let found = await BackgroundIO.run { cache.hasSTTResults(for: jobUID) }
                if !Task.isCancelled { hasCache = found }
            }
            .alert("Clear STT Results?", isPresented: $isConfirming) {
                Button("Clear STT Results", role: .destructive) {
                    if let jobUID { model.clearSTTResults(for: jobUID, undoManager: undoManager) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This removes the transcripts and mismatch flags for this episode, and its cached audio transcription. Subtitle text, timing, edits and locks stay. The next audio run transcribes the episode again.")
            }
    }

    private struct CacheKey: Equatable {
        let jobUID: UUID?
        let revision: Int
    }
}

private struct STTCompareWorkspace: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Environment(\.openWindow) private var openWindow
    @Query private var activeJobCues: [SubtitleCue]
    @State private var index = CueReviewIndex()
    @State private var chip: ReviewChip?
    @State private var showWaveform = false
    @State private var search = ""
    @State private var qcFixableCount = 0
    @State private var speakerAssignmentRequest: EpisodeSpeakerAssignmentRequest?

    init(jobID: UUID?) {
        if let jobID {
            _activeJobCues = Query(filter: #Predicate<SubtitleCue> { $0.jobUID == jobID }, sort: \.index)
        } else {
            _activeJobCues = Query(sort: \SubtitleCue.index)
        }
    }

    @FocusState private var focusedCueUID: UUID?
    @State private var inspectingCue: SubtitleCue? = nil
    @State private var inspectedFrame: CGImage? = nil

    private var alignedCues: [SubtitleCue] { index.visible }
    private var selectedCue: SubtitleCue? { index.selected(model.selectedCueUID) }
    private var rewrapJobUID: UUID? { model.selectedJobUID ?? activeJobCues.first?.jobUID }

    private func refresh(rebuild: Bool = false) {
        if rebuild { index.rebuild(activeJobCues) }
        index.refresh(filter: nil, search: search, chip: chip)
        if model.selectedCueUID != selectedCue?.uid { model.selectedCueUID = selectedCue?.uid }
    }

    private var layerVisibility: STTLayerVisibility {
        STTLayerVisibility(
            showOriginal: model.showSTTOriginal,
            showRomanized: model.showSTTRomanized,
            showEnglish: model.showSTTEnglish
        )
    }

    private var subtitleText: String {
        if alignedCues.isEmpty { return "No transcript loaded" }
        let verified = index.verified
        return "\(alignedCues.count) aligned cues • \(verified) verified"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            controlsHeaderBar
                .overlay(alignment: .bottom) { Divider() }

            if !activeJobCues.isEmpty {
                // Probed on the grid: 20 pt below the controls and 16 pt above the first card or table row.
                CueReviewToolbar(counts: index.counts, selection: $chip, showWaveform: $showWaveform, probe: "stt-review")
                    .padding(.top, Space.xs)
                if showWaveform, let cue = selectedCue {
                    CueWaveformPanel(cue: cue, neighbors: index.neighbors[cue.uid] ?? [])
                        .padding(.horizontal, Space.margin)
                        .padding(.vertical, Space.sm)
                }
                if model.showReviewContextRail {
                    let railItems = ReviewContextRailCue.neighborhood(
                        around: selectedCue?.uid,
                        in: activeJobCues.map {
                            ReviewContextRailCue(
                                id: $0.uid, index: $0.index, startMs: $0.startMs, endMs: $0.endMs,
                                text: $0.editedText, speakerLabel: $0.sttSpeakerLabel,
                                locks: $0.cueLocks, isSelected: $0.uid == selectedCue?.uid
                            )
                        }
                    )
                    if !railItems.isEmpty {
                        ReviewContextRailView(items: railItems) { targetUID in
                            model.selectedCueUID = targetUID
                        }
                        .padding(.horizontal, Space.margin)
                        .padding(.vertical, Space.sm)
                    }
                }
            }

            if model.showFindReplaceBar {
                FindReplaceBarView(source: rewrapJobUID.map(CueRewriteSource.job)) { uid in
                    model.selectedCueUID = uid
                }
                .overlay(alignment: .bottom) { Divider() }
            }

            if let jobUID = rewrapJobUID, !index.nearDuplicates.isEmpty {
                NearDuplicateBanner(found: index.nearDuplicates, noun: "cue", isShowingLines: chip == .nearDuplicate) {
                    if chip == .nearDuplicate {
                        chip = nil
                    } else {
                        model.searchText = ""
                        chip = .nearDuplicate
                    }
                } combine: {
                    model.combineNearDuplicateCues(for: jobUID, undoManager: undoManager)
                    index.setNearDuplicates([])
                    if chip == .nearDuplicate { chip = nil }
                }
            }

            if let cue = selectedCue,
               let memoryHit = model.seasonMemoryLookup(for: cue, in: activeJobCues)
            {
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
                .padding(.horizontal, Space.margin)
                .padding(.vertical, Space.sm)
                .overlay(alignment: .bottom) { Divider() }
            }

            if alignedCues.isEmpty {
                emptyStateView
            } else if model.sttCompareLayout == .cards {
                cardsScrollView
            } else {
                ScrollViewReader { proxy in
                    compactSplitTableView
                        .onChange(of: model.selectedCueUID) { _, id in
                            if let id { proxy.scrollTo(id, anchor: .center) }
                        }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .gridArea("page")
        .kitMotion(.smooth, value: model.showFindReplaceBar)
        .kitMotion(.smooth, value: showWaveform)
        .background { ReviewKeyMonitor(tab: .sttCompare, handle: triage) }
        .onChange(of: activeJobCues, initial: true) { refresh(rebuild: true) }
        .onChange(of: index.revision) { refresh(rebuild: true) }
        .onChange(of: chip) { refresh() }
        .task(id: model.searchText) {
            let query = model.searchText
            if !query.isEmpty {
                do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
            }
            guard search != query else { return }
            search = query
            refresh()
        }
        .navigationTitle(SidebarItem.sttCompare.title)
        .navigationSubtitle(subtitleText)
        .toolbar {
            ToolbarItem(placement: .principal) {
                PipelinePresetToolbarMenu()
            }
            ToolbarSpacer(.flexible)
            ToolbarItemGroup {
                Button {
                    model.showFindReplaceBar.toggle()
                } label: {
                    Label("Find & Replace", systemImage: "text.magnifyingglass")
                }
                .disabled(alignedCues.isEmpty)
                .help("Toggle the ASS-tag-safe Find & Replace bar with Before → After preview (⌥⌘F)")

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
                        let jobTitle = model.fetchJob(uid: jobUID)?.title ?? SidebarItem.sttCompare.title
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

                if let jobUID = rewrapJobUID, model.hasDiarizedSpeakers(for: jobUID) {
                    EpisodeSpeakersToolbarButton(isDisabled: activeJobCues.isEmpty) {
                        model.flushPendingCueEdits()
                        speakerAssignmentRequest = EpisodeSpeakerAssignmentRequest(jobUID: jobUID)
                    }
                }

                if let jobUID = rewrapJobUID {
                    Button("Re-Extract Selection…", systemImage: "arrow.trianglehead.2.clockwise.rotate.90") {
                        let cue = selectedCue ?? alignedCues.first ?? activeJobCues.first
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
                }

                TheaterQCLaunchButton(scope: rewrapJobUID.map(TheaterQCScope.job), isDisabled: activeJobCues.isEmpty)

                EpisodeCheckpointsButton(scope: rewrapJobUID.map(CheckpointScope.job), isDisabled: activeJobCues.isEmpty)

                Button("Export…", systemImage: "square.and.arrow.up") {
                    model.exportTriggerCount += 1
                }
                .disabled(alignedCues.isEmpty)
                .help("Export .srt, styled .ass, and optional release notes (Command-E)")
            }
        }
        .onDisappear {
            model.flushPendingCueEdits()
            model.audioClipPlayer.stop()
            model.voiceClipAudition.stop()
        }
        .onChange(of: focusedCueUID) { _, newValue in
            if let newValue { model.selectedCueUID = newValue }
            else { model.flushPendingCueEdits() }
        }
        .sheet(item: $speakerAssignmentRequest) { request in
            EpisodeSpeakerAssignmentSheet(request: request)
        }
        .onChange(of: selectedCue?.uid) { _, _ in
            if let cue = selectedCue {
                model.syncPopOutVideoPlayer(toMs: cue.startMs, activeCueText: cue.editedText)
            }
        }
        .task(id: QCFixCountKey(jobUID: rewrapJobUID, revision: model.exportRevision)) {
            // Counts fixable QC findings off the main actor for the toolbar entry. Counting never changes a cue.
            guard let jobUID = rewrapJobUID else {
                qcFixableCount = 0
                return
            }
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            let inputs = activeJobCues.filter { $0.jobUID == jobUID }.map {
                SubtitleQCCueInput(id: $0.uid, exportable: ExportableSubtitleCue(record: $0))
            }
            let count = await QCFixItCounter.count(inputs)
            if !Task.isCancelled { qcFixableCount = count }
        }
        .task(id: QCFixCountKey(jobUID: rewrapJobUID, revision: model.exportRevision)) {
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            let jobUID = rewrapJobUID
            guard await index.findNearDuplicates(in: activeJobCues.filter { $0.jobUID == jobUID }) else { return }
            if index.nearDuplicates.isEmpty, chip == .nearDuplicate { chip = nil }
            refresh()
        }
        .sheet(item: $inspectingCue) { cue in
            fullFrameInspectionSheet(for: cue)
                .task(id: ReviewFrameRequest(cue)) {
                    let uid = cue.uid
                    let job = cue.jobUID
                    let start = cue.startMs
                    let end = cue.endMs
                    inspectedFrame = nil
                    guard let image = await model.loadFullFrame(for: cue), !Task.isCancelled,
                          job == cue.jobUID, start == cue.startMs, end == cue.endMs,
                          inspectingCue?.uid == uid else { return }
                    inspectedFrame = image
                }
        }
    }

    private struct QCFixCountKey: Equatable {
        let jobUID: UUID?
        let revision: UInt64
    }

    // MARK: - Top Controls Header (Layout Switch + STT Layer Toggle Pills)

    private var controlsHeaderBar: some View {
        WrappingRow(spacing: Space.sm) {
            AdaptiveOptionPicker(
                "Layout", options: STTCompareLayoutMode.allCases,
                selection: Bindable(model).sttCompareLayout,
                help: "Switch between 4-Layer Cards and Compact Split Table"
            ) { $0.title }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            HStack(spacing: Space.xs) {
                layerPill("Original STT", symbol: "waveform", isOn: Bindable(model).showSTTOriginal, help: "Show or hide original-language Audio STT row")
                layerPill("Romanized", symbol: "character.phonetic", isOn: Bindable(model).showSTTRomanized, help: "Show or hide phonetic Romaji / Pinyin / RR row")
                layerPill("English STT", symbol: "sparkles", isOn: Bindable(model).showSTTEnglish, help: "Show or hide English translation of Audio STT row")
            }

            ClearSTTResultsButton(jobUID: rewrapJobUID, cues: activeJobCues)
                .rowTrailing()
        }
        .gridProbe("stt-controls", area: "page")
        .padding(.horizontal, Space.margin)
        .padding(.vertical, Space.md)
    }

    private func layerPill(_ title: String, symbol: String, isOn: Binding<Bool>, help: String) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            Label(title, systemImage: symbol)
                .font(.caption.weight(isOn.wrappedValue ? .semibold : .regular))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(isOn.wrappedValue ? Palette.accentText : .secondary)
                .padding(.horizontal, Space.md)
                .padding(.vertical, Space.xs)
                .background(isOn.wrappedValue ? Palette.accentSoft : Surface.card, in: Capsule())
                .overlay(Capsule().strokeBorder(isOn.wrappedValue ? Palette.accent : Surface.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .kitMotion(.snappy, value: isOn.wrappedValue)
        .help(help)
    }

    // MARK: - 4-Layer Card List View

    private var cardsScrollView: some View {
        let picked = model.lineSelection.ids
        let combineIssue = model.combineIssue(in: activeJobCues)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Space.md) {
                    ForEach(alignedCues, id: \.uid) { cue in
                        STTCompareCard(
                            index: cue.index,
                            startMs: cue.startMs,
                            endMs: cue.endMs,
                            cropImage: nil,
                            sourceCue: cue,
                            onBookmark: { model.toggleCueBookmark(uid: cue.uid, undoManager: undoManager) },
                            editedText: Binding(
                                get: { cue.editedText },
                                set: { newValue in
                                    model.updateCueText(
                                        uid: cue.uid,
                                        newText: newValue,
                                        logReleaseNoteIfTracked: true,
                                        rationale: "Inline STT Compare edit",
                                        undoManager: undoManager
                                    )
                                }
                            ),
                            isItalic: cue.isItalic,
                            isTopZone: cue.zoneRaw == "top",
                            isDualSpeaker: cue.isDualSpeaker,
                            isTypeset: cue.isTypeset,
                            isVerified: cue.isVerified,
                            flagReasons: cue.flagReasons,
                            sttOriginal: cue.sttOriginal,
                            sttRomanized: cue.sttRomanized,
                            sttEnglish: cue.sttEnglish,
                            qaSuggestion: cue.qaSuggestion,
                            speakerLabel: cue.sttSpeakerLabel,
                            reconciliationTooltip: cue.sttReconciliationTooltip,
                            reviewControls: reviewControls(for: cue),
                            layers: layerVisibility,
                            isNearDuplicate: index.nearDuplicateIDs.contains(cue.uid),
                            isSelected: (focusedCueUID ?? model.selectedCueUID) == cue.uid || picked.contains(cue.uid),
                            isPlayingAudio: model.audioClipPlayer.playingCueUID == cue.uid && model.audioClipPlayer.isPlaying,
                            isEditorFocused: $focusedCueUID,
                            focusID: cue.uid,
                            onSelect: {
                                model.clickCue(cue.uid, in: alignedCues.map(\.uid))
                            },
                            onInspectFrame: {
                                openFrameSheet(for: cue)
                            },
                            onToggleAudio: {
                                model.selectedCueUID = cue.uid
                                model.toggleAudioClip(for: cue)
                            },
                            onNudgeStart: { delta in
                                model.nudgeCueTiming(uid: cue.uid, deltaStartMs: delta, deltaEndMs: 0, undoManager: undoManager)
                            },
                            onNudgeEnd: { delta in
                                model.nudgeCueTiming(uid: cue.uid, deltaStartMs: 0, deltaEndMs: delta, undoManager: undoManager)
                            },
                            onVerify: {
                                verifyAndJumpNext(cue: cue)
                            },
                            onToggleItalic: {
                                model.selectedCueUID = cue.uid
                                model.toggleSelectedCueItalic(undoManager: undoManager)
                            },
                            onToggleTopZone: {
                                model.selectedCueUID = cue.uid
                                model.toggleSelectedCueTopZone(undoManager: undoManager)
                            },
                            onToggleDualSpeaker: {
                                model.selectedCueUID = cue.uid
                                model.toggleSelectedCueDualSpeaker(undoManager: undoManager)
                            },
                            onToggleTypeset: {
                                model.toggleCueTypeset(uid: cue.uid, undoManager: undoManager)
                            },
                            onSplit: {
                                model.openSplit(cue)
                            },
                            combineCount: picked.contains(cue.uid) ? picked.count : 1,
                            combineIssue: picked.contains(cue.uid) ? combineIssue : nil,
                            onCombine: {
                                model.combineLines(at: cue.uid, undoManager: undoManager)
                            },
                            onDelete: {
                                model.deleteCue(uid: cue.uid, undoManager: undoManager)
                            },
                            onCopySTTToEditor: { sttText in
                                model.updateCueText(
                                    uid: cue.uid,
                                    newText: sttText,
                                    logReleaseNoteIfTracked: true,
                                    rationale: "Copied aligned English STT translation into editor",
                                    undoManager: undoManager
                                )
                            },
                            onInsertSTTBelow: { sttText in
                                let combined = cue.editedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    ? sttText
                                    : "\(cue.editedText)\n\(sttText)"
                                model.updateCueText(
                                    uid: cue.uid,
                                    newText: combined,
                                    logReleaseNoteIfTracked: true,
                                    rationale: "Inserted aligned English STT line below OCR text",
                                    undoManager: undoManager
                                )
                            },
                            isPolishDisabled: model.isCueVectorDrawing(cue),
                            onPolishLine: {
                                model.openDialoguePolisher(forCueUID: cue.uid)
                            },
                            locks: cue.cueLocks,
                            renderedWidthReport: model.renderedWidthReport(for: cue),
                            onToggleTextLock: {
                                model.toggleCueTextLock(uid: cue.uid, undoManager: undoManager)
                            },
                            onToggleTimingLock: {
                                model.toggleCueTimingLock(uid: cue.uid, undoManager: undoManager)
                            }
                        )
                        .contextMenu {
                            MarkSongButtons { model.markSelectionAsSong($0, at: cue.uid, undoManager: undoManager) }
                        }
                        .id(cue.uid)
                    }
                }
                .gridProbe("stt-cards", area: "page")
                .padding(.horizontal, Space.margin)
                .padding(.top, Space.md)
                .padding(.bottom, Space.margin)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .onChange(of: model.selectedCueUID) { _, target in
                if let target {
                    proxy.scrollTo(target, anchor: .center)
                }
            }
        }
    }

    private func reviewControls(for cue: SubtitleCue) -> KitCueReviewControls {
        KitCueReviewControls(reviewing: cue, model: model, undoManager: undoManager)
    }

    // MARK: - Compact Split-Table View

    private var compactSplitTableView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xs) {
                // Column Headers
                HStack(spacing: Space.md) {
                    Text("Cue / Time")
                        .frame(width: 148, alignment: .leading)
                    Text("Editable OCR Subtitle")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("Aligned Audio STT Layers")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, Space.md)
                .padding(.vertical, Space.xs)

                Divider()

                LazyVStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(alignedCues, id: \.uid) { cue in
                        compactSplitRow(for: cue).id(cue.uid)
                    }
                }
            }
            .gridProbe("stt-table", area: "page")
            .padding(.horizontal, Space.margin)
            .padding(.top, Space.md)
            .padding(.bottom, Space.margin)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private func compactSplitRow(for cue: SubtitleCue) -> some View {
        let isSelected = (focusedCueUID ?? model.selectedCueUID) == cue.uid || model.lineSelection.ids.contains(cue.uid)
        let hasDivergence = cue.flagReasons.contains(CueFlagReason.sttMeaningDivergence.rawValue)
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)

        return HStack(alignment: .top, spacing: Space.md) {
            // Column 1: Index, Time, Audio Play, Verify
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.xs) {
                    Text("#\(String(format: "%03d", cue.index))")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                    ReviewBookmarkButton(marked: cue.isBookmarked) {
                        model.toggleCueBookmark(uid: cue.uid, undoManager: undoManager)
                    }
                    if index.nearDuplicateIDs.contains(cue.uid) { NearDuplicateMark() }
                    if cue.isVerified {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(Surface.success)
                    }
                    if !cue.sttSpeakerLabel.isEmpty {
                        StatusBadge(title: cue.sttSpeakerLabel, symbol: "person.wave.2", tone: .info)
                            .help(cue.sttReconciliationTooltip.isEmpty ? "Speaker \(cue.sttSpeakerLabel)" : cue.sttReconciliationTooltip)
                    }
                }
                Text(SubtitleCue.formatMs(cue.startMs))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                HStack(spacing: Space.xs) {
                    let playing = model.audioClipPlayer.playingCueUID == cue.uid && model.audioClipPlayer.isPlaying
                    Button {
                        model.selectedCueUID = cue.uid
                        model.toggleAudioClip(for: cue)
                    } label: {
                        Image(systemName: playing ? "stop.fill" : "play.fill")
                            .font(.caption2)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .accessibilityLabel(playing ? "Stop audio clip for cue #\(cue.index)" : "Play audio clip for cue #\(cue.index)")
                    .help("Play audio clip (⌥Space)")

                    Button {
                        verifyAndJumpNext(cue: cue)
                    } label: {
                        Image(systemName: "checkmark")
                            .font(.caption2)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .accessibilityLabel("Verify cue #\(cue.index) and advance")
                    .help("Verify & advance (⌘Return)")

                    let isDrawing = model.isCueVectorDrawing(cue)
                    Button {
                        model.openDialoguePolisher(forCueUID: cue.uid)
                    } label: {
                        Image(systemName: "sparkles")
                            .font(.caption2)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(isDrawing)
                    .accessibilityLabel("Polish cue #\(cue.index)")
                    .help(
                        isDrawing
                            ? "Disabled for \\p[1-9] vector drawing cues"
                            : "Open Single-Line AI Dialogue Polisher (⇧⌘P)"
                    )
                }
            }
            .frame(width: 148, alignment: .leading)

            // Column 2: Inline Editable OCR
            VStack(alignment: .leading, spacing: Space.xs) {
                let review = reviewControls(for: cue)
                TextField(
                    "Subtitle text",
                    text: Binding(
                        get: { cue.editedText },
                        set: { newValue in
                            model.updateCueText(
                                uid: cue.uid,
                                newText: newValue,
                                logReleaseNoteIfTracked: true,
                                rationale: "Inline STT table edit",
                                undoManager: undoManager
                            )
                        }
                    ),
                    axis: .vertical
                )
                .textFieldStyle(.roundedBorder)
                .font(cue.isItalic ? .callout.italic() : .callout)
                .lineLimit(1...3)
                .focused($focusedCueUID, equals: cue.uid)
                .kitConfidenceOutline(review.confidence, radius: Radius.xs)
                .help("Edit the OCR subtitle text for this cue.")

                review
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Column 3: Synchronized STT tracks + Copy button
            VStack(alignment: .leading, spacing: 2) {
                if layerVisibility.showOriginal && !cue.sttOriginal.isEmpty {
                    Text(cue.sttOriginal)
                        .font(.caption)
                        .foregroundStyle(.primary)
                }
                if layerVisibility.showRomanized && !cue.sttRomanized.isEmpty {
                    Text(cue.sttRomanized)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if layerVisibility.showEnglish && !cue.sttEnglish.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                        Text(cue.sttEnglish)
                            .font(.caption)
                            .foregroundStyle(hasDivergence ? Surface.warning : Palette.accentText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Copy") {
                            model.updateCueText(
                                uid: cue.uid,
                                newText: cue.sttEnglish,
                                logReleaseNoteIfTracked: true,
                                rationale: "Copied English STT from Split Table",
                                undoManager: undoManager
                            )
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .help("Copy English STT translation into OCR editor")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .background(isSelected ? Palette.accentSoft : Surface.card, in: shape)
        .overlay(shape.strokeBorder(isSelected ? Palette.accent : Surface.hairline, lineWidth: isSelected ? 1.5 : 1))
        .contentShape(shape)
        .onTapGesture {
            model.clickCue(cue.uid, in: alignedCues.map(\.uid))
        }
    }

    // MARK: - Empty State & Full-Frame Sheet

    private var emptyStateView: some View {
        ContentUnavailableView {
            Label("No Transcript Loaded", systemImage: SidebarItem.sttCompare.symbol)
        } description: {
            Text("Enable an Audio STT engine and extract a job to compare spoken transcripts beside OCR cues.")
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

    private func fullFrameInspectionSheet(for cue: SubtitleCue) -> some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack {
                Text("Cue #\(String(format: "%03d", cue.index)) — \(cue.formattedTimeRange)")
                    .font(.headline)
                    .monospacedDigit()
                Spacer()
                Button("Done") {
                    inspectingCue = nil
                }
                .keyboardShortcut(.escape, modifiers: [])
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help("Close full-frame inspection sheet (Escape)")
            }
            ZStack {
                Surface.videoCanvas
                if let inspectedFrame {
                    Image(decorative: inspectedFrame, scale: 1.0)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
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
        case .edit: focusedCueUID = cue.uid
        case .verify: verifyAndJumpNext(cue: cue)
        default: return false
        }
        return true
    }

    private func verifyAndJumpNext(cue: SubtitleCue) {
        let ids = alignedCues.map(\.uid)
        model.verifyCueAndAdvance(uid: cue.uid, visibleCueUIDs: ids, undoManager: undoManager)
        if let nextUID = model.selectedCueUID {
            focusedCueUID = nextUID
        }
    }

    private func openFrameSheet(for cue: SubtitleCue) {
        inspectedFrame = nil
        inspectingCue = cue
    }
}
