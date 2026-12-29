import AppKit
import MultiLockOnSystemKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 21s (S-183) Capture & Queue / Bitmap Subs Foreign Reference Sub Picker & Controls

/// Compact **Foreign Reference Sub** picker, drag-and-drop target, constant `offsetMs` field,
/// guided Hardsub mode picker, and opt-in transfer toggles (works for both Hardsub and Bitmap jobs).
struct ForeignReferenceControlSection: View {
    @Environment(AppModel.self) private var model
    let job: ExtractionJob

    @State private var isDropTargeted = false
    @State private var offsetText = ""

    private var config: ForeignReferenceConfig? { job.foreignReferenceConfig }
    private var uiState: ForeignReferenceUIState { model.capturePipeline.foreignReference }
    private var isLoading: Bool { uiState.isLoadingByJob[job.uid] == true }
    private var errorText: String? { uiState.errorByJob[job.uid] }
    private var isHardsub: Bool { !job.inputSourceKind.isBitmapSubtitle }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        VStack(alignment: .leading, spacing: Space.sm) {
            if let config {
                attachedControls(config)
            } else {
                emptyControls
            }

            if let errorText {
                Label(errorText, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Surface.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Space.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isDropTargeted ? Palette.accentSoft : Surface.card, in: shape)
        .overlay(
            shape.strokeBorder(
                isDropTargeted ? Palette.accent : Surface.hairline,
                lineWidth: isDropTargeted ? 1.5 : 1
            )
        )
        .dropDestination(for: URL.self) { items, _ in
            guard let first = items.first(where: { SubtitleImportFormat(fileExtension: $0.pathExtension) != nil }) else {
                return false
            }
            _ = model.attachForeignReferenceSubtitle(
                url: first,
                to: job.uid,
                offsetMs: job.foreignReferenceConfig?.offsetMs ?? 0
            )
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .onAppear { syncOffsetField() }
        .onChange(of: job.uid) { old, _ in
            if uiState.offsetEstimateJobUID == old { uiState.cancelOffsetEstimate() }
            syncOffsetField()
        }
        .onDisappear {
            if uiState.offsetEstimateJobUID == job.uid && uiState.pendingSyncProbeWarning == nil {
                uiState.cancelOffsetEstimate()
            }
        }
        .onChange(of: config?.offsetMs) { syncOffsetField() }
    }

    private var emptyControls: some View {
        WrappingRow(spacing: Space.sm) {
            Button {
                presentForeignSubPanel()
            } label: {
                Label(isLoading ? "Parsing Foreign Sub…" : "Attach Foreign Sub…", systemImage: "globe")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(isLoading || model.isExtracting)
            .help("Attach an optional foreign-language .ass, .ssa, .srt, or .vtt subtitle track before Stage 1 extraction (or drop a subtitle file here)")

            if isLoading {
                ProgressView()
                    .controlSize(.small)
            } else {
                Text("Drop .ass, .ssa, .srt, or .vtt to guide Stage 1 OCR and transfer speakers, signs, and Romaji \\k karaoke.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func attachedControls(_ config: ForeignReferenceConfig) -> some View {
        WrappingRow(spacing: Space.sm) {
            Label(config.fileName, systemImage: "globe")
                .font(.callout.weight(.medium))
                .lineLimit(1)
                .truncationMode(.middle)
                .help(config.filePath)

            StatusBadge(
                title: summaryBadgeText(config),
                symbol: "captions.bubble",
                tone: .info
            )
            .fixedSize()

            Button("Change…") {
                presentForeignSubPanel()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(isLoading || model.isExtracting)
            .help("Replace the attached foreign reference subtitle file")

            Button(role: .destructive) {
                model.removeForeignReferenceSubtitle(from: job.uid)
            } label: {
                Label("Remove", systemImage: "xmark.circle")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(model.isExtracting)
            .help("Detach this foreign reference subtitle file from the job")
        }

        WrappingRow(spacing: Space.md) {
            if isHardsub {
                HStack(spacing: Space.xs) {
                    Text("Guided Mode")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    AdaptiveOptionPicker(
                        "Guided Mode",
                        options: ForeignReferenceGuideMode.allCases,
                        selection: Binding(
                            get: { config.mode },
                            set: { model.updateForeignReferenceMode($0, for: job.uid) }
                        ),
                        help: config.mode.shortDescription,
                        closedLabel: { $0.shortTitle }
                    ) { $0.title }
                    .labelsHidden()
                    .controlSize(.small)
                    .disabled(model.isExtracting)
                }
            }

            HStack(spacing: Space.xs) {
                Text("Time Offset")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("0", text: $offsetText)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption.monospacedDigit())
                    .multilineTextAlignment(.trailing)
                    .frame(width: 72)
                    .controlSize(.small)
                    .disabled(model.isExtracting)
                    .onSubmit { commitOffsetField() }
                    .help("Constant time shift in milliseconds applied to foreign reference timestamps before Stage 1 (positive delays, negative advances)")
                Stepper("Time Offset", value: Binding(
                    get: { config.offsetMs },
                    set: {
                        uiState.offsetEstimateMessage = nil
                        model.updateForeignReferenceOffset($0, for: job.uid)
                    }
                ), in: ForeignReferenceConfig.offsetBoundsMs, step: 100)
                .labelsHidden()
                .controlSize(.small)
                .disabled(model.isExtracting)
                .help("Nudge foreign reference time offset by 100 ms")
                Text("ms")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .disabled(uiState.isEstimatingOffset)

            if isHardsub {
                Button("Auto-Estimate") {
                    let typed = Int(offsetText.trimmingCharacters(in: .whitespacesAndNewlines))
                    model.estimateForeignOffset(for: job.uid, currentOffsetMs: typed ?? config.offsetMs) { offset in
                        model.updateForeignReferenceOffset(offset, for: job.uid)
                        offsetText = String(offset)
                    }
                }
                .controlSize(.small)
                .disabled(isLoading || model.isExtracting || uiState.isEstimatingOffset)
                .help("Check the video within ±15 seconds and save a clear match as the Time Offset")
            }
        }

        if isHardsub, uiState.pendingSyncProbeWarning == nil, uiState.offsetEstimateJobUID == job.uid {
            ForeignOffsetStatus(state: uiState, showStop: true)
        }

        WrappingRow(spacing: Space.md) {
            if config.format.isASSFamily && config.signCount > 0 {
                Toggle(
                    "Import Positioned Signs (\(config.signCount))",
                    isOn: Binding(
                        get: { config.importPositionedSigns },
                        set: { model.updateForeignReferenceToggles(for: job.uid, importPositionedSigns: $0) }
                    )
                )
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .disabled(model.isExtracting)
                .help("Import foreign .ass sign events with their original coordinates, styles, and timings so you only need to swap the text")
            }

            if config.format.isASSFamily && config.romajiKaraokeCount > 0 {
                Toggle(
                    "Harvest Romaji \\k Karaoke (\(config.romajiKaraokeCount))",
                    isOn: Binding(
                        get: { config.harvestRomajiKaraoke },
                        set: { model.updateForeignReferenceToggles(for: job.uid, harvestRomajiKaraoke: $0) }
                    )
                )
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .disabled(model.isExtracting)
                .help("Populate Karaoke lines and song span directly from language-independent Romaji \\k events (preserves existing aligned/tapped lines)")
            }

            if config.isLatinScript {
                Toggle(
                    "Hint Names from Foreign Sub",
                    isOn: Binding(
                        get: { config.hintProperNouns },
                        set: { model.updateForeignReferenceToggles(for: job.uid, hintProperNouns: $0) }
                    )
                )
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .disabled(model.isExtracting)
                .help("Pass repeated capitalized proper nouns from the foreign dialogue into Apple Vision customWords for this run only (never modifies Show Glossary)")
            }
        }
    }

    private func summaryBadgeText(_ config: ForeignReferenceConfig) -> String {
        var parts = ["\(config.dialogueCount) dialogue"]
        if config.signCount > 0 { parts.append("\(config.signCount) signs") }
        if config.romajiKaraokeCount > 0 { parts.append("\(config.romajiKaraokeCount) Romaji \\k") }
        return parts.joined(separator: " · ")
    }

    private func syncOffsetField() {
        offsetText = String(config?.offsetMs ?? 0)
    }

    private func commitOffsetField() {
        let trimmed = offsetText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parsed = Int(trimmed) {
            uiState.offsetEstimateMessage = nil
            model.updateForeignReferenceOffset(parsed, for: job.uid)
            offsetText = String(ForeignReferenceConfig.clampOffset(parsed))
        } else {
            syncOffsetField()
        }
    }

    private func presentForeignSubPanel() {
        let panel = NSOpenPanel()
        panel.title = "Attach Foreign Reference Subtitle"
        panel.message = "Choose a foreign-language .ass, .ssa, .srt, or .vtt file to guide Stage 1 OCR and transfer metadata, signs, and Romaji \\k karaoke."
        panel.prompt = "Attach"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = SubtitleImportFormat.allCases.compactMap { UTType(filenameExtension: $0.rawValue) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        _ = model.attachForeignReferenceSubtitle(
            url: url,
            to: job.uid,
            offsetMs: config?.offsetMs ?? 0
        )
    }
}

private struct ForeignOffsetStatus: View {
    let state: ForeignReferenceUIState
    let showStop: Bool

    var body: some View {
        if let message = state.offsetEstimateProgress ?? state.offsetEstimateMessage {
            HStack(spacing: Space.sm) {
                if showStop && state.isEstimatingOffset {
                    ProgressView().controlSize(.small)
                    Button("Stop") { state.cancelOffsetEstimate() }
                        .controlSize(.small)
                        .help("Stop checking offsets and keep the current value")
                }
                Text(message)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Pre-OCR Sync Probe Warning Sheet (Exact Timing Overlay)

/// Shown when Pre-OCR Sync Probe finds `> 30%` blank OCR reads on sampled foreign dialogue cues.
struct ForeignSyncProbeWarningSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private var uiState: ForeignReferenceUIState { model.capturePipeline.foreignReference }
    let warning: PendingForeignSyncProbeWarning
    @State private var offsetMs: Int
    @State private var offsetText: String

    init(warning: PendingForeignSyncProbeWarning) {
        self.warning = warning
        _offsetMs = State(initialValue: warning.currentOffsetMs)
        _offsetText = State(initialValue: String(warning.currentOffsetMs))
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack(alignment: .top, spacing: Space.md) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title2)
                    .foregroundStyle(Surface.warning)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Foreign Reference Sync Warning")
                        .font(.title3.weight(.semibold))
                    Text("\(warning.jobTitle) · \(warning.probeResult.summaryText)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }

            VStack(alignment: .leading, spacing: Space.sm) {
                Text("More than 30% of the sampled foreign dialogue cues returned blank OCR text (\(warning.probeResult.summaryText)). This usually means the foreign subtitle track has a constant time shift relative to the video or belongs to a differently cut encode.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: Space.sm) {
                    Text("Time Offset")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    TextField("0", text: $offsetText)
                        .textFieldStyle(.roundedBorder)
                        .font(.callout.monospacedDigit())
                        .multilineTextAlignment(.trailing)
                        .frame(width: 96)
                        .disabled(uiState.isEstimatingOffset)
                        .onChange(of: offsetText) { _, newValue in
                            if let parsed = Int(newValue.trimmingCharacters(in: .whitespacesAndNewlines)) {
                                offsetMs = ForeignReferenceConfig.clampOffset(parsed)
                            }
                        }
                        .help("Enter an updated constant time offset in milliseconds before re-probing")
                    Stepper("Time Offset", value: $offsetMs, in: ForeignReferenceConfig.offsetBoundsMs, step: 250)
                        .labelsHidden()
                        .disabled(uiState.isEstimatingOffset)
                        .onChange(of: offsetMs) { _, newValue in
                            offsetText = String(newValue)
                        }
                        .help("Adjust time offset in 250 ms increments")
                    Text("ms")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    if uiState.isEstimatingOffset {
                        ProgressView().controlSize(.small)
                        Button("Stop") { uiState.cancelOffsetEstimate() }
                            .help("Stop checking offsets and keep the current value")
                    } else {
                        Button("Auto-Estimate Offset") {
                            model.estimateForeignOffset(for: warning.jobUID, currentOffsetMs: offsetMs) { offset in
                                offsetMs = offset
                                offsetText = String(offset)
                            }
                        }
                        .disabled(model.isExtracting || uiState.isLoadingByJob[warning.jobUID] == true)
                        .help("Check the video within ±15 seconds. Review the estimate before choosing Adjust Offset.")
                    }
                }
                ForeignOffsetStatus(state: uiState, showStop: false)
            }
            .padding(Space.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Surface.warningFill, in: shape)
            .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))

            Divider()

            HStack(spacing: Space.sm) {
                Button("Cancel") {
                    model.dismissSyncProbeWarning()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .help("Keep Stage 1 paused without running OCR")

                Spacer()

                Button("Continue Anyway") {
                    dismiss()
                    model.resolveSyncProbeContinueAnyway()
                }
                .help("Proceed with Exact Timing Overlay using the current timestamps anyway")

                Button("Switch to Windowed Scan") {
                    dismiss()
                    model.resolveSyncProbeSwitchToWindowedScan()
                }
                .help("Switch to ±1.0 s Windowed Scan to preserve native hardsub appear/disappear timings")

                Button("Adjust Offset") {
                    let finalOffset = Int(offsetText.trimmingCharacters(in: .whitespacesAndNewlines))
                        .map(ForeignReferenceConfig.clampOffset) ?? offsetMs
                    dismiss()
                    model.resolveSyncProbeAdjustOffset(finalOffset)
                }
                .buttonStyle(.borderedProminent)
                .disabled(uiState.isEstimatingOffset)
                .keyboardShortcut(.defaultAction)
                .help("Save the adjusted offset and re-run the Pre-OCR Sync Probe")
            }
        }
        .padding(Space.xl)
        .frame(width: LayoutMetric.sheetWide)
        .noInitialFocus()
        .onDisappear { uiState.cancelOffsetEstimate() }
    }
}

// MARK: - Sub Review Foreign Reference Context & One-Click "Fill from Foreign Sub"

/// Subtle foreign-language reference row shown in Sub Review on selected or empty/truncated OCR cues,
/// with a one-click **Fill from Foreign Sub** button backed by `S-081` (`SubtitleRelayTranslationEngine`).
struct ForeignReferenceContextRow: View {
    @Environment(AppModel.self) private var model
    let cueUID: UUID
    let foreignText: String
    let isCoverageFlagged: Bool
    let isTextLocked: Bool
    var isCompact: Bool = false
    let onFill: @MainActor () -> Void

    private var isFilling: Bool {
        model.capturePipeline.foreignReference.fillingCueUID == cueUID
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Label("Foreign Ref", systemImage: "globe")
                .font(.caption.weight(.medium))
                .foregroundStyle(isCoverageFlagged ? Surface.warning : .secondary)
                .fixedSize()

            Text(verbatim: foreignText)
                .font(isCompact ? .caption : .callout)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                onFill()
            } label: {
                if isFilling {
                    HStack(spacing: Space.xs) {
                        ProgressView()
                            .controlSize(.mini)
                        Text("Filling…")
                    }
                } else {
                    Label("Fill from Foreign Sub", systemImage: "sparkles")
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .disabled(isTextLocked || isFilling)
            .fixedSize()
            .help(
                isTextLocked
                    ? "Unlock this line’s text to fill from the foreign reference subtitle"
                    : "Translate this foreign reference line via S-081 and replace the cue text in one undoable step (⌘Z)"
            )
        }
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xs)
        .background(isCoverageFlagged ? Surface.warningFill : Surface.card, in: shape)
        .overlay(
            shape.strokeBorder(
                isCoverageFlagged ? Surface.warning.opacity(0.45) : Surface.hairline,
                lineWidth: 1
            )
        )
    }
}
