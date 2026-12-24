import AppKit
import MultiLockOnSystemKit
import SwiftUI
import UniformTypeIdentifiers

/// S-035 Dedicated `Sub Compare` (`⌘6`) workspace tab:
/// - Compare up to 4 subtitle tracks (`.srt`, `.ass`/`.ssa`, `.vtt`, or active OCR job)
/// - Watch any line in the embedded `PsychoFrame` player (`PsychoFramePlayerView`) with dual-slot live Master `.ass` preview
/// - Intelligent track timing quality scorer, Master Timing Modes, and per-line timing overrides
/// - Local Original-Language CC with optional transcription, translation, Romanization and AI Conflict Judge
/// - Side-by-side inline word diffs + Master Track editor with English+Romaji-only `Ask AI to Polish` (`⇧⌘P`)
struct SubComparePage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var chip: ReviewChip?
    @State private var counts: [ReviewChip: Int] = [:]
    @State private var visibleRows: [SubCompareRow] = []
    @State private var positions: [UUID: Int] = [:]
    @State private var consistencyIssues: [MasterConsistencyIssue] = []
    @State private var showingSuggested = false
    @FocusState private var focusedRowID: UUID?
    @State private var isDropTargeted: Bool = false
    @State private var editingTrackSlot: Int? = nil
    @State private var showConsistencyPopover: Bool = false
    @State private var showAIAssist = false
    @State private var ignorePunctuationAndCasingNoise = false
    @State private var showPDFExport = false
    @State private var qcFixableCount = 0
    @State private var nearDuplicates: [CueCombination] = []
    @State private var showJPCCAlignment = false
    @State private var pageHeight = LayoutMetric.windowDefaultHeight
    @State private var pageWidth: CGFloat = LayoutMetric.windowDefaultWidth
    @State private var deckHeight: CGFloat = 0
    @State private var mediaPosition = ScrollPosition(edge: .top)

    private struct DiffRequest: Equatable {
        let revision: UInt64
        let ignoreNoise: Bool
    }

    private struct QCFixCountKey: Equatable {
        let revision: UInt64
    }

    private func refreshRows() {
        var totals: [ReviewChip: Int] = [:]
        let repeated = Set(nearDuplicates.flatMap(\.ids))
        visibleRows = model.visibleSubCompareRows.filter { row in
            let info = model.reviewSourceInfo(for: row)
            var tags = ReviewChip.matches(
                text: row.masterText, duration: row.masterEndMs - row.masterStartMs,
                approved: row.userApprovedText && row.userApprovedTiming, lowTiming: row.hasLowTimingConfidence,
                modified: row.userModifiedText || row.userModifiedTiming, bookmarked: row.isBookmarked,
                sign: info.sign != nil, effects: info.effects
            )
            if repeated.contains(row.id) { tags.insert(.nearDuplicate) }
            for tag in tags { totals[tag, default: 0] += 1 }
            return chip.map { tags.contains($0) } ?? true
        }
        counts = totals
        positions = Dictionary(visibleRows.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        if model.subCompareSelectedRowID.flatMap({ positions[$0] }) == nil && model.subCompareSelectedRowID != visibleRows.first?.id {
            model.subCompareSelectedRowID = visibleRows.first?.id
        }
    }

    private var selectedRow: SubCompareRow? {
        guard let id = model.subCompareSelectedRowID, let i = positions[id] else { return visibleRows.first }
        return visibleRows[i]
    }

    private var subtitleText: String {
        if model.subCompareTracks.isEmpty {
            return "Load up to 4 subtitle tracks to compare"
        }
        return "\(model.subCompareDiffCount) diffs • \(model.subCompareReviewedCount)/\(model.subCompareRows.count) reviewed"
    }

    var body: some View {
        subCompareRootContent
            .toolbar { subCompareToolbar }
            .sheet(isPresented: $showPDFExport) {
                DiffPDFSheet(visibleIDs: Set(visibleRows.map(\.id)), ignoreNoise: ignorePunctuationAndCasingNoise)
                    .sheetCanvas()
            }
            .findReplaceSheet(source: .subCompare(sessionID: model.subCompareSessionID)) { rowID in
                if !model.visibleSubCompareRows.contains(where: { $0.id == rowID }) {
                    model.subCompareFilter = .all
                }
                model.seekSubComparePlayer(toRowID: rowID)
            }
            .task(id: QCFixCountKey(revision: model.exportRevision)) {
                // 12-18: counts fixable QC findings for the toolbar entry. Counting never changes a row.
                do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
                let count = await QCFixItCounter.count(model.subCompareQCInputs())
                if !Task.isCancelled { qcFixableCount = count }
            }
            .task(id: QCFixCountKey(revision: model.exportRevision)) {
                do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
                let found = await NearDuplicateFinder.find(in: model.nearDuplicateSubCompareLines())
                guard !Task.isCancelled, found != nearDuplicates else { return }
                nearDuplicates = found
                if found.isEmpty, chip == .nearDuplicate { chip = nil }
                refreshRows()
            }
            .task(id: DiffRequest(revision: model.exportRevision, ignoreNoise: ignorePunctuationAndCasingNoise)) {
                await model.refreshComparisonDiff(ignoreNoise: ignorePunctuationAndCasingNoise)
            }
            .onAppear {
                if Store.isOverridden, !model.subComparePlayer.isPreviewMode {
                    model.subComparePlayer.setPreviewState(
                        videoTitle: model.subCompareVideoURL?.lastPathComponent,
                        currentMs: selectedRow?.masterStartMs ?? 72_400,
                        durationMs: 1_440_000,
                        isPlaying: false
                    )
                }
            }
            .onDisappear {
                restoreLiveTiming()
                model.subCompareWaveformTask?.cancel()
                model.stopSubCompareSectionPlayback()
                model.subComparePlayer.pause()
            }
            .background {
                ReviewKeyMonitor(tab: .subCompare, handle: triage)
                    .modifier(SectionPlaybackFinishObserver())
            }
            .kitMotion(.smooth, value: model.subCompareShowVideoPane)
            .kitMotion(.smooth, value: model.subCompareShowWaveformStrip)
            .onChange(of: model.subComparePlayer.isPlaying) { _, playing in
                if !playing { restoreLiveTiming() }
            }
            .onChange(of: model.subCompareSessionID) {
                showAIAssist = false
                chip = nil
                restoreLiveTiming()
                consistencyIssues = []
            }
            .onChange(of: model.exportRevision, initial: true) { refreshRows() }
            .onChange(of: model.subCompareTrackRevision) { refreshRows() }
            .onChange(of: model.subCompareFilter) { refreshRows() }
            .onChange(of: model.searchText) { refreshRows() }
            .onChange(of: chip) { refreshRows() }
            .onChange(of: model.subCompareSelectedRowID) { _, id in
                if let id, positions[id] == nil, chip != nil { chip = nil }
                if let row = selectedRow {
                    model.syncPopOutVideoPlayer(toMs: row.masterStartMs, activeCueText: row.masterText)
                }
            }
            .onChange(of: focusedRowID) { _, id in
                if let id { model.subCompareSelectedRowID = id }
            }
            .task(id: model.exportRevision) {
                consistencyIssues = []
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                let issues = await model.reviewConsistencyIssues()
                if !Task.isCancelled { consistencyIssues = issues }
            }
            .task(id: WaveformRequest(model: model)) {
                guard !Task.isCancelled else { return }
                model.loadSubCompareWaveformForSelectedRow()
            }
    }

    private var subCompareRootContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            topDeck
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { deckHeight = $0 }

            let memoryHit = selectedRow.flatMap { model.seasonMemoryLookup(for: $0, in: model.subCompareRows) }
            if showsVideoPane || showsContextRail || memoryHit != nil {
                // Hugs its content up to the cap and scrolls past it, so the rows always keep their height.
                ScrollView { mediaRegion(memoryHit: memoryHit) }
                    .scrollPosition($mediaPosition)
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: mediaHeightLimit)
                    .fixedSize(horizontal: false, vertical: true)
                    .background {
                        // Probes the visible part, not the content that scrolls behind the rows.
                        Color.clear
                            .gridProbe("sub-compare-media", area: "page")
                            .padding(.horizontal, Space.margin)
                            .padding(.vertical, playerSectionPadding)
                    }
                    // The Context Rail and memory card sit last. Bring them into view when they appear.
                    .onChange(of: showsContextRail || memoryHit != nil) { _, isShown in
                        mediaPosition.scrollTo(edge: isShown ? .bottom : .top)
                    }
            }

            if model.subCompareTracks.isEmpty && model.subCompareRows.isEmpty {
                emptyWorkspaceState
            } else if visibleRows.isEmpty {
                filteredEmptyState
            } else {
                comparisonRowsList
            }
        }
        // Zero minimums make this frame report the space the window offers, not what its rows ask for.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { pageWidth = $0.width; pageHeight = $0.height }
        .gridArea("page")
        .navigationTitle(SidebarItem.subCompare.title)
        .navigationSubtitle(subtitleText)
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                    .strokeBorder(Palette.accent, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                    .background(Palette.accentSoft.opacity(0.45))
                    .padding(Space.sm)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { items, _ in
            model.handleSmartDrop(urls: items, from: .subCompare, undoManager: undoManager)
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
    }

    /// Height left for the player, timeline, Context Rail and memory card once the rows have theirs.
    private var mediaHeightLimit: CGFloat {
        max(LayoutMetric.subCompareMediaMinHeight, pageHeight - deckHeight - LayoutMetric.subCompareRowsMinHeight)
    }

    private var isNarrow: Bool { pageWidth < LayoutMetric.compactPageWidth }

    private var usesCompactPlayer: Bool {
        var stacked = LayoutMetric.subCompareStackedPlayerHeight
        if model.subCompareShowWaveformStrip && model.subCompareHasWaveformMedia {
            stacked += LayoutMetric.subCompareWaveformHeight
            if model.magneticTimelinePreferences.showInSubCompare { stacked += LayoutMetric.subCompareTimelineHeight }
        }
        return mediaHeightLimit < stacked
    }

    /// In a compact player the video takes half of the spare height and the rows take the rest.
    private var compactVideoHeight: CGFloat {
        let smallest = LayoutMetric.compactVideoMinHeight
        let spare = max(0, mediaHeightLimit - LayoutMetric.subCompareCompactChromeHeight - smallest)
        let height = smallest + (spare / 2 / Space.xs).rounded(.down) * Space.xs
        // The controls beside the video keep their width, so a narrow page gets a smaller video.
        let videoWidth = pageWidth - 2 * Space.margin - 3 * Space.sm - LayoutMetric.compactPlayerControlsWidth
        let widest = (videoWidth * 9 / 16 / Space.xs).rounded(.down) * Space.xs
        return max(smallest, min(height, widest, LayoutMetric.compactVideoMaxHeight))
    }

    private var playerSectionPadding: CGFloat { usesCompactPlayer ? Space.sm : Space.md }

    private var showsVideoPane: Bool {
        model.subCompareVideoURL != nil && model.subCompareShowVideoPane
    }

    private var showsContextRail: Bool {
        model.showReviewContextRail && !model.subCompareRows.isEmpty
    }

    private var topDeck: some View {
        VStack(alignment: .leading, spacing: 0) {
            setupAndControlsDeck
                .overlay(alignment: .bottom) { Divider() }

            if let error = model.subCompareErrorMessage {
                inlineBanner(message: error, isError: true) {
                    model.subCompareErrorMessage = nil
                }
                .overlay(alignment: .bottom) { Divider() }
            } else if let status = model.subCompareStatusMessage {
                inlineBanner(message: status, isError: false) {
                    model.subCompareStatusMessage = nil
                }
                .overlay(alignment: .bottom) { Divider() }
            }

            if let summary = model.subCompareRealignmentSummary {
                inlineBanner(message: realignmentMessage(summary), isError: false) {
                    model.subCompareRealignmentSummary = nil
                }
                .gridProbe("sub-compare-realignment", area: "page")
                .overlay(alignment: .bottom) { Divider() }
            }

            if !model.subCompareMediaStatus.isHealthy {
                MediaRelinkBanner(
                    status: model.subCompareMediaStatus,
                    target: .subCompare,
                    showSeasonRelinkAction: true
                )
                .padding(.horizontal, Space.margin)
                .padding(.vertical, Space.sm)
                .gridProbe("sub-compare-media-relink", area: "page")
                .overlay(alignment: .bottom) { Divider() }
            }

            if !nearDuplicates.isEmpty {
                NearDuplicateBanner(found: nearDuplicates, noun: "row", isShowingLines: chip == .nearDuplicate) {
                    if chip == .nearDuplicate {
                        chip = nil
                    } else {
                        model.subCompareFilter = .all
                        model.searchText = ""
                        chip = .nearDuplicate
                    }
                } combine: {
                    model.combineNearDuplicateSubCompareRows(undoManager: undoManager)
                    nearDuplicates = []
                    if chip == .nearDuplicate { chip = nil } else { refreshRows() }
                }
            }
        }
    }

    private func mediaRegion(
        memoryHit: (presetUID: UUID, query: TranslationMemoryQuery, result: TranslationMemoryLookupResult)?
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsVideoPane {
                embeddedPlayerSection
                    .overlay(alignment: .bottom) { Divider() }
            }

            contextRailSection

            if let row = selectedRow, let memoryHit {
                SeasonMemorySuggestionCard(
                    lookup: memoryHit.result,
                    currentText: row.masterText,
                    onApply: { text in
                        model.applySeasonTranslationMemorySuggestion(
                            text,
                            toSubCompareRowID: row.id,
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
        }
    }

    @ToolbarContentBuilder
    private var subCompareToolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            PipelinePresetToolbarMenu()
        }
        ToolbarSpacer(.flexible)
        ToolbarItemGroup {
                Menu {
                    Button("New Session", systemImage: "plus") {
                        model.newSubCompareSession()
                    }
                    if !model.subCompareSavedSessions.isEmpty {
                        Divider()
                        ForEach(model.subCompareSavedSessions) { session in
                            Button {
                                model.openSubCompareSession(id: session.id)
                            } label: {
                                if session.id == model.subCompareSessionID {
                                    Label("\(session.title) (\(session.reviewedCount)/\(session.rowCount))", systemImage: "checkmark")
                                } else {
                                    Text("\(session.title) (\(session.trackCount) tracks · \(session.reviewedCount)/\(session.rowCount))")
                                }
                            }
                        }
                    }
                    if model.subCompareSavedSessions.contains(where: { $0.id == model.subCompareSessionID }) {
                        Divider()
                        Button("Delete Current Session", systemImage: "trash", role: .destructive) {
                            model.deleteSubCompareSession(id: model.subCompareSessionID)
                        }
                    }
                } label: {
                    Label("Sessions", systemImage: "clock.arrow.circlepath")
                }
                .help("Switch between saved Sub Compare sessions, start a new session, or delete the current session")

                Button("Add Track…", systemImage: "plus.rectangle.on.rectangle") {
                    pickSubtitleTrackFiles()
                }
                .disabled(model.subCompareTracks.count >= 4)
                .help("Load one or more .srt, .ass, .ssa, or .vtt tracks into Sub Compare (up to 4 tracks)")

                Button("Import Job", systemImage: "tray.and.arrow.down") {
                    _ = model.importActiveJobAsSubCompareTrack()
                }
                .disabled(model.activeExportJob() == nil || model.subCompareTracks.count >= 4)
                .help("Import cues from the active extraction job directly as a comparison track")

                Button("Attach Video…", systemImage: "film") {
                    pickVideoFile()
                }
                .help("Attach an MKV, MP4, M2TS, TS, or VOB video to the embedded PsychoFrame player")

                SmartRewrapToolbarButton(isDisabled: model.subCompareRows.isEmpty) {
                    model.openRewrap(for: .subCompareSession(model.subCompareSessionID))
                }

                Button {
                    model.showReviewContextRail.toggle()
                } label: {
                    Label("Context Rail", systemImage: "list.bullet.indent")
                }
                .disabled(model.subCompareRows.isEmpty)
                .help("Show or hide the surrounding-cue Context Rail (2 previous + active + 2 next lines)")

                if let mediaSource = model.theaterQCMediaSource(for: .subCompareSession(model.subCompareSessionID)) {
                    Button("Pop Out Monitor", systemImage: "display") {
                        model.preparePopOutVideoPlayer(
                            title: model.subCompareSessionTitle,
                            source: mediaSource,
                            initialSeekMs: selectedRow?.masterStartMs,
                            activeCueText: selectedRow?.masterText
                        )
                        openWindow(id: AppWindowID.popOutMonitor)
                    }
                    .help("Open the Multi-Monitor Pop-Out Video Player on a second display")
                }

                if qcFixableCount > 0 {
                    QCFixItToolbarButton(fixableCount: qcFixableCount) {
                        model.openQCFixes(for: .subCompareSession(model.subCompareSessionID))
                    }
                }

                RawSignTranslateToolbarButton(
                    isDisabled: model.subCompareVideoURL == nil
                        && model.subCompareTracks.compactMap(\.sourceJobUID).isEmpty
                ) {
                    model.openRawSigns(for: .subCompareSession(model.subCompareSessionID))
                }

                Button("Translate Using Transcript…", systemImage: "globe") {
                    model.handoffSubCompareToTranscriptGroundedRelay()
                }
                .disabled(model.subCompareTracks.isEmpty && model.subCompareRows.isEmpty)
                .help("Open AI Drafts (⌘8) in Mode 2b Transcript-Grounded Relay with this session's foreign track and original transcript (video-optional)")
                .accessibilityLabel("Translate Using Transcript")

                Button("Coverage & SDH…", systemImage: "chart.bar.doc.horizontal") {
                    model.openCoverage(for: .subCompareSession(model.subCompareSessionID))
                }
                .disabled(model.subCompareRows.isEmpty)
                .help("Inspect synchronized 7-lane subtitle coverage, Timing Heatmap, Broadcast CC (.scc / ARIB), and on-device SoundAnalysis SDH")
                .accessibilityLabel("Coverage and SDH Inspector")

                TheaterQCLaunchButton(
                    scope: .subCompareSession(model.subCompareSessionID), isDisabled: model.subCompareRows.isEmpty
                )

                EpisodeCheckpointsButton(
                    scope: .subCompareSession(model.subCompareSessionID), isDisabled: model.subCompareRows.isEmpty
                )

                Button("Export Diff PDF…", systemImage: "doc.richtext") {
                    showPDFExport = true
                }
                .disabled(model.subCompareRows.isEmpty)
                .help("Save a searchable PDF of aligned tracks, word differences, and optional reference columns")

                Button("Export Master…", systemImage: "square.and.arrow.up") {
                    model.exportTriggerCount += 1
                }
                .disabled(model.subCompareRows.isEmpty)
                .help("Export Master Track to .srt, styled .ass, and optional release notes (⌘E)")
            }
    }

    @ViewBuilder
    private var contextRailSection: some View {
        if showsContextRail {
            let railItems = ReviewContextRailCue.neighborhood(
                around: selectedRow?.id,
                in: model.subCompareRows.map {
                    ReviewContextRailCue(
                        id: $0.id, index: $0.rowIndex, startMs: $0.masterStartMs, endMs: $0.masterEndMs,
                        text: $0.masterText, speakerLabel: $0.speakerLabel,
                        locks: $0.cueLocks, isSelected: $0.id == selectedRow?.id
                    )
                }
            )
            if !railItems.isEmpty {
                ReviewContextRailView(items: railItems) { rowID in
                    if !model.visibleSubCompareRows.contains(where: { $0.id == rowID }) {
                        model.subCompareFilter = .all
                    }
                    model.subCompareSelectedRowID = rowID
                    model.seekSubComparePlayer(toRowID: rowID)
                }
                .padding(.horizontal, Space.margin)
                .padding(.vertical, Space.sm)
                .overlay(alignment: .bottom) { Divider() }
            }
        }
    }

    // MARK: - Top Setup & Controls Deck

    private var setupAndControlsDeck: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            // Row 1: Loaded Track 1..4 Chips + Original-Language Reference Controls
            // Wraps as soon as something would not fit, so no chip or button is ever cut short.
            WrappingRow(spacing: Space.sm) {
                ForEach(0..<4, id: \.self) { slot in
                    if let track = model.subCompareTracks.first(where: { $0.slotIndex == slot }) {
                        loadedTrackChip(track)
                    } else if slot == model.subCompareTracks.count || slot < 2 {
                        emptyTrackSlotButton(slot: slot)
                    }
                }

                if model.subCompareTracks.count >= 2 {
                    InfoPopoverButton(
                        title: "Comparing Tracks",
                        message: """
                        Bold red marks the exact letters, punctuation and digits that differ. A light red tint covers the rest of a changed word. The anchor marks what differs in any other aligned track.

                        Click a track to copy its dialogue to the Master Track. A colored outline shows the track you picked.

                        Start and end times match independently within \(SubCompareTimestampMatch.defaultTimestampMatchToleranceMs) ms and turn green. Hover over Effects to see the formatting on an .ass cue.

                        The outer border shows text confidence. Green means high, amber means medium, and red means low. A separate badge flags timing concerns.
                        """
                    )
                }

                originalReferenceStrip
                    .rowTrailing()

                clearComparisonButton
                    .rowTrailing()
            }

            // Row 2: Alignment, Timing Mode, Recommended Timing Score, Layers, Player toggle
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.sm) {
                    alignmentControls
                    Spacer(minLength: Space.sm)
                    layerControls
                }
                HStack(spacing: Space.sm) {
                    alignmentControls
                    Spacer(minLength: Space.sm)
                    layerControls.labelStyle(.iconOnly)
                }
                WrappingRow(spacing: Space.sm) {
                    alignmentControls
                    layerControls
                }
            }

            optionalAIAssist

            // Row 3: Filter Pills + Consensus Auto-Fill + Next/Previous Conflict Stepping
            if !model.subCompareRows.isEmpty {
                WrappingRow(spacing: Space.sm) {
                    HStack(spacing: Space.xs) {
                        ForEach(SubCompareFilterMode.allCases) { filter in
                            filterPill(filter)
                        }
                    }

                    FindReplaceButton { model.isFindReplacePresented = true }
                        .font(.caption.weight(.medium))
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                    Button {
                        _ = model.autoFillSubCompareConsensusRows(undoManager: undoManager)
                    } label: {
                        Label(
                            model.subCompareConsensusEligibleCount > 0
                                ? "Auto-Fill Consensus (\(model.subCompareConsensusEligibleCount))"
                                : "Auto-Fill Consensus",
                            systemImage: "checkmark.seal"
                        )
                        .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(model.subCompareConsensusEligibleCount == 0)
                    .help("Auto-fill every row where all loaded tracks agree (modulo punctuation/whitespace) in one atomic undoable step (⌘Z)")

                    InfoPopoverButton(
                        title: "Consensus Auto-Fill & Conflict Stepping",
                        message: "Auto-Fill Consensus marks every row where all loaded tracks agree (ignoring minor whitespace or punctuation differences) as Reviewed using the highest-scoring track's punctuation, reversible in one ⌘Z undo.\n\nUse Previous Conflict (⌥⌘↑) and Next Conflict (⌥⌘↓) to jump strictly between disagreeing or missing lines while seeking the embedded video player."
                    )

                    HStack(spacing: Space.sm) {
                        Text("\(model.subCompareUnreviewedConflictCount) conflict\(model.subCompareUnreviewedConflictCount == 1 ? "" : "s")")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: true, vertical: false)

                        Button {
                            _ = model.jumpToSubCompareConflict(direction: -1)
                        } label: {
                            Label("Prev", systemImage: "chevron.up")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .fixedSize(horizontal: true, vertical: false)
                        .disabled(model.subCompareDiffCount == 0)
                        .help("Jump to the previous disagreeing or missing line and seek embedded video (⌥⌘↑)")

                        Button {
                            _ = model.jumpToSubCompareConflict(direction: 1)
                        } label: {
                            Label("Next Conflict", systemImage: "chevron.down")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .fixedSize(horizontal: true, vertical: false)
                        .disabled(model.subCompareDiffCount == 0)
                        .help("Jump to the next disagreeing or missing line and seek embedded video (⌥⌘↓)")
                    }
                    .rowTrailing()
                }
                HStack(spacing: Space.sm) {
                    Toggle(isOn: $ignorePunctuationAndCasingNoise) {
                        Label("Ignore Punctuation and Casing", systemImage: "textformat.abc")
                            .labelStyle(.iconOnly)
                    }
                    .toggleStyle(.button)
                    .controlSize(.small)
                    .help("Ignore punctuation, quotation marks, ellipses, and casing when comparing words and filtering differences")
                    QuickFilterChips(counts: counts, selection: $chip, includeEffects: true)
                    InfoPopoverButton(title: "Review Shortcuts", message: ReviewKey.subCompareLegend)
                        .padding(Space.xs)
                        .kitGlassPill()
                }
            }
        }
        .gridProbe("sub-compare-header", area: "page")
        .padding(.horizontal, Space.margin)
        .padding(.vertical, Space.sm)
    }

    @ViewBuilder
    private var alignmentControls: some View {
        AdaptiveOptionPicker(
            "Alignment",
            options: SubCompareAlignmentMode.allCases,
            selection: Binding(
                get: { model.subCompareAlignmentMode },
                set: { model.setSubCompareAlignmentMode($0, undoManager: undoManager) }
            ),
            help: "Choose how tracks align: Auto hybrid time+dialogue, Strict Time, or Dialogue Only for commercial cuts"
        ) { $0.title }
        .labelsHidden()
        .frame(width: 176)
        .disabled(model.subCompareAlignmentTask != nil)

        AdaptiveOptionPicker(
            "Timing",
            options: SubCompareMasterTimingMode.allCases,
            selection: Binding(
                get: { model.subCompareTimingMode },
                set: { model.setSubCompareTimingMode($0, pinnedSlot: nil, undoManager: undoManager) }
            ),
            help: "Choose how the Master Track gets its timestamps: Recommended Track, Best Timing Per Line, or Auto-Timing"
        ) { $0.shortTitle }
        .labelsHidden()
        .frame(width: 136)

        if let recommended = model.subCompareRecommendedScore {
            HStack(spacing: Space.xs) {
                StatusBadge(
                    title: "Rec: T\(recommended.slotIndex + 1) \(recommended.totalScore)/100",
                    symbol: "timer",
                    tone: recommended.totalScore >= 80 ? .ready : (recommended.totalScore >= 60 ? .warning : .error)
                )
                .help("Highest timing quality track: \(recommended.label) (\(recommended.summary))")

                InfoPopoverButton(
                    title: "Track Timing Quality Scores",
                    message: timingScoresPopoverMessage
                )
            }
        }

        if !consistencyIssues.isEmpty {
            Button {
                showConsistencyPopover.toggle()
            } label: {
                StatusBadge(
                    title: "\(consistencyIssues.count) Consistency \(consistencyIssues.count == 1 ? "Warning" : "Warnings")",
                    symbol: "exclamationmark.triangle.fill",
                    tone: .warning
                )
            }
            .buttonStyle(.plain)
            .help("Inspect mixed honorifics, kinship terms, and Show Glossary drift across Master Track lines")
            .popover(isPresented: $showConsistencyPopover, arrowEdge: .bottom) {
                consistencyWarningsPopover(issues: consistencyIssues)
            }
        }

        if !model.subCompareTracksWithNonDialogueASS.isEmpty {
            let mergeTracks = model.subCompareTracksWithNonDialogueASS
            let slotOptions: [Int] = [-1] + mergeTracks.map(\.slotIndex)
            HStack(spacing: Space.xs) {
                AdaptiveOptionPicker(
                    "Merge Signs/OP/ED",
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
                    help: "Merge Sign, Typeset, OP, and ED styles/events from a loaded .ass track into Master .ass export"
                ) { slot in
                    if slot < 0 {
                        return "Signs/OP/ED: None"
                    }
                    let count = mergeTracks.first(where: { $0.slotIndex == slot })?.nonDialogueASS?.events.count ?? 0
                    return "Merge T\(slot + 1) (\(count) events)"
                }
                .labelsHidden()
                .frame(width: 164)

                InfoPopoverButton(
                    title: "Merge Non-Dialogue .ass Styles",
                    message: "Appends deduplicated [V4+ Styles] and chronologically merges non-dialogue Sign, Typeset, OP, ED, Karaoke, and positioned overlay events from the selected .ass track (using its aligned timing offset) into your exported Master .ass without touching Master dialogue."
                )
            }
        }
    }

    @ViewBuilder
    private var layerControls: some View {
        if model.subCompareOriginalCCSourceLabel != nil {
            layerTogglePill("Orig", isOn: Bindable(model).subCompareShowOriginalCC, help: "Show or hide the original dialogue")
        }
        if model.subCompareVideoURL != nil {
            Button {
                model.subCompareShowVideoPane.toggle()
            } label: {
                Label(model.subCompareShowVideoPane ? "Hide Video" : "Show Video", systemImage: "play.tv")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Show or hide the embedded PsychoFrame video player pane")
        }
    }

    private func loadedTrackChip(_ track: SubCompareTrack) -> some View {
        let isAnchor = track.slotIndex == model.subCompareAnchorSlot
        let isRecommended = track.slotIndex == model.subCompareRecommendedSlot && !model.subCompareTrackScores.isEmpty
        let ink = Surface.trackInk(for: track.slotIndex)
        let fill = Surface.trackFill(for: track.slotIndex)
        let isPopoverPresented = Binding<Bool>(
            get: { editingTrackSlot == track.slotIndex },
            set: { editingTrackSlot = $0 ? track.slotIndex : nil }
        )

        return Button {
            editingTrackSlot = track.slotIndex
        } label: {
            HStack(spacing: Space.xs) {
                Circle()
                    .fill(ink)
                    .frame(width: Space.sm, height: Space.sm)

                Text("T\(track.slotIndex + 1)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(ink)

                Text(track.label)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 112, alignment: .leading)

                if isAnchor {
                    Image(systemName: "star.fill")
                        .font(.caption2)
                        .foregroundStyle(ink)
                }

                if track.effectiveOffsetMs != 0 {
                    Text(formatSignedMs(track.effectiveOffsetMs))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if isRecommended {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.caption2)
                        .foregroundStyle(Surface.success)
                }
            }
            .padding(.horizontal, Space.sm)
            .padding(.vertical, Space.xs)
            .background(fill, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .strokeBorder(ink.opacity(isAnchor ? 0.65 : 0.3), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .help("Configure Track \(track.slotIndex + 1) (\(track.label)): rename, set anchor, adjust ±ms offset, or remove")
        .popover(isPresented: isPopoverPresented, arrowEdge: .bottom) {
            SubCompareTrackConfigPopover(track: track, undoManager: undoManager)
                .environment(model)
        }
    }

    private func emptyTrackSlotButton(slot: Int) -> some View {
        Button {
            pickSubtitleTrackFiles(preferredSlot: slot)
        } label: {
            HStack(spacing: Space.xs) {
                Image(systemName: "plus")
                    .font(.caption2)
                Text("Track \(slot + 1)")
                    .font(.caption)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, Space.sm)
            .padding(.vertical, Space.xs)
            .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .strokeBorder(Surface.hairline, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            )
        }
        .buttonStyle(.plain)
        .help("Load a subtitle file (.srt, .ass, .ssa, .vtt) into Track \(slot + 1)")
    }

    private var clearComparisonButton: some View {
        let anchor = model.subCompareTracks.first { $0.slotIndex == model.subCompareAnchorSlot } ?? model.subCompareTracks.first
        let locked = model.subCompareRows.count { !$0.cueLocks.isEmpty }
        let kept = locked == 0 ? "" : " \(locked) locked \(locked == 1 ? "line keeps its" : "lines keep their") Master text and timing."
        let isBusy = model.isSubCompareBusy || model.subComparePolishingRowID != nil
        return ClearContentsButton(
            "Clear Comparison", isDisabled: anchor == nil || !model.canClearSubComparison,
            help: isBusy ? "Wait for the current AI step to finish" : "Unload every track except the anchor and start the comparison over",
            message: "This unloads every track except “\(anchor?.label ?? "")”, the original-language reference and your Master Track edits.\(kept) The files, their cues and the video stay. ⌘Z brings the comparison back."
        ) {
            model.clearSubComparison(undoManager: undoManager)
        }
    }

    private var originalReferenceStrip: some View {
        HStack(spacing: Space.xs) {
            if let ccLabel = model.subCompareOriginalCCSourceLabel {
                StatusBadge(title: ccLabel, symbol: "captions.bubble.fill", tone: .info)
                    .help(ccLabel)
            }

            if model.isSubCompareJPCCPairing {
                StatusBadge(title: "Pairing JP CC…", symbol: "arrow.triangle.2.circlepath", tone: .neutral)
                    .help("Pairing JP CC lines with English rows")
            } else if let report = model.subCompareJPCCReport {
                jpccStatusPill(report)
            }

            Button {
                pickOriginalCCFile()
            } label: {
                Label(
                    model.subCompareOriginalCCSourceLabel == nil ? "Load JP CC…" : "Replace CC…",
                    systemImage: "doc.text"
                )
                .font(.caption)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(model.isSubCompareBusy || model.subComparePolishingRowID != nil)
            .help("Align original-language CC locally without running transcription or translation")
        }
    }

    private func jpccStatusPill(_ report: JPCCAlignmentReport) -> some View {
        let unpaired = report.unpairedCount > 0 ? " · \(report.unpairedCount) Unpaired" : ""
        let tone: StatusTone = report.matchedPercent >= 90 ? .ready : report.matchedPercent >= 70 ? .warning : .error
        return Button {
            showJPCCAlignment = true
        } label: {
            StatusBadge(title: report.pillTitle + unpaired,
                        symbol: report.method == .asrAnchored ? "waveform" : "arrow.left.and.right", tone: tone)
        }
        .buttonStyle(.plain)
        .help("Show JP CC pairing details, Offset Nudge and Re-pair")
        .accessibilityLabel("JP CC alignment: \(report.pillTitle + unpaired)")
        .popover(isPresented: $showJPCCAlignment, arrowEdge: .bottom) {
            JPCCAlignmentPopover()
                .environment(model)
        }
    }

    private var optionalAIAssist: some View {
        FullRowDisclosure(
            "Optional AI Assist",
            help: "Show tools for transcription, translation, Romanization, conflict judging and line polish",
            isExpanded: $showAIAssist
        ) {
            if showAIAssist {
                let busy = model.isSubCompareBusy || model.subComparePolishingRowID != nil
                // 12-13: JP CC may stay attached; the transcript then anchors Tier A pairing.
                let hasJPCC = !model.subCompareOriginalCCCues.isEmpty && !model.subCompareOriginalCCIsTranscript
                let canTranscribe = model.subCompareOriginalCCCues.isEmpty || hasJPCC
                AdaptiveRow(wraps: isNarrow) {
                    if model.subCompareVideoURL != nil && canTranscribe {
                        EpisodeLanguageHintPicker(tag: model.subCompareAudioLanguageTag,
                                                  selection: Bindable(model).subCompareSTTLanguageOverride)
                            .disabled(busy)
                    }
                    Button("Transcribe Audio", systemImage: "waveform") {
                        model.transcribeSubCompareJPAudio()
                    }
                    .disabled(busy || model.subCompareVideoURL == nil || !canTranscribe)
                    .help(hasJPCC
                        ? "Transcribe attached audio to anchor JP CC pairing (Tier A). Your JP CC stays attached."
                        : "Transcribe attached audio when no CC is available. Translation is separate.")

                    Button("Translate & Romanize", systemImage: "character.book.closed") {
                        model.enrichSubCompareReference()
                    }
                    .disabled(busy || model.subCompareOriginalCCCues.isEmpty)
                    .help("Generate Romaji and an English reference from CC or STT using the configured engines")
                    if model.subCompareHasReferenceLayers {
                        layerTogglePill("Romaji", isOn: Bindable(model).subCompareShowRomaji, help: "Show or hide Romanization")
                        layerTogglePill("AI EN", isOn: Bindable(model).subCompareShowAITranslation, help: "Show or hide the English translation")
                    }
                }
                .controlSize(.small)

                AdaptiveRow(wraps: isNarrow) {
                    let judging = model.subCompareJudgeTask != nil
                    let target = try? ConflictJudgeRunner.target(engines: model.engines.configuration, servers: model.engines.remoteServers)
                    Button(judging ? "Cancel AI Judge" : "AI Judge Conflicts", systemImage: judging ? "stop.fill" : "sparkles") {
                        if judging { model.cancelSubCompareJudge() } else { model.judgeSubCompareConflicts() }
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                    .kitMotion(.snappy, value: judging)
                    .disabled(!judging && (busy || !model.canJudgeSubCompareConflicts))
                    .help(judging ? "Cancel conflict judging" : "Judge disagreeing lines in one batch using two or more tracks and aligned JP CC or STT")

                    InfoPopoverButton(
                        title: "AI Conflict Judge",
                        message: "Only Minor Diff and Major Diff rows with aligned CC or STT are judged. The configured model receives candidates, original dialogue, available Romaji, the Show Glossary and one line on either side. One call covers up to 80 conflicts. A non-Latin rationale triggers one corrective retry.\n\nReview picks on each track or apply high-confidence picks to unreviewed lines in one step."
                    )

                    if let target {
                        Text(target.model)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(target.remoteServer?.name ?? target.model)
                    }

                    if !model.subCompareVerdicts.isEmpty {
                        Button("Apply High-Confidence AI Picks", systemImage: "checkmark.seal") {
                            model.applyHighConfidenceSubComparePicks(undoManager: undoManager)
                        }
                        .disabled(busy || !model.hasHighConfidenceSubComparePicks)
                        .help("Apply high-confidence picks to unreviewed, unedited text. Keep timing and undo the batch with ⌘Z.")
                    }
                }
                .controlSize(.small)
            }
        }
    }

    private func filterPill(_ filter: SubCompareFilterMode) -> some View {
        let active = model.subCompareFilter == filter
        return Button {
            model.subCompareFilter = filter
        } label: {
            Text(filter.title)
                .font(.caption.weight(active ? .semibold : .regular))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(active ? Palette.accentText : .secondary)
                .padding(.horizontal, Space.sm)
                .padding(.vertical, Space.xs)
                .background(
                    active ? Palette.accentSoft : Surface.card,
                    in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .strokeBorder(active ? Palette.accent.opacity(0.45) : Surface.hairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .kitMotion(.snappy, value: active)
        .help("Filter comparison rows to \(filter.title.lowercased())")
    }

    private func consistencyWarningsPopover(issues: [MasterConsistencyIssue]) -> some View {
        let policyLabel = model.resolvedSubComparePreset()?.honorificsPolicy.shortTitle ?? HonorificsPolicy.flagMismatches.shortTitle
        return VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.xs) {
                Text("Consistency Warnings (\(issues.count))")
                    .font(.headline)
                    .monospacedDigit()
                Spacer()
                StatusBadge(title: policyLabel, symbol: "character.book.closed", tone: .info)
            }

            Text("Detected mixed honorifics, kinship terms, or Show Glossary spelling drift across Master Track lines.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: Space.sm) {
                    ForEach(issues) { issue in
                        VStack(alignment: .leading, spacing: Space.xs) {
                            HStack(spacing: Space.xs) {
                                Text("#\(issue.rowIndex)")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                Text(SubtitleCue.formatMs(issue.startMs))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                StatusBadge(title: issue.kind.title, symbol: issue.kind.symbol, tone: .warning)
                                Spacer()
                            }

                            Text(issue.title)
                                .font(.callout.weight(.medium))
                                .fixedSize(horizontal: false, vertical: true)

                            Text(issue.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)

                            HStack(spacing: Space.xs) {
                                Button("Jump to Row", systemImage: "arrow.turn.down.right") {
                                    if !model.visibleSubCompareRows.contains(where: { $0.id == issue.rowID }) {
                                        model.subCompareFilter = .all
                                    }
                                    model.subCompareSelectedRowID = issue.rowID
                                    model.seekSubComparePlayer(toRowID: issue.rowID)
                                    showConsistencyPopover = false
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .help("Select row #\(issue.rowIndex) and seek the embedded video player to it")

                                if issue.suggestedLineText != nil {
                                    Button("Apply Fix (\(issue.canonicalLabel))", systemImage: "wand.and.stars") {
                                        model.applySubCompareConsistencyFix(issue, undoManager: undoManager)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.mini)
                                    .help("Replace '\(issue.offendingSnippet)' with '\(issue.canonicalLabel)' on row #\(issue.rowIndex) (⌘Z to undo)")
                                }
                                Spacer()
                            }
                        }
                        .padding(Space.sm)
                        .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                .strokeBorder(Surface.hairline, lineWidth: 1)
                        )
                    }
                }
            }
            .frame(maxHeight: 320)
        }
        .padding(Space.lg)
        .frame(width: 440)
    }

    private func layerTogglePill(_ title: String, isOn: Binding<Bool>, help: String) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            Text(title)
                .font(.caption2.weight(isOn.wrappedValue ? .semibold : .regular))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(isOn.wrappedValue ? Palette.accentText : .secondary)
                .padding(.horizontal, Space.sm)
                .padding(.vertical, Space.xs)
                .background(
                    isOn.wrappedValue ? Palette.accentSoft : Surface.card,
                    in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .strokeBorder(isOn.wrappedValue ? Palette.accent.opacity(0.45) : Surface.hairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .kitMotion(.snappy, value: isOn.wrappedValue)
        .help(help)
    }

    private var timingScoresPopoverMessage: String {
        guard !model.subCompareTrackScores.isEmpty else {
            return "Load subtitle tracks to evaluate timing quality across overlaps, flash cues (<600 ms), reading speed, speech alignment, and video scene cuts."
        }
        let lines = model.subCompareTrackScores.map { score in
            let star = score.slotIndex == model.subCompareRecommendedSlot ? "★ " : ""
            return "\(star)Track \(score.slotIndex + 1) (\(score.label)): \(score.summary)"
        }
        return lines.joined(separator: "\n\n") + "\n\nTip: Click any row's timestamp pill to override timing per line (T1–T4, Auto, ±50 ms nudge, or Set from Playhead)."
    }

    // MARK: - Collapsible Embedded Video Player Pane

    @ViewBuilder
    private var waveformToggles: some View {
        Button {
            model.subCompareShowWaveformStrip.toggle()
        } label: {
            Label(
                model.subCompareShowWaveformStrip ? "Hide Waveform" : "Waveform",
                systemImage: "waveform"
            )
            .font(.caption)
        }
        .buttonStyle(.bordered)
        .controlSize(.mini)
        .help("Show or hide the interactive 8–10 s audio waveform timing strip")

        Button {
            model.magneticTimelinePreferences.showInSubCompare.toggle()
        } label: {
            Label(
                model.magneticTimelinePreferences.showInSubCompare ? "Hide Timeline" : "Timeline",
                systemImage: "rectangle.split.3x1"
            )
            .font(.caption)
        }
        .buttonStyle(.bordered)
        .controlSize(.mini)
        .disabled(!model.subCompareShowWaveformStrip)
        .help("Show or hide the Magnetic Timeline lane under the waveform")
    }

    private var embeddedPlayerSection: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.md) {
                Label(
                    model.subCompareMediaSourceDescriptor?.displayLabel
                        ?? model.subCompareVideoURL?.lastPathComponent
                        ?? "Embedded Video Preview (PsychoFrame)",
                    systemImage: {
                        if let desc = model.subCompareMediaSourceDescriptor, case .bdmvPlaylist = desc.kind {
                            return "opticaldisc.fill"
                        }
                        return "play.rectangle.fill"
                    }()
                )
                .font(.callout.weight(.medium))
                .lineLimit(1)
                .truncationMode(.middle)

                Spacer(minLength: Space.sm)

                Toggle("Auto-Play on Select", isOn: Bindable(model).subCompareAutoPlayOnSelect)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .help("Automatically play the embedded video whenever you select a comparison row")

                if !model.subCompareSceneCutMs.isEmpty {
                    StatusBadge(
                        title: "\(model.subCompareSceneCutMs.count) Scene Cuts",
                        symbol: "scissors",
                        tone: .neutral
                    )
                    .help("Cached FFmpeg scene-change boundaries used for timing quality scoring and Auto-Timing ±150 ms snapping")
                }

                if model.subCompareHasWaveformMedia {
                    HStack(spacing: Space.xs) {
                        if isNarrow {
                            waveformToggles.labelStyle(.iconOnly)
                        } else {
                            waveformToggles
                        }

                        InfoPopoverButton(
                            title: "Interactive Audio Waveform & Shot-Cut Snapping",
                            message: "Displays an 8–10 second audio envelope centered on the active cue with dimmed neighbor spans, red dashed FFmpeg shot-cut lines, and the live PsychoFrame playhead.\n\n• Drag the left/right handles to re-time the cue (commits as a single ⌘Z-undoable manual override).\n• Handles magnetically snap to shot-cut markers within ±120 ms — hold Option while dragging to bypass snapping.\n• Click anywhere on the waveform to seek embedded video.\n• Detailed adds 1.5–12 s zoom, a time ruler, Peak + RMS bars or a Spectrum view, and a 1×–4× visual boost that never changes playback volume. Super Detailed adds a Japanese / Romaji interval lane — click an interval to audition it."
                        )
                    }
                }
            }

            PsychoFramePlayerView(
                controller: model.subComparePlayer,
                activeCueStartMs: selectedRow?.masterStartMs,
                activeCueEndMs: selectedRow?.masterEndMs,
                onSetStartFromPlayhead: { ms in
                    model.setSubCompareRowStartFromPlayhead(ms, undoManager: undoManager)
                },
                onSetEndFromPlayhead: { ms in
                    model.setSubCompareRowEndFromPlayhead(ms, undoManager: undoManager)
                },
                onAttachVideo: {
                    pickVideoFile()
                },
                viewportHeight: usesCompactPlayer ? compactVideoHeight : LayoutMetric.compactVideoMaxHeight,
                isCompact: usesCompactPlayer
            )

            if model.subCompareShowWaveformStrip,
               model.subCompareHasWaveformMedia,
               let row = selectedRow
            {
                WaveformStripHost(row: row, preview: preview)
                    .id(model.subCompareSessionID)
            }
        }
        .padding(.horizontal, Space.margin)
        .padding(.vertical, playerSectionPadding)
    }

    // MARK: - Comparison Rows List

    private var comparisonRowsList: some View {
        let picked = model.lineSelection.ids
        let combineIssue = model.subCompareCombineIssue
        let repeated = Set(nearDuplicates.flatMap(\.ids))
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Space.md) {
                    ForEach(visibleRows) { row in
                        SubCompareRowCard(
                            row: row,
                            focusedRowID: $focusedRowID,
                            signReason: model.reviewSourceInfo(for: row).sign,
                            tracks: model.subCompareTracks,
                            verdict: model.subCompareVerdicts[row.id],
                            showAIAssist: showAIAssist,
                            isSelected: model.subCompareSelectedRowID == row.id || picked.contains(row.id),
                            isNearDuplicate: repeated.contains(row.id),
                            combineCount: picked.contains(row.id) ? picked.count : 1,
                            combineIssue: picked.contains(row.id) ? combineIssue : nil,
                            isNarrow: isNarrow,
                            showOriginalCC: model.subCompareShowOriginalCC,
                            showRomaji: model.subCompareShowRomaji,
                            showAITranslation: model.subCompareShowAITranslation,
                            suggestions: model.subComparePolishSuggestions[row.id] ?? [],
                            isPolishing: model.subComparePolishingRowID == row.id,
                            undoManager: undoManager,
                            onSelect: { model.clickSubCompareRow(row.id, in: visibleRows.map(\.id)) },
                            onRequestSplit: { targetRow in
                                model.openSplit(targetRow)
                            }
                        )
                        .id(row.id)
                    }
                }
                .gridProbe("sub-compare-rows", area: "page")
                .padding(.horizontal, Space.margin)
                .padding(.vertical, Space.md)
            }
            .onChange(of: model.subCompareSelectedRowID, initial: false) { _, newID in
                guard let newID else { return }
                withAnimation(KitMotion.smooth.animation(reduceMotion: reduceMotion)) {
                    proxy.scrollTo(newID, anchor: .center)
                }
            }
        }
    }

    // MARK: - Empty States & Banners

    private var emptyWorkspaceState: some View {
        ContentUnavailableView {
            Label("Compare Up to 4 Subtitle Tracks", systemImage: "square.split.2x2")
        } description: {
            Text("Drop .srt, .ass, .ssa, or .vtt files here to compare words side by side and edit the Master Track. Video and AI are optional.")
        } actions: {
            HStack(spacing: Space.sm) {
                Button("Add Subtitle Tracks…", systemImage: "plus.rectangle.on.rectangle") {
                    pickSubtitleTrackFiles()
                }
                .buttonStyle(.borderedProminent)
                .help("Open subtitle files to compare side by side")

                if model.activeExportJob() != nil {
                    Button("Import Active Extraction Job", systemImage: "tray.and.arrow.down") {
                        _ = model.importActiveJobAsSubCompareTrack()
                    }
                    .buttonStyle(.bordered)
                    .help("Import cues from the current extraction job into Track 1")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .gridProbe("sub-compare-rows", area: "page")
    }

    private var filteredEmptyState: some View {
        ContentUnavailableView {
            Label("No Matching Comparison Rows", systemImage: "line.3.horizontal.decrease.circle")
        } description: {
            Text("No rows match the active filter or search query.")
        } actions: {
            Button("Show All Rows") {
                model.subCompareFilter = .all
                model.searchText = ""
            }
            .buttonStyle(.bordered)
            .help("Reset filter and search query to show all aligned rows")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .gridProbe("sub-compare-rows", area: "page")
    }

    private func realignmentMessage(_ summary: SubCompareRealignmentSummary) -> String {
        let matched = summary.preservedEditCount
        let retained = summary.unmatchedRetainedCount
        var message = "Realigned \(summary.totalRowCount) \(summary.totalRowCount == 1 ? "row" : "rows")."
        if matched > 0 {
            message += " Kept edits on \(matched) \(matched == 1 ? "row" : "rows")."
        }
        if retained > 0 {
            message += " Kept \(retained) unmatched \(retained == 1 ? "row" : "rows") for review."
        }
        return message
    }

    private func inlineBanner(message: String, isError: Bool, dismiss: @escaping () -> Void) -> some View {
        HStack(spacing: Space.sm) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .foregroundStyle(isError ? Surface.danger : Surface.info)
            Text(message)
                .font(.caption)
                .foregroundStyle(.primary)
                .lineLimit(2)
                .help(message)
            Spacer(minLength: Space.sm)
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss message")
            .help("Dismiss message")
        }
        .padding(.horizontal, Space.margin)
        .padding(.vertical, Space.sm)
        .background(isError ? Surface.dangerFill : Surface.infoFill)
    }

    // MARK: - File Pickers & Drag-and-Drop

    private func pickSubtitleTrackFiles(preferredSlot: Int? = nil) {
        let panel = NSOpenPanel()
        panel.title = "Select Subtitle Track(s)"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = preferredSlot == nil
        panel.allowedContentTypes = SubtitleFileParser.supportedExtensions.compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK {
            for (offset, url) in panel.urls.enumerated() {
                let targetSlot = offset == 0 ? preferredSlot : nil
                if !model.addSubCompareTrack(from: url, preferredSlot: targetSlot) {
                    break
                }
            }
        }
    }

    private func pickVideoFile() {
        let panel = NSOpenPanel()
        panel.title = "Attach Video for Embedded Preview"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        let videoExts = ["mkv", "mp4", "m4v", "mov", "m2ts", "ts", "vob", "webm"]
        panel.allowedContentTypes = videoExts.compactMap { UTType(filenameExtension: $0) } + [.movie]
        if panel.runModal() == .OK, let url = panel.url {
            model.attachVideoToSubCompare(url: url)
        }
    }

    private func pickOriginalCCFile() {
        let panel = NSOpenPanel()
        panel.title = "Load Original-Language Closed Captions (JP / CJK / KO)"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = SubtitleFileParser.supportedExtensions.compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK, let url = panel.url {
            model.attachExternalOriginalCC(url: url)
        }
    }

    private func restoreLiveTiming() {
        guard showingSuggested else { return }
        showingSuggested = false
        model.activateSubCompareMasterSubtitleSlot()
    }

    private func preview(_ cueRange: ClosedRange<Int>, suggestion: ClosedRange<Int>?) {
        let player = model.subComparePlayer
        guard player.loadedVideoURL != nil else { return }
        if let suggestion, let row = selectedRow {
            model.refreshSubCompareLiveSubtitles(preview: (row.id, suggestion))
            showingSuggested = true
        } else {
            restoreLiveTiming()
        }
        let target = suggestion ?? cueRange
        player.playRange(
            startMs: target.lowerBound,
            endMs: max(target.lowerBound + 100, target.upperBound),
            preRollMs: 1_500,
            loop: false
        )
    }

    private func triage(_ key: ReviewKey) -> Bool {
        guard let id = model.subCompareSelectedRowID, let i = positions[id] else { return false }
        let row = visibleRows[i]
        switch key {
        case .step(let delta):
            let next = min(max(0, i + delta), visibleRows.count - 1)
            model.seekSubComparePlayer(toRowID: visibleRows[next].id)
        case .conflict(let delta):
            _ = model.jumpToSubCompareConflict(direction: delta)
        case .play:
            guard model.canPlaySubCompareSectionAudio else { return false }
            restoreLiveTiming()
            model.toggleSubCompareSectionPlayback(.audioOnly, rowID: row.id)
        case .playAV:
            guard model.canPlaySubCompareSectionVideo else { return false }
            restoreLiveTiming()
            model.toggleSubCompareSectionPlayback(.audioVideo, rowID: row.id)
        case .text:
            if !row.userApprovedText { model.toggleSubCompareTextApproval(rowID: row.id, undoManager: undoManager) }
        case .timing:
            if !row.userApprovedTiming { model.toggleSubCompareTimingApproval(rowID: row.id, undoManager: undoManager) }
        case .bookmark: model.toggleSubCompareBookmark(rowID: row.id, undoManager: undoManager)
        case .track(let digit):
            guard row.cells[digit - 1] != nil else { return false }
            model.selectTrackForSubCompareRow(rowID: row.id, slot: digit - 1, undoManager: undoManager)
        case .edit: focusedRowID = row.id
        case .verify, .toggleAB, .side, .arrow, .frame, .frameEdge, .clearSelection: return false
        }
        return true
    }

    private func formatSignedMs(_ ms: Int) -> String {
        ms >= 0 ? "+\(ms)ms" : "\(ms)ms"
    }
}

/// Clears section playback state once a clip ends at `endMs` or the A/V range auto-pauses.
private struct SectionPlaybackFinishObserver: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content
            .onChange(of: model.subComparePlayer.isPlaying) { _, playing in
                if playing { model.subCompareVideoDidStart() } else { model.subCompareSectionDidFinish(.audioVideo) }
            }
            .onChange(of: model.audioClipPlayer.isPlaying) { _, playing in
                if !playing { model.subCompareSectionDidFinish(.audioOnly) }
            }
    }
}

private struct WaveformRequest: Equatable {
    let session: UUID
    let row: UUID?
    let start: Int?
    let end: Int?
    let video: URL?
    let enabled: Bool
    let audioTrackID: Int?
    let audioTrackRevision: Int
    let peaksTrackIndex: Int?
    let peaksCount: Int

    init(model: AppModel) {
        let selected = model.subCompareSelectedRow
        session = model.subCompareSessionID
        row = selected?.id
        start = selected?.masterStartMs
        end = selected?.masterEndMs
        video = model.subCompareVideoURL
        enabled = model.subCompareShowWaveformStrip
        audioTrackID = model.subComparePlayer.selectedAudioTrackID
        audioTrackRevision = model.subComparePlayer.audioTrackChangeRevision
        peaksTrackIndex = model.subComparePlayer.audioPeaks?.trackIndex
        peaksCount = model.subComparePlayer.audioPeaks?.buckets.count ?? 0
    }
}

private struct WaveformStripHost: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let row: SubCompareRow
    let preview: (ClosedRange<Int>, ClosedRange<Int>?) -> Void
    @State private var suggestions: [UUID: ClosedRange<Int>] = [:]
    /// 12-12: the strip's exact visible axis and (expanded) Peak + RMS window, mirrored by the lane.
    @State private var axis: WaveformViewport?
    @State private var axisWindow: AudioWaveformDetailWindow?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            strip
            if model.magneticTimelinePreferences.showInSubCompare, let axis {
                magneticLane(axis: axis)
            }
        }
    }

    private func magneticLane(axis: WaveformViewport) -> some View {
        let rowID = row.id
        return MagneticTimelineView(
            cues: model.subCompareMagneticCues,
            viewport: axis,
            selectedCueID: rowID,
            snapContext: MagneticSnapContext(
                shotCutMs: model.subCompareSceneCutMs,
                chapterBoundaryMs: MagneticSnapContext.chapterBoundaries(model.subCompareChapters)
            ),
            settings: Bindable(model).magneticTimelinePreferences.snap,
            speechSource: MagneticSpeechSource(
                identity: model.subComparePCMSource.identity,
                window: axisWindow,
                load: { [model] in try await model.loadSubCompareDetailWindow(for: $0) }
            ),
            playbackController: model.subComparePlayer,
            showHeatmap: Bindable(model).magneticTimelinePreferences.showTimingHeatmap,
            onSelect: { [model] in model.seekSubComparePlayer(toRowID: $0) },
            onSeek: { [model] in model.seekAndAuditionSubCompare(atMs: $0, rowID: rowID) },
            onCommit: { [model, undoManager] updates, mode in
                model.applySubCompareMagneticTimingEdits(updates, mode: mode, undoManager: undoManager)
            }
        )
    }

    private var strip: some View {
        AudioWaveformStripView(
            window: model.subCompareWaveformWindow,
            activeStartMs: row.masterStartMs, activeEndMs: row.masterEndMs,
            playheadMs: -1,
            sceneCutMs: model.subCompareSceneCutMs,
            neighborSpans: model.subCompareNeighborSpans(for: row.id),
            isLoading: model.isLoadingSubCompareWaveform, errorMessage: model.subCompareWaveformError,
            onSeek: { model.subComparePlayer.seek(toMs: $0, exact: true) },
            onCommitTiming: { start, end in
                model.applySubCompareRowTimingOverride(
                    rowID: row.id, source: .manual, customStartMs: start, customEndMs: end, undoManager: undoManager
                )
            },
            playbackController: model.subComparePlayer,
            suggestedRangeMs: suggestions[row.id],
            onPreviewWindow: { _, suggested in
                let original = row.masterStartMs...max(row.masterStartMs, row.masterEndMs)
                preview(original, suggested ? suggestions[row.id] : nil)
            },
            inlinesPreviewButtons: true,
            displayMode: model.subCompareWaveformPreferences.displayMode,
            detail: detailContext,
            onVisibleRangeChange: { viewport, window in
                axis = viewport
                axisWindow = window
            }
        )
        .id(row.id)
        .task(id: WordTimingRequest(
            superDetailed: model.subCompareWaveformPreferences.displayMode.showsIntervalLane,
            revision: model.cacheRevision, tracks: model.subCompareTracks.count
        )) {
            if model.subCompareWaveformPreferences.displayMode.showsIntervalLane {
                model.refreshSubCompareWordTimings()
            }
        }
        .task(id: AuditRequest(revision: model.exportRevision, cuts: model.subCompareBoundaries)) {
            suggestions = [:]
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            let candidates = model.subCompareRows.filter { model.reviewSourceInfo(for: $0).sign == nil }
            let inputs = await BackgroundIO.run {
                candidates.map { item in
                    TimingAuditCueInput(SubCompareCue(
                        id: item.id, index: item.rowIndex, startMs: item.masterStartMs, endMs: item.masterEndMs,
                        text: item.masterText
                    ))
                }
            }
            guard !Task.isCancelled, let results = try? await SubtitleTimingAuditEngine.audit(
                cues: inputs, sceneBoundaries: model.subCompareBoundaries
            ), !Task.isCancelled else { return }
            var ranges: [UUID: ClosedRange<Int>] = [:]
            for result in results where result.hasTimingSuggestion && result.suggestionConfidence != .low {
                ranges[result.id] = result.suggestedStartMs...result.suggestedEndMs
            }
            suggestions = ranges
        }
    }

    private struct AuditRequest: Equatable {
        let revision: UInt64
        let cuts: [SceneCutBoundary]
    }

    private struct WordTimingRequest: Equatable {
        let superDetailed: Bool
        let revision: Int
        let tracks: Int
    }

    /// 12-6b Detailed / Super Detailed hooks: persisted mode, style, boost and script, the shared
    /// zoom span, the padded PCM loaders and click-to-audition on the 12-6a audio-only player.
    private var detailContext: WaveformDetailContext {
        let preferences = Bindable(model).subCompareWaveformPreferences
        let rowID = row.id
        return WaveformDetailContext(
            mode: preferences.displayMode,
            rendererStyle: preferences.rendererStyle,
            boost: preferences.visualBoost,
            script: preferences.intervalScript,
            zoomSpanMs: Bindable(model).subCompareWaveformZoomSpanMs,
            mediaDurationMs: model.subCompareMediaDurationMs,
            mediaIdentity: model.subComparePCMSource.identity,
            cachedWindow: { [model] in model.cachedSubCompareDetailWindow(for: $0) },
            loadWindow: { [model] in try await model.loadSubCompareDetailWindow(for: $0) },
            loadSpectrogram: { [model] in try await model.loadSubCompareSpectrogram(for: $0) },
            intervalLane: { [model] in model.subCompareIntervalLane(for: $0, script: $1) },
            onAuditionInterval: { [model] in
                model.auditionSubCompareInterval(rowID: rowID, startMs: $0.startMs, endMs: $0.endMs)
            },
            tileCache: model.subCompareSpectrogramTiles
        )
    }
}

