import Foundation
import SwiftUI

/// 18g: text typed on Presets & Glossary that is not stored yet. A field stores it on Return, when it loses
/// focus and when it goes away. Save Preset, ⌥⌘S, another preset and closing the window store all of it.
@Observable
final class PresetDrafts {
    struct Key: Hashable {
        let presetUID: UUID
        let field: String
    }

    enum Status: Equatable {
        case saved, unsaved
        case failed(String)
    }

    private(set) var hasUnsavedChanges = false
    fileprivate(set) var saveError: String?
    /// Counts the times someone chose Save Preset, so that the button can answer.
    fileprivate(set) var confirmations = 0

    @ObservationIgnored private var order: [Key] = []
    @ObservationIgnored private var commits: [Key: () -> Void] = [:]

    var status: Status {
        if let saveError { return .failed(saveError) }
        return hasUnsavedChanges ? .unsaved : .saved
    }

    func hold(_ key: Key, commit: @escaping () -> Void) {
        if commits.updateValue(commit, forKey: key) == nil { order.append(key) }
        updateFlag()
    }

    func drop(_ key: Key) {
        guard commits.removeValue(forKey: key) != nil else { return }
        order.removeAll { $0 == key }
        updateFlag()
    }

    fileprivate func commit(_ key: Key) -> Bool {
        guard let commit = commits[key] else { return false }
        drop(key)
        commit()
        return true
    }

    /// In the order in which the fields were edited.
    fileprivate func commitAll(for presetUID: UUID? = nil) {
        for key in order where presetUID == nil || key.presetUID == presetUID {
            _ = commit(key)
        }
    }

    private func updateFlag() {
        if hasUnsavedChanges == commits.isEmpty { hasUnsavedChanges = !commits.isEmpty }
    }
}

/// What New Preset… and Rename… ask for.
struct PresetNameRequest: Identifiable {
    let id = UUID()
    /// `nil` makes a new Show Preset.
    var presetUID: UUID?
    var name = ShowPreset.defaultName
}

extension AppModel {
    /// Stores one field, on Return or when it loses focus.
    func savePresetDraft(_ key: PresetDrafts.Key) {
        if presetDrafts.commit(key) { storePresets() }
    }

    /// Stores every edit, for example before another preset shows.
    @discardableResult
    func savePresetDrafts() -> Bool {
        guard presetDrafts.status != .saved else { return true }
        presetDrafts.commitAll()
        return storePresets()
    }

    /// Save Preset and ⌥⌘S. Answers also when there was nothing left to store.
    func saveShowPreset() {
        presetDrafts.commitAll()
        guard storePresets() else { return }
        presetDrafts.confirmations += 1
        AccessibilityNotification.Announcement("All changes saved").post()
    }

    /// A preset takes its edits along when it is deleted, so that ⌘Z brings back what was on screen.
    func savePresetDrafts(beforeDeleting presetUID: UUID, undoManager: UndoManager?) {
        undoManager?.disableUndoRegistration()
        presetDrafts.commitAll(for: presetUID)
        undoManager?.enableUndoRegistration()
    }

    @discardableResult
    private func storePresets() -> Bool {
        do {
            try container.mainContext.save()
            if presetDrafts.saveError != nil { presetDrafts.saveError = nil }
            return true
        } catch {
            presetDrafts.saveError = error.localizedDescription
            return false
        }
    }
}

extension View {
    /// Keeps `value` for the next save while `isUnsaved`. `commit` gets the value as it was typed last, also
    /// after the field is gone.
    func presetDraft<Value: Equatable>(
        _ key: PresetDrafts.Key,
        _ value: Value,
        isUnsaved: Bool,
        commit: @escaping (Value) -> Void
    ) -> some View {
        modifier(PresetDraftModifier(key: key, value: value, isUnsaved: isUnsaved, commit: commit))
    }
}

private struct PresetDraftModifier<Value: Equatable>: ViewModifier {
    @Environment(AppModel.self) private var model

    let key: PresetDrafts.Key
    let value: Value
    let isUnsaved: Bool
    let commit: (Value) -> Void

    private struct Typed: Equatable {
        let value: Value
        let isUnsaved: Bool
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: Typed(value: value, isUnsaved: isUnsaved), initial: true) { _, typed in
                if typed.isUnsaved {
                    model.presetDrafts.hold(key) { commit(typed.value) }
                } else {
                    model.presetDrafts.drop(key)
                }
            }
            .onDisappear { [model] in model.savePresetDraft(key) }
    }
}

extension Binding where Value == String? {
    /// Shows `stored` until someone types something else.
    func editing(_ stored: String) -> Binding<String> {
        Binding<String>(
            get: { wrappedValue ?? stored },
            set: { wrappedValue = $0 == stored ? nil : $0 }
        )
    }
}

// MARK: - Header

struct PresetSaveStatusBadge: View {
    let status: PresetDrafts.Status

    var body: some View {
        switch status {
        case .saved:
            StatusBadge(title: "All changes saved", symbol: "checkmark.circle.fill", tone: .ready)
                .help("Everything in this Show Preset is stored on this Mac")
        case .unsaved:
            StatusBadge(title: "Unsaved changes", symbol: "pencil.circle.fill", tone: .warning)
                .help("Choose Save Preset or press ⌥⌘S. Edits are also saved when you leave a field, choose another preset or close the window.")
        case let .failed(message):
            StatusBadge(title: "Not saved", symbol: "exclamationmark.triangle.fill", tone: .error)
                .help(message)
        }
    }
}

