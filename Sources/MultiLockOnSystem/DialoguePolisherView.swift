import MultiLockOnSystemKit
import SwiftUI

/// S-059 Single-Line AI Dialogue Polisher sheet (`⌘⇧P`) shared across
/// Flagged Review, STT Compare, and Sub Compare.
struct DialoguePolisherSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    @State private var showContextPacket: Bool = false
    @State private var showManualJapanese: Bool = false

    private static let quickNudges: [String] = [
        "Shorter",
        "More natural",
        "More sarcastic",
        "Softer",
        "More formal",
    ]

    var body: some View {
        Group {
            if let session = model.dialoguePolisherSession {
                sheetContent(session: session)
            }
        }
        .frame(minWidth: LayoutMetric.sheetWide, idealWidth: 720, minHeight: 520, idealHeight: 680)
        .noInitialFocus()
    }

    private func sheetContent(session: DialoguePolisherSession) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar(session: session)
                .overlay(alignment: .bottom) { Divider() }

            ScrollView {
                VStack(alignment: .leading, spacing: Space.md) {
                    currentLineCard(session: session)
                    contextPacketCard(session: session)
                    speakerVoiceCard(session: session)
                    nudgeAndRegenerateCard(session: session)
                    optionsSection(session: session)
                }
                .padding(Space.margin)
            }
        }
        .kitMotion(.smooth, value: session.suggestions.count)
        .kitMotion(.smooth, value: showContextPacket)
        .kitMotion(.smooth, value: showManualJapanese)
    }

    // MARK: - Header

    private func headerBar(session: DialoguePolisherSession) -> some View {
        HStack(spacing: Space.sm) {
            Label("Polish Line #\(String(format: "%03d", session.cueIndex))", systemImage: "sparkles")
                .font(.headline)
                .monospacedDigit()

            Text(session.formattedTimeRange)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            StatusBadge(
                title: "\(String(format: "%.2f", Double(session.durationMs) / 1000.0))s · \(String(format: "%.1f", session.currentCPS)) CPS",
                symbol: session.currentCPS > 20 ? "gauge.with.needle.fill" : "gauge.with.needle",
                tone: session.currentCPS > 20 ? .warning : .neutral
            )

            if session.preservedTags.hasPreservedTags {
                StatusBadge(title: "ASS Tags Preserved", symbol: "curlybraces", tone: .info)
                    .help("Leading/trailing .ass override tags were stripped before sending to AI and will be reattached cleanly on Apply.")
            }

            Spacer(minLength: Space.sm)

            if !session.providerModelLabel.isEmpty {
                HStack(spacing: Space.xs) {
                    if HostedModelDescriptor.tierBadgeTitle(for: session.providerModelLabel) != nil {
                        ModelTierBadges(
                            modelID: session.providerModelLabel,
                            local: false,
                            showAccessBadge: false
                        )
                    }
                    Text(session.providerModelLabel)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Button("Close") {
                model.closeDialoguePolisher()
            }
            .keyboardShortcut(.escape, modifiers: [])
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Close the Dialogue Polisher without modifying the cue (Escape)")
        }
        .padding(.horizontal, Space.margin)
        .padding(.vertical, Space.md)
    }

    // MARK: - Active Cue Preview

    private func currentLineCard(session: DialoguePolisherSession) -> some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.xs) {
                    Text("Current Dialogue")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if !session.speakerLabel.isEmpty {
                        StatusBadge(title: session.speakerLabel, symbol: "person.wave.2", tone: .info)
                    }
                    Spacer()
                    Text("Preset: \(session.presetName) • \(session.honorificsPolicy.shortTitle)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text(session.plainText)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)

                if !session.autoJapaneseText.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                        StatusBadge(title: "JP Ground Truth", symbol: "character.ja", tone: .info)
                        Text(session.autoJapaneseText)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    .padding(.top, Space.xs)
                }
            }
        }
    }

    // MARK: - Automatic Context Packet & Manual Japanese Fallback

    private func contextPacketCard(session: DialoguePolisherSession) -> some View {
        let contextCountSummary = "\(session.beforeContext.count) before • \(session.afterContext.count) after"
        let collapsedSummary = session.contextClipReason == nil
            ? "Context Packet (\(contextCountSummary) • \(session.matchedGlossaryTerms.count) glossary hits)"
            : "Context Packet (\(contextCountSummary) • Clipped)"

        return SectionCard {
            VStack(alignment: .leading, spacing: Space.sm) {
                FullRowDisclosure(
                    "Context Packet",
                    collapsedTitle: collapsedSummary,
                    help: "Inspect and adjust the 3–5 surrounding lines, scene-cut/silence clipping, Japanese ground truth, and matched glossary terms sent with this request",
                    isExpanded: $showContextPacket
                ) {
                    VStack(alignment: .leading, spacing: Space.sm) {
                        HStack(spacing: Space.md) {
                            AdaptiveOptionPicker(
                                "Surrounding Window",
                                options: [3, 4, 5],
                                selection: Binding(
                                    get: { session.contextWindowSize },
                                    set: { model.updateDialoguePolisherContextWindow($0) }
                                ),
                                help: "Choose how many surrounding lines (3–5) before and after to attach, automatically clipped at > 5 s silence gaps or >= 0.30 scene cuts"
                            ) { "\($0) lines before & after" }
                            .frame(maxWidth: 260)

                            if let clipReason = session.contextClipReason {
                                StatusBadge(title: clipReason, symbol: "scissors", tone: .warning)
                            }

                            Spacer()
                        }

                        if !session.beforeContext.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Before")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                ForEach(Array(session.beforeContext.enumerated()), id: \.offset) { _, line in
                                    contextLineRow(line)
                                }
                            }
                        }

                        if !session.afterContext.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("After")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                ForEach(Array(session.afterContext.enumerated()), id: \.offset) { _, line in
                                    contextLineRow(line)
                                }
                            }
                        }

                        if !session.matchedGlossaryTerms.isEmpty {
                            HStack(spacing: Space.xs) {
                                Text("Matched Glossary:")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                ForEach(session.matchedGlossaryTerms.prefix(6)) { term in
                                    StatusBadge(title: term.term, symbol: "character.book.closed", tone: .neutral)
                                }
                            }
                        }
                    }
                }

                if !session.hasAutoJapanese {
                    Divider()
                    FullRowDisclosure(
                        "Manual Japanese Line (Optional)",
                        collapsedTitle: session.manualJapaneseText.isEmpty
                            ? "Add Optional Japanese Reference Line…"
                            : "Manual Japanese Reference Attached",
                        help: "Paste the original Japanese dialogue when no ASR or Japanese track is loaded so the AI treats it as semantic ground truth",
                        isExpanded: $showManualJapanese
                    ) {
                        TextField(
                            "Paste original Japanese dialogue for semantic ground truth…",
                            text: Binding(
                                get: { model.dialoguePolisherSession?.manualJapaneseText ?? "" },
                                set: { model.dialoguePolisherSession?.manualJapaneseText = $0 }
                            ),
                            axis: .vertical
                        )
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...3)
                        .help("Original Japanese dialogue used strictly as semantic ground truth; output stays English + ASCII Modified Hepburn Romaji only")
                    }
                }
            }
        }
    }

    private func contextLineRow(_ line: DialogueContextItem) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("· \(line.englishText.isEmpty ? "(empty)" : line.englishText)")
                .font(.caption)
                .foregroundStyle(.primary)
                .lineLimit(2)
            if !line.japaneseText.isEmpty {
                Text("  JP: \(line.japaneseText)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    // MARK: - Speaker / Character Voice Memory

    private func speakerVoiceCard(session: DialoguePolisherSession) -> some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.xs) {
                    Label("Speaker / Character Voice (Optional)", systemImage: "person.wave.2")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    InfoPopoverButton(
                        title: "Per-Character Show Preset Voice Memory",
                        message: "Describe the speaker's personality, register, or speech quirks (for example: “Deadpan veteran officer, curt phrasing” or “Energetic teen, uses contractions”).\n\nWhen this cue has an .ass Actor or diarized speaker label, check Remember for this character to save the note inside the active Show Preset (and include it in Show Preset JSON exports)."
                    )
                    Spacer()
                }

                TextField(
                    "e.g. Dry sarcastic mentor, terse sentences; uses casual contractions…",
                    text: Binding(
                        get: { model.dialoguePolisherSession?.speakerDescription ?? "" },
                        set: { model.dialoguePolisherSession?.speakerDescription = $0 }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .help("Optional character voice description used to tailor the In-Character polish option")

                if !session.speakerLabel.isEmpty {
                    Toggle(
                        "Remember for “\(session.speakerLabel)” in \(session.presetName)",
                        isOn: Binding(
                            get: { model.dialoguePolisherSession?.rememberCharacterVoice ?? false },
                            set: { model.dialoguePolisherSession?.rememberCharacterVoice = $0 }
                        )
                    )
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .help("Save this character description inside the active Show Preset so future lines by \(session.speakerLabel) pre-fill automatically")
                }
            }
        }
    }

    // MARK: - Quick Nudge & Regenerate

    private func nudgeAndRegenerateCard(session: DialoguePolisherSession) -> some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    TextField(
                        "Optional nudge (e.g. shorter, more sarcastic, softer)…",
                        text: Binding(
                            get: { model.dialoguePolisherSession?.userNudge ?? "" },
                            set: { model.dialoguePolisherSession?.userNudge = $0 }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        model.generateDialoguePolishOptions()
                    }
                    .help("Enter a quick steering nudge and press Return or click Regenerate")

                    if session.isGenerating {
                        Button("Stop", systemImage: "stop.fill", role: .destructive) {
                            model.cancelDialoguePolisherBackgroundWork()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Cancel the active polish request")
                    } else {
                        Button {
                            model.generateDialoguePolishOptions()
                        } label: {
                            Label(
                                session.suggestions.isEmpty ? "Generate Options" : "Regenerate",
                                systemImage: "arrow.clockwise"
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .keyboardShortcut(.return, modifiers: .command)
                        .help("Generate 3–4 structured English rewrite options with the current context, voice note, and nudge (Command-Return)")
                    }
                }

                HStack(spacing: Space.xs) {
                    Text("Quick nudges:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(Self.quickNudges, id: \.self) { chip in
                        Button(chip) {
                            model.dialoguePolisherSession?.userNudge = chip
                            model.generateDialoguePolishOptions()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(session.isGenerating)
                        .help("Regenerate dialogue polish options with nudge “\(chip)”")
                    }
                    Spacer()
                }
            }
        }
    }

    // MARK: - 3–4 Actionable Option Cards

    private func optionsSection(session: DialoguePolisherSession) -> some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            if session.isGenerating {
                SectionCard {
                    HStack(spacing: Space.sm) {
                        ProgressView()
                            .controlSize(.small)
                        Text(session.progressText.isEmpty ? "Generating dialogue polish options…" : session.progressText)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                }
            }

            if let error = session.errorMessage {
                HStack(spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Surface.danger)
                        .accessibilityHidden(true)
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.primary)
                    Spacer()
                }
                .padding(Space.md)
                .background(Surface.dangerFill, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            }

            ForEach(session.suggestions) { option in
                DialoguePolishOptionCard(
                    option: option,
                    durationMs: session.durationMs,
                    hasPreservedTags: session.preservedTags.hasPreservedTags,
                    onApply: {
                        model.applyDialoguePolishOption(option, undoManager: undoManager)
                    }
                )
            }
        }
    }
}

