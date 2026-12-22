import AppKit
import MultiLockOnSystemKit
import SwiftUI
import UniformTypeIdentifiers

/// S-053 Dedicated `AI Drafts` (`⌘8`) workspace.
/// Strictly opt-in: zero automatic cloud/LLM calls on view appearance.
struct AIDraftsPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    @State private var showVideoPreview: Bool = true

    private var activePreset: ShowPreset? {
        model.activeAIDraftsPreset()
    }

    private var sourcePreview: (cues: [WorkerAIDraftCueInput], label: String) {
        model.collectAIDraftSourceCues()
    }

    private var selectedRow: AIDraftCueRow? {
        if let id = model.aiDraftsSelectedRowID,
           let match = model.aiDraftsRows.first(where: { $0.id == id })
        {
            return match
        }
        return model.aiDraftsRows.first
    }

    private var subtitleText: String {
        switch model.aiDraftsWorkspaceMode {
        case .episodeDraft:
            if model.aiDraftsRows.isEmpty {
                return AIDraftsWorkspaceMode.episodeDraft.subtitle
            }
            let approved = model.aiDraftsRows.filter { $0.userApprovedText || $0.userModifiedText }.count
            return "\(model.aiDraftsRows.count) draft cues • \(approved) reviewed"
        case .translateCC, .translateForeignSubs:
            if model.relayDraftItems.isEmpty {
                return model.aiDraftsWorkspaceMode.subtitle
            }
            let flagged = model.relayDraftItems.filter(\.hasDivergence).count
            return "\(model.relayDraftItems.count) cues • \(model.relayTargetLanguage.displayName)" + (flagged > 0 ? " • \(flagged) flagged" : "")
        }
    }

    var body: some View {
        @Bindable var model = model

        VStack(alignment: .leading, spacing: 0) {
            modeSwitcherBar
                .overlay(alignment: .bottom) { Divider() }

            if model.aiDraftsWorkspaceMode == .episodeDraft {
                episodeDraftBody
            } else {
                SubtitleTranslatorWorkspaceView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .gridArea("page")
        .kitMotion(.smooth, value: model.aiDraftsWorkspaceMode)
        .kitMotion(.smooth, value: model.aiDraftsWarningDismissed)
        .kitMotion(.smooth, value: showVideoPreview)
        .onDisappear {
            // Leaving the page pauses playback; `teardownAllPlaybackControllers()` releases media on close and quit.
            model.aiDraftsPlayer.pause()
        }
        .navigationTitle(SidebarItem.aiDrafts.title)
        .navigationSubtitle(subtitleText)
        .toolbar {
            ToolbarItem(placement: .principal) {
                PipelinePresetToolbarMenu()
            }
            ToolbarSpacer(.flexible)
            ToolbarItemGroup {
                if model.aiDraftsWorkspaceMode == .episodeDraft {
                    Button("Import Source…", systemImage: "doc.text") {
                        pickSourceSubtitleFile()
                    }
                    .help("Import a Japanese .srt or .ass subtitle file as source cues for AI Draft generation")

                    Button("Attach Video…", systemImage: "film") {
                        pickCompanionVideoFile()
                    }
                    .help("Attach a companion video file for 1-click PsychoFrame live .ass draft preview")

                    Button("Commit to Job", systemImage: "tray.and.arrow.down") {
                        _ = model.commitAIDraftToActiveJob(undoManager: undoManager)
                    }
                    .disabled(model.aiDraftsRows.isEmpty || model.aiDraftsIsGenerating)
                    .help("Commit edited AI Draft cues into the active job's SwiftData cues (⌘Z to undo)")

                    Button("Export .ass Draft…", systemImage: "square.and.arrow.up") {
                        model.exportAIDraftASS()
                    }
                    .disabled(model.aiDraftsRows.isEmpty || model.aiDraftsIsGenerating)
                    .help("Export .ass-only AI Draft with DRAFT header and optional ASCII Modified Hepburn Romaji comments")
                } else {
                    Button("Preview Diff & Apply…", systemImage: "checkmark.rectangle.stack") {
                        model.openRelayCheckpointDiffPreview()
                    }
                    .disabled(model.relayDraftItems.isEmpty || model.relayIsTranslating || model.resolvedRelayApplyScope == nil)
                    .help("Preview Before → After changes in Checkpoint Diff and apply as one atomic ⌘Z step")

                    Menu {
                        Button("Export .ass…", systemImage: "doc.text") {
                            model.exportRelayStandaloneSubtitles(format: .ass)
                        }
                        Button("Export .srt…", systemImage: "doc.plaintext") {
                            model.exportRelayStandaloneSubtitles(format: .srt)
                        }
                        Button("Export .vtt…", systemImage: "captions.bubble") {
                            model.exportRelayStandaloneSubtitles(format: .vtt)
                        }
                    } label: {
                        Label("Export…", systemImage: "square.and.arrow.up")
                    }
                    .disabled(model.relayDraftItems.isEmpty || model.relayIsTranslating)
                    .help("Export standalone translated subtitle files (.ass, .srt, .vtt, plus Dual eng/enm when enabled)")
                }
            }
        }
    }

    private var modeSwitcherBar: some View {
        @Bindable var model = model
        return HStack(spacing: Space.md) {
            AdaptiveOptionPicker(
                "Mode",
                options: AIDraftsWorkspaceMode.allCases,
                selection: $model.aiDraftsWorkspaceMode,
                help: "Switch between S-053 Episode Draft, Mode 1 Translate CC, and Mode 2a/2b Translate Foreign Subs"
            ) { $0.title }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 440)
            .accessibilityLabel("AI Drafts Workspace Mode")

            Spacer(minLength: 0)

            clearDraftsButton
        }
        .padding(.vertical, Space.sm)
        .gridProbe("ai-drafts-mode-switcher", area: "page")
        .padding(.horizontal, Space.margin)
    }

    private var clearDraftsButton: some View {
        let isBusy = model.aiDraftsIsGenerating || model.relayIsTranslating
        let count = model.aiDraftsWorkspaceMode == .episodeDraft ? model.aiDraftsRows.count : model.relayDraftItems.count
        return ClearContentsButton(
            "Clear Drafts", isDisabled: isBusy || !model.canClearDrafts,
            help: isBusy ? "Stop the AI Draft before you clear it" : "Clear the drafts in this mode and keep their source cues",
            message: "This clears \(count) draft \(count == 1 ? "cue" : "cues") with your edits and approvals. The source cues stay. ⌘Z brings the drafts back."
        ) {
            model.clearDrafts(undoManager: undoManager)
        }
    }

    private var episodeDraftBody: some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 0) {
            if !model.aiDraftsWarningDismissed {
                InlineBanner(
                    symbol: "exclamationmark.triangle.fill",
                    title: "AI Drafts are starting points (.ass export only)",
                    detail: "AI-generated translations and Romaji are strictly opt-in, never exported to .srt, and always include a DRAFT header until reviewed and edited.",
                    tone: .warning,
                    actionTitle: "Dismiss",
                    actionHelp: "Hide this AI Draft reminder banner for the current session"
                ) {
                    model.aiDraftsWarningDismissed = true
                }
                .padding(.horizontal, Space.margin)
                .padding(.vertical, Space.sm)
                .overlay(alignment: .bottom) { Divider() }
            }

            controlsBar
                .overlay(alignment: .bottom) { Divider() }

            if let error = model.aiDraftsErrorMessage {
                statusStrip(message: error, isError: true) {
                    model.aiDraftsErrorMessage = nil
                }
                .overlay(alignment: .bottom) { Divider() }
            } else if let status = model.aiDraftsStatusMessage {
                statusStrip(message: status, isError: false) {
                    model.aiDraftsStatusMessage = nil
                }
                .overlay(alignment: .bottom) { Divider() }
            }

            if model.aiDraftsRows.isEmpty && !model.aiDraftsIsGenerating {
                emptyState
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.md) {
                        if showVideoPreview {
                            playerPreviewCard
                        }

                        if model.aiDraftsIsGenerating {
                            generatingProgressCard
                        }

                        if !model.aiDraftsRows.isEmpty {
                            draftRowsSection
                        }
                    }
                    .padding(Space.margin)
                }
            }
        }
    }

    // MARK: - Controls Bar

    private var controlsBar: some View {
        @Bindable var model = model
        let source = sourcePreview
        let presetName = activePreset?.name ?? "Default"
        let policyTitle = (activePreset?.honorificsPolicy ?? .flagMismatches).shortTitle
        let glossaryCount = activePreset?.glossaryEntries.count ?? 0

        return VStack(alignment: .leading, spacing: Space.sm) {
            WrappingRow(spacing: Space.md) {
                AdaptiveOptionPicker(
                    "Source",
                    options: AIDraftSourceKind.allCases,
                    selection: $model.aiDraftsSourceKind,
                    help: "Choose which transcript or Japanese cue track feeds AI Draft generation"
                ) { $0.title }
                .fixedSize()

                StatusBadge(
                    title: "\(source.cues.count) source \(source.cues.count == 1 ? "cue" : "cues")",
                    symbol: "text.alignleft",
                    tone: source.cues.isEmpty ? .neutral : .info
                )
                .help("Detected cues in \(source.label)")

                Toggle("Romaji Comments", isOn: $model.aiDraftsIncludeRomajiComments)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .help("Include ASCII Modified Hepburn Romaji as Comment lines in exported .ass drafts")

                Toggle("Video Preview", isOn: $showVideoPreview)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .help("Show or hide the embedded PsychoFrame live preview player")

                if model.aiDraftsIsGenerating {
                    Button("Stop", systemImage: "stop.fill", role: .destructive) {
                        model.cancelAIDraftsBackgroundWork()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Cancel the active AI Draft generation task")
                    .rowTrailing()
                } else {
                    Button {
                        model.generateAIDraft()
                    } label: {
                        Label("Generate AI Draft", systemImage: "sparkles")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(source.cues.isEmpty)
                    .help("Opt-in: generate English + ASCII Modified Hepburn Romaji draft cues using the active LLM, Show Preset Honorifics Policy, and Show Glossary")
                    .rowTrailing()
                }
            }

            HStack(spacing: Space.sm) {
                Label("Preset: \(presetName)", systemImage: "slider.horizontal.3")
                Text("•").foregroundStyle(.tertiary)
                Label("Honorifics: \(policyTitle)", systemImage: "person.2.wave.2")
                Text("•").foregroundStyle(.tertiary)
                Label("\(glossaryCount) glossary \(glossaryCount == 1 ? "term" : "terms")", systemImage: "character.book.closed")
                if !model.aiDraftsLastModelLabel.isEmpty {
                    Text("•").foregroundStyle(.tertiary)
                    Label(model.aiDraftsLastModelLabel, systemImage: "cpu")
                }
                InfoPopoverButton(
                    title: "ASCII Modified Hepburn & Opt-In Drafts",
                    message: "AI Drafts never run automatically. When you click Generate AI Draft, source cues are sent to your configured text LLM along with the active Show Preset's Honorifics Policy and Glossary.\n\nAll Romaji follows ASCII Modified Hepburn without macrons (ou/uu/ei, n' before vowels or y, particles wa/e/o, shi/chi/tsu/fu/j, tch). Exports are strictly .ass-only."
                )
                Spacer()
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
        .padding(.vertical, Space.md)
        .gridProbe("ai-drafts-controls", area: "page")
        .padding(.horizontal, Space.margin)
    }

    // MARK: - Embedded PsychoFrame Player Preview

    private var playerPreviewCard: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    Label("Live .ass Draft Preview (PsychoFrame .secondary Slot)", systemImage: "play.rectangle.on.rectangle")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let selected = selectedRow {
                        Button {
                            model.previewAIDraftRow(selected.id)
                        } label: {
                            Label("Preview Selected Cue", systemImage: "play.fill")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(model.aiDraftsPlayer.loadedVideoURL == nil && model.resolveAIDraftsCompanionVideoURL() == nil)
                        .help("Preview the selected AI Draft cue on video with 1.5 s pre-roll")
                    }
                }

                PsychoFramePlayerView(
                    controller: model.aiDraftsPlayer,
                    activeCueStartMs: selectedRow?.startMs,
                    activeCueEndMs: selectedRow?.endMs,
                    onAttachVideo: { pickCompanionVideoFile() }
                )
            }
        }
        .gridProbe("ai-drafts-player", area: "page")
    }

    private var generatingProgressCard: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    ProgressView()
                        .controlSize(.small)
                    Text(model.aiDraftsProgressText.isEmpty ? "Generating AI Draft…" : model.aiDraftsProgressText)
                        .font(.callout.weight(.medium))
                    Spacer()
                    Text("\(Int((model.aiDraftsProgressFraction * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: model.aiDraftsProgressFraction, total: 1.0)
            }
        }
    }

    // MARK: - Side-by-Side Source / English / Romaji Table

    private var draftRowsSection: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.md) {
                Text("Source Cue")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("English Draft (Editable)")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("ASCII Modified Hepburn Romaji")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, Space.md)

            LazyVStack(alignment: .leading, spacing: Space.sm) {
                ForEach(model.aiDraftsRows) { row in
                    AIDraftRowCard(
                        row: row,
                        isSelected: model.aiDraftsSelectedRowID == row.id,
                        hasVideo: model.aiDraftsPlayer.loadedVideoURL != nil || model.resolveAIDraftsCompanionVideoURL() != nil,
                        onSelect: { model.aiDraftsSelectedRowID = row.id },
                        onPreview: { model.previewAIDraftRow(row.id) },
                        onEditEnglish: { updated in
                            model.updateAIDraftEnglishText(rowID: row.id, text: updated, undoManager: undoManager)
                        },
                        onEditRomaji: { updated in
                            model.updateAIDraftRomajiText(rowID: row.id, text: updated, undoManager: undoManager)
                        },
                        onToggleTextApproval: {
                            model.toggleAIDraftTextApproval(rowID: row.id, undoManager: undoManager)
                        },
                        onToggleTimingApproval: {
                            model.toggleAIDraftTimingApproval(rowID: row.id, undoManager: undoManager)
                        }
                    )
                }
            }
            .gridProbe("ai-drafts-rows", area: "page")
        }
    }

    // MARK: - Empty State & Helpers

    private var emptyState: some View {
        let source = sourcePreview
        return ContentUnavailableView {
            Label("No AI Draft Generated Yet", systemImage: SidebarItem.aiDrafts.symbol)
        } description: {
            Text(
                source.cues.isEmpty
                    ? "Extract Stage 1.5 Audio STT on a job, load Japanese reference cues in Sub Compare, or import a Japanese .srt/.ass file to generate an opt-in English + Romaji draft."
                    : "\(source.cues.count) source cues ready from \(source.label). Click Generate AI Draft when you want to run translation and ASCII Modified Hepburn romanization."
            )
        } actions: {
            HStack(spacing: Space.sm) {
                Button("Import Japanese File…") {
                    pickSourceSubtitleFile()
                }
                .buttonStyle(.bordered)
                .help("Load a Japanese .srt or .ass subtitle file for AI Draft translation")

                if !source.cues.isEmpty {
                    Button("Generate AI Draft") {
                        model.generateAIDraft()
                    }
                    .buttonStyle(.borderedProminent)
                    .help("Generate English + ASCII Modified Hepburn Romaji draft cues using your configured LLM")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .gridProbe("empty", area: "page")
        .padding(Space.margin)
    }

    private func statusStrip(message: String, isError: Bool, onDismiss: @escaping () -> Void) -> some View {
        HStack(spacing: Space.sm) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? Surface.danger : Surface.success)
                .accessibilityHidden(true)
            Text(message)
                .font(.callout)
                .foregroundStyle(.primary)
                .lineLimit(2)
            Spacer()
            Button("Dismiss", action: onDismiss)
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("Dismiss status message")
        }
        .padding(.horizontal, Space.margin)
        .padding(.vertical, Space.sm)
        .background(isError ? Surface.dangerFill : Surface.successFill)
    }

    private func pickSourceSubtitleFile() {
        let panel = NSOpenPanel()
        panel.title = "Import Japanese / Source Subtitles"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = ["srt", "ass", "ssa", "vtt"].compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK, let url = panel.url {
            model.importAIDraftsSourceFile(url: url)
        }
    }

    private func pickCompanionVideoFile() {
        let panel = NSOpenPanel()
        panel.title = "Attach Companion Video for AI Draft Preview"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie, UTType(filenameExtension: "mkv")].compactMap { $0 }
        if panel.runModal() == .OK, let url = panel.url {
            model.attachAIDraftsVideo(url: url)
        }
    }
}