/// Name, save status and actions of the selected Show Preset. Stays in place while the editor scrolls.
struct PresetHeaderCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    let preset: ShowPreset
    let selectedJobTitle: String?
    let onApplyToJob: (() -> Void)?
    let onDuplicate: () -> Void
    let onDelete: () -> Void

    @State private var nameDraft: String?
    @State private var rejectedBlankName = false
    @State private var showsSaved = false
    @FocusState private var isNameFocused: Bool

    private var nameKey: PresetDrafts.Key { .init(presetUID: preset.uid, field: "name") }

    var body: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    nameField
                    PresetSaveStatusBadge(status: model.presetDrafts.status)
                        .fixedSize()
                }
                if rejectedBlankName {
                    notice("A Show Preset needs a name. “\(preset.name)” stays.", tone: .warning)
                }
                if case let .failed(message) = model.presetDrafts.status {
                    notice("The Show Preset could not be saved: \(message)", tone: .error)
                }
                actions
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: model.presetDrafts.confirmations) { showsSaved = true }
        .task(id: showsSaved) {
            guard showsSaved else { return }
            try? await Task.sleep(for: .seconds(2))
            showsSaved = false
        }
    }

    private var nameField: some View {
        TextField("Show Preset Name", text: $nameDraft.editing(preset.name))
            .textFieldStyle(.roundedBorder)
            .font(.headline)
            .focused($isNameFocused)
            .onSubmit { model.savePresetDraft(nameKey) }
            .onChange(of: isNameFocused) { _, focused in
                if !focused { model.savePresetDraft(nameKey) }
            }
            .onChange(of: nameDraft) { _, typed in
                if typed != nil { rejectedBlankName = false }
            }
            .onChange(of: preset.name) { rejectedBlankName = false }
            .presetDraft(nameKey, nameDraft, isUnsaved: nameDraft != nil) { [model, undoManager, uid = preset.uid] typed in
                rejectedBlankName = !model.renamePreset(typed ?? "", for: uid, undoManager: undoManager)
                nameDraft = nil
            }
            .accessibilityLabel("Show Preset Name")
            .help("Type a new name. Return, a click in another field or Save Preset stores it (⌘Z to undo).")
    }

    private var actions: some View {
        WrappingRow(spacing: Space.sm) {
            Button {
                model.saveShowPreset()
            } label: {
                // Both titles keep their place, so that the row does not move.
                ZStack {
                    Label("Save Preset", systemImage: "square.and.arrow.down.on.square").opacity(showsSaved ? 0 : 1)
                    Label("Saved", systemImage: "checkmark").opacity(showsSaved ? 1 : 0)
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .accessibilityLabel(showsSaved ? "Saved" : "Save Preset")
            .help("Save the name, the Show Glossary and every other edit of this Show Preset (⌥⌘S)")

            Button("Duplicate", systemImage: "plus.square.on.square", action: onDuplicate)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Create a copy of this Show Preset with its zones, masks, style samples, and glossary")

            Button("Delete", systemImage: "trash", role: .destructive, action: onDelete)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("Delete Show Preset")
                .help("Delete this Show Preset (⌘Z to undo)")

            if let onApplyToJob, let selectedJobTitle {
                Button("Apply to Selected Job", action: onApplyToJob)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .rowTrailing()
                    .help("Assign this Show Preset to \(selectedJobTitle)")
            }
        }
    }

    private func notice(_ text: String, tone: StatusTone) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.caption)
            .foregroundStyle(tone.foreground)
            // Not a fixed height: the header does not scroll, and the height at the smallest width would be the page's minimum.
            .lineLimit(3)
    }
}

// MARK: - New Preset… & Rename…

struct PresetNameSheetView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let request: PresetNameRequest
    /// The window's undo manager. A sheet has its own.
    let undoManager: UndoManager?

    @State private var name: String
    @FocusState private var isFocused: Bool

    init(request: PresetNameRequest, undoManager: UndoManager?) {
        self.request = request
        self.undoManager = undoManager
        _name = State(initialValue: request.name)
    }

    private var isBlank: Bool { name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var isNew: Bool { request.presetUID == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Text(isNew ? "New Show Preset" : "Rename Show Preset")
                .font(.title3.weight(.semibold))
            TextField("Name", text: $name, prompt: Text("Name of the show or season"))
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .onSubmit(confirm)
                .accessibilityLabel("Show Preset Name")
            Text(isBlank ? "A Show Preset needs a name."
                : isNew ? "You can rename it at any time." : "Jobs that use this Show Preset show the new name too.")
                .font(.caption)
                .foregroundStyle(isBlank ? StatusTone.warning.foreground : Color.secondary)
            HStack(spacing: Space.sm) {
                Spacer(minLength: 0)
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "Create" : "Rename", action: confirm)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(isBlank)
            }
        }
        .gridProbe("name-form", area: "preset-name-sheet")
        .padding(Space.xl)
        .frame(width: LayoutMetric.sheetCompact)
        .gridArea("preset-name-sheet")
        .onAppear { isFocused = true }
    }

    private func confirm() {
        guard !isBlank else { return }
        if let uid = request.presetUID {
            model.renamePreset(name, for: uid, undoManager: undoManager)
        } else {
            model.addPreset(name: name.trimmingCharacters(in: .whitespacesAndNewlines), undoManager: undoManager)
        }
        dismiss()
    }
}
