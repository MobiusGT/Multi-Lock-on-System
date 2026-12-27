import MultiLockOnSystemKit
import SwiftData
import SwiftUI

// MARK: - 21m (S-177) Save to Songs Sheet & Shared Host Modifier

/// Attached once in `ContentView` so **Save to Songs** and **Fix OP/ED** sheets work identically
/// from Sub Review, Karaoke, and Presets & Glossary without adding UI state to `Models.swift`.
struct ShowSongsSheetsModifier: ViewModifier {
    @Environment(AppModel.self) private var model
    let undoManager: UndoManager?
    @Bindable var state: ShowSongsUIState

    func body(content: Content) -> some View {
        content
            .sheet(item: $state.saveSheet) { request in
                SaveToSongsSheetView(request: request, undoManager: undoManager)
                    .environment(model)
                    .sheetCanvas()
            }
            .sheet(item: $state.fixSheet) { request in
                FixOPEDSheetView(request: request, undoManager: undoManager)
                    .environment(model)
                    .sheetCanvas()
            }
    }
}

/// Saves the active episode's OP or ED (from Karaoke page, Song Block, or Sub Review) into the show's
/// unified Songs library. When the target `ThemeSlot` is already occupied, displays a clear diff preview
/// and requires explicit overwrite confirmation.
struct SaveToSongsSheetView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \ShowPreset.createdAt, order: .reverse) private var presets: [ShowPreset]

    let request: SaveToSongsSheetRequest
    let undoManager: UndoManager?

    @State private var selectedPresetUID: UUID?
    @State private var section: SongSection
    @State private var slotNumber: Int
    @State private var title: String = ""
    @State private var episodesText: String = ""
    @State private var includeKaraoke = true
    @State private var keepExistingKaraoke = true
    @State private var catalog = ShowSongCatalog.Result()
    @State private var hasInitializedFields = false
    @State private var hasEpisodeAudio = false
    @State private var isSaving = false

    init(request: SaveToSongsSheetRequest, undoManager: UndoManager?) {
        self.request = request
        self.undoManager = undoManager
        _selectedPresetUID = State(initialValue: request.initialPresetUID)
        _section = State(initialValue: request.initialSlot.section == .none ? .op : request.initialSlot.section)
        _slotNumber = State(initialValue: max(1, request.initialSlot.number))
    }

    private var activePreset: ShowPreset? {
        presets.first { $0.uid == selectedPresetUID } ?? presets.first
    }

    private var slot: ThemeSlot {
        ThemeSlot(section, max(1, slotNumber))
    }

    private var existingSong: ShowSong? {
        catalog.songs.first { $0.slot == slot }
    }

    private var availableNumbers: [Int] {
        let existing = activePreset?.series.slotNumbers(section) ?? [1]
        let next = (existing.max() ?? 0) + 1
        return Array(Set(existing + [next])).sorted()
    }

    private var candidate: ShowSongSaveCandidate? {
        model.buildSaveToSongsCandidate(
            source: request.source,
            jobUID: request.jobUID,
            slot: slot,
            title: title,
            artist: existingSong?.artist,
            episodes: EpisodeSpan.parse(episodesText),
            includeKaraoke: includeKaraoke,
            audioSignature: existingSong?.audioSignature,
            fullAudioSignature: existingSong?.fullAudioSignature
        )
    }

    private var diff: ShowSongSaveDiff? {
        guard let candidate else { return nil }
        return ShowSongSaveDiff.compare(
            existing: existingSong,
            incoming: candidate,
            keepExistingKaraokeIfIncomingEmpty: keepExistingKaraoke
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack(spacing: Space.sm) {
                Label("Save to Songs", systemImage: "music.note.list")
                    .font(.headline)
                Spacer(minLength: Space.sm)
                Text(request.jobTitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                InfoPopoverButton(
                    title: "Save to Songs",
                    message: "Stores this episode's opening or ending in the show's Songs library under a numbered slot (OP1, ED1, etc.), including lyrics, line offsets, cue tags, and optional karaoke timing and effects.\n\nIf the slot already has a song, review the diff before overwriting. Saving is one ⌘Z step."
                )
            }
            .gridProbe("save-songs-header", area: "save-songs-sheet")

            if presets.isEmpty {
                ContentUnavailableView(
                    "No Show Preset",
                    systemImage: "folder.badge.plus",
                    description: Text("Create a Show Preset in Presets & Glossary first so Songs has a show to save into.")
                )
            } else {
                configurationForm
                if let candidate {
                    incomingSummaryCard(candidate)
                } else {
                    Text("No OP/ED lines or karaoke content were found for \(slot.title) in this episode. Tag OP/ED lines in Sub Review or synthesize karaoke first.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let diff, diff.isOccupied {
                    overwriteDiffCard(diff)
                }
            }

            footer
        }
        .padding(Space.xl)
        .frame(width: LayoutMetric.sheetWide)
        .gridArea("save-songs-sheet")
        .task(id: request.jobUID) {
            hasEpisodeAudio = await model.hasReadableAudio(for: request.jobUID)
        }
        .task(id: activePreset?.uid) {
            if selectedPresetUID == nil { selectedPresetUID = presets.first?.uid }
            guard let preset = activePreset else { return }
            let loaded = await model.loadShowSongCatalog(for: preset)
            guard !Task.isCancelled else { return }
            catalog = loaded
            if !hasInitializedFields {
                syncSlotFields()
                hasInitializedFields = true
            }
        }
        .onChange(of: slot) {
            syncSlotFields()
        }
    }

    private var configurationForm: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Space.md, verticalSpacing: Space.sm) {
            GridRow {
                Text("Show Preset")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                AdaptiveOptionPicker(
                    "Show Preset",
                    options: presets.map(\.uid),
                    selection: Binding(
                        get: { activePreset?.uid ?? presets[0].uid },
                        set: { selectedPresetUID = $0 }
                    ),
                    help: "Choose which show's Songs library receives this song"
                ) { uid in
                    presets.first { $0.uid == uid }?.name ?? "Show Preset"
                }
                .labelsHidden()
            }

            GridRow {
                Text("Song Slot")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack(spacing: Space.sm) {
                    Picker("Section", selection: $section) {
                        Text("OP").tag(SongSection.op)
                        Text("ED").tag(SongSection.ed)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 120)

                    AdaptiveOptionPicker(
                        "Slot Number",
                        options: availableNumbers,
                        selection: $slotNumber,
                        help: "Choose an existing slot or the next new slot number"
                    ) { num in
                        let candidateSlot = ThemeSlot(section, num)
                        let occupied = catalog.songs.first { $0.slot == candidateSlot }?.isOccupied == true
                        return occupied ? "\(candidateSlot.title) (Occupied)" : "\(candidateSlot.title) (New)"
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }

            GridRow {
                Text("Title")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                TextField("Song title", text: $title, prompt: Text(slot.title))
                    .textFieldStyle(.roundedBorder)
            }

            GridRow {
                Text("Episodes")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                TextField("Episode range", text: $episodesText, prompt: Text("e.g. eps 1-13"))
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 220)
            }
        }
        .gridProbe("save-songs-form", area: "save-songs-sheet")
    }

    private func incomingSummaryCard(_ candidate: ShowSongSaveCandidate) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        return VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                Label("Ready to Save", systemImage: "tray.and.arrow.down")
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
                Text(candidate.sourceSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Toggle("Include saved karaoke timing, style, and Song Block", isOn: $includeKaraoke)
                .toggleStyle(.checkbox)
                .help("Store syllable timings, lead-in offsets, 21g Bouncing Guide and Pop-Off settings, and any matching Song Block")
            Label(
                hasEpisodeAudio
                    ? "Audio signature (coarse + fine <= 10 ms alignment) will be captured from episode audio."
                    : "Episode audio unavailable — you can capture audio later via Add Audio in Songs.",
                systemImage: hasEpisodeAudio ? "waveform" : "waveform.slash"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
        .gridProbe("save-songs-summary", area: "save-songs-sheet")
    }

    private func overwriteDiffCard(_ diff: ShowSongSaveDiff) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        return VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Surface.warning)
                Text("\(slot.title) is already occupied — review changes before overwriting")
                    .font(.callout.weight(.semibold))
            }

            if diff.fieldChanges.isEmpty && diff.lineChanges.isEmpty {
                Text("The incoming song matches what is already saved in \(slot.title).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.sm) {
                        ForEach(diff.fieldChanges) { change in
                            HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                                Text(change.field)
                                    .font(.caption.weight(.semibold))
                                    .frame(width: 96, alignment: .leading)
                                Text(change.existingSummary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Image(systemName: "arrow.right")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Text(change.incomingSummary)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                        }

                        if !diff.lineChanges.isEmpty {
                            Divider()
                            ForEach(diff.lineChanges.prefix(12)) { line in
                                HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                                    Text("#\(line.index + 1)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .frame(width: 28, alignment: .leading)
                                    switch line.kind {
                                    case .added:
                                        StatusBadge(title: "Add", symbol: "plus", tone: .ready)
                                        Text(line.after ?? "")
                                            .font(.caption)
                                            .lineLimit(1)
                                    case .removed:
                                        StatusBadge(title: "Remove", symbol: "minus", tone: .error)
                                        Text(line.before ?? "")
                                            .font(.caption)
                                            .strikethrough()
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    case .modified:
                                        StatusBadge(title: "Replace", symbol: "arrow.triangle.2.circlepath", tone: .warning)
                                        Text("\(line.before ?? "") → \(line.after ?? "")")
                                            .font(.caption)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }
                            }
                            if diff.lineChanges.count > 12 {
                                Text("…and \(diff.lineChanges.count - 12) more line changes")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: 180)
            }

            if diff.existingHasKaraoke && !diff.incomingHasKaraoke {
                Toggle("Keep existing saved karaoke timing and effects in \(slot.title)", isOn: $keepExistingKaraoke)
                    .toggleStyle(.checkbox)
                    .help("Keep the karaoke bundle already stored in \(slot.title) while updating lyrics and lines")
            }
        }
        .padding(Space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.warningFill, in: shape)
        .overlay(shape.strokeBorder(Surface.warning.opacity(0.4), lineWidth: 1))
        .gridProbe("save-songs-diff", area: "save-songs-sheet")
    }

    private var footer: some View {
        let isOccupied = diff?.isOccupied == true
        return HStack(spacing: Space.sm) {
            Spacer(minLength: 0)
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
                .help("Close without saving")
            Button(isOccupied ? "Overwrite \(slot.title)" : "Save to \(slot.title)") {
                save()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(activePreset == nil || candidate == nil || isSaving)
            .help(isOccupied
                ? "Replace \(slot.title) with the changes shown above in one ⌘Z step"
                : "Store \(slot.title) in this show's Songs library in one ⌘Z step")
        }
        .gridProbe("save-songs-footer", area: "save-songs-sheet")
    }

    private func syncSlotFields() {
        let existing = existingSong
        title = (existing?.title == slot.title) ? "" : (existing?.title ?? "")
        episodesText = EpisodeSpan.summary(existing?.episodes ?? [])
    }

    private func save() {
        guard !isSaving, let preset = activePreset, let candidate else { return }
        isSaving = true
        let source = request.source
        let jobUID = request.jobUID
        let presetUID = preset.uid
        let keepKaraoke = keepExistingKaraoke
        Task {
            let ok = await model.saveSongCandidateCapturingAudio(
                candidate,
                source: source,
                from: jobUID,
                to: presetUID,
                keepExistingKaraoke: keepKaraoke,
                undoManager: undoManager
            )
            isSaving = false
            if ok {
                dismiss()
            }
        }
    }
}
