import MultiLockOnSystemKit
import SwiftUI

// MARK: - 12-21c-2 Spreadsheet Round-Trip Conflict Resolution & Checkpoint Diff Sheet

struct SpreadsheetRoundTripSheetView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @Bindable var session: SpreadsheetImportSession
    let undoManager: UndoManager?

    @State private var showDiffPreview = true
    @State private var showLockedDetails = false

    private var applyPlan: SpreadsheetApplyPlan? {
        model.buildSpreadsheetApplyPlan(for: session)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: Space.lg) {
                    if session.isLoading {
                        HStack(spacing: Space.md) {
                            ProgressView()
                            Text("Inspecting \(session.sourceURL.lastPathComponent)…")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        .padding(Space.lg)
                    } else if let error = session.errorMessage {
                        InlineBanner(
                            symbol: "exclamationmark.triangle.fill",
                            title: "Couldn’t Read Spreadsheet",
                            detail: error,
                            tone: .error,
                            actionTitle: "Close",
                            actionHelp: "Close spreadsheet import sheet"
                        ) {
                            dismiss()
                        }
                    } else if let plan = session.plan {
                        summaryStrip(plan)

                        if !plan.staleConflictRows.isEmpty {
                            staleConflictsSection(plan.staleConflictRows)
                        }

                        if !plan.lockedSkippedRows.isEmpty {
                            lockedRowsSection(plan.lockedSkippedRows)
                        }

                        if let applyPlan {
                            checkpointDiffSection(applyPlan)
                        }
                    }
                }
                .padding(Space.xl)
            }

            Divider()
            footerBar
        }
        .frame(width: LayoutMetric.sheetWide, height: 584) // grid: ok modal sheet proportion
        .noInitialFocus()
        .onDisappear {
            model.closeSpreadsheetImportSession()
        }
    }

    private var headerBar: some View {
        HStack(alignment: .top, spacing: Space.md) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Import Spreadsheet Translations")
                    .font(.title3.weight(.semibold))
                Text("\(session.episodeTitle) · \(session.sourceURL.lastPathComponent)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
        }
        .padding(.horizontal, Space.xl)
        .padding(.vertical, Space.lg)
    }

    private func summaryStrip(_ plan: SpreadsheetImportPlan) -> some View {
        HStack(spacing: Space.sm) {
            StatusBadge(
                title: "\(plan.cleanUpdateCount) Clean \(plan.cleanUpdateCount == 1 ? "Update" : "Updates")",
                symbol: "checkmark.circle.fill",
                tone: plan.cleanUpdateCount > 0 ? .ready : .neutral
            )
            StatusBadge(
                title: "\(plan.staleConflictCount) Stale \(plan.staleConflictCount == 1 ? "Conflict" : "Conflicts")",
                symbol: "exclamationmark.triangle.fill",
                tone: plan.staleConflictCount > 0 ? .warning : .neutral
            )
            StatusBadge(
                title: "\(plan.skippedLockedCount) Locked Skipped",
                symbol: "lock.fill",
                tone: plan.skippedLockedCount > 0 ? .info : .neutral
            )
            StatusBadge(
                title: "\(plan.unchangedCount) Unchanged",
                symbol: "equal.circle",
                tone: .neutral
            )
            if plan.unknownCueCount > 0 {
                StatusBadge(
                    title: "\(plan.unknownCueCount) Unknown IDs",
                    symbol: "questionmark.circle",
                    tone: .error
                )
            }
            Spacer()
        }
    }

    private func staleConflictsSection(_ rows: [SpreadsheetImportRow]) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        return VStack(alignment: .leading, spacing: Space.sm) {
            HStack {
                Label("Stale-Translation Conflicts (\(rows.count))", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                    .foregroundStyle(Surface.warning)
                Spacer()
                Button("Keep All Current") {
                    for row in rows {
                        if let id = row.cueID { session.resolutions[id] = .keepCurrent }
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Keep all live MLS edits for every stale conflict")

                Button("Use All Imported") {
                    for row in rows {
                        if let id = row.cueID { session.resolutions[id] = .useImported }
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Apply imported spreadsheet translations for every stale conflict")
            }

            Text("The text or translator note changed, or its original value is missing. Choose which version to keep.")
                .font(.caption)
                .foregroundStyle(.secondary)

            ForEach(rows) { row in
                if case .staleConflict(let currentText, let baselineText, let importedText, let change) = row.status,
                   let cueID = row.cueID
                {
                    VStack(alignment: .leading, spacing: Space.sm) {
                        HStack {
                            Text("#\(row.cueIndex) · \(SubtitleCue.formatMs(row.startMs))")
                                .font(.caption.weight(.semibold).monospacedDigit())
                            Spacer()
                            AdaptiveOptionPicker(
                                "Resolution",
                                options: SpreadsheetConflictResolution.allCases,
                                selection: Binding(
                                    get: { session.resolutions[cueID] ?? .keepCurrent },
                                    set: { session.resolutions[cueID] = $0 }
                                ),
                                help: "Choose whether to keep the live MLS text or adopt the imported spreadsheet text"
                            ) { $0.title }
                            .controlSize(.small)
                        }

                        VStack(alignment: .leading, spacing: Space.xs) {
                            if let change {
                                conflictLine(label: "Local note", text: change.currentNote, tone: .primary)
                                conflictLine(label: "Sheet note", text: change.importedNote, tone: Palette.accentText)
                            }
                            conflictLine(label: "Baseline", text: baselineText, tone: .secondary)
                            conflictLine(label: "Current (MLS)", text: currentText, tone: .primary)
                            conflictLine(label: "Imported", text: importedText, tone: Palette.accentText)
                        }
                    }
                    .padding(Space.md)
                    .background(Surface.card, in: shape)
                    .overlay(shape.strokeBorder(Surface.warning.opacity(0.6), lineWidth: 1))
                }
            }
        }
    }

    private func conflictLine<S: ShapeStyle>(label: String, text: String, tone: S) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 84, alignment: .leading)
            Text(text.isEmpty ? "(empty)" : text)
                .font(.callout)
                .foregroundStyle(tone)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func lockedRowsSection(_ rows: [SpreadsheetImportRow]) -> some View {
        FullRowDisclosure(
            "Locked Cues Skipped (\(rows.count))",
            collapsedTitle: "Locked Cues Skipped · \(rows.count) protected by text lock",
            help: "Cues with CueLockFlags.text enabled are never overwritten by spreadsheet re-import",
            isExpanded: $showLockedDetails
        ) {
            VStack(alignment: .leading, spacing: Space.xs) {
                ForEach(rows.prefix(12)) { row in
                    HStack(spacing: Space.sm) {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text("#\(row.cueIndex) · \(SubtitleCue.formatMs(row.startMs))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        if case .lockedSkipped(_, let importedText) = row.status {
                            Text("Skipped: “\(importedText)”")
                                .font(.caption)
                                .lineLimit(1)
                        }
                    }
                }
                if rows.count > 12 {
                    Text("… and \(rows.count - 12) more locked cues")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func checkpointDiffSection(_ plan: SpreadsheetApplyPlan) -> some View {
        let textChanges = plan.diff.changes
        let total = textChanges.count + plan.noteUpdates.count
        return FullRowDisclosure(
            "Checkpoint Diff Preview (\(total) \(total == 1 ? "change" : "changes"))",
            collapsedTitle: "Checkpoint Diff Preview · \(textChanges.count) text, \(plan.noteUpdates.count) note \(plan.noteUpdates.count == 1 ? "update" : "updates")",
            help: "Review exact Before → After cue changes before committing as one atomic ⌘Z undo step",
            isExpanded: $showDiffPreview
        ) {
            if total == 0 {
                Text("No changes are currently selected to apply.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: Space.sm) {
                    ForEach(textChanges) { entry in
                        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        VStack(alignment: .leading, spacing: Space.xs) {
                            Text("#\(entry.displayIndex) · \(SubtitleCue.formatMs(entry.startMs))")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                            if let before = entry.baseline?.text {
                                Text("Before: \(before)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if let after = entry.current?.text {
                                Text("After: \(after)")
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(.primary)
                            }
                        }
                        .padding(Space.sm)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Surface.cardHover, in: shape)
                    }

                    ForEach(Array(plan.noteUpdates.enumerated()), id: \.offset) { _, noteUpdate in
                        HStack(spacing: Space.sm) {
                            StatusBadge(title: "TL Note", symbol: "note.text", tone: .info)
                            Text(noteUpdate.updatedNote.isEmpty ? "(Cleared note)" : noteUpdate.updatedNote)
                                .font(.caption)
                                .lineLimit(2)
                        }
                    }
                }
            }
        }
    }

    private var footerBar: some View {
        let changeCount = (applyPlan?.textUpdatesByCueID.count ?? 0) + (applyPlan?.noteUpdates.count ?? 0)
        return HStack(spacing: Space.md) {
            if let plan = applyPlan, plan.skippedStaleCount > 0 {
                Text("\(plan.skippedStaleCount) edited since preview, skipped")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let plan = applyPlan, plan.skippedLockedCount > 0 {
                Text("\(plan.skippedLockedCount) locked \(plan.skippedLockedCount == 1 ? "cue" : "cues") protected")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel") {
                dismiss()
            }
            .keyboardShortcut(.escape, modifiers: [])
            .help("Cancel spreadsheet import without changing any cue")

            Button("Apply \(changeCount) \(changeCount == 1 ? "Change" : "Changes")") {
                guard let plan = applyPlan, !plan.isEmpty else { return }
                session.isLoading = true
                Task {
                    let count = await model.applySpreadsheetImport(plan, scope: session.scope, undoManager: undoManager)
                    session.isLoading = false
                    if count > 0 { dismiss() }
                    else { session.errorMessage = model.extractionErrorMessage ?? "No changes were applied." }
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(session.isLoading || applyPlan == nil || applyPlan?.isEmpty == true)
            .help("Commit all approved translations and translator notes in one atomic ⌘Z undo step")
            .accessibilityLabel("Apply spreadsheet changes")
        }
        .padding(.horizontal, Space.xl)
        .padding(.vertical, Space.md)
    }
}
