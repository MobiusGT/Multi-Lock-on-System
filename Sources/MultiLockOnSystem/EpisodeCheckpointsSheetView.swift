import MultiLockOnSystemKit
import SwiftUI

// MARK: - 12-19a Entry Point

/// Toolbar and job card entry for **Checkpoints & Diff…** (⌥⌘K) in ⌘1, ⌘3, ⌘4 and ⌘6.
struct EpisodeCheckpointsButton: View {
    @Environment(AppModel.self) private var model
    let scope: CheckpointScope?
    var isDisabled = false

    var body: some View {
        Button {
            model.openEpisodeCheckpoints(scope: scope)
        } label: {
            Label("Checkpoints", systemImage: "clock.badge.checkmark")
        }
        .disabled(isDisabled || !model.canOpenEpisodeCheckpoints(scope))
        .help("Save named checkpoints, compare them or a .zgmfx bundle with the current cues, and restore selected cues (⌥⌘K)")
        .accessibilityLabel("Open Checkpoints and Diff")
    }
}

// MARK: - Sheet

private enum CheckpointDiffFilter: Hashable {
    case changesOnly
    case allCues

    var title: String {
        switch self {
        case .changesOnly: "Changes Only"
        case .allCues: "All Cues"
        }
    }
}

/// Saved checkpoints and external `.zgmfx` bundles on the leading side; the Snapshot → Current diff with
/// per-cue restore choices on the trailing side. Nothing changes until **Restore Selected**, which hands
/// every checked row to the model as one `⌘Z` step.
struct EpisodeCheckpointsSheetView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let session: EpisodeCheckpointsSession
    let undoManager: UndoManager?

    @State private var draftName = ""
    @State private var draftNote = ""
    @State private var filter: CheckpointDiffFilter = .changesOnly
    @State private var checked: Set<String> = []
    @State private var modes: [String: CheckpointRestoreMode] = [:]
    @State private var restoreTypography = false
    @State private var restoreSongs = false
    @State private var renamingID: UUID?
    @State private var renameText = ""
    @State private var pendingDelete: EpisodeCheckpointSummary?
    @State private var copiedPatchNotes = false
    @State private var copyFeedbackTask: Task<Void, Never>?
    @State private var visualDiffRequest: RenderedSubtitleQCSheetRequest?

    private var changes: [CheckpointCueDiff] { session.diff?.changes ?? [] }

    private var visibleEntries: [CheckpointCueDiff] {
        switch filter {
        case .changesOnly: changes
        case .allCues: session.diff?.entries ?? []
        }
    }

    private var typographyChecked: Bool { restoreTypography && session.diff?.styleProfileChanged == true }
    private var songsChecked: Bool { restoreSongs && session.diff?.songChanges.isEmpty == false }
    private var restoreCount: Int { checked.count + (typographyChecked ? 1 : 0) + (songsChecked ? 1 : 0) }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, Space.margin)
                .padding(.vertical, Space.lg)
            Divider()
            HStack(spacing: 0) {
                snapshotsColumn
                    .frame(width: LayoutMetric.presetListWidth)
                    .frame(maxHeight: .infinity, alignment: .top)
                Divider()
                diffColumn
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            Divider()
            footer
                .padding(.horizontal, Space.margin)
                .padding(.vertical, Space.md)
        }
        .gridArea("checkpoints-sheet", inset: 0)
        .noInitialFocus()
        .task(id: model.exportRevision) { model.refreshCheckpointDiff(session) }
        .onChange(of: session.baseline?.origin) {
            checked.removeAll()
            modes.removeAll()
            (restoreTypography, restoreSongs) = (false, false)
            copiedPatchNotes = false
        }
        .onDisappear {
            copyFeedbackTask?.cancel()
            copyFeedbackTask = nil
        }
        .onChange(of: session.diff) {
            let live = Set(changes.map(\.id))
            checked.formIntersection(live)
            if session.diff?.styleProfileChanged != true { restoreTypography = false }
            if session.diff?.songChanges.isEmpty != false { restoreSongs = false }
        }
        .confirmationDialog(
            "Delete “\(pendingDelete?.name ?? "")”?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { summary in
            Button("Delete Checkpoint", role: .destructive) {
                Task { await model.deleteCheckpoint(id: summary.id, in: session) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This permanently removes the checkpoint. Cues in the episode don’t change.")
        }
        .sheet(item: $visualDiffRequest) { request in
            RenderedSubtitleQCSheetView(request: request)
                .sheetCanvas()
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Image(systemName: "clock.badge.checkmark")
                .font(.headline)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Checkpoints & Diff")
                    .font(.headline)
                Text("\(session.episodeTitle) · \(session.scope.sourceKind.title)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: Space.sm)
            InfoPopoverButton(
                title: "Checkpoints & Diff",
                message: "Save a named checkpoint before risky edits such as mass shifts, re-translation, Smart Rewrap, Find & Replace or QC Fix-It. A checkpoint keeps cue text, timing, zones, flags and review state, the episode’s Song Blocks, and the Show Preset’s ASS typography.\n\nChoose a checkpoint, or compare with a .zgmfx bundle, to see Snapshot → Current differences. Nothing is restored automatically: check the cues you want back, pick Text & Timing, Text Only or Timing Only, then click Restore Selected. The whole restore is one ⌘Z undo step.\n\nCues added since the snapshot are removed only when you check them. ASS typography and Song Blocks are restored only when you check their boxes. A Song Block with a line that is locked in Sub Review stays as it is."
            )
        }
        .gridProbe("checkpoints-header", area: "checkpoints-sheet")
    }

    // MARK: Snapshots Column

    private var snapshotsColumn: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            saveBar
            if let latestExport = session.latestExportRecord {
                Divider()
                exportedMasterSection(latestExport)
            }
            Divider()
            Text("Saved Checkpoints")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            checkpointList
            Divider()
            externalSection
        }
        .padding(Space.lg)
    }

    private func exportedMasterSection(_ record: EpisodeExportRecord) -> some View {
        let isSelected = session.baseline?.origin == .exportedMaster(record.id)
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        let dateText = record.exportedAt.formatted(date: .abbreviated, time: .standard)
        let subtitle = record.primaryFilename.map { "\(dateText) · \(record.cuesSnapshot.count) cues · \($0)" }
            ?? "\(dateText) · \(record.cuesSnapshot.count) cues"
        return VStack(alignment: .leading, spacing: Space.xs) {
            Text("Released Baseline")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Button {
                model.selectExportedMasterBaseline(record, in: session)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Last Exported Master", systemImage: "checkmark.seal")
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                .padding(Space.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background {
                if isSelected { shape.fill(Surface.cardHover) }
            }
            .overlay(shape.strokeBorder(isSelected ? Palette.accent : Surface.hairline, lineWidth: 1))
            .help("Compare the current episode directly against the last exported master release")
            .accessibilityLabel("Last Exported Master, \(record.cuesSnapshot.count) cues, exported \(dateText)")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
    }

    private var saveBar: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                TextField(
                    "Checkpoint Name",
                    text: $draftName,
                    prompt: Text(EpisodeCheckpoint.defaultName(at: context.date))
                )
                .textFieldStyle(.roundedBorder)
                .onSubmit(save)
                .help("Name this checkpoint, then press Return to save. Leave it empty to name it after the current time.")
                .accessibilityLabel("Checkpoint name")
            }
            TextField("Note", text: $draftNote, prompt: Text("Note (optional)"), axis: .vertical)
                .lineLimit(1...3)
                .textFieldStyle(.roundedBorder)
                .help("An optional note, for example what you’re about to change")
                .accessibilityLabel("Checkpoint note")
            HStack(spacing: Space.sm) {
                if session.isSaving {
                    ProgressView()
                        .controlSize(.small)
                }
                Spacer(minLength: 0)
                Button("Save", systemImage: "plus.circle", action: save)
                    .disabled(session.isSaving)
                    .help("Save the current cues\(session.presetName.map { " and \($0)’s ASS typography" } ?? "") as a checkpoint (Return)")
            }
            .controlSize(.small)
        }
    }

    @ViewBuilder
    private var checkpointList: some View {
        if session.isLoadingList {
            HStack(spacing: Space.sm) {
                ProgressView()
                    .controlSize(.small)
                Text("Loading checkpoints…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if session.checkpoints.isEmpty {
            Text("No checkpoints yet. Save one before a risky edit.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(session.checkpoints) { summary in
                        CheckpointListRow(
                            summary: summary,
                            isSelected: session.baseline?.origin == .checkpoint(summary.id),
                            isRenaming: renamingID == summary.id,
                            renameText: $renameText,
                            onSelect: { model.selectCheckpointBaseline(id: summary.id, in: session) },
                            onBeginRename: {
                                renameText = summary.name
                                renamingID = summary.id
                            },
                            onCommitRename: { commitRename(summary.id) },
                            onCancelRename: { renamingID = nil },
                            onDelete: { pendingDelete = summary }
                        )
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private var externalSection: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            if let baseline = session.baseline, baseline.isExternal {
                VStack(alignment: .leading, spacing: 2) {
                    Label(baseline.title, systemImage: "shippingbox")
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("\(baseline.cues.count) cues · read only")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .padding(Space.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Surface.cardHover, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .strokeBorder(Palette.accent, lineWidth: 1)
                )
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Comparing with \(baseline.title), \(baseline.cues.count) cues")
            }
            Button("Compare with .zgmfx Bundle…", systemImage: "shippingbox") {
                model.presentCheckpointZGMFXComparison(in: session)
            }
            .controlSize(.small)
            .help("Compare the current episode with any .zgmfx bundle, for example one from another machine. The bundle isn’t changed.")
        }
    }

    private func save() {
        guard !session.isSaving else { return }
        let name = draftName
        let note = draftNote
        Task {
            if await model.createCheckpoint(name: name, note: note, in: session) {
                draftName = ""
                draftNote = ""
            }
        }
    }

    private func commitRename(_ id: UUID) {
        let name = renameText
        guard !EpisodeCheckpoint.sanitizedName(name).isEmpty else { return }
        Task {
            if await model.renameCheckpoint(id: id, to: name, in: session) { renamingID = nil }
        }
    }

    // MARK: Diff Column

    private var diffColumn: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            if let message = session.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(Surface.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Error: \(message)")
            }
            if let baseline = session.baseline {
                diffHeader(baseline)
                if session.diff?.styleProfileChanged == true {
                    typographyBanner(baseline)
                }
                if let songs = session.diff?.songChanges, !songs.isEmpty { songBanner(songs) }
                diffContent
            } else if session.isLoadingList || session.isLoadingBaseline {
                progress("Loading snapshot…")
            } else {
                placeholder
            }
        }
        .padding(Space.lg)
    }

    private func diffHeader(_ baseline: CheckpointBaseline) -> some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Snapshot → Current")
                        .font(.callout.weight(.semibold))
                    Text("\(baseline.title) · \(baseline.createdAt.formatted(date: .abbreviated, time: .standard)) · \(baseline.cues.count) cues")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: Space.sm)
                AdaptiveOptionPicker(
                    "Show",
                    options: [CheckpointDiffFilter.changesOnly, .allCues],
                    selection: $filter,
                    help: "Show only cues that differ from the snapshot, or every cue"
                ) { $0.title }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            if let summary = session.diff?.summary {
                HStack(spacing: Space.sm) {
                    StatusBadge(
                        title: "\(summary.changed) Changed",
                        symbol: summary.changed == 0 ? "checkmark.circle" : "circle.lefthalf.filled",
                        tone: summary.changed == 0 ? .ready : .warning
                    )
                    .help("Cues that differ from the snapshot")
                    StatusBadge(title: "\(summary.textTotal) Text", symbol: CheckpointCueDiffKind.textChanged.symbolName, tone: .neutral)
                        .help("Cues whose text, zone, italics or flags differ")
                    StatusBadge(title: "\(summary.timingTotal) Timing", symbol: CheckpointCueDiffKind.timingChanged.symbolName, tone: .neutral)
                        .help("Cues whose start or end time differs")
                    StatusBadge(title: "\(summary.added) Added", symbol: CheckpointCueDiffKind.addedInCurrent.symbolName, tone: .neutral)
                        .help("Cues added since the snapshot")
                    StatusBadge(title: "\(summary.removed) Removed", symbol: CheckpointCueDiffKind.removedFromCurrent.symbolName, tone: .neutral)
                        .help("Snapshot cues missing from the current episode")
                }
                .accessibilityElement(children: .combine)
            }
            HStack(spacing: Space.sm) {
                Button {
                    copyPatchNotes()
                } label: {
                    Label(
                        copiedPatchNotes ? "Copied v2 Patch Notes" : "Copy v2 Patch Notes",
                        systemImage: copiedPatchNotes ? "checkmark" : "doc.on.doc"
                    )
                }
                .disabled(session.diff == nil || session.isDiffing)
                .help("Copy shareable Markdown v2 patch notes comparing the current episode against \(baseline.title)")
                .accessibilityLabel("Copy v2 Patch Notes")

                Button {
                    model.exportCheckpointPatchNotes(in: session)
                } label: {
                    Label("Export Patch Notes…", systemImage: "square.and.arrow.up")
                }
                .disabled(session.diff == nil || session.isDiffing)
                .help("Save Markdown v2 patch notes (.md) comparing the current episode against \(baseline.title)")
                .accessibilityLabel("Export Patch Notes")

                Button {
                    visualDiffRequest = model.makeCheckpointVisualDiffRequest(for: session)
                } label: {
                    Label("Visual Render Diff…", systemImage: "sparkles.rectangle.stack")
                }
                .disabled(session.baseline == nil || session.isDiffing)
                .help("Visually compare the rendered libass subtitle pixels between \(baseline.title) and the current episode")
                .accessibilityLabel("Visual Render Diff against \(baseline.title)")

                Spacer(minLength: 0)
            }
            .controlSize(.small)
        }
        .gridProbe("checkpoints-diff-header", area: "checkpoints-sheet", edge: "diff")
    }

    private func copyPatchNotes() {
        guard model.copyCheckpointPatchNotes(in: session) else { return }
        copiedPatchNotes = true
        copyFeedbackTask?.cancel()
        copyFeedbackTask = Task {
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { copiedPatchNotes = false }
        }
    }

    private func typographyBanner(_ baseline: CheckpointBaseline) -> some View {
        banner(
            "ASS Typography Differs", symbol: "textformat", detail: typographyDetail(baseline),
            option: "Also restore ASS typography from this snapshot", isOn: $restoreTypography,
            help: "Off by default, so restoring cues never changes show styles unexpectedly"
        )
    }

    private func songBanner(_ changes: [CheckpointSongChange]) -> some View {
        let shown = changes.prefix(3).map(\.title) + (changes.count > 3 ? ["\(changes.count - 3) more"] : [])
        return banner(
            "Song Blocks Differ", symbol: "music.note.list",
            detail: "Since the snapshot, \(shown.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))).",
            option: "Also restore the Song Blocks from this snapshot", isOn: $restoreSongs,
            help: "Off by default. All Song Blocks of the episode return to the snapshot, with their lyrics and effects"
        )
    }

    private func banner(_ title: String, symbol: String, detail: String, option: String, isOn: Binding<Bool>, help: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        return HStack(alignment: .top, spacing: Space.md) {
            Image(systemName: symbol)
                .font(.headline)
                .foregroundStyle(Surface.info)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(title)
                    .font(.callout.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle(option, isOn: isOn)
                    .toggleStyle(.checkbox)
                    .help(help)
            }
            Spacer(minLength: 0)
        }
        .padding(Space.md)
        .background(Surface.infoFill, in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
        .accessibilityElement(children: .contain)
    }

    private func typographyDetail(_ baseline: CheckpointBaseline) -> String {
        let preset = session.presetName.map { "“\($0)”" } ?? "the Show Preset"
        let current = model.checkpointPreset(for: session.scope)?.assStyleProfile
        switch (baseline.styleProfile, current) {
        case (nil, _):
            return "The snapshot used the built-in styles. Restoring returns \(preset) to them."
        case (_, nil):
            return "\(preset) uses the built-in styles now. Restoring brings back the snapshot’s styles."
        case let (old?, new?):
            let roles = ASSStyleRole.allCases.filter { old[$0] != new[$0] }.map(\.title)
            let list = roles.isEmpty ? "starter details" : roles.formatted(.list(type: .and))
            return "\(list) \(roles.count == 1 ? "differs" : "differ") from \(preset)."
        }
    }

    @ViewBuilder
    private var diffContent: some View {
        if let diff = session.diff {
            if diff.changes.isEmpty {
                matchesState(othersDiffer: diff.hasDifferences)
                if filter == .allCues { rowList }
            } else {
                rowList
            }
        } else {
            progress("Comparing…")
        }
    }

    private var rowList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.sm) {
                ForEach(visibleEntries) { entry in
                    CheckpointDiffRow(
                        entry: entry,
                        isChecked: checkBinding(entry.id),
                        mode: modeBinding(entry.id)
                    )
                }
            }
        }
        .frame(maxHeight: .infinity)
        .gridProbe("checkpoints-diff-list", area: "checkpoints-sheet", edge: "diff")
    }

    private func matchesState(othersDiffer: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Image(systemName: "checkmark.circle")
                .foregroundStyle(Surface.success)
                .accessibilityHidden(true)
            Text(othersDiffer ? "Cues match this snapshot" : "Current episode matches this snapshot")
                .font(.callout)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .background(Surface.successFill, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func progress(_ title: String) -> some View {
        HStack(spacing: Space.sm) {
            ProgressView()
                .controlSize(.small)
            Text(title)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var placeholder: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            Label("Nothing to Compare Yet", systemImage: "clock.badge.checkmark")
                .font(.callout.weight(.semibold))
            Text("Save a checkpoint, or click Compare with .zgmfx Bundle…, to see how the current episode differs.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func checkBinding(_ id: String) -> Binding<Bool> {
        Binding(
            get: { checked.contains(id) },
            set: { isOn in
                if isOn { checked.insert(id) } else { checked.remove(id) }
            }
        )
    }

    private func modeBinding(_ id: String) -> Binding<CheckpointRestoreMode> {
        Binding(get: { modes[id] ?? .both }, set: { modes[id] = $0 })
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: Space.sm) {
            Button("Select All Changes") {
                checked = Set(changes.filter { $0.kind != .addedInCurrent }.map(\.id))
            }
            .disabled(changes.allSatisfy { $0.kind == .addedInCurrent || checked.contains($0.id) })
            .help("Check every changed and removed cue. Cues added since the snapshot stay unchecked, so they’re removed only when you check them yourself.")

            Button("Select None") {
                checked.removeAll()
                (restoreTypography, restoreSongs) = (false, false)
            }
            .disabled(checked.isEmpty && !restoreTypography && !restoreSongs)
            .help("Uncheck every cue, the typography box and the Song Blocks box")

            if !changes.isEmpty {
                Text("\(checked.count) of \(changes.count) selected")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Close") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .help("Close without restoring anything (Esc)")
            Button("Restore Selected (\(restoreCount))", action: restore)
                .buttonStyle(.borderedProminent)
                .disabled(restoreCount == 0 || session.isDiffing)
                .help("Restore \(restoredParts) from the snapshot as one ⌘Z undo step")
        }
        .controlSize(.regular)
        .gridProbe("checkpoints-footer", area: "checkpoints-sheet")
    }

    private var restoredParts: String {
        ["the checked cues", typographyChecked ? "ASS typography" : nil, songsChecked ? "Song Blocks" : nil].compactMap { $0 }
            .formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
    }

    private func restore() {
        guard let diff = session.diff else { return }
        let selections = Dictionary(uniqueKeysWithValues: checked.map { ($0, modes[$0] ?? .both) })
        let plan = CheckpointDiffEngine.resolve(diff.entries, selections: selections)
        let typography = typographyChecked
        guard !plan.isEmpty || typography || songsChecked else { return }
        model.applyCheckpointRestore(plan, restoreTypography: typography, restoreSongs: songsChecked, in: session, undoManager: undoManager)
        dismiss()
    }
}

// MARK: - Checkpoint Row

private struct CheckpointListRow: View {
    let summary: EpisodeCheckpointSummary
    let isSelected: Bool
    let isRenaming: Bool
    @Binding var renameText: String
    let onSelect: () -> Void
    let onBeginRename: () -> Void
    let onCommitRename: () -> Void
    let onCancelRename: () -> Void
    let onDelete: () -> Void

    @FocusState private var renameFocused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        HStack(alignment: .top, spacing: Space.xs) {
            if isRenaming {
                renameEditor
            } else {
                Button(action: onSelect) {
                    details
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Compare the current episode with this checkpoint")
                .accessibilityLabel("\(summary.name), \(summary.cueCount) cues, saved \(dateText)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])

                Button("Rename", systemImage: "pencil", action: onBeginRename)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Rename this checkpoint")
                    .accessibilityLabel("Rename \(summary.name)")
                Button("Delete", systemImage: "trash", action: onDelete)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Delete this checkpoint permanently")
                    .accessibilityLabel("Delete \(summary.name)")
            }
        }
        .controlSize(.small)
        .padding(Space.sm)
        .background {
            if isSelected { shape.fill(Surface.cardHover) }
        }
        .overlay(shape.strokeBorder(isSelected ? Palette.accent : Surface.hairline, lineWidth: 1))
    }

    private var dateText: String {
        summary.createdAt.formatted(date: .abbreviated, time: .standard)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(summary.name)
                .font(.callout.weight(.medium))
                .lineLimit(1)
                .truncationMode(.tail)
            Text("\(dateText) · \(summary.cueCount) cues")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if !summary.note.isEmpty {
                Text(summary.note)
                    .font(.caption)
                    .foregroundStyle(Surface.quietText)
                    .lineLimit(2)
            }
        }
    }

    private var renameEditor: some View {
        HStack(spacing: Space.xs) {
            TextField("Checkpoint Name", text: $renameText)
                .textFieldStyle(.roundedBorder)
                .focused($renameFocused)
                .onSubmit(onCommitRename)
                .onExitCommand(perform: onCancelRename)
                .help("Press Return to rename")
                .accessibilityLabel("New name for \(summary.name)")
            Button("Rename", systemImage: "checkmark", action: onCommitRename)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .disabled(EpisodeCheckpoint.sanitizedName(renameText).isEmpty)
                .help("Save the new name")
            Button("Cancel Rename", systemImage: "xmark", action: onCancelRename)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Keep the current name")
        }
        .onAppear { renameFocused = true }
    }
}

// MARK: - Diff Row

private struct CheckpointDiffRow: View {
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    let entry: CheckpointCueDiff
    @Binding var isChecked: Bool
    @Binding var mode: CheckpointRestoreMode

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        HStack(alignment: .top, spacing: Space.sm) {
            Toggle("Restore this cue", isOn: $isChecked)
                .toggleStyle(.checkbox)
                .labelsHidden()
                .help(checkHelp)
                .opacity(entry.kind.isChange ? 1 : 0)
                .disabled(!entry.kind.isChange)
                .accessibilityHidden(!entry.kind.isChange)

            VStack(alignment: .leading, spacing: Space.xs) {
                headerLine
                comparison
                if !entry.attributeChanges.isEmpty {
                    Text("Also changed: \(entry.attributeChanges.map(\.title).formatted(.list(type: .and)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(Space.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(isChecked ? Palette.accent : Surface.hairline, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Cue \(entry.displayIndex), \(entry.kind.title)")
    }

    private var headerLine: some View {
        HStack(spacing: Space.xs) {
            Text("#\(entry.displayIndex)")
                .font(.caption.weight(.semibold).monospacedDigit())
            Text(SubtitleCue.formatMs(entry.startMs))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            StatusBadge(title: entry.kind.title, symbol: entry.kind.symbolName, tone: tone)
                .help(kindHelp)
            if entry.matchMethod == .overlap || entry.matchMethod == .nearest {
                StatusBadge(title: "Matched by Time", symbol: "clock", tone: .neutral)
                    .help("This cue has a different ID in the snapshot, so it was paired by its time span")
            }
            if entry.startDeltaMs != 0 {
                StatusBadge(title: "Δstart \(Self.signed(entry.startDeltaMs)) ms", symbol: "arrow.left.to.line", tone: .info)
                    .help("Current start minus snapshot start")
            }
            if entry.endDeltaMs != 0 {
                StatusBadge(title: "Δend \(Self.signed(entry.endDeltaMs)) ms", symbol: "arrow.right.to.line", tone: .info)
                    .help("Current end minus snapshot end")
            }
            Spacer(minLength: Space.sm)
            if entry.kind == .textAndTimingChanged {
                AdaptiveOptionPicker(
                    "Restore",
                    options: entry.availableRestoreModes,
                    selection: $mode,
                    help: "Restore both text and timing, only the text (keeps current timing) or only the timing (keeps current text)"
                ) { $0.title }
                .labelsHidden()
                .fixedSize()
            }
        }
    }

    @ViewBuilder
    private var comparison: some View {
        switch entry.kind {
        case .unchanged:
            Text(entry.current?.text ?? "")
                .font(.callout)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        default:
            HStack(alignment: .top, spacing: Space.md) {
                column("Snapshot", cue: entry.baseline, side: .removed, missing: "Not in the snapshot")
                Image(systemName: "arrow.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, Space.lg)
                    .accessibilityHidden(true)
                column("Current", cue: entry.current, side: .added, missing: "Missing from the current episode")
            }
        }
    }

    private func column(_ title: String, cue: CheckpointCueSnapshot?, side: OCRDiffSpan.Kind, missing: String) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            if let cue {
                Text("\(SubtitleCue.formatMs(cue.startMs)) → \(SubtitleCue.formatMs(cue.endMs))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text(attributed(cue.text, side: side))
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            } else {
                Text(missing)
                    .font(.callout)
                    .foregroundStyle(Surface.quietText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// Highlights the words only this side has, as `OCRDiffStrip` does (with markers under
    /// Differentiate Without Color).
    private func attributed(_ text: String, side: OCRDiffSpan.Kind) -> AttributedString {
        guard !entry.textSpans.isEmpty else { return AttributedString(text) }
        var result = AttributedString()
        for span in entry.textSpans where span.kind == .equal || span.kind == side {
            guard span.kind == side else {
                result.append(AttributedString(span.text))
                continue
            }
            let marker = side == .removed ? "−" : "+"
            var piece = AttributedString(differentiateWithoutColor ? "[\(marker) \(span.text)]" : span.text)
            if side == .removed {
                piece.foregroundColor = KitInk.exclusionMask
                piece.backgroundColor = KitInk.diffRemoved
                piece.strikethroughStyle = .single
            } else {
                piece.foregroundColor = KitInk.bottomZone
                piece.backgroundColor = KitInk.diffAdded
                piece.underlineStyle = differentiateWithoutColor ? .single : nil
            }
            result.append(piece)
        }
        return result
    }

    private var tone: StatusTone {
        switch entry.kind {
        case .unchanged: .neutral
        case .textChanged, .textAndTimingChanged: .warning
        case .timingChanged: .info
        case .addedInCurrent: .ready
        case .removedFromCurrent: .error
        }
    }

    private var kindHelp: String {
        switch entry.kind {
        case .unchanged: "Same text and timing as the snapshot"
        case .textChanged: "Text differs from the snapshot; timing matches"
        case .timingChanged: "Timing differs from the snapshot; text matches"
        case .textAndTimingChanged: "Both text and timing differ from the snapshot"
        case .addedInCurrent: "Added since the snapshot"
        case .removedFromCurrent: "In the snapshot but missing now"
        }
    }

    private var checkHelp: String {
        switch entry.kind {
        case .addedInCurrent: isChecked ? "Keep this cue" : "Remove this cue, which was added after the snapshot"
        case .removedFromCurrent: isChecked ? "Leave this cue missing" : "Recreate this cue from the snapshot"
        default: isChecked ? "Leave this cue as it is now" : "Restore this cue from the snapshot"
        }
    }

    private static func signed(_ value: Int) -> String {
        value > 0 ? "+\(value)" : "\(value)"
    }
}
