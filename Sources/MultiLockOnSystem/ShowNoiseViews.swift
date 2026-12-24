import MultiLockOnSystemKit
import SwiftUI

/// Confirms **Noise** over the review page for a moment, with an Undo of its own.
struct NoiseNoticeBar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        ZStack {
            if let notice = model.noiseNotice {
                HStack(spacing: Space.md) {
                    Label(notice.title, systemImage: "eye.slash")
                        .font(.callout.weight(.medium))
                        .lineLimit(2)
                        .accessibilityAddTraits(.updatesFrequently)
                    Button("Undo") { model.undoNoise(notice, undoManager: undoManager) }
                        .controlSize(.small)
                        .help(notice.ruleID == nil ? "Restore the cue" : "Restore the cue and remove its rule from the Show Preset")
                }
                .padding(.horizontal, Space.lg)
                .padding(.vertical, Space.sm)
                .kitGlassPill()
                .kitGlassTransition()
                .padding(Space.lg)
                .task(id: notice.id) {
                    try? await Task.sleep(for: .seconds(8))
                    if !Task.isCancelled, model.noiseNotice?.id == notice.id { model.noiseNotice = nil }
                }
            }
        }
        .kitGlassContainer(spacing: Space.sm)
        .kitMotion(.smooth, value: model.noiseNotice)
        .onChange(of: model.sidebar) { model.noiseNotice = nil }
    }
}

/// The texts that new episodes of a show ignore. Every edit and deletion is one `⌘Z` step.
struct ShowNoiseCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let preset: ShowPreset
    @State private var isExpanded = false

    var body: some View {
        let rules = preset.showNoise.rules
        SectionCard {
            FullRowDisclosure(
                "Show Noise (\(rules.count))",
                collapsedTitle: rules.isEmpty
                    ? "Show Noise" : "Show Noise (\(rules.count)) · \(rules.prefix(3).map(\.text).joined(separator: ", "))",
                help: "Check, edit or delete the texts that new episodes of this show ignore",
                isExpanded: $isExpanded
            ) {
                HStack(spacing: Space.xs) {
                    Text(rules.isEmpty
                        ? "Mark a cue as Noise in Flagged Review to ignore its text in new episodes." : "New episodes ignore these texts.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    InfoPopoverButton(
                        title: "Show Noise",
                        message: "Noise in Flagged Review saves what OCR read, such as a channel logo, when the episode has this Show Preset. New episodes hide a cue only if its whole text is the same, at the same edge of the picture. Capitals, spaces and punctuation don’t matter. The Noise filter in Flagged Review lists the hidden cues. A deleted text is no longer ignored the next time an episode is extracted."
                    )
                    Spacer(minLength: 0)
                }
                ForEach(rules) { rule in
                    ShowNoiseRow(
                        rule: rule, draftKey: .init(presetUID: preset.uid, field: "show-noise-\(rule.id)"),
                        commit: { edited in change("Edit Show Noise") { $0.update(edited) } },
                        delete: { change("Delete Show Noise") { $0.remove(rule.id) } }
                    )
                }
            }
        }
    }

    private func change(_ name: String, _ edit: (inout ShowNoiseRules) -> Void) {
        var rules = preset.showNoise
        edit(&rules)
        model.updatePresetShowNoise(rules, for: preset.uid, actionName: name, undoManager: undoManager)
    }
}

private struct ShowNoiseRow: View {
    @Environment(AppModel.self) private var model
    let rule: ShowNoiseRule
    let draftKey: PresetDrafts.Key
    let commit: (ShowNoiseRule) -> Void
    let delete: () -> Void
    @State private var draft: String?
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: Space.sm) {
            TextField("Text", text: $draft.editing(rule.text), prompt: Text("Text to ignore"))
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
                .focused($isFocused)
                .onSubmit { model.savePresetDraft(draftKey) }
                .accessibilityLabel("Show noise text \(rule.text)")
                .help("Edit the text to ignore and press Return (⌘Z to undo)")
            Text(rule.zone.title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize()
                .help("Only text in this part of the picture is ignored")
            Button(role: .destructive, action: delete) { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .frame(width: Space.xxl)
                .accessibilityLabel("Delete show noise \(rule.text)")
                .help("Stop ignoring “\(rule.text)” in new episodes (⌘Z to undo)")
        }
        .onChange(of: isFocused) { _, focused in
            if !focused { model.savePresetDraft(draftKey) }
        }
        .presetDraft(draftKey, draft, isUnsaved: draft != nil) { typed in
            if let typed { commit(ShowNoiseRule(id: rule.id, text: typed, zone: rule.zone, savedAt: rule.savedAt)) }
            draft = nil
        }
    }
}
