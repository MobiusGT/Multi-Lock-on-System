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
/// - Live keyboard navigation: `⌘↓` / `⌘↑` move cursor directly between cue text editors,
///   `⌘Return` verifies & advances, and `⌥Space` plays/pauses the active cue's audio clip
///   *even while typing inside the text field* without losing cursor position.
struct STTComparePage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Query(sort: \SubtitleCue.index, order: .forward) private var allCues: [SubtitleCue]

    @FocusState private var focusedCueUID: UUID?
    @State private var keyMonitor: Any? = nil
    @State private var inspectingCue: SubtitleCue? = nil
    @State private var inspectedFrame: CGImage? = nil

    private var activeJobCues: [SubtitleCue] {
        guard let jobUID = model.selectedJobUID else { return allCues }
        return allCues.filter { $0.jobUID == jobUID }
    }

    private var alignedCues: [SubtitleCue] {
        let nonNoise = activeJobCues.filter { !$0.isNoise }
        let withSTT = nonNoise.filter { !$0.sttOriginal.isEmpty || !$0.sttRomanized.isEmpty || !$0.sttEnglish.isEmpty }
        let base = withSTT.isEmpty ? nonNoise : withSTT
        guard !model.searchText.isEmpty else { return base }
        return base.filter {
            $0.editedText.localizedStandardContains(model.searchText)
                || $0.engineAText.localizedStandardContains(model.searchText)
                || $0.engineBText.localizedStandardContains(model.searchText)
                || $0.sttOriginal.localizedStandardContains(model.searchText)
                || $0.sttRomanized.localizedStandardContains(model.searchText)
                || $0.sttEnglish.localizedStandardContains(model.searchText)
        }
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
        let verified = alignedCues.filter(\.isVerified).count
        return "\(alignedCues.count) aligned cues • \(verified) verified"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            controlsHeaderBar
                .overlay(alignment: .bottom) { Divider() }

            if model.showFindReplaceBar {
                FindReplaceBarView(
                    jobUID: model.selectedJobUID ?? activeJobCues.first?.jobUID,
                    cues: activeJobCues
                )
                .overlay(alignment: .bottom) { Divider() }
            }

            if alignedCues.isEmpty {
                emptyStateView
            } else if model.sttCompareLayout == .cards {
                cardsScrollView
            } else {
                compactSplitTableView
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .gridArea("page")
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
                .help("Toggle inline Find & Replace bar across this episode (⌥⌘F)")

                Button("Export…", systemImage: "square.and.arrow.up") {
                    model.exportTriggerCount += 1
                }
                .disabled(alignedCues.isEmpty)
                .help("Export .srt, styled .ass, and optional release notes (Command-E)")
            }
        }
        .onAppear {
            if model.selectedCueUID == nil {
                model.selectedCueUID = alignedCues.first?.uid
            }
            installKeyboardMonitor()
        }
        .onDisappear {
            removeKeyboardMonitor()
            model.audioClipPlayer.stop()
        }
        .onChange(of: focusedCueUID) { _, newValue in
            if let newValue {
                model.selectedCueUID = newValue
            }
        }
        .sheet(item: $inspectingCue) { cue in
            fullFrameInspectionSheet(for: cue)
                .task(id: cue.uid) {
                    let uid = cue.uid
                    guard let image = await model.loadFullFrame(for: cue), !Task.isCancelled,
                          inspectingCue?.uid == uid else { return }
                    inspectedFrame = image
                }
        }
    }

    // MARK: - Top Controls Header (Layout Switch + STT Layer Toggle Pills)

    private var controlsHeaderBar: some View {
        HStack(spacing: Space.md) {
            Picker("Layout", selection: Bindable(model).sttCompareLayout) {
                ForEach(STTCompareLayoutMode.allCases) { mode in
                    Label(mode.title, systemImage: mode.symbol).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 264)
            .help("Switch between 4-Layer Cards and Compact Split Table")

            Divider()
                .frame(height: 20)

            HStack(spacing: Space.xs) {
                layerPill("Original STT", symbol: "waveform", isOn: Bindable(model).showSTTOriginal, help: "Show or hide original-language Audio STT row")
                layerPill("Romanized", symbol: "character.phonetic", isOn: Bindable(model).showSTTRomanized, help: "Show or hide phonetic Romaji / Pinyin / RR row")
                layerPill("English STT", symbol: "sparkles", isOn: Bindable(model).showSTTEnglish, help: "Show or hide English translation of Audio STT row")
            }

            Spacer(minLength: Space.sm)

            InfoPopoverButton(
                title: "STT Compare Keyboard Shortcuts",
                message: "Press ⌥Space anytime — even while typing inside a cue's text field — to play or pause that cue's audio clip without losing cursor focus. Use ⌘↓ / ⌘↑ to jump directly between cue text editors, ⌘Return to verify and advance, ⌘I for italics, and ⌘F to search OCR + all 3 STT tracks simultaneously."
            )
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
                .foregroundStyle(isOn.wrappedValue ? Palette.accentText : .secondary)
                .padding(.horizontal, Space.md)
                .padding(.vertical, Space.xs)
                .background(isOn.wrappedValue ? Palette.accentSoft : Surface.card, in: Capsule())
                .overlay(Capsule().strokeBorder(isOn.wrappedValue ? Palette.accent : Surface.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: - 4-Layer Card List View

    private var cardsScrollView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Space.md) {
                    ForEach(alignedCues, id: \.uid) { cue in
                        STTCompareCard(
                            index: cue.index,
                            startMs: cue.startMs,
                            endMs: cue.endMs,
                            cropImage: model.cueCropImage(for: cue),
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
                            isSelected: (focusedCueUID ?? model.selectedCueUID) == cue.uid,
                            isPlayingAudio: model.audioClipPlayer.playingCueUID == cue.uid && model.audioClipPlayer.isPlaying,
                            isEditorFocused: $focusedCueUID,
                            focusID: cue.uid,
                            onSelect: {
                                model.selectedCueUID = cue.uid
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
                                model.splitCue(uid: cue.uid, undoManager: undoManager)
                            },
                            onMergeNext: {
                                model.mergeCueWithNext(uid: cue.uid, undoManager: undoManager)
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
                            }
                        )
                        .id(cue.uid)
                    }
                }
                .gridProbe("stt-cards", area: "page")
                .padding(Space.margin)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .onChange(of: focusedCueUID) { _, target in
                if let target {
                    proxy.scrollTo(target, anchor: .center)
                }
            }
        }
    }

    private func reviewControls(for cue: SubtitleCue) -> KitCueReviewControls {
        KitCueReviewControls(
            cue: cue,
            toggleText: { model.toggleCueTextApproval(uid: cue.uid, undoManager: undoManager) },
            toggleTiming: { model.toggleCueTimingApproval(uid: cue.uid, undoManager: undoManager) }
        )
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
                        compactSplitRow(for: cue)
                    }
                }
            }
            .gridProbe("stt-table", area: "page")
            .padding(Space.margin)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private func compactSplitRow(for cue: SubtitleCue) -> some View {
        let isSelected = (focusedCueUID ?? model.selectedCueUID) == cue.uid
        let hasDivergence = cue.flagReasons.contains(CueFlagReason.sttMeaningDivergence.rawValue)
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)

        return HStack(alignment: .top, spacing: Space.md) {
            // Column 1: Index, Time, Audio Play, Verify
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.xs) {
                    Text("#\(String(format: "%03d", cue.index))")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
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
            model.selectedCueUID = cue.uid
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

    // MARK: - Keyboard-While-Typing Monitor (`⌥Space`, `⌘↓`, `⌘↑`, `⌘Return`)

    private func installKeyboardMonitor() {
        removeKeyboardMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let keyCode = event.keyCode
            let handled = MainActor.assumeIsolated {
                // ⌥Space (keyCode 49): Play/Pause active cue audio clip WITHOUT leaving the text editor or inserting NBSP!
                if keyCode == 49 && flags == [.option] {
                    if let cue = activeFocusedOrSelectedCue() {
                        model.toggleAudioClip(for: cue)
                        return true
                    }
                }

                // ⌘↓ (keyCode 125): Jump cursor directly into next cue's text editor
                if keyCode == 125 && flags == [.command] {
                    jumpFocus(by: 1)
                    return true
                }

                // ⌘↑ (keyCode 126): Jump cursor directly into previous cue's text editor
                if keyCode == 126 && flags == [.command] {
                    jumpFocus(by: -1)
                    return true
                }

                // ⌘Return (keyCode 36): Verify active cue and advance cursor to next cue
                if keyCode == 36 && flags == [.command] {
                    if let cue = activeFocusedOrSelectedCue() {
                        verifyAndJumpNext(cue: cue)
                        return true
                    }
                }

                return false
            }
            return handled ? nil : event
        }
    }

    private func removeKeyboardMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private func activeFocusedOrSelectedCue() -> SubtitleCue? {
        let targetUID = focusedCueUID ?? model.selectedCueUID
        if let targetUID, let match = alignedCues.first(where: { $0.uid == targetUID }) {
            return match
        }
        return alignedCues.first
    }

    private func jumpFocus(by delta: Int) {
        guard !alignedCues.isEmpty else { return }
        let currentUID = focusedCueUID ?? model.selectedCueUID
        if let currentUID, let idx = alignedCues.firstIndex(where: { $0.uid == currentUID }) {
            let nextIdx = min(max(0, idx + delta), alignedCues.count - 1)
            let target = alignedCues[nextIdx].uid
            model.selectedCueUID = target
            focusedCueUID = target
        } else if let first = alignedCues.first?.uid {
            model.selectedCueUID = first
            focusedCueUID = first
        }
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
