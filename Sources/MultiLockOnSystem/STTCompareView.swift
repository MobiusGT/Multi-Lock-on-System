import AppKit
import MultiLockOnSystemKit
import SwiftData
import SwiftUI

/// S-025 Dedicated 4-Layer STT Compare & Inline Edit Workspace:
/// - 18m: one picker for **Detailed** cards, the **Compact** table, the **Gallery** and the panes of **Classic**
/// - 18q: one row of controls, with the transcripts, the order and the dismissed warnings in **Display**
/// - Multi-track search (`⌘F`) across OCR + all 3 STT tracks simultaneously
struct STTComparePage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        STTCompareWorkspace(jobID: model.selectedJobUID, model: model)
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
    /// The episode of the selected line. It can be one that is no longer in the Queue.
    let jobUID: UUID?
    /// The lines of that episode.
    let cues: [SubtitleCue]
    @State private var scope = ClearAllScope()
    @State private var hasCache = false
    @State private var hasFailed = false

    var body: some View {
        let isBusy = model.isExtracting && scope.jobUID != nil && model.extractionJobUID == scope.jobUID
        let hasTranscripts = cues.contains(where: \.hasSTTResults)
        ClearContentsButton(
            title: "Clear All", isDisabled: scope.isEmpty && !hasCache,
            help: "Empty Sub Review for a new project, or clear only the audio transcription",
            message: message(isBusy: isBusy)
        ) {
            if !isBusy {
                Button("Clear Entire Workspace (New Project)", role: .destructive) {
                    hasFailed = !model.clearSTTCompareWorkspace(for: scope.jobUID, undoManager: undoManager)
                }
                if let job = scope.jobUID, job == jobUID, hasTranscripts {
                    Button("Clear STT Audio Results Only", role: .destructive) {
                        hasFailed = !model.clearSTTResults(for: job, undoManager: undoManager)
                    }
                }
            }
        }
        .alert("Nothing Was Cleared", isPresented: $hasFailed) {
            Button("OK") {}
        } message: {
            Text(model.extractionErrorMessage ?? "The lines are still being changed by another step. Wait for it to finish, and then try again.")
        }
        .task(id: ScopeKey(
            jobUID: jobUID, revision: model.cacheRevision, lines: cues.count, locked: cues.count { !$0.cueLocks.permits(structural: true) }
        )) {
            scope = model.clearAllScope(for: jobUID)
            guard let job = scope.jobUID else {
                hasCache = false
                return
            }
            let cache = model.stageCache
            let found = await BackgroundIO.run { cache.hasSTTResults(for: job) }
            if !Task.isCancelled { hasCache = found }
        }
    }

    private func message(isBusy: Bool) -> String {
        guard !isBusy else { return "This episode is being extracted. Wait for that to finish, or stop it, and then clear it." }
        var text = [
            scope.isEmpty
                ? "New Project removes the cached audio transcription of “\(scope.title)”."
                : "New Project removes \(scope.summary), here and in Flagged Review. Transcripts, sign tags and dismissed warnings go with them."
        ]
        if scope.jobUID != nil { text[0] += " The episode stays in Capture & Queue." }
        if scope.jobUID == jobUID, cues.contains(where: \.hasSTTResults) {
            text.append("STT Audio Results Only removes transcripts and mismatch flags. Every line stays as it is.")
        }
        text.append("⌘Z brings the lines back, but not the cached audio transcription.")
        return text.joined(separator: "\n\n")
    }

    private struct ScopeKey: Equatable {
        let jobUID: UUID?
        let revision: Int
        let lines: Int
        let locked: Int
    }
}

/// 19c: what follows a change inside of a line. The page around it does not read `index.revision`, so it is not drawn again for
/// every letter that someone types.
private struct LineChangeFollower: View {
    @Environment(AppModel.self) private var model
    let list: STTCompareList
    let cues: [SubtitleCue]
    /// Reads the lines again for the filters, the counts and the order.
    let refresh: @MainActor () -> Void