// MARK: - Track Configuration Popover (Rename, Anchor, ±ms Offset, Remove)

private struct SubCompareTrackConfigPopover: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let track: SubCompareTrack
    let undoManager: UndoManager?
    @State private var draftLabel: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.xs) {
                Circle()
                    .fill(Surface.trackInk(for: track.slotIndex))
                    .frame(width: Space.sm, height: Space.sm)
                Text("Track \(track.slotIndex + 1)")
                    .font(.headline)
                Spacer()
                Text("\(track.cues.count) cues")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Label")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                TextField("Track label", text: $draftLabel)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        model.renameSubCompareTrack(slot: track.slotIndex, label: draftLabel)
                    }
                    .help("Give this subtitle track a clear name (for example, Blu-ray or Fansub A)")
            }

            VStack(alignment: .leading, spacing: Space.xs) {
                HStack {
                    Text("Manual Timing Offset")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(track.manualOffsetMs >= 0 ? "+" : "")\(track.manualOffsetMs) ms")
                        .font(.caption.monospacedDigit())
                }

                HStack(spacing: Space.xs) {
                    Button("-100 ms") {
                        model.setSubCompareManualOffset(slot: track.slotIndex, offsetMs: track.manualOffsetMs - 100, undoManager: undoManager)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Shift this track 100 ms earlier")

                    Button("-25 ms") {
                        model.setSubCompareManualOffset(slot: track.slotIndex, offsetMs: track.manualOffsetMs - 25, undoManager: undoManager)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Shift this track 25 ms earlier")

                    Button("0") {
                        model.setSubCompareManualOffset(slot: track.slotIndex, offsetMs: 0, undoManager: undoManager)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Reset manual offset to 0 ms")

                    Button("+25 ms") {
                        model.setSubCompareManualOffset(slot: track.slotIndex, offsetMs: track.manualOffsetMs + 25, undoManager: undoManager)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Shift this track 25 ms later")

                    Button("+100 ms") {
                        model.setSubCompareManualOffset(slot: track.slotIndex, offsetMs: track.manualOffsetMs + 100, undoManager: undoManager)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Shift this track 100 ms later")
                }
                .disabled(model.subCompareAlignmentTask != nil)

                if track.estimatedOffsetMs != 0 || abs(track.fpsScaleFactor - 1.0) > 0.001 {
                    Text("Auto-estimated: \(track.estimatedOffsetMs >= 0 ? "+" : "")\(track.estimatedOffsetMs) ms · FPS ×\(String(format: "%.4f", track.fpsScaleFactor))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            HStack(spacing: Space.sm) {
                Button {
                    model.renameSubCompareTrack(slot: track.slotIndex, label: draftLabel)
                    model.setSubCompareAnchor(slot: track.slotIndex, undoManager: undoManager)
                    dismiss()
                } label: {
                    Label(
                        track.slotIndex == model.subCompareAnchorSlot ? "Anchor Track" : "Set as Anchor",
                        systemImage: "star.fill"
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(track.slotIndex == model.subCompareAnchorSlot || model.subCompareAlignmentTask != nil)
                .help("Use this track as the baseline Anchor for alignment and inline diff highlighting")

                Spacer()

                Button("Remove", role: .destructive) {
                    model.removeSubCompareTrack(slot: track.slotIndex)
                    dismiss()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Remove this subtitle track from Sub Compare")
            }
        }
        .padding(Space.lg)
        .frame(width: 312)
        .onAppear {
            draftLabel = track.label
        }
        .onDisappear {
            if draftLabel != track.label {
                model.renameSubCompareTrack(slot: track.slotIndex, label: draftLabel)
            }
        }
    }
}

// MARK: - Comparison Row Card (Track Diffs + Reference Layers + Master Editor + AI Polish)

/// Marks one changed word, or the part of it that differs.
private nonisolated struct DiffMark: TextAttribute {
    let isExact: Bool
}

// Draw behind native text runs so soft wraps, punctuation, and explicit line
// breaks stay in the same places as in the cleaned dialogue.
private nonisolated struct DiffMarkRenderer: TextRenderer {
    let radius: CGFloat
    let tint: Color
    let ink: Color
    /// SwiftUI can draw a row before it scrolls in, still in the system's Light or Dark, and it draws the marks
    /// again only when this value changes.
    let colorScheme: ColorScheme

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            // The tint stops at the exact letters, which are easier to read on the plain card.
            var shared: [CGRect] = []
            var wasShared = false
            for run in line {
                let isShared = run[DiffMark.self]?.isExact == false
                if isShared {
                    let bounds = run.typographicBounds.rect
                    if wasShared {
                        shared[shared.count - 1] = shared[shared.count - 1].union(bounds)
                    } else {
                        shared.append(bounds)
                    }
                }
                wasShared = isShared
            }
            for part in shared {
                context.fill(Path(roundedRect: part, cornerRadius: radius), with: .color(tint))
            }
            for run in line {
                if run[DiffMark.self]?.isExact == true {
                    let bounds = run.typographicBounds.rect
                    let bar = CGRect(x: bounds.minX, y: bounds.maxY - 2, width: bounds.width, height: 2)
                    context.fill(Path(bar), with: .color(ink))
                }
                context.draw(run)
            }
        }
    }
}

/// Plain text for what matches, a light tint on the rest of a changed word, and bold red with a bar for the exact difference.
private enum DiffText {
    struct Marks: ViewModifier {
        @Environment(\.colorScheme) private var colorScheme

        func body(content: Content) -> some View {
            content.textRenderer(
                DiffMarkRenderer(radius: Radius.xs, tint: Surface.dangerFill, ink: Surface.danger, colorScheme: colorScheme)
            )
        }
    }

    static func text(_ segments: [SubCompareDiffSegment]) -> Text {
        var result = LocalizedStringKey.StringInterpolation(literalCapacity: 0, interpolationCount: segments.count)
        for segment in segments {
            guard segment.kind != .unchanged else {
                result.appendInterpolation(Text(verbatim: segment.text))
                continue
            }
            // Leave the spaces between changed words plain, including merged cue breaks.
            // A space is marked only when it is the difference itself.
            var remaining = segment.text[...]
            while let first = remaining.first {
                let token = remaining.prefix { $0.isWhitespace == first.isWhitespace }
                let piece = Text(verbatim: String(token))
                if first.isWhitespace && segment.isExact != true {
                    result.appendInterpolation(piece)
                } else if segment.isExact == false {
                    result.appendInterpolation(piece.customAttribute(DiffMark(isExact: false)))
                } else {
                    result.appendInterpolation(
                        piece.bold().foregroundStyle(Surface.danger).customAttribute(DiffMark(isExact: true))
                    )
                }
                remaining = remaining[token.endIndex...]
            }
        }
        return Text(LocalizedStringKey(stringInterpolation: result))
    }
}

private struct SubCompareDiffText: View, Equatable {
    let text: String
    let segments: [SubCompareDiffSegment]

    var body: some View {
        (segments.isEmpty ? Text(verbatim: text) : DiffText.text(segments))
            .modifier(DiffText.Marks())
            .lineSpacing(Space.xs)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(text)
    }
}

private struct SubCompareASSMetadata: View {
    private let fields: [String]
    private let tooltipText: String

    init(track: SubCompareTrack, cell: SubCompareTrackCell) {
        var fields: [String] = []
        var effects: [String] = []
        // Cell indices are one-based cue numbers. A merged cell may have two
        // different styles, actors or sets of effects.
        for index in cell.cueIndices where index > 0 {
            let offset = index - 1
            let cue = track.cues.indices.contains(offset) && track.cues[offset].index == index
                ? track.cues[offset] : track.cues.first { $0.index == index }
            guard let cue, cue.isASSFormat else { continue }
            if let style = cue.styleName?.trimmingCharacters(in: .whitespacesAndNewlines), !style.isEmpty {
                let field = "Style: \(style)"
                if !fields.contains(field) { fields.append(field) }
            }
            if let actor = cue.actorName?.trimmingCharacters(in: .whitespacesAndNewlines), !actor.isEmpty {
                let field = "Actor: \(actor)"
                if !fields.contains(field) { fields.append(field) }
            }
            let descriptor = ASSEffectDescriptor.describe(effectField: cue.effectField, inlineTags: cue.inlineEffectTags)
            if descriptor.hasEffects, let summary = descriptor.tooltipText, !effects.contains(summary) {
                effects.append(summary)
            }
        }
        self.fields = fields
        tooltipText = effects.joined(separator: "\n")
    }

    var body: some View {
        if !fields.isEmpty || !tooltipText.isEmpty {
            VStack(alignment: .leading, spacing: Space.xs) {
                if !fields.isEmpty {
                    Text(verbatim: fields.joined(separator: " · "))
                }
                if !tooltipText.isEmpty {
                    Text("Effects: Yes")
                        .help(tooltipText)
                        .accessibilityHint(tooltipText)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

private struct SubCompareTimes: View {
    let cell: SubCompareTrackCell
    let comparisons: [SubCompareTimestampMatch]

    var body: some View {
        let otherStarts = comparisons.filter { !$0.startMatches }.map(\.baselineStartMs)
        let otherEnds = comparisons.filter { !$0.endMatches }.map(\.baselineEndMs)
        let start = timestamp(cell.startMs, differsFrom: otherStarts)
        let end = timestamp(cell.endMs, differsFrom: otherEnds)
        let summary = comparisons.isEmpty
            ? "No other aligned cue to compare."
            : "Start \(otherStarts.isEmpty ? "matches" : "differs"). End \(otherEnds.isEmpty ? "matches" : "differs"). Matches allow up to \(SubCompareTimestampMatch.defaultTimestampMatchToleranceMs) ms."
        Text("\(start) --> \(end)")
            .modifier(DiffText.Marks())
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .help(summary)
            .accessibilityHint(summary)
    }

    private func timestamp(_ ms: Int, differsFrom others: [Int]) -> Text {
        let time = SubtitleCue.formatMs(ms)
        guard !comparisons.isEmpty else { return Text(verbatim: time) }
        guard !others.isEmpty else { return Text(verbatim: time).foregroundStyle(Surface.success) }
        return DiffText.text(SubCompareWordDiff.compareTime(time, to: others.map(SubtitleCue.formatMs)))
    }
}

private struct SubCompareRowCard: View {
    @Environment(AppModel.self) private var model

    let row: SubCompareRow
    let focusedRowID: FocusState<UUID?>.Binding
    let signReason: String?
    let tracks: [SubCompareTrack]
    let verdict: WorkerConflictVerdict?
    let showAIAssist: Bool
    let isSelected: Bool
    let isNearDuplicate: Bool
    let combineCount: Int
    let combineIssue: CueCoalescingEngine.CombineIssue?
    let isNarrow: Bool
    let showOriginalCC: Bool
    let showRomaji: Bool
    let showAITranslation: Bool
    let suggestions: [LinePolishSuggestion]
    let isPolishing: Bool
    let undoManager: UndoManager?
    let onSelect: () -> Void
    var onRequestSplit: ((SubCompareRow) -> Void)? = nil

    @State private var showTimingPopover: Bool = false

    private var confidence: Stage2ConfidenceTier? { row.textConfidence(verdict: verdict) }

    private var masterDurationMs: Int {
        max(1, row.masterEndMs - row.masterStartMs)
    }

    private var masterCharCount: Int {
        row.masterText.replacingOccurrences(of: "\n", with: "").count
    }

    private var masterCPS: Double {
        Double(masterCharCount) / (Double(masterDurationMs) / 1000.0)
    }

    private var hasVisibleReference: Bool {
        (showOriginalCC && !row.originalCC.isEmpty)
            || (showRomaji && !row.romaji.isEmpty)
            || (showAITranslation && !row.aiTranslation.isEmpty)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)

        VStack(alignment: .leading, spacing: Space.sm) {
            rowHeaderBar

            if hasVisibleReference {
                referenceSubBar
            }

            candidateTracksStrip
                .gridProbe("candidates-\(row.rowIndex)", area: "compare-\(row.rowIndex)")

            masterEditorStrip
                .gridProbe("master-\(row.rowIndex)", area: "compare-\(row.rowIndex)")
        }
        .padding(Space.lg)
        .gridArea("compare-\(row.rowIndex)", inset: Space.lg)
        .background(isSelected ? Surface.cardHover : Surface.card, in: shape)
        .overlay { shape.strokeBorder(Surface.hairline, lineWidth: 1) }
        .kitConfidenceOutline(confidence)
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
    }

    // MARK: - Row Header

    /// Audio-only clip (Space) and audio + video section (⇧Space). Each pauses the other.
    private var sectionPlayButtons: some View {
        let audioPlaying = model.isSubCompareSectionPlaying(.audioOnly, rowID: row.id)
        let videoPlaying = model.isSubCompareSectionPlaying(.audioVideo, rowID: row.id)
        return HStack(spacing: Space.xs) {
            Button {
                model.toggleSubCompareSectionPlayback(.audioOnly, rowID: row.id)
            } label: {
                Image(systemName: audioPlaying ? "pause.fill" : "play.fill")
                    .font(.caption2)
            }
            .disabled(!model.canPlaySubCompareSectionAudio)
            .help(audioPlaying ? "Pause audio clip (Space)" : "Play audio clip (Space)")
            .accessibilityLabel(audioPlaying ? "Pause audio clip" : "Play audio clip")

            Button {
                model.toggleSubCompareSectionPlayback(.audioVideo, rowID: row.id)
            } label: {
                Image(systemName: videoPlaying ? "pause.rectangle" : "play.rectangle")
                    .font(.caption2)
            }
            .disabled(!model.canPlaySubCompareSectionVideo)
            .help(videoPlaying ? "Pause audio & video section (⇧Space)" : "Play audio & video section (⇧Space)")
            .accessibilityLabel(videoPlaying ? "Pause audio and video section" : "Play audio and video section")
        }
        .buttonStyle(.bordered)
        .controlSize(.mini)
        .kitMotion(.snappy, value: audioPlaying || videoPlaying)
    }

    private var rowHeaderBar: some View {
        AdaptiveRow(wraps: isNarrow) {
            Text("#\(row.rowIndex)")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)

            if row.needsRealignmentReview {
                StatusBadge(title: "Review Alignment", symbol: "exclamationmark.triangle", tone: .warning)
                    .accessibilityLabel("Unmatched Master row. Review alignment.")
                    .help("This edit had no unique source match. Check the Master text and timing.")
            } else {
                rowStatusBadge
            }
            if isNearDuplicate { NearDuplicateMark() }
            ReviewBookmarkButton(marked: row.isBookmarked) {
                model.toggleSubCompareBookmark(rowID: row.id, undoManager: undoManager)
            }
            CueLockControls(
                locks: row.cueLocks,
                onToggleTextLock: { model.toggleSubCompareRowTextLock(rowID: row.id, undoManager: undoManager) },
                onToggleTimingLock: { model.toggleSubCompareRowTimingLock(rowID: row.id, undoManager: undoManager) }
            )
            TranslatorNoteCueButton(
                projectID: model.subCompareSessionID,
                cueID: row.id,
                startMs: row.masterStartMs,
                endMs: row.masterEndMs,
                cueIndex: row.rowIndex,
                customUndoManager: undoManager
            )
            RenderedWidthOverflowPill(report: model.renderedWidthReport(for: row))
            if let signReason { ReviewSignTag(reason: signReason) }

            Button {
                showTimingPopover = true
            } label: {
                HStack(spacing: Space.xs) {
                    Image(systemName: "clock")
                        .font(.caption2)
                    Text("\(SubtitleCue.formatMs(row.masterStartMs)) → \(SubtitleCue.formatMs(row.masterEndMs))")
                        .font(.caption.monospacedDigit())
                    Text("· \(row.timingSource.shortLabel)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Palette.accentText)
                }
                .padding(.horizontal, Space.sm)
                .padding(.vertical, Space.xs)
                .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .strokeBorder(Surface.hairline, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .help("Inspect or override this row's Master timing (T1–T4, Auto, ±50 ms nudge, or Set from Playhead)")
            .popover(isPresented: $showTimingPopover, arrowEdge: .bottom) {
                SubCompareTimingOverridePopover(row: row, tracks: tracks, undoManager: undoManager)
                    .environment(model)
            }

            sectionPlayButtons

            if !isNarrow { Spacer(minLength: Space.sm) }

            Button {
                model.toggleSubCompareRowReviewed(rowID: row.id)
            } label: {
                Label(
                    row.isReviewed ? "Reviewed" : "Mark Reviewed",
                    systemImage: row.isReviewed ? "checkmark.circle.fill" : "circle"
                )
                .font(.caption.weight(row.isReviewed ? .semibold : .regular))
                .foregroundStyle(row.isReviewed ? Surface.success : .secondary)
            }
            .buttonStyle(.plain)
            .help("Toggle whether this row's Master subtitle line is finalized")

            Menu {
                Button("Split Cue…") {
                    if let onRequestSplit {
                        onRequestSplit(row)
                    } else {
                        model.splitSubCompareRow(rowID: row.id, undoManager: undoManager)
                    }
                }
                Button(CombineLinesCopy.title(selected: combineCount)) {
                    model.combineSubCompareLines(at: row.id, undoManager: undoManager)
                }
                .disabled(combineIssue != nil)
                MarkSongButtons { model.markSelectionAsSong($0, at: row.id, undoManager: undoManager) }
                Divider()
                Button("Delete Row", role: .destructive) {
                    model.deleteSubCompareRow(rowID: row.id, undoManager: undoManager)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Split, combine, or delete this Master Track row")
        }
    }

    private var rowStatusBadge: some View {
        let config: (symbol: String, tone: StatusTone) = switch row.status {
        case .identical: ("equal.circle.fill", .ready)
        case .minorDiff: ("exclamationmark.circle", .info)
        case .majorDiff: ("exclamationmark.triangle.fill", .warning)
        case .missingInTrack: ("minus.circle.fill", .error)
        }
        return StatusBadge(title: row.status.title, symbol: config.symbol, tone: config.tone)
    }

    // MARK: - Original-Language Reference Sub-Bar

    private var referenceSubBar: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            if showOriginalCC && !row.originalCC.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                    Text("ORIG")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Surface.info)
                        .frame(width: 48, alignment: .leading)
                    if !row.speakerLabel.isEmpty {
                        StatusBadge(title: row.speakerLabel, symbol: "person.wave.2", tone: .info)
                            .help(row.reconciliationTooltip.isEmpty ? "Speaker \(row.speakerLabel)" : row.reconciliationTooltip)
                    }
                    Text(row.originalCC)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                    Spacer(minLength: 0)
                }
            }
            if showRomaji && !row.romaji.isEmpty {
                referenceRow(label: "ROMAJI", text: row.romaji, tone: Palette.accentText)
            }
            if showAITranslation && !row.aiTranslation.isEmpty {
                referenceRow(label: "AI EN", text: row.aiTranslation, tone: Surface.success)
            }
        }
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xs)
        .background(Surface.infoFill.opacity(0.45), in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
    }

    private func referenceRow(label: String, text: String, tone: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(tone)
                .frame(width: 48, alignment: .leading)
            Text(text)
                .font(.caption)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }

    // MARK: - Side-by-Side Candidate Track Cards

    private var candidateTracksStrip: some View {
        HStack(alignment: .top, spacing: Space.sm) {
            ForEach(tracks) { track in
                candidateTrackCard(for: track)
            }
        }
    }

    private func timestampComparisons(for cell: SubCompareTrackCell) -> [SubCompareTimestampMatch] {
        // Use the same fallback anchor as SubCompareWordDiff on rows missing
        // the chosen track. The anchor itself flags a mismatch with any peer.
        let anchor = row.cells[model.subCompareAnchorSlot] ?? row.cells.values.min { $0.slotIndex < $1.slotIndex }
        if let anchor, anchor.slotIndex != cell.slotIndex {
            return [SubCompareTimestampMatch(cell: cell, baseline: anchor)]
        }
        return row.cells.values.compactMap { peer in
            guard peer.slotIndex != cell.slotIndex else { return nil }
            return SubCompareTimestampMatch(cell: cell, baseline: peer)
        }
    }

    private func candidateTrackCard(for track: SubCompareTrack) -> some View {
        let cell = row.cells[track.slotIndex]
        let isPicked = row.selectedTrackSlot == track.slotIndex
        let number = track.slotIndex + 1
        let rationale = verdict.flatMap { pick in
            pick.recommendedTrack == number || pick.mistranslationTracks.contains(number) ? pick.rationale : nil
        }
        let selectionHelp = cell == nil
            ? "No aligned cue in \(track.label) for row #\(row.rowIndex)"
            : "Select Track \(number) (\(track.label)) for Master Track (⌥\(number))" + (rationale.map { "\n" + $0 } ?? "")
        let ink = Surface.trackInk(for: track.slotIndex)
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)

        return Button {
            if cell != nil {
                model.selectTrackForSubCompareRow(rowID: row.id, slot: track.slotIndex, undoManager: undoManager)
                model.seekSubComparePlayer(toRowID: row.id)
            }
        } label: {
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.xs) {
                    Group {
                        if isPicked {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(ink)
                        } else {
                            Circle()
                                .fill(ink)
                                .frame(width: 6, height: 6) // grid: ok micro track dot
                        }
                    }
                    .frame(width: Space.md, alignment: .leading)
                    .accessibilityHidden(true)
                    Text("T\(track.slotIndex + 1) · \(track.label)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(ink)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    Text("⌥\(track.slotIndex + 1)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(Surface.quietText)
                }
                .help(selectionHelp)

                if let cell {
                    if let verdict {
                        judgeBadge(verdict, track: track.slotIndex + 1)
                    }
                    if cell.cueIndices.count > 1 {
                        Text("Merged \(cell.cueIndices.count) split cues")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    SubCompareDiffText(text: cell.text, segments: cell.wordDiff ?? [])
                        .equatable()
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .help(selectionHelp)

                    SubCompareASSMetadata(track: track, cell: cell)

                    SubCompareTimes(cell: cell, comparisons: timestampComparisons(for: cell))
                } else {
                    Text("Missing in Track")
                        .font(.caption)
                        .italic()
                        .foregroundStyle(Surface.quietText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .multilineTextAlignment(.leading)
            .lineLimit(nil)
            .padding(Space.sm)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            // The outline alone shows the pick. A colored fill would take contrast from the diff.
            .background(Surface.card, in: shape)
            .overlay(shape.strokeBorder(isPicked ? ink : Surface.hairline, lineWidth: isPicked ? 2 : 1))
        }
        .buttonStyle(.plain)
        .disabled(cell == nil)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .accessibilityHint(selectionHelp)
    }

    @ViewBuilder
    private func judgeBadge(_ verdict: WorkerConflictVerdict, track: Int) -> some View {
        if verdict.recommendedTrack == track {
            StatusBadge(title: "AI Pick · T\(track)", symbol: "sparkles", tone: .info)
                .help(verdict.rationale)
                .accessibilityHint(verdict.rationale)
        } else if verdict.mistranslationTracks.contains(track) {
            StatusBadge(title: "Mistranslation", symbol: "exclamationmark.triangle", tone: .warning)
                .help(verdict.rationale)
                .accessibilityHint(verdict.rationale)
        }
    }

    // MARK: - Master Track Live Editor & AI Naturalness Polish

    private var masterEditorStrip: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            AdaptiveRow(wraps: isNarrow) {
                Text("Master")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.accentText)

                Text("\(masterCharCount) chars · \(String(format: "%.1f", masterCPS)) CPS")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(signReason == nil && masterCPS > 25 ? Surface.warning : .secondary)

                if !row.aiPolishNote.isEmpty {
                    Text("· \(row.aiPolishNote)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                if !isNarrow { Spacer(minLength: Space.sm) }

                Button {
                    model.toggleSubCompareMasterItalic(rowID: row.id, undoManager: undoManager)
                } label: {
                    Image(systemName: "italic")
                        .font(.caption2)
                }
                .buttonStyle(.bordered)
                .tint(row.masterIsItalic ? Palette.accent : nil)
                .controlSize(.mini)
                .help("Toggle italics on this Master Track line")

                Button {
                    model.toggleSubCompareMasterTopZone(rowID: row.id, undoManager: undoManager)
                } label: {
                    Text("\\an8")
                        .font(.caption2.monospaced())
                }
                .buttonStyle(.bordered)
                .tint(row.masterIsTopZone ? Palette.accent : nil)
                .controlSize(.mini)
                .help("Toggle top-screen alignment (\\an8) on this Master Track line")

                CombineLinesButton(selectedCount: combineCount, issue: combineIssue, keepsFirst: false) {
                    model.combineSubCompareLines(at: row.id, undoManager: undoManager)
                }
                .buttonStyle(.bordered)

                let isDrawing = model.isSubCompareRowVectorDrawing(row)
                Button {
                    model.openDialoguePolisher(forSubCompareRowID: row.id)
                } label: {
                    Label("Polish Line", systemImage: "sparkles")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isDrawing || model.isSubCompareBusy)
                .help(
                    isDrawing
                        ? "Disabled for \\p[1-9] vector drawing cues"
                        : "Open Single-Line AI Dialogue Polisher with 3–5 line context, Japanese ground truth, and character voice memory (⇧⌘P)"
                )

                if showAIAssist {
                    AdaptiveOptionPicker(
                        "Tone",
                        options: SubComparePolishToneHint.allCases,
                        selection: Bindable(model).subComparePolishToneHint,
                        help: "Tone hint sent when asking AI to polish a line"
                    ) { $0.title }
                    .labelsHidden()
                    .frame(width: 132)

                    Button {
                        model.subCompareSelectedRowID = row.id
                        model.askAIToPolishSubCompareRow(rowID: row.id)
                    } label: {
                        Label(
                            isPolishing ? "Polishing…" : "Ask AI to Polish",
                            systemImage: "sparkles"
                        )
                        .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isPolishing || model.isSubCompareBusy)
                    .help("Generate 2–3 natural English subtitle rewrites in English + Romanization only (⇧⌘P)")
                }
            }

            TextField(
                "Final Master subtitle line…",
                text: Binding(
                    get: { row.masterText },
                    set: { model.updateSubCompareMasterText(rowID: row.id, text: $0, undoManager: undoManager) }
                ),
                axis: .vertical
            )
            .textFieldStyle(.roundedBorder)
            .font(.body)
            .lineLimit(1...4)
            .focused(focusedRowID, equals: row.id)
            .help("Edit the final Master subtitle text directly — updates live preview in embedded PsychoFrame")

            KitCueReviewControls(
                confidence: confidence,
                confidenceHelp: verdict?.rationale,
                timingWarning: signReason == nil ? row.timingWarning : nil,
                textApproved: row.userApprovedText,
                timingApproved: row.userApprovedTiming,
                toggleText: { model.toggleSubCompareTextApproval(rowID: row.id, undoManager: undoManager) },
                toggleTiming: { model.toggleSubCompareTimingApproval(rowID: row.id, undoManager: undoManager) }
            )

            if !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(suggestions) { suggestion in
                        Button {
                            model.applySubComparePolishSuggestion(
                                rowID: row.id,
                                suggestion: suggestion,
                                undoManager: undoManager
                            )
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                                StatusBadge(title: suggestion.tone, symbol: "sparkles", tone: .info)
                                VStack(alignment: .leading, spacing: 2) { // grid: ok micro text pairing
                                    Text(suggestion.text)
                                        .font(.callout.weight(.medium))
                                        .foregroundStyle(.primary)
                                        .multilineTextAlignment(.leading)
                                    Text(suggestion.note)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .multilineTextAlignment(.leading)
                                }
                                Spacer(minLength: Space.xs)
                                Text("Apply")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Palette.accentText)
                            }
                            .padding(.horizontal, Space.sm)
                            .padding(.vertical, Space.xs)
                            .background(Palette.accentSoft.opacity(0.55), in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                    .strokeBorder(Palette.accent.opacity(0.35), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .help("Apply this AI polish suggestion to the Master Track (reversible with ⌘Z)")
                    }
                }
                .padding(.top, Space.xs)
            }
        }
    }
}

// MARK: - Per-Row Timing Override Popover (S-033)

private struct SubCompareTimingOverridePopover: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let row: SubCompareRow
    let tracks: [SubCompareTrack]
    let undoManager: UndoManager?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack {
                Text("Row #\(row.rowIndex) Timing Override")
                    .font(.headline)
                Spacer()
                StatusBadge(title: row.timingSource.shortLabel, symbol: "timer", tone: .info)
            }

            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Use Track or Auto Timing")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                HStack(spacing: Space.xs) {
                    ForEach(tracks) { track in
                        let hasCell = row.cells[track.slotIndex] != nil
                        let active = row.timingSource == .track(track.slotIndex)
                        Button("T\(track.slotIndex + 1)") {
                            model.applySubCompareRowTimingOverride(
                                rowID: row.id,
                                source: .track(track.slotIndex),
                                undoManager: undoManager
                            )
                        }
                        .buttonStyle(.bordered)
                        .tint(active ? Palette.accent : nil)
                        .controlSize(.small)
                        .disabled(!hasCell)
                        .help("Copy start and end timestamps from Track \(track.slotIndex + 1) (\(track.label))")
                    }

                    Button("Auto") {
                        model.applySubCompareRowTimingOverride(
                            rowID: row.id,
                            source: .autoTimed,
                            undoManager: undoManager
                        )
                    }
                    .buttonStyle(.bordered)
                    .tint(row.timingSource == .autoTimed ? Palette.accent : nil)
                    .controlSize(.small)
                    .help("Refine this row using speech bounds (-80ms/+200ms) and ±150ms scene-cut snapping")
                }
            }

            VStack(alignment: .leading, spacing: Space.xs) {
                HStack {
                    Text("Start: \(SubtitleCue.formatMs(row.masterStartMs))")
                        .font(.caption.monospacedDigit())
                    Spacer()
                    Button("-50ms") {
                        model.nudgeSubCompareRowTiming(rowID: row.id, deltaStartMs: -50, deltaEndMs: 0, undoManager: undoManager)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Nudge start 50 ms earlier")
                    Button("+50ms") {
                        model.nudgeSubCompareRowTiming(rowID: row.id, deltaStartMs: 50, deltaEndMs: 0, undoManager: undoManager)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Nudge start 50 ms later")
                }

                HStack {
                    Text("End: \(SubtitleCue.formatMs(row.masterEndMs))")
                        .font(.caption.monospacedDigit())
                    Spacer()
                    Button("-50ms") {
                        model.nudgeSubCompareRowTiming(rowID: row.id, deltaStartMs: 0, deltaEndMs: -50, undoManager: undoManager)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Nudge end 50 ms earlier")
                    Button("+50ms") {
                        model.nudgeSubCompareRowTiming(rowID: row.id, deltaStartMs: 0, deltaEndMs: 50, undoManager: undoManager)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Nudge end 50 ms later")
                }
            }

            if model.subCompareVideoURL != nil {
                Divider()
                HStack(spacing: Space.sm) {
                    Button("Set Start from Playhead") {
                        model.subCompareSelectedRowID = row.id
                        model.setSubCompareRowStartFromPlayhead(model.subComparePlayer.currentPlayheadMs(), undoManager: undoManager)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Set start time to current embedded PsychoFrame playhead")

                    Button("Set End from Playhead") {
                        model.subCompareSelectedRowID = row.id
                        model.setSubCompareRowEndFromPlayhead(model.subComparePlayer.currentPlayheadMs(), undoManager: undoManager)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Set end time to current embedded PsychoFrame playhead")
                }
            }

            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .help("Close timing override popover")
            }
        }
        .padding(Space.lg)
        .frame(width: 320)
    }
}

/// 12-6a JP CC pairing details with an explicit Offset Nudge and Re-pair. Pairing runs off the main actor.
private struct JPCCAlignmentPopover: View {
    @Environment(AppModel.self) private var model
    @State private var nudgeMs = 0

    private static let unpairedPreviewLimit = 6

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.sm) {
                Text("JP CC Pairing")
                    .font(.headline)
                Spacer(minLength: Space.sm)
                if model.isSubCompareJPCCPairing {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Pairing JP CC")
                }
            }

            if let report = model.subCompareJPCCReport {
                Text(report.method == .asrAnchored
                     ? "Matched to the Stage 1.5 transcript and its video-locked timestamps, then paired with English rows."
                     : "Shifted by cue activity, re-solved after gaps over 15 s, then paired 1:1, 1:2 or 2:1 in order.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Grid(alignment: .leading, horizontalSpacing: Space.md, verticalSpacing: Space.xs) {
                    detailRow("Method", report.method == .asrAnchored ? "ASR anchor" : "Offset + DP")
                    detailRow("Auto offset", JPCCAlignmentReport.formatSeconds(report.estimatedOffsetMs))
                    if report.segmentCount > 1 { detailRow("Segments", "\(report.segmentCount)") }
                    detailRow("Matched", "\(report.matchedPercent)% of \(report.dialogueCueCount) lines")
                    detailRow("Unpaired", "\(report.unpairedCount) (\(report.nonDialogueCueCount) SDH or signs)")
                }
                .font(.caption.monospacedDigit())
            }

            Divider()

            HStack(spacing: Space.sm) {
                Text("Offset Nudge")
                    .font(.caption.weight(.medium))
                Spacer(minLength: Space.sm)
                TextField("Nudge", value: $nudgeMs, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .font(.caption.monospacedDigit())
                    .frame(width: LayoutMetric.previewSidebarWidth / 2)
                    .accessibilityLabel("Offset Nudge in milliseconds")
                Text("ms")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Stepper("Offset Nudge", value: $nudgeMs, in: -600_000...600_000, step: 100)
                    .labelsHidden()
                    .help("Shift JP CC by 100 ms before re-pairing")
            }
            .controlSize(.small)

            HStack(spacing: Space.sm) {
                Button("Reset") { nudgeMs = 0 }
                    .disabled(nudgeMs == 0)
                    .help("Clear the manual nudge")
                Spacer(minLength: Space.sm)
                Button("Re-pair JP CC", systemImage: "arrow.triangle.2.circlepath") {
                    model.repairSubCompareJPCC(nudgeMs: nudgeMs)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isSubCompareJPCCPairing || model.isSubCompareBusy || model.subComparePolishingRowID != nil)
                .help("Re-run JP CC pairing with the Offset Nudge applied")
            }
            .controlSize(.small)

            let unpaired = model.subCompareJPCCUnpairedCues
            if !unpaired.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Unpaired")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    ForEach(unpaired.prefix(Self.unpairedPreviewLimit)) { cue in
                        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                            Text(SubtitleCue.formatMs(cue.startMs))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Text(cue.text)
                                .font(.caption)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    if unpaired.count > Self.unpairedPreviewLimit {
                        Text("and \(unpaired.count - Self.unpairedPreviewLimit) more")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(Space.lg)
        .frame(width: LayoutMetric.sheetCompact)
        .noInitialFocus()
        .onAppear { nudgeMs = model.subCompareJPCCNudgeMs }
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(.secondary)
            Text(value)
        }
    }
}

private struct DiffPDFSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let visibleIDs: Set<UUID>
    @State private var options: SubComparePDFExportOptions
    @State private var saveTask: Task<Void, Never>?
    @State private var errorMessage: String?

    init(visibleIDs: Set<UUID>, ignoreNoise: Bool) {
        self.visibleIDs = visibleIDs
        // Seed the export from the current filter. Changes here are export-only.
        _options = State(initialValue: SubComparePDFExportOptions(ignorePunctuationAndCasingNoise: ignoreNoise))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.sm) {
                Text("Export Diff PDF").font(.headline)
                InfoPopoverButton(title: "Searchable PDF", message: "Full includes ASS details, confidence and timing. Compact shows changes side by side and marks significant timing differences with an asterisk. Reference columns use only data already in this session.")
            }
            Form {
                AdaptiveOptionPicker("Layout", options: SubComparePDFExportOptions.Mode.allCases, selection: $options.mode,
                                     help: "Choose detailed cards or compact dialogue columns") { $0.rawValue }
                AdaptiveOptionPicker("Palette", options: SubComparePDFExportOptions.Palette.allCases, selection: $options.palette,
                                     help: "Choose Light for printing or Dark for screen reading") { $0.rawValue }
                AdaptiveOptionPicker("Rows", options: SubComparePDFExportOptions.RowScope.allCases, selection: $options.rowScope,
                                     help: "Current Filtered View keeps exactly the rows in the list, including searches and quick filters") { $0.rawValue }
                Toggle("Ignore Punctuation and Casing", isOn: $options.ignorePunctuationAndCasingNoise)
                    .help("Compare words without punctuation or case changes in this PDF")
                Toggle("AI Translation", isOn: $options.includeAITranslation)
                    .disabled(!model.subCompareRows.contains { !$0.aiTranslation.isEmpty })
                    .help("Include the existing AI Translation beside each matching cue")
                Toggle("Romaji", isOn: $options.includeRomaji)
                    .disabled(!model.subCompareRows.contains { !$0.romaji.isEmpty })
                    .help("Include existing Romaji beside each matching cue")
                Toggle("AI Judge picks and reasons", isOn: $options.includeAIJudge)
                    .disabled(options.mode == .condensed || model.subCompareVerdicts.isEmpty)
                    .help("Include existing AI Conflict Judge recommendations in Full mode")
            }
            .formStyle(.grouped)
            .fitsContent()
            .disabled(saveTask != nil)
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(Surface.danger)
            }
            HStack {
                if saveTask != nil { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") {
                    saveTask?.cancel()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .help("Cancel PDF export")
                Button("Save…") {
                    errorMessage = nil
                    saveTask = Task {
                        defer { saveTask = nil }
                        do {
                            if try await model.saveComparisonPDF(options: options, visibleIDs: visibleIDs) {
                                dismiss()
                            }
                        } catch is CancellationError {
                            return
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                }
                .disabled(saveTask != nil || (options.rowScope == .currentFilteredView && visibleIDs.isEmpty))
                .keyboardShortcut(.defaultAction)
                .help("Choose where to save the searchable PDF")
            }
        }
        .padding(Space.margin)
        .frame(width: LayoutMetric.sheetRegular)
        .noInitialFocus()
        .onDisappear { saveTask?.cancel() }
    }
}
