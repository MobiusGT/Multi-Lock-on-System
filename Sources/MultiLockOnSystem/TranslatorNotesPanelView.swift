import MultiLockOnSystemKit
import SwiftUI

// MARK: - 12-21c-2 Cue-Attached Translator Notes Popover & Button

/// Compact TL Note button/badge shown on the active cue in Flagged Review (`⌘3`) and Sub Compare (`⌘6`).
struct TranslatorNoteCueButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    let projectID: UUID
    let cueID: UUID
    let startMs: Int
    let endMs: Int
    var cueIndex: Int? = nil
    var customUndoManager: UndoManager? = nil

    @State private var showPopover = false

    private var notes: [TranslatorNoteRecord] {
        model.translatorNotes(forCueID: cueID, projectID: projectID)
    }

    private var hasASSTopNote: Bool {
        notes.contains { $0.visibility == .assTopStyle }
    }

    var body: some View {
        Button {
            showPopover.toggle()
        } label: {
            HStack(spacing: Space.xs) {
                Image(systemName: notes.isEmpty ? "note.text.badge.plus" : "note.text")
                    .font(.caption2)
                Text(notes.isEmpty ? "TL Note" : "TL Note (\(notes.count))")
                    .font(.caption.weight(notes.isEmpty ? .regular : .semibold))
                    .monospacedDigit()
            }
            .foregroundStyle(notes.isEmpty ? .secondary : (hasASSTopNote ? Palette.accentText : .primary))
            .padding(.horizontal, Space.sm)
            .padding(.vertical, Space.xs)
            .background(
                notes.isEmpty ? Surface.card : Palette.accentSoft,
                in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .strokeBorder(notes.isEmpty ? Surface.hairline : Palette.accent, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .help(notes.isEmpty
            ? "Attach a translator note (ASS Top Style TLNote, Release Notes .md, or Hidden Internal)"
            : "View or edit \(notes.count) translator \(notes.count == 1 ? "note" : "notes") attached to this cue")
        .accessibilityLabel(notes.isEmpty ? "Add translator note" : "Translator notes, \(notes.count) attached")
        .onAppear {
            model.ensureTranslatorNotesLoaded(for: projectID)
        }
        .popover(isPresented: $showPopover, arrowEdge: .bottom) {
            TranslatorNotesPanelView(
                projectID: projectID,
                cueID: cueID,
                startMs: startMs,
                endMs: endMs,
                cueIndex: cueIndex,
                undoManager: customUndoManager ?? undoManager
            )
            .environment(model)
        }
    }
}

/// Quiet popover panel for adding, editing, categorizing, switching visibility, and deleting cue-attached notes.
struct TranslatorNotesPanelView: View {
    @Environment(AppModel.self) private var model

    let projectID: UUID
    let cueID: UUID
    let startMs: Int
    let endMs: Int
    var cueIndex: Int? = nil
    let undoManager: UndoManager?

    @State private var editingNoteID: UUID? = nil
    @State private var draftText: String = ""
    @State private var draftCategory: String = ""
    @State private var draftVisibility: TranslatorNoteVisibility = .releaseNotesMarkdown

    private var notes: [TranslatorNoteRecord] {
        model.translatorNotes(forCueID: cueID, projectID: projectID)
    }

    private var canSave: Bool {
        !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.xs) {
                Label("Translator Notes", systemImage: "note.text")
                    .font(.headline)
                if let cueIndex {
                    Text("#\(cueIndex)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(SubtitleCue.formatMs(startMs)) → \(SubtitleCue.formatMs(endMs))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if !notes.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.sm) {
                        ForEach(notes) { note in
                            noteCard(note)
                        }
                    }
                }
                .frame(maxHeight: 160)

                Divider()
            }

            VStack(alignment: .leading, spacing: Space.sm) {
                Text(editingNoteID == nil ? "Add Note" : "Edit Note")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                TextEditor(text: $draftText)
                    .font(.callout)
                    .frame(minHeight: 64, maxHeight: 96)
                    .padding(Space.xs)
                    .background(Surface.cardHover, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                            .strokeBorder(Surface.hairline, lineWidth: 1)
                    )
                    .help("Write cultural context, wordplay notes, terminology details, or internal QC comments")
                    .accessibilityLabel("Translator note text")

                HStack(spacing: Space.xs) {
                    Text("Category")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("Optional (e.g. Cultural)", text: $draftCategory)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .help("Optional note category shown in ASS Actor and Release Notes")
                }

                HStack(spacing: Space.xs) {
                    ForEach(TranslatorNoteRecord.suggestedCategories, id: \.self) { category in
                        let selected = draftCategory.caseInsensitiveCompare(category) == .orderedSame
                        Button(category) {
                            draftCategory = selected ? "" : category
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .help("Set category to \(category)")
                    }
                }

                AdaptiveOptionPicker(
                    "Visibility",
                    options: TranslatorNoteVisibility.allCases,
                    selection: $draftVisibility,
                    help: "Choose whether this note renders as an ASS TLNote top subtitle, appears in _release_notes.md, or stays internal"
                ) { option in
                    option.title
                }
                .controlSize(.small)

                HStack(spacing: Space.sm) {
                    if editingNoteID != nil {
                        Button("Cancel Edit") {
                            resetDraft()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Discard edits to the selected note")
                    }
                    Spacer()
                    Button(editingNoteID == nil ? "Save Note" : "Update Note") {
                        saveDraft()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!canSave)
                    .help("Save this translator note to the project (⌘Z to undo)")
                }
            }
        }
        .padding(Space.lg)
        .frame(width: 400)
        .noInitialFocus()
        .onAppear {
            model.ensureTranslatorNotesLoaded(for: projectID)
        }
    }

    private func noteCard(_ note: TranslatorNoteRecord) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        return VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.xs) {
                StatusBadge(
                    title: note.visibility.shortTitle,
                    symbol: note.visibility.symbolName,
                    tone: visibilityTone(note.visibility)
                )
                if let category = note.category, !category.isEmpty {
                    Text(category)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: Space.xs)
                Button {
                    editingNoteID = note.id
                    draftText = note.noteText
                    draftCategory = note.category ?? ""
                    draftVisibility = note.visibility
                } label: {
                    Image(systemName: "pencil")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .help("Edit this translator note")
                .accessibilityLabel("Edit translator note")

                Button(role: .destructive) {
                    Task {
                        do {
                            try await model.deleteTranslatorNote(id: note.id, projectID: projectID, undoManager: undoManager)
                            if editingNoteID == note.id { resetDraft() }
                        } catch { model.extractionErrorMessage = error.localizedDescription }
                    }
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .help("Delete this translator note (⌘Z to undo)")
                .accessibilityLabel("Delete translator note")
            }

            Text(note.noteText)
                .font(.callout)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Space.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
    }

    private func visibilityTone(_ visibility: TranslatorNoteVisibility) -> StatusTone {
        switch visibility {
        case .assTopStyle: .info
        case .releaseNotesMarkdown: .ready
        case .hiddenInternal: .neutral
        }
    }

    private func saveDraft() {
        let cleaned = TranslatorNoteRecord.sanitizedNoteText(draftText)
        guard !cleaned.isEmpty else { return }
        let record = TranslatorNoteRecord(
            id: editingNoteID ?? UUID(),
            cueID: cueID,
            startMs: startMs,
            endMs: endMs,
            noteText: cleaned,
            category: draftCategory,
            visibility: draftVisibility
        )
        Task {
            do {
                try await model.upsertTranslatorNote(record, projectID: projectID, undoManager: undoManager)
                resetDraft()
            } catch { model.extractionErrorMessage = error.localizedDescription }
        }
    }

    private func resetDraft() {
        editingNoteID = nil
        draftText = ""
        draftCategory = ""
        draftVisibility = .releaseNotesMarkdown
    }
}