    /// Lines that come or go, and any change inside one, call for a new hygiene check.
    private struct HygieneKey: Equatable {
        let cues: [SubtitleCue]
        let revision: Int
    }

    /// The line that someone types in, until the index has read it again.
    private var typed: SubtitleCue? {
        (list.inline.cueUID ?? list.focusedCueUID).flatMap { uid in cues.first { $0.uid == uid } }.flatMap { list.index.isBehind($0) ? $0 : nil }
    }

    var body: some View {
        let revision = list.index.revision
        Color.clear
            .onChange(of: revision) { if typed == nil { refresh() } }
            .task(id: revision) {
                // Reading every line again takes longer than a frame, so it waits for a pause in the typing.
                guard var text = typed?.editedText else { return }
                while let cue = typed {
                    do {
                        try await Task.sleep(for: .milliseconds(200))
                        try await model.waitForPauseInTyping()
                    } catch { return }
                    if cue.editedText == text { break }
                    text = cue.editedText
                }
                refresh()
            }
            .task(id: HygieneKey(cues: cues, revision: revision)) {
                // While someone types, a new warning waits for a pause. Anything else shows at once.
                if list.focusedCueUID != nil || list.inline.cueUID != nil {
                    do {
                        try await Task.sleep(for: .milliseconds(400))
                        try await model.waitForPauseInTyping()
                    } catch { return }
                }
                list.widths.readStyles(of: Set(list.index.cuesByEpisode.keys), model: model)
                await list.hygiene.refresh(cues)
                await list.widths.refresh(cues)
                await list.spelling.refresh(cues, model: model)
            }
    }
}

/// What earlier episodes say for the selected line. Nothing shows when none of them has a line like it. The page around it does not
/// read the text of the line, so it is not drawn again for every letter either.
private struct SeasonMemory: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let cue: SubtitleCue?
    let cues: [SubtitleCue]
    /// Across the page above the list, instead of between the notes of an editor.
    let isBar: Bool

    var body: some View {
        if let cue, let hit = model.seasonMemoryLookup(for: cue, in: cues) {
            let card = SeasonMemorySuggestionCard(
                lookup: hit.result, currentText: cue.editedText,
                onApply: { model.applySeasonTranslationMemorySuggestion($0, toCueUID: cue.uid, undoManager: undoManager) },
                onDismiss: {
                    model.dismissTranslationMemorySuggestion(
                        sourceText: hit.query.sourceText, translatedText: $0.entry.translatedText, for: hit.presetUID, undoManager: undoManager
                    )
                }
            )
            if isBar {
                card
                    .padding(.horizontal, Space.margin)
                    .padding(.vertical, Space.sm)
                    .overlay(alignment: .bottom) { Divider() }
            } else {
                card
            }
        }
    }
}

