import MultiLockOnSystemKit
import SwiftUI

/// Toggleable visibility options for the 3 synchronized Audio STT layers inside `STTCompareCard`.
struct STTLayerVisibility: Equatable, Sendable {
    var showOriginal: Bool = true
    var showRomanized: Bool = true
    var showEnglish: Bool = true

    static let none = STTLayerVisibility(showOriginal: false, showRomanized: false, showEnglish: false)
}

/// Custom DesignKit Component #3 (`design/KIT.md`):
/// 4-Layer Aligned STT Compare & Inline Edit Card displaying:
/// 1. Visual & Audio Anchor (cropped cue frame, timestamps with `-50ms`/`+50ms` nudges, badges, audio clip play),
/// 2. Always-Editable Live OCR Text (inline multi-line editor, live CPS, formatting & structural actions),
/// 3. Synchronized Original STT, Romanized STT, and English STT sub-rows with `Copy to Editor` / `Insert Below`.
struct STTCompareCard: View {
    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.kitForcedState) private var forcedState

    let index: Int
    let startMs: Int
    let endMs: Int
    let cropImage: CGImage?
    var sourceCue: SubtitleCue? = nil
    var onBookmark: (() -> Void)? = nil
    @Binding var editedText: String
    let isItalic: Bool
    let isTopZone: Bool
    let isDualSpeaker: Bool
    let isTypeset: Bool
    let isVerified: Bool
    let flagReasons: [String]
    let sttOriginal: String
    let sttRomanized: String
    let sttEnglish: String
    let qaSuggestion: String
    var speakerLabel: String = ""
    var reconciliationTooltip: String = ""
    var reviewControls: KitCueReviewControls? = nil
    var handle: RowHandle? = nil
    var sign: SignTag? = nil
    var song = SongTag()
    var tags: LineTagButtons? = nil
    var hygiene: HygieneCallout? = nil
    let layers: STTLayerVisibility
    var isNearDuplicate = false
    let isSelected: Bool
    let isPlayingAudio: Bool
    /// The line being edited, and what is misspelled. Samples in the Component Gallery have neither.
    var focus: Binding<UUID?>? = nil
    var spelling: SpellcheckIndex? = nil

    /// A click on the card, with the keys that were held.
    let onSelect: @MainActor (NSEvent.ModifierFlags) -> Void
    let onInspectFrame: () -> Void
    let onToggleAudio: () -> Void
    let onNudgeStart: (Int) -> Void
    let onNudgeEnd: (Int) -> Void
    let onVerify: () -> Void
    let onToggleItalic: () -> Void
    let onToggleTopZone: () -> Void
    let onToggleDualSpeaker: () -> Void
    let onToggleTypeset: () -> Void
    let onSplit: () -> Void
    var combineCount = 1
    var combineIssue: CueCoalescingEngine.CombineIssue? = nil
    /// The line below, which **Combine with Next** takes. Empty for the last line.
    var combineNext: String? = nil
    let onCombine: () -> Void
    let onDelete: () -> Void
    let onCopySTTToEditor: (String) -> Void
    let onInsertSTTBelow: (String) -> Void
    var isPolishDisabled: Bool = false
    var onPolishLine: (() -> Void)? = nil
    var locks: CueLockFlags = []
    var renderedWidthReport: RenderedCueWidthReport? = nil
    var onToggleTextLock: (() -> Void)? = nil
    var onToggleTimingLock: (() -> Void)? = nil

    private var hasDivergence: Bool {
        flagReasons.contains(CueFlagReason.sttMeaningDivergence.rawValue)
    }

    private var cps: Double {
        let sec = max(0.25, Double(max(1, endMs - startMs)) / 1000.0)
        return Double(editedText.replacingOccurrences(of: "\n", with: "").count) / sec
    }

    private var effectiveSelected: Bool {
        if let forcedState {
            return forcedState == .selected || forcedState == .focused
        }
        return isSelected
    }

    private var borderColor: Color {
        if forcedState == .focused || forcedState == .selected {
            return Palette.accent
        }
        if effectiveSelected {
            return appearsActive ? Palette.accent : Surface.hairline
        }
        return Surface.hairline
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)

        VStack(alignment: .leading, spacing: Space.md) {
            // LAYER 1 — Visual & Audio Anchor
            // Narrow cards move the buttons under the times, so neither is ever squeezed.
            HStack(alignment: .center, spacing: Space.sm) {
                handle
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: Space.md) {
                        cropButton
                        VStack(alignment: .leading, spacing: Space.xs) {
                            timing
                            HStack(spacing: Space.xs) { badges }
                                .fixedSize()
                        }
                        Spacer(minLength: Space.sm)
                        actions
                    }
                    HStack(alignment: .center, spacing: Space.md) {
                        cropButton
                        VStack(alignment: .leading, spacing: Space.sm) {
                            timing
                            actions
                            if hasBadges {
                                WrappingRow(spacing: Space.xs) { badges }
                            }
                        }
                    }
                }
            }

            // LAYER 2 — Always-Editable Live OCR Text + CPS + Quick Controls
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(alignment: .firstTextBaseline) {
                    Label("OCR Subtitle (Live Edit)", systemImage: "text.cursor")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(editedText.count) chars • \(String(format: "%.1f", cps)) CPS")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(cps > 22 ? Surface.warning : .secondary)

                    RenderedWidthOverflowPill(report: renderedWidthReport)

                    if let onPolishLine {
                        Button(action: onPolishLine) {
                            Label("Polish Line", systemImage: "sparkles")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(isPolishDisabled)
                        .help(
                            isPolishDisabled
                                ? "Disabled for \\p[1-9] vector drawing cues"
                                : "Open the Single-Line AI Dialogue Polisher with surrounding context and Japanese ground truth (⇧⌘P)"
                        )
                    }
                }

                editorField
                    .kitConfidenceOutline(reviewControls?.confidence, radius: Radius.xs)

                hygiene

                reviewControls

                WrappingRow(spacing: Space.xs) {
                    if let sign { SignTagButton(tag: sign) }
                    if let tags { SongTagPicker(tags: tags) }
                    compactTogglePill("Italic", symbol: "italic", active: isItalic, help: "Toggle italic (⌘I)", action: onToggleItalic)
                    compactTogglePill("Top (\\an8)", symbol: "arrow.up.to.line", active: isTopZone, help: "Toggle Top \\an8 zone", action: onToggleTopZone)
                    compactTogglePill("Dual", symbol: "person.2", active: isDualSpeaker, help: "Toggle Dual Speaker", action: onToggleDualSpeaker)
                    compactTogglePill(
                        "Typeset", symbol: "textformat.alt", active: isTypeset,
                        help: sign?.isSign == true ? "Remove the sign tag to change the Typeset style" : "Toggle Typeset sign style",
                        action: onToggleTypeset
                    )
                    .disabled(sign?.isSign == true)

                    HStack(spacing: Space.sm) {
                        Button(action: onSplit) {
                            Label("Split", systemImage: "scissors")
                                .font(.caption)
                        }
                        .buttonStyle(.borderless)
                        .help("Split cue cleanly at its midpoint (⌥⌘S)")

                        CombineLinesButton(selectedCount: combineCount, issue: combineIssue, next: combineNext, action: onCombine)
                            .buttonStyle(.borderless)

                        Button(role: .destructive, action: onDelete) {
                            Image(systemName: "trash")
                                .font(.title3)
                                .frame(width: LayoutMetric.rowActionSize, height: LayoutMetric.rowActionSize)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Delete cue #\(index)")
                        .help("Delete cue (⌘⌫, undoable with ⌘Z)")
                    }
                    .rowTrailing()
                }

                if let sign, sign.isSign { SignCommentField(tag: sign) }
            }

            // LAYERS 3–5 — Synchronized Audio STT Sub-Rows
            if (layers.showOriginal && !sttOriginal.isEmpty)
                || (layers.showRomanized && !sttRomanized.isEmpty)
                || (layers.showEnglish && !sttEnglish.isEmpty)
            {
                Divider()
                VStack(alignment: .leading, spacing: Space.xs) {
                    if layers.showOriginal && !sttOriginal.isEmpty {
                        sttSubRow(
                            label: "Original STT",
                            symbol: "waveform",
                            text: sttOriginal,
                            highlighted: false,
                            showActions: false
                        )
                    }
                    if layers.showRomanized && !sttRomanized.isEmpty {
                        sttSubRow(
                            label: "Romanized",
                            symbol: "character.phonetic",
                            text: sttRomanized,
                            highlighted: false,
                            showActions: false
                        )
                    }
                    if layers.showEnglish && !sttEnglish.isEmpty {
                        sttSubRow(
                            label: "English STT",
                            symbol: "sparkles",
                            text: sttEnglish,
                            highlighted: hasDivergence,
                            showActions: true
                        )
                    }
                }
            }
        }
        .padding(Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(borderColor, lineWidth: effectiveSelected ? 2 : 1))
        .opacity(forcedState == .disabled ? 0.55 : 1.0)
        .contentShape(shape)
        .onTapGesture { onSelect(NSEvent.modifierFlags) }
    }

    // MARK: Header Parts

    private var cropButton: some View {
        Button(action: onInspectFrame) {
            ZStack {
                Surface.videoCanvas
                if let sourceCue {
                    STTCueCrop(cue: sourceCue)
                } else if let cropImage {
                    Image(decorative: cropImage, scale: 1.0)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: "photo")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 144, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                    .strokeBorder(Surface.hairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .help("Inspect full video frame at \(SubtitleCue.formatMs(startMs))")
    }

    private var timing: some View {
        HStack(spacing: Space.xs) {
            Text("#\(String(format: "%03d", index))")
                .font(.callout.weight(.semibold))
                .monospacedDigit()

            timingNudgeGroup(
                label: SubtitleCue.formatMs(startMs),
                minusHelp: "Nudge cue start 50ms earlier",
                plusHelp: "Nudge cue start 50ms later",
                onMinus: { onNudgeStart(-50) },
                onPlus: { onNudgeStart(50) }
            )

            Text("→")
                .font(.caption)
                .foregroundStyle(.secondary)

            timingNudgeGroup(
                label: SubtitleCue.formatMs(endMs),
                minusHelp: "Nudge cue end 50ms earlier",
                plusHelp: "Nudge cue end 50ms later",
                onMinus: { onNudgeEnd(-50) },
                onPlus: { onNudgeEnd(50) }
            )
        }
        .lineLimit(1)
        .fixedSize()
    }

    /// The Sign badge says it already.
    private var shownReasons: [String] {
        sign?.isSign == true ? flagReasons.filter { $0 != CueFlagReason.typeset.rawValue } : flagReasons
    }

    private var hasBadges: Bool {
        isNearDuplicate || isVerified || !speakerLabel.isEmpty || isTopZone || sign?.isSign == true || !song.isEmpty
            || !shownReasons.isEmpty
    }

    @ViewBuilder private var badges: some View {
        if isNearDuplicate { NearDuplicateMark() }
        if isVerified {
            StatusBadge(title: "Verified", symbol: "checkmark.circle.fill", tone: .ready)
        }
        if !speakerLabel.isEmpty {
            StatusBadge(title: speakerLabel, symbol: "person.wave.2", tone: .info)
                .help(reconciliationTooltip.isEmpty ? "Speaker \(speakerLabel)" : reconciliationTooltip)
        }
        if isTopZone {
            StatusBadge(title: "Top (\\an8)", symbol: "arrow.up.to.line", tone: .info)
        }
        if let sign, sign.isSign { SignBadge(comment: sign.comment) }
        SongBadge(song: song)
        ForEach(shownReasons.prefix(3), id: \.self) { rawReason in
            let parsed = CueFlagReason(rawValue: rawReason)
            StatusBadge(
                title: rawReason,
                symbol: parsed?.symbol ?? "exclamationmark.triangle.fill",
                tone: parsed == .sttMeaningDivergence ? .warning : .info
            )
        }
    }

    private var actions: some View {
        HStack(spacing: Space.sm) {
            if let sourceCue, let onBookmark {
                ReviewBookmarkButton(marked: sourceCue.isBookmarked, toggle: onBookmark)
            }
            if let onToggleTextLock, let onToggleTimingLock {
                CueLockControls(
                    locks: locks,
                    onToggleTextLock: onToggleTextLock,
                    onToggleTimingLock: onToggleTimingLock
                )
            }
            Button(action: onToggleAudio) {
                Label(
                    isPlayingAudio ? "Stop" : "Play",
                    systemImage: isPlayingAudio ? "stop.fill" : "waveform"
                )
                .font(.caption.weight(.medium))
            }
            .buttonStyle(.bordered)
            .tint(isPlayingAudio ? Palette.accent : nil)
            .controlSize(.small)
            .help("Play or pause this cue’s audio clip. Space previews with 1.5 seconds of pre-roll outside the editor.")

            Button(action: onVerify) {
                Label(isVerified ? "Verified" : "Verify", systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .help("Mark cue verified and jump cursor to next cue (⌘Return)")
        }
        .fixedSize()
    }

    @ViewBuilder
    private var editorField: some View {
        Group {
            if let sourceCue, let spelling, let focus {
                SpelledTextField(
                    title: "Edit subtitle text", text: $editedText, cue: sourceCue, spelling: spelling, focus: focus, onClick: onSelect
                )
            } else {
                SubtitleTextField(title: "Edit subtitle text", text: $editedText, isItalic: isItalic)
            }
        }
        .help("Edit OCR subtitle text directly inline (⌘↓ / ⌘↑ move between cue editors; ⌥Space plays audio)")
    }

    private func timingNudgeGroup(
        label: String,
        minusHelp: String,
        plusHelp: String,
        onMinus: @escaping () -> Void,
        onPlus: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 2) {
            Button("-50", action: onMinus)
                .buttonStyle(.borderless)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .help(minusHelp)
            Text(label)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.primary)
            Button("+50", action: onPlus)
                .buttonStyle(.borderless)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .help(plusHelp)
        }
        .padding(.horizontal, Space.xs)
        .padding(.vertical, 2)
        .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous).strokeBorder(Surface.hairline, lineWidth: 1))
    }

    private func compactTogglePill(
        _ title: String,
        symbol: String,
        active: Bool,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.caption2.weight(active ? .semibold : .regular))
                .foregroundStyle(active ? Palette.accentText : .secondary)
                .padding(.horizontal, Space.sm)
                .padding(.vertical, 2)
                .background(active ? Palette.accentSoft : Color.clear, in: Capsule())
                .overlay(Capsule().strokeBorder(active ? Palette.accent : Surface.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func sttSubRow(
        label: String,
        symbol: String,
        text: String,
        highlighted: Bool,
        showActions: Bool
    ) -> some View {
        let rowShape = RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
        return HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Label(label, systemImage: symbol)
                .font(.caption.weight(.medium))
                .foregroundStyle(highlighted ? Surface.warning : .secondary)
                .frame(width: 108, alignment: .leading)

            Text(text)
                .font(.callout)
                .foregroundStyle(label == "Romanized" ? .secondary : .primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

            if showActions {
                HStack(spacing: Space.xs) {
                    Button("Copy to Editor") {
                        onCopySTTToEditor(text)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Replace the OCR text editor with this English STT translation")

                    Button("Insert Below") {
                        onInsertSTTBelow(text)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Append this English STT line below the current subtitle text")
                }
            }
        }
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xs)
        .background(highlighted ? Surface.warningFill : Color.clear, in: rowShape)
        .overlay(
            rowShape.strokeBorder(highlighted ? Surface.warning.opacity(0.45) : Color.clear, lineWidth: 1)
        )
    }
}

private struct STTCueCrop: View {
    @Environment(AppModel.self) private var model
    let cue: SubtitleCue

    var body: some View {
        CueStillImage(descriptor: model.stillDescriptor(for: cue)) {
            Image(systemName: "photo").foregroundStyle(.secondary)
        }
    }
}
