import AppKit
import MultiLockOnSystemKit
import SwiftUI
import UniformTypeIdentifiers

/// S-054 Dedicated `Timing Fixer` (`⌘7`) workspace for single-video subtitle timing audit and polish.
/// Strictly honors single-video scope (no 2-audio-file cross-release sync) with zero Cloud AI:
/// - Embedded `PsychoFramePlayerView` + dual-slot live `.ass` Original (A) vs. Suggested (B) swap
/// - `AudioWaveformStripView` with semantic suggested ghost bar and `>= 0.30` major shot-cut markers
/// - `VideoPacketIndex.snapToNearestFrame(ms:)` frame-accurate snapping (with clean fallback while indexing)
/// - Reading-speed presets (17 / 20 / 24 CPS) feeding overlap-free reading leeway (capped at +1,000 ms)
/// - Global Offset (ms) & FPS Rescale with VFR safeguard and live Dry-Run Preview before undoable commit
struct TimingFixerPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    @State private var isDropTargeted: Bool = false
    @State private var showGlobalTools: Bool = false
    @State private var showIgnoredSigns: Bool = false
    /// 12-13: the strip's exact visible axis (compact window or zoomed viewport) and expanded
    /// Peak + RMS window, mirrored pixel-for-pixel by the Magnetic Timeline lane.
    @State private var axis: WaveformViewport?
    @State private var axisWindow: AudioWaveformDetailWindow?

    private var visibleCues: [TimingFixerCueState] {
        model.timingFixerVisibleCueStates
    }

    private var auditMap: [UUID: TimingAuditResult] {
        model.timingFixerAuditByCueID
    }

    private var selectedCueState: TimingFixerCueState? {
        if let id = model.timingFixerSelectedCueID,
           let match = visibleCues.first(where: { $0.id == id })
        {
            return match
        }
        return visibleCues.first ?? model.timingFixerCues.first
    }

    private var selectedAuditResult: TimingAuditResult? {
        selectedCueState.flatMap { auditMap[$0.id] }
    }

    private var selectedSuggestedRange: ClosedRange<Int>? {
        guard let result = selectedAuditResult,
              result.status != .ignoredSign,
              result.hasTimingSuggestion
        else { return nil }
        let snapped = model.frameSnappedSuggestion(for: result)
        guard snapped.endMs > snapped.startMs else { return nil }
        return snapped.startMs...snapped.endMs
    }

    private var subtitleText: String {
        if model.timingFixerCues.isEmpty {
            return "No script loaded"
        }
        let dialogueCount = model.timingFixerDialogueResults.count
        let issueCount = model.timingFixerIssueCount
        let ignoredCount = model.timingFixerIgnoredSignGroups.count
        var parts = [
            model.timingFixerSourceLabel,
            "\(dialogueCount) dialogue",
            "\(issueCount) \(issueCount == 1 ? "issue" : "issues")",
        ]
        if ignoredCount > 0 {
            parts.append("\(ignoredCount) ignored \(ignoredCount == 1 ? "sign" : "signs")")
        }
        return parts.joined(separator: " • ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            controlsDeck
                .overlay(alignment: .bottom) { Divider() }

            if let error = model.timingFixerErrorMessage {
                statusBanner(message: error, isError: true) {
                    model.timingFixerErrorMessage = nil
                }
                .overlay(alignment: .bottom) { Divider() }
            } else if let status = model.timingFixerStatusMessage {
                statusBanner(message: status, isError: false) {
                    model.timingFixerStatusMessage = nil
                }
                .overlay(alignment: .bottom) { Divider() }
            }

            if let drift = model.timingFixerDetectedDrift {
                InlineBanner(
                    symbol: "waveform.path.ecg",
                    title: "Global Timing Drift Detected",
                    detail: "\(drift.summary) (\(drift.matchedPairs) matched speech onsets via local RMS envelope).",
                    tone: .info,
                    actionTitle: "Load into Dry-Run",
                    actionHelp: "Populate Global Offset & FPS Rescale with this detected drift for dry-run inspection"
                ) {
                    model.loadDetectedDriftIntoDryRun()
                    showGlobalTools = true
                }
                .padding(.horizontal, Space.margin)
                .padding(.vertical, Space.sm)
                .overlay(alignment: .bottom) { Divider() }
            }

            if model.timingFixerCues.isEmpty {
                emptyState
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.md) {
                        playerAndWaveformSection

                        globalOffsetAndRescaleSection

                        cueListSection

                        if !model.timingFixerIgnoredSignGroups.isEmpty {
                            ignoredSignsSection
                        }
                    }
                    .padding(Space.margin)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .gridArea("page")
        .navigationTitle(SidebarItem.timingFixer.title)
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
            model.handleSmartDrop(urls: items, from: .timingFixer, undoManager: undoManager)
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                PipelinePresetToolbarMenu()
            }
            ToolbarSpacer(.flexible)
            ToolbarItemGroup {
                Button("Load Subtitles…", systemImage: "doc.text") {
                    pickSubtitleFile()
                }
                .help("Load an .ass, .ssa, .srt, or .vtt file into Timing Fixer")

                Button("Import Job", systemImage: "tray.and.arrow.down") {
                    _ = model.loadTimingFixerFromActiveJob()
                }
                .disabled(model.activeExportJob() == nil)
                .help("Load cues and video from the active extraction job into Timing Fixer")

                Button("Attach Video…", systemImage: "film") {
                    pickVideoFile()
                }
                .help("Attach the matching single video file for PsychoFrame A/B preview, frame snapping, and local waveform audit")

                SmartRewrapToolbarButton(isDisabled: model.timingFixerCues.isEmpty) {
                    model.openTimingRewrap()
                }

                Menu {
                    Button("Export Fixed .ass…", systemImage: "doc.badge.gearshape") {
                        model.exportTimingFixerSubtitles(asASS: true)
                    }
                    .help("Save the fixed cues as a new ASS v4+ script")
                    Button("Export Fixed .srt…", systemImage: "doc.plaintext") {
                        model.exportTimingFixerSubtitles(asASS: false)
                    }
                    .help("Save the fixed cues as a new SubRip file")
                } label: {
                    Label("Export Fixed…", systemImage: "square.and.arrow.up")
                }
                .disabled(model.timingFixerCues.isEmpty)
                .help("Save fixed subtitles to a new .ass or .srt file without overwriting source files")
            }
        }
        .background {
            ReviewKeyMonitor(tab: .timingFixer, handle: triage)
        }
        .onAppear {
            if Store.isOverridden, !model.timingFixerPlayer.isPreviewMode {
                model.timingFixerPlayer.setPreviewState(
                    videoTitle: model.timingFixerVideoURL?.lastPathComponent,
                    currentMs: selectedCueState?.cue.startMs ?? 72_400,
                    durationMs: 1_440_000,
                    isPlaying: false
                )
            }
        }
        .onDisappear {
            model.timingFixerWaveformTask?.cancel()
            model.timingFixerPlayer.pause()
        }
        .task(id: TimingFixerWaveformRequest(model: model, selected: selectedCueState)) {
            guard !Task.isCancelled else { return }
            model.loadTimingFixerWaveformForSelectedCue()
        }
    }

    // MARK: - Top Controls Deck

    private var controlsDeck: some View {
        @Bindable var model = model
        let safeCount = model.timingFixerSafeBatchAcceptCount

        return VStack(alignment: .leading, spacing: Space.sm) {
            WrappingRow(spacing: Space.sm) {
                AdaptiveOptionPicker(
                    "Reading Speed",
                    options: ReadingSpeedPreset.allCases,
                    selection: Binding(
                        get: { model.timingFixerReadingPreset },
                        set: { model.setTimingFixerReadingPreset($0) }
                    ),
                    help: "Target reading speed preset feeding overlap-free reading leeway (capped at +1,000 ms, blocked by major scene cuts and dialogue overlaps)"
                ) { $0.title }
                .labelsHidden()
                .frame(width: 156)

                InfoPopoverButton(
                    title: "Reading Speed & Scene-Cut Guardrails",
                    message: "Relaxed (17 CPS), Standard (20 CPS), and Fast (24 CPS) calculate overlap-free reading leeway up to +1,000 ms in free space. Suggestions never cross dialogue neighbors or major visual scene cuts (score ≥ 0.30). Detected signs and \\p[1-9] vector drawings are excluded automatically."
                )

                AdaptiveOptionPicker(
                    "Pre-roll",
                    options: [1_000, 1_500, 2_000],
                    selection: $model.timingFixerPreRollMs,
                    help: "Pre-roll duration (1.0–2.0 s) before the selected cue during A/B playback preview"
                ) { ms in
                    String(format: "%.1fs pre-roll", Double(ms) / 1_000.0)
                }
                .labelsHidden()
                .frame(width: 112)

                Toggle("Frame Snap", isOn: $model.timingFixerFrameSnapEnabled)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .help("Snap timing edits and suggestions to the nearest presentation-order video frame via PsychoFrame VideoPacketIndex when ready")

                if model.timingFixerVideoURL != nil {
                    StatusBadge(
                        title: model.timingFixerIsPacketIndexReady ? "Frame Index Ready" : "Indexing Frames…",
                        symbol: model.timingFixerIsPacketIndexReady ? "checkmark.seal" : "clock",
                        tone: model.timingFixerIsPacketIndexReady ? .ready : .neutral
                    )
                    .help(
                        model.timingFixerIsPacketIndexReady
                            ? "VideoPacketIndex is ready for exact frame-boundary snapping."
                            : "VideoPacketIndex is building in the background; timing edits fall back cleanly to milliseconds until ready."
                    )
                }

                Picker(
                    "Preview Slot",
                    selection: Binding(
                        get: { model.timingFixerPreviewSlot },
                        set: { model.setTimingFixerPreviewSlot($0) }
                    )
                ) {
                    ForEach(TimingFixerPreviewSlot.allCases) { slot in
                        Text(slot.title).tag(slot)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 212)
                .disabled(model.timingFixerVideoURL == nil || model.timingFixerCues.isEmpty)
                .help("Toggle live PsychoFrame .ass overlay between Original (.primary) and Suggested (.secondary) with zero reparsing (A)")
                .rowTrailing()
            }

            WrappingRow(spacing: Space.sm) {
                Picker("Filter", selection: $model.timingFixerFilter) {
                    ForEach(TimingFixerFilterMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 248)
                .help("Filter dialogue cues by detected timing issues, all dialogue, or bookmarked lines")

                Button {
                    model.acceptAllHighConfidenceTimingFixerSuggestions(undoManager: undoManager)
                } label: {
                    Label(
                        safeCount > 0
                            ? "Accept All High-Confidence (\(safeCount))"
                            : "Accept All High-Confidence",
                        systemImage: "checkmark.circle.badge.questionmark"
                    )
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(safeCount == 0)
                .help("Apply only safe high-confidence snaps and gap closures with zero overlap or scene-cut bleed risk (undoable with ⌘Z)")

                if model.timingFixerIsVFR {
                    StatusBadge(title: "VFR Source", symbol: "exclamationmark.triangle.fill", tone: .warning)
                        .help("Variable Frame Rate video detected. Linear FPS rescaling can drift on VFR sources.")
                }

                Toggle(isOn: Bindable(model).magneticTimelinePreferences.showInTimingFixer) {
                    Label("Timeline", systemImage: "rectangle.split.3x1")
                }
                .toggleStyle(.button)
                .help("Show or hide the Magnetic Timeline lane under the waveform")
                .rowTrailing()

                ClearContentsButton(
                    "Clear Timing Queue", isDisabled: model.timingFixerCues.isEmpty,
                    help: "Unload these lines, their timing suggestions and the video",
                    message: "This unloads \(model.timingFixerCues.count) lines, their timing suggestions and the attached video. "
                        + (model.timingFixerSourceJobUID == nil
                            ? "Timing changes you haven’t exported go too. The subtitle file stays."
                            : "The episode’s cues stay as they are.")
                        + " ⌘Z loads them again."
                ) {
                    model.clearTimingFixerQueue(undoManager: undoManager)
                }
                .rowTrailing()

                InfoPopoverButton(
                    title: "Timing Fixer Shortcuts",
                    message: ReviewKey.timingFixerLegend
                )
            }
        }
        .padding(.horizontal, Space.margin)
        .padding(.vertical, Space.sm)
    }

    // MARK: - Embedded PsychoFrame Player & Interactive Waveform

    private var playerAndWaveformSection: some View {
        let selected = selectedCueState
        let startMs = selected?.cue.startMs ?? 0
        let endMs = max(startMs + 100, selected?.cue.endMs ?? (startMs + 1_000))

        return VStack(alignment: .leading, spacing: Space.sm) {
            PsychoFramePlayerView(
                controller: model.timingFixerPlayer,
                activeCueStartMs: selected?.cue.startMs,
                activeCueEndMs: selected?.cue.endMs,
                onSetStartFromPlayhead: selected.map { cue in
                    { playheadMs in
                        model.commitTimingFixerCueRange(
                            cueID: cue.id,
                            startMs: playheadMs,
                            endMs: max(playheadMs + 150, cue.cue.endMs),
                            undoManager: undoManager
                        )
                    }
                },
                onSetEndFromPlayhead: selected.map { cue in
                    { playheadMs in
                        model.commitTimingFixerCueRange(
                            cueID: cue.id,
                            startMs: min(cue.cue.startMs, max(0, playheadMs - 150)),
                            endMs: playheadMs,
                            undoManager: undoManager
                        )
                    }
                },
                onAttachVideo: { pickVideoFile() }
            )

            AudioWaveformStripView(
                window: model.timingFixerWaveformWindow,
                activeStartMs: startMs,
                activeEndMs: endMs,
                playheadMs: model.timingFixerPlayer.currentPlayheadMs(),
                sceneCutMs: model.timingFixerMajorSceneCutMs,
                neighborSpans: selected.map { neighborSpans(for: $0) } ?? [],
                isLoading: model.isLoadingTimingFixerWaveform,
                errorMessage: model.timingFixerWaveformError,
                onSeek: { ms in
                    model.timingFixerPlayer.seek(toMs: ms, exact: true)
                },
                onCommitTiming: { newStart, newEnd in
                    guard let selected else { return }
                    model.commitTimingFixerCueRange(
                        cueID: selected.id,
                        startMs: newStart,
                        endMs: newEnd,
                        undoManager: undoManager
                    )
                },
                playbackController: model.timingFixerPlayer,
                suggestedRangeMs: selectedSuggestedRange,
                onPreviewWindow: selected.map { cue in
                    { _, isSuggested in
                        model.previewTimingFixerCue(id: cue.id, useSuggested: isSuggested)
                    }
                },
                displayMode: model.timingFixerWaveformPreferences.displayMode,
                detail: waveformDetailContext,
                onVisibleRangeChange: { viewport, window in
                    axis = viewport
                    axisWindow = window
                }
            )
            // Re-anchor the zoomed viewport on each cue, as Sub Compare does per row.
            .id(selected?.id)
            .task(id: WordTimingRequest(
                superDetailed: model.timingFixerWaveformPreferences.displayMode.showsIntervalLane,
                revision: model.cacheRevision, jobUID: model.timingFixerSourceJobUID
            )) {
                if model.timingFixerWaveformPreferences.displayMode.showsIntervalLane {
                    model.refreshTimingFixerWordTimings()
                }
            }

            if model.magneticTimelinePreferences.showInTimingFixer, let laneAxis {
                magneticLane(axis: laneAxis, selectedID: selected?.id)
            }
        }
    }

    /// The strip's reported axis, else the compact window before the first report arrives.
    /// Compact mode hides the lane while its window reloads, as before 12-13.
    private var laneAxis: WaveformViewport? {
        let expanded = model.timingFixerWaveformPreferences.displayMode.isExpanded
        guard let window = model.timingFixerWaveformWindow else { return expanded ? axis : nil }
        return axis ?? WaveformViewport(startMs: window.windowStartMs, spanMs: window.durationMs)
    }

    private struct WordTimingRequest: Equatable {
        let superDetailed: Bool
        let revision: Int
        let jobUID: UUID?
    }

    /// 12-13 Detailed / Super Detailed hooks: persisted Timing Fixer mode, style, boost and script, a
    /// shared zoom span, the padded PCM loader shared with the lane and the shared spectrogram tiles.
    private var waveformDetailContext: WaveformDetailContext {
        let preferences = Bindable(model).timingFixerWaveformPreferences
        return WaveformDetailContext(
            mode: preferences.displayMode,
            rendererStyle: preferences.rendererStyle,
            boost: preferences.visualBoost,
            script: preferences.intervalScript,
            zoomSpanMs: Bindable(model).timingFixerWaveformZoomSpanMs,
            mediaDurationMs: model.timingFixerMediaDurationMs,
            mediaIdentity: model.timingFixerPCMSource.identity,
            cachedWindow: { [model] in model.cachedTimingFixerDetailWindow(for: $0) },
            loadWindow: { [model] in try await model.loadTimingFixerDetailWindow(for: $0) },
            loadSpectrogram: { [model] in try await model.loadTimingFixerSpectrogram(for: $0) },
            intervalLane: { [model] in model.timingFixerIntervalLane(for: $0, script: $1) },
            onAuditionInterval: { [model] in model.auditionTimingFixerInterval(startMs: $0.startMs, endMs: $0.endMs) },
            tileCache: model.subCompareSpectrogramTiles
        )
    }

    /// 12-12 lane on the strip's exact window: original blocks over suggested ghosts, magnetic drags
    /// against major shot cuts, RMS speech edges, neighbors and chapters, one `⌘Z` step per drag.
    private func magneticLane(axis: WaveformViewport, selectedID: UUID?) -> some View {
        MagneticTimelineView(
            cues: model.timingFixerMagneticCues,
            viewport: axis,
            selectedCueID: selectedID,
            snapContext: MagneticSnapContext(
                shotCutMs: model.timingFixerMajorSceneCutMs,
                chapterBoundaryMs: MagneticSnapContext.chapterBoundaries(model.timingFixerVideoInfo?.chapters ?? [])
            ),
            settings: Bindable(model).magneticTimelinePreferences.snap,
            speechSource: model.timingFixerVideoURL == nil && !Store.isOverridden ? nil : MagneticSpeechSource(
                identity: model.timingFixerPCMSource.identity,
                window: axisWindow,
                load: { [model] in try await model.loadTimingFixerDetailWindow(for: $0) }
            ),
            ghostRanges: model.timingFixerSuggestedGhosts(in: axis.startMs...axis.endMs),
            playbackController: model.timingFixerPlayer,
            playheadFallbackMs: model.timingFixerPlayer.currentPlayheadMs(),
            onSelect: { [model] in model.selectTimingFixerCue(id: $0) },
            onSeek: { [model] in model.timingFixerPlayer.seek(toMs: $0, exact: true) },
            onCommit: { [model, undoManager] updates, mode in
                model.commitTimingFixerMagneticEdits(updates, mode: mode, undoManager: undoManager)
            }
        )
    }

    // MARK: - Global Offset & FPS Rescale with VFR Safeguard & Dry-Run Preview

    private var globalOffsetAndRescaleSection: some View {
        @Bindable var model = model
        let dryRun = model.computeTimingFixerDryRun()
        let isRescaling = abs(dryRun.fpsScale - 1.0) > 0.0002
        let vfrBlocked = model.timingFixerIsVFR && isRescaling && !model.timingFixerVFRRescaleAcknowledged

        return SectionCard {
            FullRowDisclosure(
                "Global Offset & FPS Rescale (Dry-Run Preview)",
                collapsedTitle: dryRun.hasChanges
                    ? "Global Offset & FPS Rescale — \(dryRun.affectedCount) cues pending dry-run"
                    : "Global Offset & FPS Rescale (Dry-Run Preview)",
                help: "Shift all cues by a constant millisecond offset or rescale FPS with a full before → after dry-run preview before committing",
                isExpanded: $showGlobalTools
            ) {
                VStack(alignment: .leading, spacing: Space.md) {
                    if model.timingFixerIsVFR {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            HStack(spacing: Space.sm) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(Surface.warning)
                                    .accessibilityHidden(true)
                                Text("Variable Frame Rate (VFR) Video Detected")
                                    .font(.callout.weight(.semibold))
                                Spacer()
                            }
                            Text("This video reports a Variable Frame Rate (average and nominal frame rates diverge). A constant millisecond shift is safe, but linear FPS rescaling can introduce progressive drift across VFR segments.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)

                            if isRescaling {
                                Toggle(
                                    "I understand this source is VFR and want to allow FPS rescaling",
                                    isOn: $model.timingFixerVFRRescaleAcknowledged
                                )
                                .toggleStyle(.checkbox)
                                .controlSize(.small)
                                .help("Allow FPS rescaling on a Variable Frame Rate source; a constant millisecond shift stays safe either way")
                            }
                        }
                        .padding(Space.md)
                        .background(Surface.warningFill, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                .strokeBorder(Surface.warning.opacity(0.45), lineWidth: 1)
                        }
                    }

                    HStack(alignment: .center, spacing: Space.md) {
                        HStack(spacing: Space.xs) {
                            Text("Global Offset (ms)")
                                .font(.callout.weight(.medium))
                            TextField("0", value: $model.timingFixerGlobalOffsetMs, format: .number)
                                .textFieldStyle(.roundedBorder)
                                .monospacedDigit()
                                .frame(width: 84)
                                .help("Signed global timing offset in milliseconds applied to every cue")

                            ForEach([-500, -100, 100, 500], id: \.self) { step in
                                Button(step > 0 ? "+\(step)" : "\(step)") {
                                    model.timingFixerGlobalOffsetMs += step
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help("Adjust global offset by \(step) ms")
                            }
                        }

                        Divider()
                            .frame(height: 16)

                        AdaptiveOptionPicker(
                            "FPS Rescale",
                            options: TimingFixerFPSPreset.allCases,
                            selection: Binding(
                                get: { model.timingFixerFPSPreset },
                                set: { newPreset in
                                    model.timingFixerFPSPreset = newPreset
                                    model.timingFixerCustomFPSScale = nil
                                }
                            ),
                            help: "Rescale timestamps between standard broadcast/film frame rates (e.g., 23.976 ↔ 25.000 or 23.976 ↔ 29.97)"
                        ) { $0.title }
                        .frame(maxWidth: 260)

                        Spacer(minLength: Space.xs)

                        Button("Reset") {
                            model.timingFixerGlobalOffsetMs = 0
                            model.timingFixerFPSPreset = .none
                            model.timingFixerCustomFPSScale = nil
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(!dryRun.hasChanges && model.timingFixerGlobalOffsetMs == 0 && !isRescaling)
                        .help("Clear the global ms shift and FPS rescale before applying")

                        Button("Apply Shift / Rescale") {
                            model.applyTimingFixerGlobalTransform(undoManager: undoManager)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(!dryRun.hasChanges || vfrBlocked)
                        .help("Commit this dry-run shift/rescale across all affected cues (undoable with ⌘Z)")
                    }

                    dryRunPreviewTable(dryRun)
                }
            }
        }
    }

    private func dryRunPreviewTable(_ dryRun: TimingFixerDryRunPreview) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        return VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.sm) {
                Text("Dry-Run Preview")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                StatusBadge(
                    title: "\(dryRun.affectedCount) of \(dryRun.totalCount) cues affected",
                    symbol: dryRun.hasChanges ? "arrow.left.arrow.right" : "checkmark",
                    tone: dryRun.hasChanges ? .info : .neutral
                )
                if abs(dryRun.fpsScale - 1.0) > 0.0002 {
                    Text(dryRun.fpsLabel)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if dryRun.offsetMs != 0 {
                    Text(dryRun.offsetMs > 0 ? "+\(dryRun.offsetMs) ms" : "\(dryRun.offsetMs) ms")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if dryRun.changedRows.isEmpty {
                Text("Enter an offset or pick an FPS conversion above to preview before → after timestamps.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, Space.xs)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: Space.sm) {
                        Text("#")
                            .frame(width: 36, alignment: .leading)
                        Text("Before")
                            .frame(width: 176, alignment: .leading)
                        Text("After")
                            .frame(width: 176, alignment: .leading)
                        Text("Δ Start")
                            .frame(width: 68, alignment: .trailing)
                        Text("Dialogue")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Space.sm)
                    .padding(.vertical, Space.xs)
                    .background(Surface.hairline.opacity(0.25))

                    Divider()

                    ForEach(Array(dryRun.changedRows.prefix(8))) { row in
                        HStack(spacing: Space.sm) {
                            Text("\(row.index)")
                                .frame(width: 36, alignment: .leading)
                            Text("\(SubtitleCue.formatMs(row.beforeStartMs)) → \(SubtitleCue.formatMs(row.beforeEndMs))")
                                .frame(width: 176, alignment: .leading)
                            Text("\(SubtitleCue.formatMs(row.afterStartMs)) → \(SubtitleCue.formatMs(row.afterEndMs))")
                                .foregroundStyle(Palette.accentText)
                                .frame(width: 176, alignment: .leading)
                            Text(formatSignedMs(row.deltaStartMs))
                                .foregroundStyle(row.deltaStartMs == 0 ? .secondary : Surface.info)
                                .frame(width: 68, alignment: .trailing)
                            Text(row.text.replacingOccurrences(of: "\n", with: " / "))
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .font(.caption.monospacedDigit())
                        .padding(.horizontal, Space.sm)
                        .padding(.vertical, Space.xs)
                        Divider()
                    }

                    if dryRun.changedRows.count > 8 {
                        Text("… and \(dryRun.changedRows.count - 8) more affected cues")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, Space.sm)
                            .padding(.vertical, Space.xs)
                    }
                }
                .background(Surface.card, in: shape)
                .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
                .clipShape(shape)
            }
        }
    }

    // MARK: - Dialogue Issue List

    private var cueListSection: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                Text("Dialogue Timing Audit")
                    .font(.headline)
                StatusBadge(
                    title: "\(visibleCues.count) shown",
                    symbol: "list.bullet",
                    tone: .neutral
                )
                Spacer()
            }

            if visibleCues.isEmpty {
                SectionCard {
                    HStack(spacing: Space.md) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(Surface.success)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(
                                model.timingFixerFilter == .issuesOnly
                                    ? "No Dialogue Timing Issues Found"
                                    : "No Cues Match Current Filter"
                            )
                            .font(.callout.weight(.semibold))
                            Text("Switch to All Dialogue to inspect or adjust every line manually.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if model.timingFixerFilter != .allDialogue {
                            Button("Show All Dialogue") {
                                model.timingFixerFilter = .allDialogue
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help("Clear the triage filter and list every dialogue cue")
                        }
                    }
                }
            } else {
                LazyVStack(alignment: .leading, spacing: Space.sm) {
                    ForEach(visibleCues) { state in
                        let result = auditMap[state.id]
                        let snapped = result.map { model.frameSnappedSuggestion(for: $0) }
                        TimingFixerCueRow(
                            state: state,
                            result: result,
                            snappedSuggestion: snapped,
                            isSelected: selectedCueState?.id == state.id,
                            hasVideo: model.timingFixerVideoURL != nil,
                            onSelect: { model.selectTimingFixerCue(id: state.id) },
                            onPreviewOriginal: { model.previewTimingFixerCue(id: state.id, useSuggested: false) },
                            onPreviewSuggested: { model.previewTimingFixerCue(id: state.id, useSuggested: true) },
                            onAcceptSuggestion: {
                                model.acceptTimingFixerSuggestion(cueID: state.id, undoManager: undoManager)
                            },
                            onToggleApproveTiming: {
                                model.toggleTimingFixerApproval(cueID: state.id, undoManager: undoManager)
                            },
                            onToggleBookmark: {
                                model.toggleTimingFixerBookmark(cueID: state.id, undoManager: undoManager)
                            }
                        )
                    }
                }
            }
        }
    }

    // MARK: - Ignored Signs (Collapsed Motion-Tracked Runs & Vector Drawings)

    private var ignoredSignsSection: some View {
        let groups = model.timingFixerIgnoredSignGroups
        return SectionCard {
            FullRowDisclosure(
                "Ignored Signs (\(groups.count))",
                help: "Detected translated signs, ASS typesetting, \\p[1-9] vector drawings, and collapsed motion-tracked runs excluded from dialogue timing warnings",
                isExpanded: $showIgnoredSigns
            ) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(groups) { group in
                        HStack(spacing: Space.sm) {
                            ReviewSignTag(reason: group.reason)
                            Text("\(SubtitleCue.formatMs(group.startMs)) → \(SubtitleCue.formatMs(group.endMs))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Text(group.text.replacingOccurrences(of: "\n", with: " / "))
                                .font(.caption)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer(minLength: Space.xs)
                            Text(group.reason)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
    }

    // MARK: - Empty State & Helpers

    private var emptyState: some View {
        VStack(spacing: Space.md) {
            ContentUnavailableView {
                Label("No Subtitle Script Loaded", systemImage: SidebarItem.timingFixer.symbol)
            } description: {
                Text("Drop a video + subtitle file here (or load an .ass/.srt script) to audit dialogue timing against local scene cuts and waveform speech envelopes without Cloud AI.")
            } actions: {
                HStack(spacing: Space.sm) {
                    Button("Load Subtitles…", systemImage: "doc.text") {
                        pickSubtitleFile()
                    }
                    .buttonStyle(.borderedProminent)
                    .help("Load an .ass, .ssa, .srt, or .vtt file into Timing Fixer")

                    if model.activeExportJob() != nil {
                        Button("Import Active Job", systemImage: "tray.and.arrow.down") {
                            _ = model.loadTimingFixerFromActiveJob()
                        }
                        .buttonStyle(.bordered)
                        .help("Load cues and video from the active extraction job into Timing Fixer")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func statusBanner(message: String, isError: Bool, dismiss: @escaping () -> Void) -> some View {
        HStack(spacing: Space.sm) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .foregroundStyle(isError ? Surface.danger : Surface.info)
                .accessibilityHidden(true)
            Text(message)
                .font(.callout)
                .foregroundStyle(.primary)
                .lineLimit(2)
            Spacer(minLength: Space.sm)
            Button("Dismiss", action: dismiss)
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("Hide this message")
        }
        .padding(.horizontal, Space.margin)
        .padding(.vertical, Space.sm)
        .background(isError ? Surface.dangerFill : Surface.infoFill)
    }

    private func neighborSpans(for selected: TimingFixerCueState) -> [WaveformNeighborSpan] {
        let dialogue = model.timingFixerCues.filter { auditMap[$0.id]?.status != .ignoredSign }
        guard let idx = dialogue.firstIndex(where: { $0.id == selected.id }) else { return [] }
        var spans: [WaveformNeighborSpan] = []
        if idx > 0 {
            let prev = dialogue[idx - 1]
            spans.append(WaveformNeighborSpan(id: prev.id, startMs: prev.cue.startMs, endMs: prev.cue.endMs, label: "#\(prev.cue.index)"))
        }
        if idx + 1 < dialogue.count {
            let next = dialogue[idx + 1]
            spans.append(WaveformNeighborSpan(id: next.id, startMs: next.cue.startMs, endMs: next.cue.endMs, label: "#\(next.cue.index)"))
        }
        return spans
    }

    // MARK: - Keyboard Triage (J/K, Space, A, M, B)

    private func triage(_ key: ReviewKey) -> Bool {
        let cues = visibleCues
        guard !cues.isEmpty else { return false }
        let currentIndex = selectedCueState.flatMap { sel in cues.firstIndex(where: { $0.id == sel.id }) } ?? 0
        let current = cues[currentIndex]

        switch key {
        case .step(let delta):
            let nextIndex = min(max(0, currentIndex + delta), cues.count - 1)
            model.selectTimingFixerCue(id: cues[nextIndex].id)
        case .play:
            if model.timingFixerPlayer.isPlaying {
                model.timingFixerPlayer.pause()
            } else {
                model.previewTimingFixerCue(id: current.id)
            }
        case .toggleAB:
            model.toggleTimingFixerABPreview()
        case .timing:
            model.toggleTimingFixerApproval(cueID: current.id, undoManager: undoManager)
        case .bookmark:
            model.toggleTimingFixerBookmark(cueID: current.id, undoManager: undoManager)
        default:
            return false
        }
        return true
    }

    // MARK: - File Pickers

    private func pickSubtitleFile() {
        let panel = NSOpenPanel()
        panel.title = "Open Subtitle Script for Timing Fixer"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = SubtitleFileParser.supportedExtensions.compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK, let url = panel.url {
            model.loadTimingFixerSession(subtitleURL: url, videoURL: model.timingFixerVideoURL)
        }
    }

    private func pickVideoFile() {
        let panel = NSOpenPanel()
        panel.title = "Attach Video for Timing Fixer Preview"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        let videoExts = ["mkv", "mp4", "m4v", "mov", "m2ts", "ts", "vob", "webm"]
        panel.allowedContentTypes = videoExts.compactMap { UTType(filenameExtension: $0) } + [.movie]
        if panel.runModal() == .OK, let url = panel.url {
            model.attachVideoToTimingFixer(url: url)
        }
    }

    private func formatSignedMs(_ ms: Int) -> String {
        ms >= 0 ? "+\(ms)ms" : "\(ms)ms"
    }
}

// MARK: - Cue Audit Card Row

private struct TimingFixerCueRow: View {
    @Environment(\.appearsActive) private var appearsActive

    let state: TimingFixerCueState
    let result: TimingAuditResult?
    let snappedSuggestion: (startMs: Int, endMs: Int)?
    let isSelected: Bool
    let hasVideo: Bool
    let onSelect: () -> Void
    let onPreviewOriginal: () -> Void
    let onPreviewSuggested: () -> Void
    let onAcceptSuggestion: () -> Void
    let onToggleApproveTiming: () -> Void
    let onToggleBookmark: () -> Void

    private var statusTone: StatusTone {
        switch result?.status ?? .good {
        case .good: .ready
        case .questionable: .warning
        case .poor: .error
        case .ignoredSign: .neutral
        }
    }

    private var confidenceTier: Stage2ConfidenceTier? {
        guard let result else { return nil }
        switch result.status {
        case .good: return .high
        case .questionable: return .medium
        case .poor: return .low
        case .ignoredSign: return nil
        }
    }

    private var cpsValue: Double {
        let durationSec = Double(max(1, state.cue.endMs - state.cue.startMs)) / 1_000.0
        let chars = state.cue.text.lazy.filter { !$0.isNewline }.count
        return Double(chars) / durationSec
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        let hasSuggestion = result?.hasTimingSuggestion == true && snappedSuggestion != nil
        let fillColor: Color = isSelected
            ? (appearsActive ? Palette.accentSoft : Surface.card)
            : Surface.card

        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(alignment: .center, spacing: Space.sm) {
                Text("#\(state.cue.index)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)

                Text("\(SubtitleCue.formatMs(state.cue.startMs)) → \(SubtitleCue.formatMs(state.cue.endMs))")
                    .font(.caption.weight(.medium).monospacedDigit())

                Text(String(format: "%.1f CPS", cpsValue))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Space.xs)
                    .padding(.vertical, 2)
                    .background(Surface.hairline.opacity(0.28), in: Capsule())

                if let result, result.status != .good {
                    StatusBadge(
                        title: result.status == .poor ? "Poor Timing" : "Check Timing",
                        symbol: result.status == .poor ? "exclamationmark.octagon.fill" : "clock.badge.exclamationmark",
                        tone: statusTone
                    )
                }

                if state.userApprovedTiming {
                    StatusBadge(title: "Timing Approved", symbol: "checkmark.circle.fill", tone: .ready)
                }

                Spacer(minLength: Space.xs)

                if hasVideo {
                    Button("Preview A", systemImage: "play.fill", action: onPreviewOriginal)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Preview original timing with pre-roll on PsychoFrame slot A")
                }

                if hasSuggestion {
                    if hasVideo {
                        Button("Preview B", systemImage: "play.fill", action: onPreviewSuggested)
                            .buttonStyle(.bordered)
                            .tint(Surface.success)
                            .controlSize(.small)
                            .help("Preview suggested timing with pre-roll on PsychoFrame slot B")
                    }
                    Button("Accept", systemImage: "checkmark", action: onAcceptSuggestion)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .help("Apply this suggested timing (undoable with ⌘Z)")
                }

                Button(action: onToggleApproveTiming) {
                    Label(
                        state.userApprovedTiming ? "Approved" : "Approve Timing",
                        systemImage: state.userApprovedTiming ? "checkmark.circle.fill" : "clock"
                    )
                }
                .buttonStyle(.bordered)
                .tint(state.userApprovedTiming ? Surface.success : nil)
                .controlSize(.small)
                .help("Mark this cue's timing approved without editing (M)")

                ReviewBookmarkButton(marked: state.isBookmarked, toggle: onToggleBookmark)
            }

            Text(state.cue.text)
                .font(.body)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            if let result, !result.issues.isEmpty {
                Text(result.issues.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(result.status == .poor ? Surface.danger : Surface.warning)
            }

            if hasSuggestion, let snappedSuggestion, let result {
                HStack(spacing: Space.sm) {
                    Image(systemName: "arrow.right.circle.fill")
                        .font(.caption)
                        .foregroundStyle(Surface.success)
                        .accessibilityHidden(true)
                    Text("Suggested: \(SubtitleCue.formatMs(snappedSuggestion.startMs)) → \(SubtitleCue.formatMs(snappedSuggestion.endMs))")
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(Surface.success)
                    StatusBadge(
                        title: "\(result.suggestionConfidence.rawValue.capitalized) confidence",
                        symbol: result.isSafeForBatchAccept ? "shield.checkered" : "info.circle",
                        tone: result.suggestionConfidence == .high ? .ready : (result.suggestionConfidence == .medium ? .warning : .neutral)
                    )
                }
            }
        }
        .padding(Space.md)
        .background(fillColor, in: shape)
        .overlay {
            shape.strokeBorder(
                isSelected ? Palette.accent : Surface.hairline,
                lineWidth: isSelected ? 1.5 : 1
            )
        }
        .kitConfidenceOutline(state.userApprovedTiming ? nil : confidenceTier, radius: Radius.md)
        .contentShape(shape)
        .onTapGesture(perform: onSelect)
    }
}

private struct TimingFixerWaveformRequest: Equatable {
    let session: UUID
    let cueID: UUID?
    let start: Int?
    let end: Int?
    let video: URL?
    let audioTrackID: Int?
    let audioTrackRevision: Int
    let peaksCount: Int

    @MainActor
    init(model: AppModel, selected: TimingFixerCueState?) {
        session = model.timingFixerSessionID
        cueID = selected?.id
        start = selected?.cue.startMs
        end = selected?.cue.endMs
        video = model.timingFixerVideoURL
        audioTrackID = model.timingFixerPlayer.selectedAudioTrackID
        audioTrackRevision = model.timingFixerPlayer.audioTrackChangeRevision
        peaksCount = model.timingFixerPlayer.audioPeaks?.buckets.count ?? 0
    }
}