private struct STTCompareWorkspace: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Environment(\.openWindow) private var openWindow
    @Query private var presets: [ShowPreset]
    @State private var lines: EpisodeLines
    @State private var list: STTCompareList
    @State private var track = HonorificTrack.enm
    @State private var chip: ReviewChip?
    @State private var showWaveform = false
    @State private var search = ""
    @State private var qcFixableCount = 0
    /// What **Fix Formatting** just did.
    @State private var hygieneResult: HygieneFixResult?
    @State private var speakerAssignmentRequest: EpisodeSpeakerAssignmentRequest?

    init(jobID: UUID?, model: AppModel) {
        _list = State(initialValue: STTCompareList(dictionary: model.spellingDictionary))
        _lines = State(initialValue: EpisodeLines(jobUID: jobID, container: model.container))
    }

    /// What decides which words are correct and how wide a line is. A new term clears its underlines in every row at once.
    private struct PresetTerms: Equatable {
        let glossaries: [String]
        let characters: [String?]
        let languages: [String]
        let styles: [String?]
        let fonts: [ASSStyleOptions]

        init(_ presets: [ShowPreset]) {
            glossaries = presets.map(\.glossaryEntriesJSON)
            characters = presets.map(\.characterSheetJSON)
            languages = presets.map(\.sourceLanguage)
            styles = presets.map(\.assStyleProfileJSON)
            fonts = presets.map(\.assStyleOptions)
        }
    }

    @State private var windowSize = CGSize.zero
    @State private var headerWidth: CGFloat = 0

    private var index: CueReviewIndex { list.index }
    private var activeJobCues: [SubtitleCue] { lines.cues }
    private var alignedCues: [SubtitleCue] { index.visible }
    private var selectedCue: SubtitleCue? { index.selected(model.selectedCueUID) }
    private var rewrapJobUID: UUID? { list.episode(model) }
    private var episodeCues: [SubtitleCue] { list.episodeCues(model) }

    private func refresh(rebuild: Bool = false) {
        if rebuild { index.rebuild(activeJobCues) }
        index.refresh(filter: nil, search: search, chip: chip)
        list.forgetValues()
        model.sttCompareRows = index.visible.map(\.uid)
        if model.selectedCueUID != selectedCue?.uid { model.selectedCueUID = selectedCue?.uid }
    }

    // MARK: - Notices

    private var mode: STTCompareViewMode { model.sttCompareViewMode }
    /// The gallery and **Classic** have them in the editor.
    private var showsNoticesInEditor: Bool { mode.showsVideo && selectedCue != nil }

    /// What the season did to the episode, and what it asks about it.
    private func seriesNotices(for jobUID: UUID) -> [EpisodeNotice] {
        var notices: [EpisodeNotice] = []
        if let importSummary = model.subReviewTools.subtitleImport.summaries[jobUID] {
            let needsVideo = model.fetchJob(uid: jobUID).map { !$0.hasAudioMedia } ?? false
            notices.append(.subtitleImportSummary(
                importSummary,
                needsVideo: needsVideo,
                attachVideo: { model.presentAttachVideoToImportedEpisodePanel(for: jobUID, undoManager: undoManager) },
                dismiss: { model.subReviewTools.subtitleImport.dismissSummary(for: jobUID) }
            ))
        }
        if let outdated = model.transcriptNotice(for: jobUID) { notices.append(outdated) }
        if let applied = model.themeLyricsNotices[jobUID] {
            notices.append(EpisodeNotice(
                id: "theme-lyrics-fixed", symbol: "music.note", title: applied.title,
                shortTitle: "\(applied.slot.title) · \(applied.after.count) fixed · \(applied.skipped) skipped", tone: .ready,
                actions: [
                    .init("Dismiss", help: "Keep the corrections and hide this notice") { model.themeLyricsNotices[jobUID] = nil },
                    .init("Undo", help: "Restore the original lyrics, keeping later edits") {
                        model.undoThemeLyrics(in: jobUID, undoManager: undoManager)
                    }
                ]
            ))
        }
        if let applied = model.seasonThemeNotices[jobUID] {
            notices.append(.seasonThemes(applied) {
                model.seasonThemeNotices[jobUID] = nil
            } undo: {
                // Works after other edits too, and ⌘Z then puts the song back.
                model.removeAppliedSeasonThemes(from: jobUID, undoManager: undoManager)
            })
        }
        if let count = model.ignoredNoiseCounts[jobUID] {
            notices.append(.ignoredNoise(count) {
                model.ignoredNoiseCounts[jobUID] = nil
            } show: {
                model.searchText = ""
                model.reviewFilter = .noise
                model.sidebar = .flaggedReview
            })
        }
        if let conflict = list.nameConflicts.first, let presetUID = model.fetchJob(uid: jobUID).flatMap({ model.seriesPreset(for: $0) })?.uid {
            notices.append(.nameSpelling(conflict) { decision in
                model.settleName(conflict, as: decision, for: presetUID, undoManager: undoManager)
                list.nameConflicts.removeAll { $0 == conflict }
            })
        }
        return notices
    }

    /// The same for an editor, with the near-duplicates of the episode first.
    private var editorNotices: [EpisodeNotice] {
        guard let jobUID = rewrapJobUID else { return [] }
        var notices = seriesNotices(for: jobUID)
        if !index.nearDuplicates.isEmpty {
            notices.insert(.nearDuplicates(
                index.nearDuplicates, noun: "cue", isShowingLines: chip == .nearDuplicate, toggleLines: toggleNearDuplicates
            ) { combineNearDuplicates(of: jobUID) }, at: notices.prefix { ["transcript-outdated", "theme-lyrics-fixed"].contains($0.id) }.count)
        }
        return notices
    }

    private func toggleNearDuplicates() {
        if chip == .nearDuplicate {
            chip = nil
        } else {
            model.searchText = ""
            chip = .nearDuplicate
        }
    }

    private func combineNearDuplicates(of jobUID: UUID) {
        model.combineNearDuplicateCues(for: jobUID, undoManager: undoManager)
        index.setNearDuplicates([])
        if chip == .nearDuplicate { chip = nil }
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
                    // Classic always shows the waveform.
                    counts: index.counts, selection: $chip, showWaveform: mode == .classic ? nil : $showWaveform, probe: "stt-review",
                    legend: ReviewKey.sttCompareLegend
                ) {
                    model.isFindReplacePresented = true
                }
                // The rows of these two have no other place for what a tool says about one line.
                .modifier(FrameTimingNoteOverlay(cueUID: mode.showsVideo ? nil : selectedCue?.uid))
                .opacity(picked.isEmpty ? 1 : 0)
                .allowsHitTesting(picked.isEmpty)
                .accessibilityHidden(!picked.isEmpty)
                // Over the filters, so the rows never move under the pointer while lines are picked.
                .overlay { if !picked.isEmpty { selectionBar(picked) } }
                .padding(.top, Space.xs)
                if mode != .classic, let cue = selectedCue { LineSoundPanels(cue: cue, neighbors: index.neighbors[cue.uid] ?? [], showsWaveform: showWaveform) }
                // The list of Classic shows the lines around the active one already.
                if model.showReviewContextRail, mode != .classic {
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

            SubReviewToolBanner()
            SubReviewKaraokeSuspectBar(episodeCues: episodeCues)
            if let jobUID = rewrapJobUID { KaraokeSongBadges(episode: jobUID) }

            // The gallery and Classic have them in their editor, so they take no height from the video.
            if let jobUID = rewrapJobUID, !showsNoticesInEditor {
                SeriesNoticeBanners(notices: seriesNotices(for: jobUID))
                if !index.nearDuplicates.isEmpty {
                    NearDuplicateBanner(
                        found: index.nearDuplicates, noun: "cue", isShowingLines: chip == .nearDuplicate, toggleLines: toggleNearDuplicates
                    ) { combineNearDuplicates(of: jobUID) }
                }
            }

            if mode != .classic { SeasonMemory(cue: selectedCue, cues: activeJobCues, isBar: true) }

            if alignedCues.isEmpty {
                emptyStateView
            } else {
                switch mode {
                case .detailed, .compact: STTCompareRowList(list: list)
                case .gallery: gallery
                case .classic: classic
                }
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
        .onChange(of: PresetTerms(presets), initial: true) {
            list.spelling.readPresets(of: Set(index.cuesByEpisode.keys), model: model)
            list.widths.readStyles(of: Set(index.cuesByEpisode.keys), model: model)
        }
        .onChange(of: model.lineSelection) { list.tagNote = nil }
        .modifier(SubReviewToolSheets(jobUID: rewrapJobUID) { list.tagNote = $0 })
        .modifier(KaraokeAnimationSheetHost(isActive: !list.showsFrame))
        .onChange(of: chip) { refresh() }
        .onChange(of: mode, initial: true) { model.subReviewTools.activate(mode) }
        .onChange(of: mode) {
            list.focusedCueUID = nil
            // Every mode opens at the line that the one before showed. The filter, the search and the selection stay as they are.
            if mode.hasRows { model.goToCue(model.selectedCueUID) }
        }
        .background { TranscriptStatusFollower(jobUID: rewrapJobUID, cues: activeJobCues, index: index) }
        .background { LineChangeFollower(list: list, cues: activeJobCues) { list.reorder.whileLanding { refresh(rebuild: true) } } }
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
                if let jobUID = rewrapJobUID {
                    Button("OP/ED Lyrics…", systemImage: "music.note") {
                        model.openThemeLyrics(for: jobUID, section: selectedCue?.song.section ?? .none)
                    }
                    .help("OP/ED Lyrics… — edit reference lyrics or fix this episode’s song subtitles")
                }
                SmartRewrapToolbarButton(isDisabled: activeJobCues.isEmpty || rewrapJobUID == nil) {
                    guard let jobUID = rewrapJobUID else { return }
                    model.openRewrap(for: .job(jobUID))
                }

                Button {
                    model.showReviewContextRail.toggle()
                } label: {
                    Label("Context Rail", systemImage: "list.bullet.indent")
                }
                .disabled(activeJobCues.isEmpty || mode == .classic)
                .help(
                    mode == .classic ? "The list of Classic already shows the lines around the active one"
                        : "Show or hide the surrounding-cue Context Rail (2 previous + active + 2 next lines)"
                )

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

                if let jobUID = rewrapJobUID {
                    Button("Save to Songs…", systemImage: "tray.and.arrow.down") {
                        model.openSaveToSongs(source: .subReview, jobUID: jobUID, preferredSection: selectedCue?.song.section)
                    }
                    .disabled(activeJobCues.isEmpty)
                    .help("Save this episode's OP or ED (lines, cue tags, and any karaoke timing) into the show's Songs library")

                    if model.hasFixableSongs(for: jobUID) {
                        Button("Fix OP/ED…", systemImage: "wand.and.stars") {
                            model.openFixOPED(for: jobUID, sourcePage: .sttCompare)
                        }
                        .disabled(activeJobCues.isEmpty)
                        .help("Match a saved show song by lyrics or chapter, preview every change, and fix OP/ED lines in one ⌘Z step")
                    }
                }

                if let jobUID = rewrapJobUID, model.hasDiarizedSpeakers(for: jobUID, in: index) {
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
        .onChange(of: list.focusedCueUID) { _, newValue in
            if let newValue { model.selectedCueUID = newValue }
            else { model.flushPendingCueEdits() }
        }
        .sheet(item: Bindable(model).themeLyricsSheet) { request in
            ThemeLyricsSheet(request: request, undoManager: undoManager)
                .environment(model)
                .sheetCanvas()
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
            // Counts fixable QC findings off the main actor for the toolbar entry. Counting never changes a cue.
            guard let jobUID = rewrapJobUID else {
                qcFixableCount = 0
                return
            }
            do {
                try await Task.sleep(for: .milliseconds(400))
                try await model.waitForPauseInTyping()
            } catch { return }
            let inputs = activeJobCues.filter { $0.jobUID == jobUID }.map(SubtitleQCCueInput.init(record:))
            let count = await QCFixItCounter.count(inputs)
            if !Task.isCancelled { qcFixableCount = count }
        }
        .task(id: QCFixCountKey(jobUID: rewrapJobUID, revision: model.exportRevision)) {
            do {
                try await Task.sleep(for: .milliseconds(400))
                try await model.waitForPauseInTyping()
            } catch { return }
            let jobUID = rewrapJobUID
            guard await index.findNearDuplicates(in: activeJobCues.filter { $0.jobUID == jobUID }) else { return }
            if index.nearDuplicates.isEmpty, chip == .nearDuplicate { chip = nil }
            refresh()
        }
        // The keys that set a frame work with times on screen too, so an open video is reason enough to read its frames.
        .task(id: FrameSource(model, jobUID: rewrapJobUID, isShown: model.sttCompareTimingDisplay == .frames || model.galleryVideo != nil)) {
            if let jobUID = rewrapJobUID, model.sttCompareTimingDisplay == .frames || model.galleryVideo != nil {
                await model.readFrames(of: jobUID)
            }
        }
        .modifier(NameConflictFinder(jobUID: rewrapJobUID, lines: activeJobCues.count, conflicts: $list.nameConflicts))
        .onChange(of: rewrapJobUID) { list.nameConflicts = [] }
        .sheet(isPresented: $list.showsFrame) {
            // The list follows only when the sheet went to another line.
            if model.selectedCueUID != list.frameCueUID { model.goToCue(model.selectedCueUID) }
            undoManager?.takeSteps(ofClosed: list.frameUndo, name: "Edit in Frame & Subtitle")
            list.frameUndo = nil
        } content: {
            CueFrameSheet(
                index: index, hygiene: list.hygiene, spelling: list.spelling, layers: STTLayerVisibility(model), window: windowSize,
                track: $track, keepHistory: { list.frameUndo = $0 }
            )
            .sheetCanvas()
        }
    }

    /// What the frames of the episode are read from. When a missing video is back, they are read again. Another view of the same
    /// episode never starts over.
    private struct FrameSource: Equatable {
        let jobUID: UUID?
        var path: String?
        var ffprobe: String?
        var isMissing = false

        init(_ model: AppModel, jobUID: UUID?, isShown: Bool) {
            guard isShown, let jobUID else { self.jobUID = nil; return }
            self.jobUID = jobUID
            path = model.frameSource(of: jobUID)
            ffprobe = model.dependencies.probes[.ffprobe]?.executablePath
            isMissing = model.galleryVideo?.state == .missing
        }
    }

    private struct QCFixCountKey: Equatable {
        let jobUID: UUID?
        let revision: UInt64
    }

    // MARK: - Header (View, Time | Frames, Display, Fix Formatting and Clear All)

    private var controlsHeaderBar: some View {
        let jobUID = rewrapJobUID, report = list.hygiene.report(for: jobUID)
        return WrappingRow(spacing: Space.sm) {
            STTViewModePicker()
                .gridProbe("stt-view-mode", area: "", edge: "=stt-view-mode")
            TimingDisplayPicker(jobUID: jobUID, showsRate: headerWidth >= LayoutMetric.sttHeaderRoomyWidth)
                .gridProbe("stt-timing-display", area: "", edge: "=stt-timing-display")
            STTDisplayMenu(items: STTDisplayMenuItems(
                isMoved: jobUID != nil && episodeCues.contains { $0.listOrder > 0 }, dismissed: report.dismissedCount,
                sort: { if let jobUID { model.sortCuesByTime(for: jobUID, undoManager: undoManager) } },
                restore: { if let jobUID { model.restoreDismissedHygiene(for: jobUID, undoManager: undoManager) } }
            ))
            .gridProbe("stt-display", area: "", edge: "=stt-display")

            if let jobUID, !activeJobCues.isEmpty {
                HygieneFixMessage(result: $hygieneResult)
                    .rowFilling()
                    .rowTrailing()
                HygieneFixButton(report: report, result: $hygieneResult) {
                    model.autoFixHygiene(in: .job(jobUID), undoManager: undoManager)
                }
                .rowTrailing()
            }

            ClearAllButton(jobUID: rewrapJobUID, cues: episodeCues)
                .gridProbe("stt-clear-all", area: "", edge: "=stt-clear-all")
                .rowTrailing()
        }
        .gridProbe("stt-controls", area: "page")
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { headerWidth = $0 }
        .padding(.horizontal, Space.margin)
        // In the smallest window, a video and its editor need every point.
        .padding(.vertical, mode.showsVideo ? Space.sm : Space.md)
    }

    // MARK: - Selection

    /// Actions on every selected line.
    private func selectionBar(_ picked: Set<UUID>) -> some View {
        let lines = alignedCues.filter { picked.contains($0.uid) }, open = lines.filter(\.cueLocks.canMutateText)
        return LineSelectionBar(
            count: picked.count,
            tags: LineTagButtons(
                active: Set(LineTag.allCases.filter { tag in !open.isEmpty && open.allSatisfy(tag.isOn) }), isLocked: open.isEmpty,
                count: picked.count
            ) { tag in
                list.tagNote = model.toggleTag(tag, on: picked, undoManager: undoManager).message
            },
            combineIssue: model.combineIssue(in: episodeCues), note: list.tagNote,
            deletable: activeJobCues.count { picked.contains($0.uid) && $0.cueLocks.permits(structural: true) },
            isTimingLocked: lines.allSatisfy { !$0.cueLocks.canMutateStart && !$0.cueLocks.canMutateEnd },
            isCompact: model.sttCompareViewMode != .detailed, tools: LineToolsMenu(lines: picked),
            combine: { if let uid = picked.first { model.combineLines(at: uid, undoManager: undoManager) } },
            snapToFrames: { list.tagNote = model.snapToFrames(picked, undoManager: undoManager).message },
            delete: { list.tagNote = model.deleteCues(picked, undoManager: undoManager).message },
            clear: { model.lineSelection = LineSelection() }
        )
        .gridProbe("stt-selection", area: "", edge: "=stt-selection")
        .padding(.horizontal, Space.margin)
    }

    // MARK: - Gallery

    @ViewBuilder
    private var gallery: some View {
        if let cue = selectedCue {
            let picked = model.lineSelection.ids
            STTCompareGallery(
                cue: cue, rows: alignedCues, layers: STTLayerVisibility(model), hygiene: list.hygiene, track: $track,
                focus: $list.focusedCueUID, spelling: list.spelling, picked: picked, notices: editorNotices,
                click: { list.click($0, STTCompareGallery.heldKeys(), model) },
                step: step, lineActions: lineActions(for: cue)
            )
        }
    }

    private func lineActions(for cue: SubtitleCue) -> CueLineActions {
        .init(
            next: list.nextLine(after: cue), combineCount: max(1, model.lineSelection.ids.count),
            combineIssue: model.combineIssue(in: episodeCues),
            combine: { model.combineLines(at: cue.uid, undoManager: undoManager) },
            delete: { model.deleteCue(uid: cue.uid, undoManager: undoManager) }
        )
    }

    private func step(_ delta: Int) {
        if mode.showsVideo { list.focusedCueUID = nil }
        let next = index.step(from: selectedCue?.uid, by: delta)
        if mode == .classic { model.stepToCue(next) } else { model.goToCue(next) }
    }

    // MARK: - Classic

    @ViewBuilder
    private var classic: some View {
        if let cue = selectedCue {
            STTCompareClassic(
                cue: cue, list: list, layers: STTLayerVisibility(model), track: $track, notices: editorNotices,
                lineActions: lineActions(for: cue)
            ) { SeasonMemory(cue: cue, cues: activeJobCues, isBar: false) }
            .padding(.top, Space.xs)
        }
    }

    // MARK: - Empty State

    private var emptyStateView: some View {
        ContentUnavailableView {
            Label("No Transcript Loaded", systemImage: SidebarItem.sttCompare.symbol)
        } description: {
            Text("Enable an Audio STT engine and extract a job, or drop an .ass, .ssa, .srt, or .vtt file here to start reviewing.")
        } actions: {
            HStack(spacing: Space.sm) {
                Button("Import Subtitles…") {
                    model.requestImportSubtitlesPanel(undoManager: undoManager)
                }
                .buttonStyle(.borderedProminent)
                .help("Open an existing .ass, .ssa, .srt, or .vtt file in Sub Review")

                Button("Go to Capture & Queue") {
                    model.sidebar = .captureQueue
                }
                .help("Switch to Capture & Queue to add media and run extraction (⌘1)")
            }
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
            guard mode == .gallery else { return false }
            step(delta)
        case .arrow(let delta):
            guard mode == .classic else { return false }
            step(delta)
        case .conflict(let delta): model.goToMismatch(by: delta)
        case .play where showsLineVideo:
            model.toggleGalleryPlayback()
        // Without a video these four do nothing, and that is no reason for an alert sound.
        case .frame(let delta):
            if showsLineVideo { model.stepGalleryFrame(by: delta) }
        case .frameEdge(let edge):
            if showsLineVideo { model.setEdgeToVideoFrame(edge, of: cue.uid, undoManager: undoManager) }
        case .play:
            let window = SubtitleTimingAuditEngine.previewWindow(rangeMs: cue.startMs...max(cue.startMs, cue.endMs))
            model.toggleAudioClip(for: cue, window: window.startMs...window.endMs)
        case .text:
            if !cue.userApprovedText { model.toggleCueTextApproval(uid: cue.uid, undoManager: undoManager) }
        case .timing:
            if !cue.userApprovedTiming { model.toggleCueTimingApproval(uid: cue.uid, undoManager: undoManager) }
        case .bookmark: model.toggleCueBookmark(uid: cue.uid, undoManager: undoManager)
        case .edit where mode == .classic: return list.editInRow(cue, model, undoManager)
        case .edit: list.focusedCueUID = cue.uid
        case .verify: list.verifyAndJumpNext(cue, model, undoManager)
        default: return false
        }
        return true
    }

    /// Without a video, Space plays the audio clip of the line as it does in the list.
    private var showsLineVideo: Bool {
        mode.showsVideo && model.galleryVideo != nil && model.galleryVideo?.state != .missing
    }

}

// MARK: - 18q The controls above the list

/// The four modes as symbols, like the views of a Finder window. The pointer and VoiceOver get the name of each one.
struct STTViewModePicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Picker("View", selection: Bindable(model).sttCompareViewMode) {
            ForEach(STTCompareViewMode.allCases) { mode in
                Label(mode.title, systemImage: mode.symbol)
                    .labelStyle(.iconOnly)
                    .accessibilityLabel(mode.help)
                    .help(mode.help)
                    .tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }
}

/// **Display**: what the lines show, and the two actions on the list that are rarely needed.
struct STTDisplayMenu: View {
    let items: STTDisplayMenuItems

    var body: some View {
        Menu("Display", systemImage: "slider.horizontal.3") { items }
            .controlSize(.small)
            .fixedSize()
            .help("Choose the transcripts that every line shows, sort the lines, or bring back dismissed warnings")
    }
}

struct STTDisplayMenuItems: View {
    @Environment(AppModel.self) private var model
    @AppStorage(LineSubtitles.storageKey) private var showsSubtitleOnVideo = true
    /// Whether lines were moved by hand.
    let isMoved: Bool
    /// How many warnings of the episode were dismissed.
    let dismissed: Int
    let sort: @MainActor () -> Void
    let restore: @MainActor () -> Void

    var body: some View {
        @Bindable var model = model
        @Bindable var tools = model.subReviewTools
        Section("Transcripts") {
            Toggle("Original STT", systemImage: "waveform", isOn: $model.showSTTOriginal)
                .help("Show or hide original-language Audio STT row")
            Toggle("Romanized", systemImage: "character.phonetic", isOn: $model.showSTTRomanized)
                .help("Show or hide phonetic Romaji / Pinyin / RR row")
            Toggle("English STT", systemImage: "sparkles", isOn: $model.showSTTEnglish)
                .help("Show or hide English translation of Audio STT row")
            Toggle("Show Speech on Signs", systemImage: "signpost.right", isOn: $tools.showsSpeechOnSigns)
                .help("Show what was said while a sign is on screen. Off hides it on signs only, and no transcript changes")
        }
        Section("Video") {
            Toggle("Subtitle on Video", systemImage: "captions.bubble", isOn: $showsSubtitleOnVideo)
                .help("Draw the line on its video as the .ass export will show it. Turn it off for a video that has the subtitles in its picture")
        }
        Section("Sort") {
            Button("Sort by Time", systemImage: "arrow.up.arrow.down", action: sort)
                .disabled(!isMoved)
                .help(isMoved ? "Some lines were moved by hand. Put every line back in the order of the times (undo with ⌘Z)"
                    : "The lines are in the order of their times")
        }
        if dismissed > 0 {
            Section("Dismissed Warnings") {
                Button("Restore \(dismissed) Dismissed", systemImage: "arrow.uturn.backward", action: restore)
                    .help("Show the dismissed punctuation and spacing warnings of this episode again")
            }
        }
    }
}