private struct AIDraftRowCard: View {
    @Environment(\.appearsActive) private var appearsActive

    let row: AIDraftCueRow
    let isSelected: Bool
    let hasVideo: Bool
    let onSelect: @MainActor () -> Void
    let onPreview: @MainActor () -> Void
    let onEditEnglish: @MainActor (String) -> Void
    let onEditRomaji: @MainActor (String) -> Void
    let onToggleTextApproval: @MainActor () -> Void
    let onToggleTimingApproval: @MainActor () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        let cpsHigh = row.cps > 20.0

        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                Text("#\(String(format: "%03d", row.index))")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()

                Text(row.formattedTimeRange)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                if !row.speakerLabel.isEmpty {
                    StatusBadge(title: row.speakerLabel, symbol: "person.wave.2", tone: .info)
                }

                StatusBadge(
                    title: "\(String(format: "%.1f", row.cps)) CPS",
                    symbol: cpsHigh ? "gauge.with.needle.fill" : "gauge.with.needle",
                    tone: cpsHigh ? .warning : .neutral
                )
                .help("Live reading speed for this English draft cue (target <= 20 CPS)")

                Spacer(minLength: Space.sm)

                Button(action: onPreview) {
                    Label("Preview", systemImage: "play.fill")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!hasVideo)
                .help(hasVideo ? "Play this cue in PsychoFrame with live .ass draft overlay and 1.5 s pre-roll" : "Attach a video file to preview on video")
            }

            HStack(alignment: .top, spacing: Space.md) {
                // Column 1: Source transcript / Japanese text
                Text(row.sourceText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Space.sm)
                    .background(Surface.logBackground, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                    .textSelection(.enabled)

                // Column 2: Editable English Draft
                TextField(
                    "English draft…",
                    text: Binding(
                        get: { row.englishText },
                        set: { onEditEnglish($0) }
                    ),
                    axis: .vertical
                )
                .textFieldStyle(.roundedBorder)
                .font(.body)
                .lineLimit(1...4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help("Edit English draft text (updates live PsychoFrame preview, ⌘Z to undo)")

                // Column 3: Editable ASCII Modified Hepburn Romaji
                TextField(
                    "ASCII Modified Hepburn Romaji…",
                    text: Binding(
                        get: { row.romajiText },
                        set: { onEditRomaji($0) }
                    ),
                    axis: .vertical
                )
                .textFieldStyle(.roundedBorder)
                .font(.callout.monospaced())
                .lineLimit(1...4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help("Edit ASCII Modified Hepburn Romaji (exported as .ass Comment line when enabled)")
            }

            KitCueReviewControls(
                confidence: row.confidence,
                confidenceHelp: "Model certainty for this AI Draft cue. Edit or click Approve Text to suppress the [CHECK] export comment.",
                timingWarning: nil,
                textApproved: row.userApprovedText,
                timingApproved: row.userApprovedTiming,
                toggleText: onToggleTextApproval,
                toggleTiming: onToggleTimingApproval
            )
        }
        .padding(Space.md)
        .background(isSelected && appearsActive ? Palette.accentSoft.opacity(0.45) : Surface.card, in: shape)
        .overlay(shape.strokeBorder(isSelected && appearsActive ? Palette.accent : Surface.hairline, lineWidth: isSelected ? 1.5 : 1))
        .kitConfidenceOutline(row.confidence, radius: Radius.md)
        .contentShape(shape)
        .onTapGesture(perform: onSelect)
    }
}
