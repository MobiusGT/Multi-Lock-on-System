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
            .id(Workspace(jobUID: model.selectedJobUID, session: model.sttCompareSession))
    }

    /// Another episode, or **Clear All**, starts over with a fresh page: no filter, picture or open sheet stays behind.
    private struct Workspace: Hashable {
        let jobUID: UUID?
        let session: Int
    }
}

/// 18b: empties the workspace for a new project, or clears only what the audio stages found (17b).
private struct ClearAllButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let jobUID: UUID?
    /// The lines of that episode.
    let cues: [SubtitleCue]
    @State private var hasCache = false

    var body: some View {
        let isBusy = jobUID != nil && model.extractionJobUID == jobUID
        let hasSTT = hasCache || cues.contains(where: \.hasSTTResults)
        ClearContentsButton(
            title: "Clear All", isDisabled: jobUID == nil || (cues.isEmpty && !hasSTT),
            help: "Empty STT Compare for a new project, or clear only the audio transcription",
            message: message(lines: cues.count, isBusy: isBusy)
        ) {
            if let jobUID, !isBusy {
                Button("Clear Entire Workspace (New Project)", role: .destructive) {
                    model.clearSTTCompareWorkspace(for: jobUID, undoManager: undoManager)
                }
                if hasSTT, !cues.isEmpty {
                    Button("Clear STT Audio Results Only", role: .destructive) {
                        model.clearSTTResults(for: jobUID, undoManager: undoManager)
                    }
                }
            }
        }
        .task(id: CacheKey(jobUID: jobUID, revision: model.cacheRevision)) {
            guard let jobUID else {
                hasCache = false
                return
            }
            let cache = model.stageCache
            let found = await BackgroundIO.run { cache.hasSTTResults(for: jobUID) }
            if !Task.isCancelled { hasCache = found }
        }
    }

    private func message(lines: Int, isBusy: Bool) -> String {
        guard !isBusy else { return "This episode is being extracted. Wait for that to finish, or stop it, and then clear it." }
        let title = jobUID.flatMap { model.fetchJob(uid: $0) }?.title ?? "this episode"
        return """
        New Project removes \(lines == 1 ? "the line" : "all \(lines) lines") of “\(title)” here and in Flagged Review, locked ones too, with transcripts, sign tags and dismissed warnings. The episode stays in Capture & Queue.

        STT Audio Results Only removes transcripts and mismatch flags. Every line stays as it is.

        ⌘Z brings the lines back, but not the cached audio transcription.
        """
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
    @Query private var presets: [ShowPreset]
    @State private var index = CueReviewIndex(followsListOrder: true)
    @State private var hygiene = CueHygieneIndex()
    @State private var spelling = SpellcheckIndex()
    @State private var reorder = RowReorder()
    @State private var track = HonorificTrack.enm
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

    /// Lines that come or go, and any change inside one, call for a new hygiene check.
    private struct HygieneKey: Equatable {
        let cues: [SubtitleCue]
        let revision: Int
    }

    /// What decides which words are correct. A new term clears its underlines in every row at once.
    private struct PresetTerms: Equatable {
        let glossaries: [String]
        let characters: [String?]
        let languages: [String]

        init(_ presets: [ShowPreset]) {
            glossaries = presets.map(\.glossaryEntriesJSON)
            characters = presets.map(\.characterSheetJSON)
            languages = presets.map(\.sourceLanguage)
        }
    }

    /// The line that is being typed in.
    @State private var focusedCueUID: UUID?
    /// How many locked lines the last tag on the selection left out.
    @State private var tagNote: String?
    @State private var showsFrame = false
    /// The line whose picture opened the sheet.
    @State private var frameCueUID: UUID?
    @State private var windowSize = CGSize.zero

    private var alignedCues: [SubtitleCue] { index.visible }
    private var selectedCue: SubtitleCue? { index.selected(model.selectedCueUID) }
    /// The episode that the buttons and counts of this page are about. Without a selected one, the list shows every episode, and
    /// this is the one of the selected line.
    private var rewrapJobUID: UUID? { model.selectedJobUID ?? index.selectedEpisode(model.selectedCueUID) }
    private var episodeCues: [SubtitleCue] { rewrapJobUID.flatMap { index.cuesByEpisode[$0] } ?? [] }

    private func refresh(rebuild: Bool = false) {
        if rebuild { index.rebuild(activeJobCues) }
        index.refresh(filter: nil, search: search, chip: chip)
        model.sttCompareRows = index.visible.map(\.uid)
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
                let picked = model.lineSelection.ids
                CueReviewToolbar(
                    counts: index.counts, selection: $chip, showWaveform: $showWaveform, probe: "stt-review",
                    legend: ReviewKey.sttCompareLegend
                ) {
                    model.isFindReplacePresented = true
                }
                .opacity(picked.isEmpty ? 1 : 0)
                .allowsHitTesting(picked.isEmpty)
                .accessibilityHidden(!picked.isEmpty)
                // Over the filters, so the rows never move under the pointer while lines are picked.
                .overlay { if !picked.isEmpty { selectionBar(picked) } }
                .padding(.top, Space.xs)
                if showWaveform, let cue = selectedCue {
                    CueWaveformPanel(cue: cue, neighbors: index.neighbors[cue.uid] ?? [])
                        .padding(.horizontal, Space.margin)
                        .padding(.vertical, Space.sm)
                }
                if model.showReviewContextRail {
                    let railItems = ReviewContextRailCue.neighborhood(
                        around: selectedCue?.uid,
                        in: episodeCues.map {
                            ReviewContextRailCue(
                                id: $0.uid, index: $0.index, startMs: $0.startMs, endMs: $0.endMs,
                                text: $0.editedText, speakerLabel: $0.sttSpeakerLabel,
                                locks: $0.cueLocks, isSelected: $0.uid == selectedCue?.uid
                            )
                        }
                    )
                    if !railItems.isEmpty {
                        ReviewContextRailView(items: railItems) { targetUID in
                            model.goToCue(targetUID)
                        }
                        .padding(.horizontal, Space.margin)
                        .padding(.vertical, Space.sm)
                    }
                }
            }

            if let jobUID = rewrapJobUID {
                SeriesNoticeBanners(jobUID: jobUID, cues: activeJobCues)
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
            } else if model.sttCompareMode == .gallery {
                gallery
            } else {
                RevealingList(positions: index.positions) {
                    if model.sttCompareLayout == .cards { cardsScrollView } else { compactSplitTableView }
                }
                .liftsRows(of: reorder, radius: model.sttCompareLayout == .cards ? Radius.md : Radius.sm)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .gridArea("page")
        .findReplaceSheet(source: rewrapJobUID.map(CueRewriteSource.job)) { uid in
            chip = nil
            model.goToCue(uid)
        }
        .kitMotion(.smooth, value: showWaveform)
        .background { ReviewKeyMonitor(tab: .sttCompare, handle: triage) }
        .onChange(of: activeJobCues, initial: true) { refresh(rebuild: true) }
        .onChange(of: index.revision) { reorder.whileLanding { refresh(rebuild: true) } }
        .onChange(of: PresetTerms(presets), initial: true) { spelling.readPresets(of: Set(index.cuesByEpisode.keys), model: model) }
        .onChange(of: model.lineSelection) { tagNote = nil }
        .onChange(of: chip) { refresh() }
        .onChange(of: model.sttCompareMode) {
            focusedCueUID = nil
            // The list comes back at the line that the gallery showed last.
            if model.sttCompareMode == .list { model.goToCue(model.selectedCueUID) }
        }
        .task(id: HygieneKey(cues: activeJobCues, revision: index.revision)) {
            // While someone types, a new warning waits for a pause. Anything else shows at once.
            if focusedCueUID != nil {
                do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            }
            await hygiene.refresh(activeJobCues)
            await spelling.refresh(activeJobCues, model: model)
        }
        .onGeometryChange(for: CGSize.self) { proxy in
            let frame = proxy.frame(in: .global)
            return CGSize(width: frame.maxX, height: frame.maxY)
        } action: { windowSize = $0 }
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

                if let jobUID = rewrapJobUID, model.hasSeasonThemes(for: jobUID) {
                    Button("Apply Season OP/ED…", systemImage: "music.note.list") {
                        model.flushPendingCueEdits()
                        model.seasonThemeSheet = SeasonThemeSheetRequest(jobUID: jobUID)
                    }
                    .disabled(activeJobCues.isEmpty)
                    .help("Replace what OCR read of the opening or ending with the clean lines of another episode")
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
            let inputs = activeJobCues.filter { $0.jobUID == jobUID }.map(SubtitleQCCueInput.init(record:))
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
        .sheet(isPresented: $showsFrame) {
            // The list follows only when the sheet went to another line.
            if model.selectedCueUID != frameCueUID { model.goToCue(model.selectedCueUID) }
        } content: {
            CueFrameSheet(index: index, hygiene: hygiene, spelling: spelling, layers: layerVisibility, window: windowSize, track: $track)
        }
    }

    private struct QCFixCountKey: Equatable {
        let jobUID: UUID?
        let revision: UInt64
    }

    // MARK: - Header (View, Layout, STT Layers, Hygiene and Clear All)

    private var controlsHeaderBar: some View {
        let isList = model.sttCompareMode == .list
        return WrappingRow(spacing: Space.sm) {
            AdaptiveOptionPicker(
                "View", options: STTCompareMode.allCases, selection: Bindable(model).sttCompareMode,
                help: "List shows every line. Gallery shows one large frame with its line"
            ) { $0.title }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            if isList {
                AdaptiveOptionPicker(
                    "Layout", options: STTCompareLayoutMode.allCases,
                    selection: Bindable(model).sttCompareLayout,
                    help: "Switch between 4-Layer Cards and Compact Split Table"
                ) { $0.title }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }

            HStack(spacing: Space.xs) {
                layerPill("Original STT", symbol: "waveform", isOn: Bindable(model).showSTTOriginal, help: "Show or hide original-language Audio STT row")
                layerPill("Romanized", symbol: "character.phonetic", isOn: Bindable(model).showSTTRomanized, help: "Show or hide phonetic Romaji / Pinyin / RR row")
                layerPill("English STT", symbol: "sparkles", isOn: Bindable(model).showSTTEnglish, help: "Show or hide English translation of Audio STT row")
            }

            if let jobUID = rewrapJobUID, episodeCues.contains(where: { $0.listOrder > 0 }) {
                Button("Sort by Time", systemImage: "arrow.up.arrow.down") {
                    model.sortCuesByTime(for: jobUID, undoManager: undoManager)
                }
                .controlSize(.small)
                .fixedSize()
                .help("Some lines were moved by hand. Put every line back in the order of the times (undo with ⌘Z)")
            }

            if let jobUID = rewrapJobUID, !activeJobCues.isEmpty {
                HygieneFixControls(report: hygiene.report(for: jobUID)) {
                    model.autoFixHygiene(in: .job(jobUID), undoManager: undoManager)
                } restore: {
                    model.restoreDismissedHygiene(for: jobUID, undoManager: undoManager)
                }
                .rowTrailing()
            }

            ClearAllButton(jobUID: rewrapJobUID, cues: episodeCues)
                .gridProbe("stt-clear-all", area: "", edge: "=stt-clear-all")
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
        let combineIssue = model.combineIssue(in: episodeCues)
        return ScrollView {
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
                        handle: handle(for: cue),
                        sign: SignTag(cue, model: model, undoManager: undoManager),
                        song: cue.song,
                        tags: LineTagButtons(cue, model: model, undoManager: undoManager),
                        hygiene: HygieneCallout(hygiene.findings(for: cue), of: cue, model: model, undoManager: undoManager),
                        layers: layerVisibility,
                        isNearDuplicate: index.nearDuplicateIDs.contains(cue.uid),
                        isSelected: (focusedCueUID ?? model.selectedCueUID) == cue.uid || picked.contains(cue.uid),
                        isPlayingAudio: model.audioClipPlayer.playingCueUID == cue.uid && model.audioClipPlayer.isPlaying,
                        focus: $focusedCueUID,
                        spelling: spelling,
                        onSelect: { click(cue.uid, $0) },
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
                        combineNext: nextLine(after: cue),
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
                    .reorderRow(cue.uid, in: reorder)
                    .contextMenu { rowMenu(for: cue) }
                    .id(cue.uid)
                }
            }
            .gridProbe("stt-cards", area: "page")
            .padding(.horizontal, Space.margin)
            .padding(.top, Space.md)
            .padding(.bottom, Space.margin)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    // MARK: - Actions of a Row

    /// A click selects one line, ⇧ every line up to it, and ⌘ adds or removes it. Picking lines ends the typing.
    private func click(_ uid: UUID, _ modifiers: NSEvent.ModifierFlags) {
        if focusedCueUID != uid || !modifiers.isDisjoint(with: [.shift, .command]) { focusedCueUID = nil }
        model.clickCue(uid, in: alignedCues.map(\.uid), modifiers: modifiers)
    }

    /// Actions on every selected line.
    private func selectionBar(_ picked: Set<UUID>) -> some View {
        let open = alignedCues.filter { picked.contains($0.uid) && $0.cueLocks.canMutateText }
        return LineSelectionBar(
            count: picked.count,
            tags: LineTagButtons(
                active: Set(LineTag.allCases.filter { tag in !open.isEmpty && open.allSatisfy(tag.isOn) }), isLocked: open.isEmpty,
                count: picked.count
            ) { tag in
                tagNote = model.toggleTag(tag, on: picked, undoManager: undoManager).message
            },
            combineIssue: model.combineIssue(in: episodeCues), note: tagNote,
            combine: { if let uid = picked.first { model.combineLines(at: uid, undoManager: undoManager) } },
            clear: { model.lineSelection = LineSelection() }
        )
        .gridProbe("stt-selection", area: "", edge: "=stt-selection")
        .padding(.horizontal, Space.margin)
    }

    private func handle(for cue: SubtitleCue) -> RowHandle {
        let uid = cue.uid
        return RowHandle(
            id: uid, label: "Move line \(cue.index)", reorder: reorder,
            spacing: model.sttCompareLayout == .cards ? Space.md : Space.xs,
            moving: { model.lineTargets(uid) },
            rows: { model.sttCompareRows(inEpisodeOf: uid) },
            select: { click(uid, $0) },
            move: { model.moveCues($0, to: $1, undoManager: undoManager) },
            step: { model.moveCue(uid, by: $0, undoManager: undoManager) }
        )
    }

    /// The row above (-1) or below (1) a line. Nil at the end of its episode.
    private func row(_ step: Int, from cue: SubtitleCue) -> SubtitleCue? {
        guard let place = index.positions[cue.uid], alignedCues.indices.contains(place + step) else { return nil }
        let row = alignedCues[place + step]
        return row.jobUID == cue.jobUID ? row : nil
    }

    /// Names the row below for **Combine with Next**. Empty for the last row.
    private func nextLine(after cue: SubtitleCue) -> String {
        row(1, from: cue).map { "line \($0.index)" } ?? ""
    }

    /// Everything that needs no pointer: moving a line, combining it, tagging it and deleting it.
    @ViewBuilder
    private func rowMenu(for cue: SubtitleCue) -> some View {
        let uid = cue.uid, picked = model.lineSelection.ids
        let count = picked.contains(uid) ? picked.count : 1
        let isLast = row(1, from: cue) == nil
        Button("Move Up", systemImage: "arrow.up") { model.moveCue(uid, by: -1, undoManager: undoManager) }
            .disabled(row(-1, from: cue) == nil)
        Button("Move Down", systemImage: "arrow.down") { model.moveCue(uid, by: 1, undoManager: undoManager) }
            .disabled(isLast)
        Divider()
        Button(CombineLinesCopy.title(selected: count), systemImage: "arrow.triangle.merge") {
            model.combineLines(at: uid, undoManager: undoManager)
        }
        .disabled(count < 2 && isLast)
        LineTagMenuItems(cue: cue, targets: model.lineTargets(uid)) { tag, targets in
            tagNote = model.toggleTag(tag, on: targets, undoManager: undoManager).message
        }
        if !cue.dismissedHygieneRaw.isEmpty {
            Button("Restore Dismissed Warnings", systemImage: "arrow.uturn.backward") {
                model.restoreDismissedHygiene(for: cue.jobUID, uid: uid, undoManager: undoManager)
            }
        }
        Divider()
        MarkSongButtons { model.markSelectionAsSong($0, at: uid, undoManager: undoManager) }
        Divider()
        Button("Delete Line", systemImage: "trash", role: .destructive) { model.deleteCue(uid: uid, undoManager: undoManager) }
            .disabled(!cue.cueLocks.permits(structural: true))
    }

    // MARK: - Gallery

    @ViewBuilder
    private var gallery: some View {
        if let cue = selectedCue {
            let picked = model.lineSelection.ids
            STTCompareGallery(
                cue: cue, rows: alignedCues, layers: layerVisibility, findings: hygiene.findings(for: cue), track: $track,
                focus: $focusedCueUID, spelling: spelling,
                select: { uid in
                    focusedCueUID = nil
                    model.selectedCueUID = uid
                },
                step: step,
                lineActions: .init(
                    next: nextLine(after: cue), combineCount: max(1, picked.count),
                    combineIssue: model.combineIssue(in: episodeCues),
                    combine: { model.combineLines(at: cue.uid, undoManager: undoManager) },
                    delete: { model.deleteCue(uid: cue.uid, undoManager: undoManager) }
                )
            )
        }
    }

    private func step(_ delta: Int) {
        if model.sttCompareMode == .gallery { focusedCueUID = nil }
        model.goToCue(index.step(from: selectedCue?.uid, by: delta))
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
                        .frame(width: 180, alignment: .leading)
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
                        compactSplitRow(for: cue)
                            .reorderRow(cue.uid, in: reorder)
                            .contextMenu { rowMenu(for: cue) }
                            .id(cue.uid)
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
        let hasDivergence = cue.hasSTTMismatch
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        let sign = SignTag(cue, model: model, undoManager: undoManager)

        return HStack(alignment: .top, spacing: Space.md) {
            // Column 1: Handle, Index, Time, Zone and Sign, Audio Play, Verify
            HStack(alignment: .top, spacing: Space.sm) {
                handle(for: cue)
                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack(spacing: Space.xs) {
                        Text(cue.numberLabel)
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
                    }
                    Text(SubtitleCue.formatMs(cue.startMs))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    WrappingRow(spacing: Space.xs) {
                        if cue.zoneRaw == ZoneKind.top.rawValue {
                            StatusBadge(title: "Top", symbol: "arrow.up.to.line", tone: .info)
                                .help("Shown at the top of the picture (\\an8)")
                        }
                        if sign.isSign { SignBadge(comment: sign.comment) }
                        SongBadge(song: cue.song)
                        if !cue.sttSpeakerLabel.isEmpty {
                            StatusBadge(title: cue.sttSpeakerLabel, symbol: "person.wave.2", tone: .info)
                                .help(cue.sttReconciliationTooltip.isEmpty ? "Speaker \(cue.sttSpeakerLabel)" : cue.sttReconciliationTooltip)
                        }
                    }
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
            }
            .frame(width: 180, alignment: .leading)

            // Column 2: Inline Editable OCR
            VStack(alignment: .leading, spacing: Space.xs) {
                let review = reviewControls(for: cue)
                SpelledTextField(
                    title: "Subtitle text",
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
                    cue: cue, spelling: spelling, style: .callout, lines: 1...3, focus: $focusedCueUID,
                    onClick: { click(cue.uid, $0) }
                )
                .kitConfidenceOutline(review.confidence, radius: Radius.xs)
                .help("Edit the OCR subtitle text for this cue.")

                HygieneCallout(hygiene.findings(for: cue), of: cue, model: model, undoManager: undoManager)
                WrappingRow(spacing: Space.xs) {
                    review
                    SignTagButton(tag: sign)
                    SongTagPicker(tags: LineTagButtons(cue, model: model, undoManager: undoManager))
                }
                if sign.isSign { SignCommentField(tag: sign) }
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
        .onTapGesture { click(cue.uid, NSEvent.modifierFlags) }
    }

    // MARK: - Empty State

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
        .gridProbe("empty", area: "page")
        .padding(Space.margin)
    }

    private func triage(_ key: ReviewKey) -> Bool {
        guard let cue = selectedCue else { return false }
        switch key {
        case .clearSelection:
            guard !model.lineSelection.ids.isEmpty else { return false }
            model.lineSelection = LineSelection()
        case .step(let delta): step(delta)
        case .side(let delta):
            // Finder's gallery steps with these keys too. In the list they do nothing.
            guard model.sttCompareMode == .gallery else { return false }
            step(delta)
        case .conflict(let delta): model.goToMismatch(by: delta)
        case .play where showsGalleryVideo:
            model.toggleGalleryPlayback()
        case .frame(let delta):
            guard showsGalleryVideo else { return false }
            if model.isGalleryVideoReady { model.galleryPlayer.stepFrame(by: delta) }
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

    /// Without a video, Space plays the audio clip of the line as it does in the list.
    private var showsGalleryVideo: Bool {
        model.sttCompareMode == .gallery && model.galleryVideo != nil && model.galleryVideo?.state != .missing
    }

    private func verifyAndJumpNext(cue: SubtitleCue) {
        let ids = alignedCues.map(\.uid)
        model.verifyCueAndAdvance(uid: cue.uid, visibleCueUIDs: ids, undoManager: undoManager)
        model.goToCue(model.selectedCueUID)
        if let nextUID = model.selectedCueUID {
            focusedCueUID = nextUID
        }
    }

    private func openFrameSheet(for cue: SubtitleCue) {
        focusedCueUID = nil
        model.selectedCueUID = cue.uid
        frameCueUID = cue.uid
        showsFrame = true
    }
}

/// Scrolls to a line only when a jump asks for it. Selecting a line, or typing in it, leaves the list where it is.
private struct RevealingList<Content: View>: View {
    @Environment(AppModel.self) private var model
    let positions: [UUID: Int]
    @ViewBuilder let content: Content

    var body: some View {
        ScrollViewReader { proxy in
            content
                .onChange(of: model.cueToReveal, initial: true) { reveal(with: proxy) }
                // The line of a jump can be missing until the list has loaded, or until its filter is off.
                .onChange(of: positions.count) { reveal(with: proxy) }
        }
    }

    private func reveal(with proxy: ScrollViewProxy) {
        guard let target = model.cueToReveal, positions[target.uid] != nil else { return }
        model.cueToReveal = nil
        // The rows of a list that has just appeared, or changed its order, have no place yet.
        Task {
            await Task.yield()
            proxy.scrollTo(target.uid, anchor: target.isCentered ? .center : nil)
        }
    }
}
