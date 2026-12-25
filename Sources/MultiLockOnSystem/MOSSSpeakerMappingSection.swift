import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19s MOSS `[Sxx]` Speaker-to-Character Mapping Section

/// Reusable section linking canonical MOSS `[S01]`, `[S02]`, … speaker tags to Character Sheet
/// entries or custom speaker names, with one-click bulk-apply across matching episode cues and
/// Song Block vocalists in one atomic `⌘Z` undo step.
struct MOSSSpeakerMappingSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var environmentUndoManager

    let jobUID: UUID
    let presetUID: UUID?
    let characterSheet: ShowCharacterSheet
    let activeUndoManager: UndoManager?
    var onApplied: ((MOSSSpeakerApplyResult) -> Void)? = nil

    @State private var isExpanded: Bool = true
    @State private var rows: [MOSSMappingRowState] = []
    @State private var includeSongBlocks: Bool = true
    @State private var statusMessage: String? = nil
    @State private var statusIsWarning: Bool = false

    private var effectiveUndoManager: UndoManager? {
        activeUndoManager ?? model.mainUndoManager ?? environmentUndoManager
    }

    private var hasSongBlocks: Bool {
        !model.karaokeSongs(of: jobUID).isEmpty
    }

    private var mappedCount: Int {
        rows.count { $0.hasActiveTarget }
    }

    private var revertCount: Int {
        rows.count { $0.requestsRevert }
    }

    private var canApply: Bool {
        mappedCount > 0 || revertCount > 0
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        VStack(alignment: .leading, spacing: Space.sm) {
            FullRowDisclosure(
                "MOSS [Sxx] Speaker Mapping",
                collapsedTitle: collapsedSummaryTitle,
                help: "Map canonical MOSS [S01], [S02], … speaker labels to Character Sheet entries or custom names across cues and Song Block vocalists",
                isExpanded: $isExpanded
            ) {
                HStack(spacing: Space.sm) {
                    Text("Raw [Sxx] tags stay preserved on mapped cues so you can re-map at any time. Locked cues stay untouched.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: Space.sm)
                    InfoPopoverButton(
                        title: "MOSS [Sxx] Speaker Mapping",
                        message: "Links canonical [S01], [S02], … diarization tags from Stage 1.5 to Character Sheet entries or custom names.\n\n• Bulk-applies across all matching unlocked episode cues and Song Block vocalists in one atomic ⌘Z undo step.\n• Preserves the raw [Sxx] source tag behind the scenes so re-mapping updates the same speaker group cleanly.\n• Respects Cue Locks: lines with locked text are skipped and counted."
                    )
                }

                OnboardingInlineTipView(
                    tip: OnboardingTips.mossSpeakerMapping,
                    guideChapter: .reviewTimingAndMOSS
                )

                if let statusMessage {
                    HStack(spacing: Space.sm) {
                        Image(systemName: statusIsWarning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(statusIsWarning ? Surface.warning : Surface.success)
                            .accessibilityHidden(true)
                        Text(statusMessage)
                            .font(.caption)
                            .foregroundStyle(.primary)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Space.sm)
                    .padding(.vertical, Space.xs)
                    .background(
                        statusIsWarning ? Surface.warningFill : Surface.successFill,
                        in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                    )
                }

                VStack(alignment: .leading, spacing: Space.sm) {
                    ForEach($rows) { $row in
                        mappingRow($row)
                    }
                }

                HStack(spacing: Space.md) {
                    if hasSongBlocks {
                        Toggle("Also update Song Block vocalists", isOn: $includeSongBlocks)
                            .toggleStyle(.checkbox)
                            .controlSize(.small)
                            .help("Rename matching [Sxx] Song Block vocalist profiles and lyric line actors in the same ⌘Z step without re-rendering effects")
                    }

                    Spacer(minLength: Space.sm)

                    Button("Apply MOSS Mapping (⌘Z)") {
                        applyMappings()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!canApply)
                    .help("Bulk-apply all [Sxx] speaker mappings to matching unlocked cues and Song Block vocalists in one atomic ⌘Z undo step")
                }
            }
        }
        .padding(Space.md)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
        .onAppear { reloadSpeakers() }
        .onChange(of: presetUID) { _, _ in reloadSpeakers() }
        .onChange(of: characterSheet) { _, _ in reloadSpeakers() }
    }

    private var collapsedSummaryTitle: String {
        let total = rows.count
        let unresolved = rows.count { !$0.summary.isMapped }
        if unresolved == 0 {
            return "MOSS [Sxx] Speaker Mapping — \(total) \(total == 1 ? "speaker" : "speakers") mapped"
        }
        return "MOSS [Sxx] Speaker Mapping — \(unresolved) of \(total) unmapped"
    }

    private func mappingRow(_ rowBinding: Binding<MOSSMappingRowState>) -> some View {
        let row = rowBinding.wrappedValue
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)

        return VStack(alignment: .leading, spacing: Space.xs) {
            HStack(alignment: .center, spacing: Space.sm) {
                StatusBadge(
                    title: row.canonicalTag,
                    symbol: "person.wave.2",
                    tone: row.summary.isMapped ? .ready : .warning
                )
                .help("Canonical MOSS speaker tag \(row.canonicalTag) (preserved on mapped cues for re-mapping)")

                Text(row.statsSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()

                if row.summary.lockedCueCount > 0 {
                    StatusBadge(
                        title: "\(row.summary.lockedCueCount) locked",
                        symbol: "lock.fill",
                        tone: .neutral
                    )
                    .help("Locked cues are skipped during bulk apply")
                }

                if let currentName = row.summary.currentMappedName, row.summary.isMapped {
                    Text("Current: \(currentName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: Space.xs)
            }

            if !row.summary.sampleLine.isEmpty {
                Text("“\(row.summary.sampleLine)”")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            HStack(spacing: Space.sm) {
                Text("Map to")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 48, alignment: .leading)

                AdaptiveOptionPicker(
                    "Target for \(row.canonicalTag)",
                    options: targetOptions(for: row),
                    selection: rowBinding.selection,
                    help: "Link \(row.canonicalTag) to a Character Sheet entry, enter a custom speaker name, or keep the raw tag"
                ) { option in
                    optionTitle(option, tag: row.canonicalTag)
                }
                .labelsHidden()

                if case .custom = row.selection {
                    TextField("Custom speaker name…", text: rowBinding.customName)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Custom speaker name for \(row.canonicalTag)")
                }
            }
        }
        .padding(Space.sm)
        .background(Surface.canvas.opacity(0.4), in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
    }

    private func targetOptions(for row: MOSSMappingRowState) -> [MOSSTargetOption] {
        var options: [MOSSTargetOption] = [.keepTag]
        if row.summary.isMapped {
            options.append(.revertToTag)
        }
        options.append(contentsOf: characterSheet.characters.map { .character($0.id) })
        options.append(.custom)
        return options
    }

    private func optionTitle(_ option: MOSSTargetOption, tag: String) -> String {
        switch option {
        case .keepTag:
            return "Keep Current"
        case .revertToTag:
            return "Revert to \(tag)"
        case .character(let id):
            return characterSheet.character(byID: id)?.canonicalName ?? "Character"
        case .custom:
            return "Custom Name…"
        }
    }

    private func reloadSpeakers() {
        let discovered = model.discoverMOSSSpeakers(for: jobUID)
        rows = discovered.map { summary in
            let initialSelection: MOSSTargetOption
            let initialCustomName: String

            if let target = summary.currentTarget {
                switch target {
                case .character(let id, let name):
                    if characterSheet.character(byID: id) != nil {
                        initialSelection = .character(id)
                        initialCustomName = ""
                    } else if let byName = characterSheet.character(matchingName: name) {
                        initialSelection = .character(byName.id)
                        initialCustomName = ""
                    } else {
                        initialSelection = .custom
                        initialCustomName = name
                    }
                case .custom(let name):
                    initialSelection = .custom
                    initialCustomName = name
                }
            } else if let mapped = summary.currentMappedName, summary.isMapped {
                if let byName = characterSheet.character(matchingName: mapped) {
                    initialSelection = .character(byName.id)
                    initialCustomName = ""
                } else {
                    initialSelection = .custom
                    initialCustomName = mapped
                }
            } else {
                initialSelection = .keepTag
                initialCustomName = ""
            }

            return MOSSMappingRowState(
                summary: summary,
                selection: initialSelection,
                customName: initialCustomName
            )
        }
    }

    private func applyMappings() {
        var entries: [MOSSSpeakerMappingEntry] = []
        var revertTags: Set<String> = []

        for row in rows {
            switch row.selection {
            case .keepTag:
                if let existing = row.summary.currentTarget {
                    entries.append(MOSSSpeakerMappingEntry(canonicalTag: row.canonicalTag, target: existing))
                }
            case .revertToTag:
                revertTags.insert(row.canonicalTag)
            case .character(let id):
                if let char = characterSheet.character(byID: id), !char.canonicalName.isEmpty {
                    entries.append(
                        MOSSSpeakerMappingEntry(
                            canonicalTag: row.canonicalTag,
                            target: .character(id: char.id, name: char.canonicalName)
                        )
                    )
                }
            case .custom:
                let trimmed = row.customName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    entries.append(
                        MOSSSpeakerMappingEntry(
                            canonicalTag: row.canonicalTag,
                            target: .custom(name: trimmed)
                        )
                    )
                }
            }
        }

        let outcome = model.applyMOSSSpeakerMappings(
            entries,
            revertUnmappedTags: revertTags,
            forJobUID: jobUID,
            presetUID: presetUID,
            includeSongBlocks: includeSongBlocks,
            undoManager: effectiveUndoManager
        )

        reloadSpeakers()

        var parts: [String] = []
        if outcome.updatedCueCount > 0 {
            parts.append("\(outcome.updatedCueCount) \(outcome.updatedCueCount == 1 ? "cue" : "cues") updated")
        }
        if outcome.updatedSongBlockCount > 0 {
            parts.append("\(outcome.updatedSongBlockCount) Song \(outcome.updatedSongBlockCount == 1 ? "Block" : "Blocks") updated")
        }
        if outcome.totalSkippedLockedCount > 0 {
            parts.append("\(outcome.totalSkippedLockedCount) locked skipped")
        }

        if parts.isEmpty {
            statusMessage = "No matching speaker labels changed."
            statusIsWarning = false
        } else {
            statusMessage = parts.joined(separator: " · ") + " (⌘Z to undo)"
            statusIsWarning = outcome.totalSkippedLockedCount > 0 && !outcome.hasAnyUpdate
        }
        onApplied?(outcome)
    }
}

private enum MOSSTargetOption: Hashable {
    case keepTag
    case revertToTag
    case character(UUID)
    case custom
}

private struct MOSSMappingRowState: Identifiable {
    let summary: MOSSSpeakerSummary
    var selection: MOSSTargetOption
    var customName: String

    var id: String { summary.canonicalTag }
    var canonicalTag: String { summary.canonicalTag }

    var hasActiveTarget: Bool {
        switch selection {
        case .keepTag, .revertToTag: false
        case .character: true
        case .custom: !customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    var requestsRevert: Bool {
        selection == .revertToTag
    }

    var statsSummary: String {
        var parts: [String] = []
        if summary.cueCount > 0 {
            parts.append("\(summary.cueCount) \(summary.cueCount == 1 ? "cue" : "cues")")
        }
        if summary.songBlockLineCount > 0 {
            parts.append("\(summary.songBlockLineCount) song \(summary.songBlockLineCount == 1 ? "line" : "lines")")
        }
        return parts.isEmpty ? "Saved mapping" : parts.joined(separator: " · ")
    }
}