struct DialoguePolishOptionCard: View {
    let option: LinePolishSuggestion
    let durationMs: Int
    let hasPreservedTags: Bool
    let onApply: () -> Void

    private var cps: Double {
        DialogueContextClipper.charactersPerSecond(text: option.text, durationMs: durationMs)
    }

    private var wrappedPreview: String {
        DialogueContextClipper.balancedPreview(option.text)
    }

    private var toneBadgeInfo: (symbol: String, tone: StatusTone) {
        let lower = option.tone.lowercased()
        if lower.contains("tight") || lower.contains("cps") || lower.contains("concise") {
            return ("gauge.with.needle", .ready)
        }
        if lower.contains("character") {
            return ("theatermasks", .info)
        }
        if lower.contains("clean") || lower.contains("faithful") {
            return ("checkmark.seal", .neutral)
        }
        return ("sparkles", .info)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        let badge = toneBadgeInfo
        let fitsCPS = cps <= 20.0

        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                StatusBadge(title: option.tone, symbol: badge.symbol, tone: badge.tone)

                StatusBadge(
                    title: "\(String(format: "%.1f", cps)) CPS",
                    symbol: fitsCPS ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                    tone: fitsCPS ? .ready : .warning
                )
                .help("Live reading speed for this rewrite over \(durationMs) ms (target <= 20 CPS)")

                Spacer(minLength: Space.sm)

                Button(action: onApply) {
                    Label("Apply", systemImage: "checkmark")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help(
                    hasPreservedTags
                        ? "Apply this rewrite, reattaching preserved .ass override tags atomically (⌘Z to undo)"
                        : "Apply this rewrite to the subtitle cue (⌘Z to undo)"
                )
            }

            Text(wrappedPreview)
                .font(.body.weight(.medium))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.sm)
                .background(Surface.logBackground, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                .textSelection(.enabled)

            if !option.note.isEmpty {
                Text(option.note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Space.md)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
    }
}
