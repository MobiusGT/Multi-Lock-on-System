import AppKit
import MultiLockOnSystemKit
import SwiftUI
import Translation
import UniformTypeIdentifiers

private enum RelayReviewFilter: String, CaseIterable, Identifiable {
    case all
    case divergencesOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All"
        case .divergencesOnly: "Divergences Only"
        }
    }
}

/// 12-20c Video-Optional Subtitle File & Relay Translator workspace hosted inside `AI Drafts` (`⌘8`)
/// for **Translate CC** (Mode 1) and **Translate Foreign Subs** (Modes 2a & 2b).
struct SubtitleTranslatorWorkspaceView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    @State private var reviewFilter: RelayReviewFilter = .all
    @State private var showOmissionsDisclosure = false
    @State private var isPrimaryDropTargeted = false
    @State private var isTranscriptDropTargeted = false

    private var isForeignMode: Bool {
        model.aiDraftsWorkspaceMode == .translateForeignSubs
    }

    private var mode: SubtitleRelayMode {
        model.effectiveRelayMode
    }

    private var divergenceCount: Int {
        model.relayDraftItems.filter(\.hasDivergence).count
    }

    private var visibleItems: [RelayCueDraftItem] {
        switch reviewFilter {
        case .all:
            return model.relayDraftItems
        case .divergencesOnly:
            return model.relayDraftItems.filter(\.hasDivergence)
        }
    }

    private var sourceLanguageOptions: [String] {
        ["jpn", "eng", "spa", "fra", "deu", "pt-BR", "ita", "kor", "zho", "rus", "pol", "nld"]
    }

    var body: some View {
        @Bindable var model = model

        VStack(alignment: .leading, spacing: 0) {
            sourceFilesDeck
                .overlay(alignment: .bottom) { Divider() }

            optionsAndActionBar
                .overlay(alignment: .bottom) { Divider() }

            if let error = model.relayErrorMessage {
                relayStatusStrip(message: error, isError: true) {
                    model.relayErrorMessage = nil
                }
                .overlay(alignment: .bottom) { Divider() }
            } else if let status = model.relayStatusMessage {
                relayStatusStrip(message: status, isError: false) {
                    model.relayStatusMessage = nil
                }
                .overlay(alignment: .bottom) { Divider() }
            }

            if model.relayDraftItems.isEmpty && !model.relayIsTranslating {
                emptyState
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.md) {
                        if model.relayIsTranslating {
                            translatingProgressCard
                        }

                        if !model.relayOmittedIntervals.isEmpty {
                            omittedTranscriptCard
                        }

                        if !model.relayDraftItems.isEmpty {
                            reviewHeaderBar
                            reviewList
                        }
                    }
                    .padding(Space.margin)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .translationTask(model.relayAppleTranslationConfiguration) { [run = model.relayRun] session in
            await model.executeAppleRelayTranslation(session: session, run: run)
        }
        .sheet(item: $model.relayPendingDiffApply) { session in
            RelayCheckpointDiffSheetView(session: session, undoManager: undoManager)
                .sheetCanvas()
        }
        .onChange(of: model.relaySourceLanguageCode) {
            model.refreshRelayAppleAvailability()
        }
        .onChange(of: model.relayTargetLanguage) {
            model.refreshRelayAppleAvailability()
        }
        .onChange(of: model.relayBackend) {
            model.refreshRelayAppleAvailability()
        }
        .onChange(of: model.aiDraftsWorkspaceMode) {
            model.refreshRelayAppleAvailability()
        }
        .task {
            model.refreshRelayAppleAvailability()
        }
    }

    // MARK: - Video-Optional Source File Pickers & Drop Zones

    private var sourceFilesDeck: some View {
        HStack(alignment: .top, spacing: Space.md) {
            dropZoneCard(
                title: isForeignMode ? "Foreign Subtitle File (.ass / .srt / .vtt)" : "Original-Language CC File (.ass / .srt / .vtt)",
                subtitle: model.relayPrimarySourceLabel.isEmpty
                    ? (isForeignMode ? "Drop or choose a foreign subtitle file — no video required" : "Drop or choose a CC subtitle file, or load the active job transcript")
                    : "\(model.relayPrimarySourceLabel) · \(model.relayPrimaryCues.count) cues",
                isLoaded: !model.relayPrimaryCues.isEmpty,
                isTargeted: isPrimaryDropTargeted,
                primaryButtonTitle: isForeignMode ? "Choose Foreign Subs…" : "Choose CC File…",
                primaryButtonHelp: isForeignMode
                    ? "Import a standalone foreign-language .ass, .srt, or .vtt file without requiring video"
                    : "Import a standalone original-language .ass, .srt, or .vtt closed-caption file without requiring video",
                secondaryButtonTitle: isForeignMode ? nil : "Use Active Job",
                secondaryButtonHelp: "Load transcript or source cues from the currently active Extraction Job",
                onPrimary: { pickSubtitleFile(isTranscript: false) },
                onSecondary: isForeignMode ? nil : { model.loadRelayCCFromActiveJob() },
                onDropURL: { url in model.importRelayPrimaryFile(url: url) }
            )
            .dropDestination(for: URL.self) { items, _ in
                guard let url = items.first else { return false }
                model.importRelayPrimaryFile(url: url)
                return true
            } isTargeted: { targeted in
                isPrimaryDropTargeted = targeted
            }

            if isForeignMode {
                dropZoneCard(
                    title: "Original Transcript / CC (Optional — Enables Mode 2b)",
                    subtitle: model.relayTranscriptSourceLabel.isEmpty
                        ? "Attach an original-language CC/transcript to ground meaning and flag divergences"
                        : "\(model.relayTranscriptSourceLabel) · \(model.relayTranscriptCues.count) cues",
                    isLoaded: !model.relayTranscriptCues.isEmpty,
                    isTargeted: isTranscriptDropTargeted,
                    primaryButtonTitle: model.relayTranscriptCues.isEmpty ? "Attach Transcript…" : "Replace Transcript…",
                    primaryButtonHelp: "Attach an original-language .ass, .srt, or .vtt transcript to enable Mode 2b Transcript-Grounded Relay",
                    secondaryButtonTitle: model.relayTranscriptCues.isEmpty ? nil : "Clear",
                    secondaryButtonHelp: "Remove the original transcript and return to Direct Relay (Mode 2a)",
                    onPrimary: { pickSubtitleFile(isTranscript: true) },
                    onSecondary: model.relayTranscriptCues.isEmpty ? nil : { model.clearRelayTranscriptFile() },
                    onDropURL: { url in model.importRelayTranscriptFile(url: url) }
                )
                .dropDestination(for: URL.self) { items, _ in
                    guard let url = items.first else { return false }
                    model.importRelayTranscriptFile(url: url)
                    return true
                } isTargeted: { targeted in
                    isTranscriptDropTargeted = targeted
                }
            }
        }
        .padding(.vertical, Space.md)
        .gridProbe("relay-sources", area: "page")
        .padding(.horizontal, Space.margin)
    }

    private func dropZoneCard(
        title: String,
        subtitle: String,
        isLoaded: Bool,
        isTargeted: Bool,
        primaryButtonTitle: String,
        primaryButtonHelp: String,
        secondaryButtonTitle: String?,
        secondaryButtonHelp: String,
        onPrimary: @escaping () -> Void,
        onSecondary: (() -> Void)?,
        onDropURL: @escaping (URL) -> Void
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        return VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                Image(systemName: isLoaded ? "doc.text.fill" : "doc.badge.plus")
                    .foregroundStyle(isLoaded ? Surface.info : .secondary)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: Space.xs)
                if isLoaded {
                    StatusBadge(title: "Loaded", symbol: "checkmark.circle.fill", tone: .ready)
                }
            }

            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.middle)

            HStack(spacing: Space.sm) {
                Button(primaryButtonTitle, action: onPrimary)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(primaryButtonHelp)
                    .accessibilityLabel(primaryButtonTitle)

                if let secondaryButtonTitle, let onSecondary {
                    Button(secondaryButtonTitle, action: onSecondary)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help(secondaryButtonHelp)
                        .accessibilityLabel(secondaryButtonTitle)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(Space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isTargeted ? Palette.accentSoft.opacity(0.45) : Surface.card, in: shape)
        .overlay(
            shape.strokeBorder(
                isTargeted ? Palette.accent : Surface.hairline,
                style: StrokeStyle(lineWidth: isTargeted ? 1.5 : 1, dash: isTargeted ? [6, 4] : [])
            )
        )
    }

    // MARK: - Translation Options & Action Bar

    private var optionsAndActionBar: some View {
        @Bindable var model = model
        let appleEligibility = model.relayAppleEligibility
        let effectiveBackend = model.effectiveRelayBackend
        let backendOptions: [SubtitleTranslationBackend] = appleEligibility.isEligible
            ? SubtitleTranslationBackend.allCases
            : [.mlsAIProvider]
        let backendBinding = Binding<SubtitleTranslationBackend>(
            get: { effectiveBackend },
            set: { model.relayBackend = $0 }
        )

        return VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.md) {
                StatusBadge(
                    title: mode.title,
                    symbol: mode == .transcriptGroundedRelay ? "text.book.closed.fill" : "globe",
                    tone: mode == .transcriptGroundedRelay ? .info : .neutral
                )
                .help(mode.shortDescription)

                AdaptiveOptionPicker(
                    "Source",
                    options: sourceLanguageOptions,
                    selection: $model.relaySourceLanguageCode,
                    help: "Language of the input subtitle file"
                ) { RelayTargetLanguage.resolve(code: $0).displayName }
                .frame(maxWidth: 200)

                AdaptiveOptionPicker(
                    "Target",
                    options: RelayTargetLanguage.commonPresets,
                    selection: $model.relayTargetLanguage,
                    help: "Target translation language; non-English targets automatically set {lang} export tags and spellcheck language"
                ) { "\($0.displayName) (\($0.exportLangTag))" }
                .frame(maxWidth: 240)

                AdaptiveOptionPicker(
                    "Backend",
                    options: backendOptions,
                    selection: backendBinding,
                    help: "Choose Apple On-Device Translation for fast offline Mode 1 / 2a drafts, or MLS AI Provider for Mode 2b grounding, glossary, Character Sheet, and Dual eng/enm"
                ) { $0.title }
                .frame(maxWidth: 260)

                Spacer(minLength: Space.sm)

                if model.relayIsTranslating {
                    Button("Stop", systemImage: "stop.fill", role: .destructive) {
                        model.cancelRelayTranslation()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Cancel the active subtitle translation task")
                    .accessibilityLabel("Stop translation")
                } else {
                    Button {
                        model.startRelayTranslation()
                    } label: {
                        Label("Translate Subtitles", systemImage: "sparkles")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(model.relayPrimaryCues.isEmpty)
                    .help("Opt-in: translate loaded subtitle cues using \(effectiveBackend.title)")
                    .accessibilityLabel("Translate Subtitles")
                }
            }

            HStack(spacing: Space.md) {
                if mode == .transcriptGroundedRelay {
                    AdaptiveOptionPicker(
                        "Timing Anchor",
                        options: RelayTimingAnchorMode.allCases,
                        selection: $model.relayTimingAnchor,
                        help: "Keep Foreign Timing preserves foreign cue count and timestamps; Anchor to Original Transcript switches output timing to the original CC"
                    ) { $0.title }
                    .frame(maxWidth: 280)
                }

                Toggle("Include signs & typesets", isOn: $model.relayIncludeSignsAndTypesets)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .help("Dialogue cues only by default. Enable to also translate non-vector sign and typeset cues while preserving ASS tags.")

                Toggle("Preset Glossary & Character Sheet", isOn: $model.relayUseShowPresetContext)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .help("Feed Show Preset glossary, Character Sheet, and Translation Memory into MLS AI Provider (disable to use Apple On-Device Translation in Modes 1 & 2a)")

                if model.relaySupportsDualHonorifics {
                    Toggle("Dual eng / enm (Honorifics)", isOn: $model.relayDualHonorificsEnabled)
                        .toggleStyle(.checkbox)
                        .controlSize(.small)
                        .help("Generate paired English (No Honorifics) [eng] and English (Honorifics) [enm] tracks via MLS AI Provider")
                }

                Spacer(minLength: Space.sm)

                if !model.relayTargetLanguage.isEnglish {
                    StatusBadge(
                        title: "{\(model.relayTargetLanguage.exportLangTag)} · Spellcheck: \(model.relayResolvedSpellcheckLanguage)",
                        symbol: "textformat.abc",
                        tone: .info
                    )
                    .help("Automatic non-English output filename language tag and resolved macOS spellcheck language")
                }

                if effectiveBackend == .appleOnDeviceTranslation {
                    StatusBadge(
                        title: model.relayAppleAvailability.badgeTitle,
                        symbol: model.relayAppleAvailability.symbolName,
                        tone: appleAvailabilityTone(model.relayAppleAvailability)
                    )
                    .help(model.relayAppleAvailability.detailMessage)
                }

                InfoPopoverButton(
                    title: "Video-Optional Subtitle & Relay Translator",
                    message: "Works on standalone .ass, .srt, and .vtt files with zero video attached.\n\n• Mode 1 (Translate CC): translates an original-language CC file directly.\n• Mode 2a (Direct Relay): translates a foreign subtitle file preserving cue count and timing.\n• Mode 2b (Transcript-Grounded Relay): attaches overlapping original transcript lines (±250 ms), grounds meaning, and flags divergences or omissions.\n\nASS override blocks ({...}) and \\N/\\h breaks are protected via ASSTagSafeReplaceEngine. Apply to an active Episode or Sub Compare session previews in Checkpoint Diff and commits in one ⌘Z step."
                )
            }

            if !appleEligibility.isEligible, let reason = appleEligibility.reason {
                HStack(spacing: Space.xs) {
                    Image(systemName: "info.circle")
                        .font(.caption)
                        .foregroundStyle(Surface.info)
                        .accessibilityHidden(true)
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, Space.md)
        .gridProbe("relay-options", area: "page")
        .padding(.horizontal, Space.margin)
    }

    private func appleAvailabilityTone(_ state: AppleTranslationAvailabilityState) -> StatusTone {
        switch state {
        case .installed: .ready
        case .needsDownload: .warning
        case .unsupported: .error
        case .unknown, .checking: .neutral
        }
    }

    // MARK: - Progress, Omissions & Review List

    private var translatingProgressCard: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    ProgressView()
                        .controlSize(.small)
                    Text(model.relayProgressText.isEmpty ? "Translating subtitles…" : model.relayProgressText)
                        .font(.callout.weight(.medium))
                    Spacer()
                    if model.relayTotalCues > 0 {
                        Text("\(model.relayCompletedCues) / \(model.relayTotalCues)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                ProgressView(value: model.relayProgressFraction, total: 1.0)
            }
        }
    }

    private var omittedTranscriptCard: some View {
        SectionCard {
            FullRowDisclosure(
                "Omitted Original Transcript Lines (\(model.relayOmittedIntervals.count))",
                help: "Expand to inspect original transcript speech intervals that had no overlapping foreign subtitle cue",
                isExpanded: $showOmissionsDisclosure
            ) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(model.relayOmittedIntervals) { omitted in
                        HStack(alignment: .top, spacing: Space.sm) {
                            Text("\(SubtitleCue.formatMs(omitted.startMs)) → \(SubtitleCue.formatMs(omitted.endMs))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Text(omitted.transcriptText)
                                .font(.callout)
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
    }

    private var reviewHeaderBar: some View {
        HStack(spacing: Space.md) {
            AdaptiveOptionPicker(
                "Filter",
                options: RelayReviewFilter.allCases,
                selection: $reviewFilter,
                help: "Show all translated cues or only cues with Mode 2b divergence or omission flags"
            ) { filter in
                switch filter {
                case .all: "All (\(model.relayDraftItems.count))"
                case .divergencesOnly: "Divergences Only (\(divergenceCount))"
                }
            }
            .frame(maxWidth: 260)

            if !model.relayLastProviderLabel.isEmpty {
                Label(model.relayLastProviderLabel, systemImage: "cpu")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: Space.sm)

            Button {
                model.openRelayCheckpointDiffPreview()
            } label: {
                Label("Preview Diff & Apply (⌘Z)", systemImage: "checkmark.rectangle.stack")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(model.relayDraftItems.isEmpty || model.relayIsTranslating || model.resolvedRelayApplyScope == nil)
            .help(
                model.resolvedRelayApplyScope == nil
                    ? "Open an Extraction Job or Sub Compare session to apply via Checkpoint Diff, or use Export… for standalone files"
                    : "Preview Before → After changes in Checkpoint Diff and apply in one atomic ⌘Z undo step"
            )
            .accessibilityLabel("Preview Diff and Apply")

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
            .controlSize(.small)
            .disabled(model.relayDraftItems.isEmpty || model.relayIsTranslating)
            .help("Export translated subtitles directly to .ass, .srt, or .vtt (with Dual eng/enm sidecars when enabled)")
            .accessibilityLabel("Export Translated Subtitles")
        }
    }

    private var reviewList: some View {
        LazyVStack(alignment: .leading, spacing: Space.sm) {
            ForEach(visibleItems) { item in
                RelayCueDraftRowCard(
                    item: item,
                    showTranscriptColumn: mode == .transcriptGroundedRelay,
                    showHonorificsField: model.relayEffectiveDualHonorifics,
                    isSelected: model.relaySelectedCueID == item.cueID,
                    onSelect: { model.relaySelectedCueID = item.cueID },
                    onToggleIncluded: { model.toggleRelayDraftInclusion(cueID: item.cueID) },
                    onEditTranslated: { updated in
                        model.updateRelayDraftText(cueID: item.cueID, text: updated, undoManager: undoManager)
                    },
                    onEditHonorifics: { updated in
                        model.updateRelayHonorificsText(cueID: item.cueID, text: updated, undoManager: undoManager)
                    }
                )
            }
        }
        .gridProbe("relay-rows", area: "page")
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label(
                isForeignMode ? "No Foreign Subtitles Translated Yet" : "No CC Subtitles Translated Yet",
                systemImage: isForeignMode ? "text.book.closed" : "globe"
            )
        } description: {
            Text(
                model.relayPrimaryCues.isEmpty
                    ? "Import a standalone .ass, .srt, or .vtt subtitle file above (no video required). Translation never runs automatically."
                    : "\(model.relayPrimaryCues.count) cues ready (\(mode.title)). Click Translate Subtitles to generate a reviewable draft."
            )
        } actions: {
            HStack(spacing: Space.sm) {
                Button(isForeignMode ? "Import Foreign Subs…" : "Import CC File…") {
                    pickSubtitleFile(isTranscript: false)
                }
                .buttonStyle(.bordered)
                .help("Choose a standalone .ass, .srt, or .vtt subtitle file")

                if !model.relayPrimaryCues.isEmpty {
                    Button("Translate Subtitles") {
                        model.startRelayTranslation()
                    }
                    .buttonStyle(.borderedProminent)
                    .help("Run opt-in subtitle translation with \(model.effectiveRelayBackend.title)")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(Space.margin)
    }

    private func relayStatusStrip(message: String, isError: Bool, onDismiss: @escaping () -> Void) -> some View {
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

    private func pickSubtitleFile(isTranscript: Bool) {
        let panel = NSOpenPanel()
        panel.title = isTranscript ? "Attach Original-Language Transcript / CC" : "Import Subtitle File"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = ["ass", "ssa", "srt", "vtt"].compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK, let url = panel.url {
            if isTranscript {
                model.importRelayTranscriptFile(url: url)
            } else {
                model.importRelayPrimaryFile(url: url)
            }
        }
    }
}

// MARK: - Cue Review Card

private struct RelayCueDraftRowCard: View {
    @Environment(\.appearsActive) private var appearsActive

    let item: RelayCueDraftItem
    let showTranscriptColumn: Bool
    let showHonorificsField: Bool
    let isSelected: Bool
    let onSelect: @MainActor () -> Void
    let onToggleIncluded: @MainActor () -> Void
    let onEditTranslated: @MainActor (String) -> Void
    let onEditHonorifics: @MainActor (String) -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)

        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                Toggle("", isOn: Binding(get: { item.isIncluded }, set: { _ in onToggleIncluded() }))
                    .labelsHidden()
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .help("Include this cue when applying via Checkpoint Diff or exporting")
                    .accessibilityLabel("Include cue \(item.index)")

                Text("#\(String(format: "%03d", item.index))")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()

                Text("\(SubtitleCue.formatMs(item.startMs)) → \(SubtitleCue.formatMs(item.endMs))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                if let style = item.styleName, !style.isEmpty {
                    StatusBadge(title: style, symbol: "textformat", tone: .neutral)
                }

                if item.wasSkippedAsSign {
                    StatusBadge(title: "Sign (Untouched)", symbol: "signpost.right", tone: .neutral)
                        .help("Skipped automatically by Dialogue-Only default; enable Include signs & typesets to translate")
                }

                ForEach(item.divergenceFlags) { flag in
                    StatusBadge(
                        title: flag.kind.title,
                        symbol: flag.kind.symbolName,
                        tone: divergenceTone(flag.kind)
                    )
                    .help(flag.explanation)
                }

                Spacer(minLength: 0)
            }

            HStack(alignment: .top, spacing: Space.md) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Source Cue")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(item.originalCueText)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Space.sm)
                        .background(Surface.logBackground, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if showTranscriptColumn {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text("Overlapping Transcript")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(
                            item.overlappingTranscriptLines.isEmpty
                                ? "No overlapping transcript line"
                                : item.overlappingTranscriptLines.joined(separator: "\n")
                        )
                        .font(.callout)
                        .foregroundStyle(item.overlappingTranscriptLines.isEmpty ? Surface.quietText : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Space.sm)
                        .background(Surface.logBackground, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                        .textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(showHonorificsField ? "Translated (eng — No Honorifics)" : "Translated")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField(
                        "Translated subtitle…",
                        text: Binding(
                            get: { item.translatedText },
                            set: { onEditTranslated($0) }
                        ),
                        axis: .vertical
                    )
                    .textFieldStyle(.roundedBorder)
                    .font(.body)
                    .lineLimit(1...4)
                    .disabled(item.wasSkippedAsSign)
                    .help("Edit translated subtitle text (ASS tags preserved; ⌘Z to undo)")
                    .accessibilityLabel("Translated cue \(item.index)")

                    if showHonorificsField && !item.wasSkippedAsSign {
                        Text("Honorifics Variant (enm)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.top, Space.xs)
                        TextField(
                            "English with honorifics (enm)…",
                            text: Binding(
                                get: { item.honorificsTranslatedText ?? item.translatedText },
                                set: { onEditHonorifics($0) }
                            ),
                            axis: .vertical
                        )
                        .textFieldStyle(.roundedBorder)
                        .font(.callout)
                        .lineLimit(1...4)
                        .help("Edit English Honorifics (enm) track wording")
                        .accessibilityLabel("Honorifics translation for cue \(item.index)")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !item.divergenceFlags.isEmpty {
                VStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(item.divergenceFlags) { flag in
                        HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                            Image(systemName: flag.kind.symbolName)
                                .font(.caption)
                                .foregroundStyle(divergenceTone(flag.kind).foreground)
                                .accessibilityHidden(true)
                            Text("\(flag.kind.title): \(flag.explanation)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.top, Space.xs)
            }
        }
        .padding(Space.md)
        .background(isSelected && appearsActive ? Palette.accentSoft.opacity(0.45) : Surface.card, in: shape)
        .overlay(
            shape.strokeBorder(
                item.hasDivergence ? Surface.warning : (isSelected && appearsActive ? Palette.accent : Surface.hairline),
                lineWidth: isSelected ? 1.5 : 1
            )
        )
        .contentShape(shape)
        .onTapGesture(perform: onSelect)
    }

    private func divergenceTone(_ kind: RelayDivergenceKind) -> StatusTone {
        switch kind {
        case .meaningDivergence: .error
        case .omittedFromForeign: .warning
        case .addedInForeign: .warning
        case .honorificsOrRegisterShift: .info
        }
    }
}

// MARK: - Checkpoint Diff Confirmation Sheet (Atomic ⌘Z Apply)

struct RelayCheckpointDiffSheetView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let session: RelayPendingDiffApplySession
    let undoManager: UndoManager?

    @State private var selectedIDs: Set<String> = []

    private var changes: [CheckpointCueDiff] {
        session.diff.changes
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                Image(systemName: "checkmark.rectangle.stack")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Preview Translation Diff")
                        .font(.headline)
                    Text("Target: \(session.destinationTitle) · \(session.scope.sourceKind.title) · Commits as one ⌘Z undo step")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: Space.sm)
                StatusBadge(title: "\(changes.count) changes", symbol: "arrow.left.arrow.right", tone: .info)
            }
            .padding(.horizontal, Space.margin)
            .padding(.vertical, Space.lg)

            Divider()

            if changes.isEmpty {
                ContentUnavailableView(
                    "No Cue Changes to Apply",
                    systemImage: "checkmark.circle",
                    description: Text("All included translated cues already match the target cues.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: Space.sm) {
                    Button("Select All") {
                        selectedIDs = Set(changes.map(\.id))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Select every changed cue for application")

                    Button("Select None") {
                        selectedIDs.removeAll()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Clear all checked rows")

                    Spacer()
                    Text("\(selectedIDs.count) of \(changes.count) selected")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, Space.margin)
                .padding(.vertical, Space.sm)
                .overlay(alignment: .bottom) { Divider() }

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Space.sm) {
                        ForEach(changes) { entry in
                            diffRow(entry)
                        }
                    }
                    .padding(Space.margin)
                }
            }

            Divider()

            HStack(spacing: Space.sm) {
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("Apply Selected (\(selectedIDs.count))") {
                    _ = model.confirmRelayDiffApply(
                        session: session,
                        selectedDiffIDs: selectedIDs,
                        undoManager: undoManager
                    )
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(selectedIDs.isEmpty)
                .keyboardShortcut(.defaultAction)
                .help("Apply checked translation changes in one atomic ⌘Z undo step")
            }
            .padding(.horizontal, Space.margin)
            .padding(.vertical, Space.md)
        }
        .frame(minWidth: 720, minHeight: 520)
        .noInitialFocus()
        .onAppear {
            selectedIDs = Set(changes.map(\.id))
        }
    }

    private func diffRow(_ entry: CheckpointCueDiff) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        let cueID = entry.current?.id ?? entry.baseline?.id
        let flags = cueID.flatMap { session.divergenceFlagsByCueID[$0] } ?? []
        let isChecked = selectedIDs.contains(entry.id)

        return HStack(alignment: .top, spacing: Space.sm) {
            Toggle("", isOn: Binding(
                get: { isChecked },
                set: { checked in
                    if checked { selectedIDs.insert(entry.id) } else { selectedIDs.remove(entry.id) }
                }
            ))
            .labelsHidden()
            .toggleStyle(.checkbox)
            .accessibilityLabel("Apply cue \(entry.displayIndex)")

            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.sm) {
                    Text("#\(entry.displayIndex)")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                    StatusBadge(title: entry.kind.title, symbol: entry.kind.symbolName, tone: .info)
                    if let current = entry.current {
                        Text("\(SubtitleCue.formatMs(current.startMs)) → \(SubtitleCue.formatMs(current.endMs))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    ForEach(flags) { flag in
                        StatusBadge(title: flag.kind.title, symbol: flag.kind.symbolName, tone: .warning)
                            .help(flag.explanation)
                    }
                }

                HStack(alignment: .top, spacing: Space.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Before")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(entry.baseline?.text ?? "—")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("After")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(entry.current?.text ?? "—")
                            .font(.callout)
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .padding(Space.md)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
    }
}
