import MultiLockOnSystemKit
import SwiftUI

/// Collapsible `FullRowDisclosure` section inside `Presets & Glossary` (`⌘5`) for reviewing
/// learned and manual scoped OCR correction rules, editing their isolation scope, toggling
/// enable/disable, deleting (`⌘Z`), and running the strictly opt-in Before → After apply sheet.
struct OCRCorrectionMemorySection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    let preset: ShowPreset

    @State private var isExpanded = false
    @State private var new = NewRule()
    @State private var editingScopeRuleID: UUID? = nil
    @State private var showApplySheet = false

    private struct NewRule: Equatable {
        var pattern = ""
        var replacement = ""
        var kind: OCRCorrectionKind = .singleWord
        var releaseTag = ""
        var styleTag = ""
        var engine = ""
        var language = ""
        var isComplete: Bool { !pattern.isEmpty && pattern != replacement }
    }

    private var newRuleKey: PresetDrafts.Key { .init(presetUID: preset.uid, field: "new-ocr-rule") }

    private var memory: OCRCorrectionMemory {
        _ = model.seasonMemoryRevision
        return preset.ocrCorrectionMemory
    }

    private var activeJob: ExtractionJob? {
        model.activeExportJob()
    }

    var body: some View {
        SectionCard {
            FullRowDisclosure(
                "OCR Correction Memory",
                collapsedTitle: collapsedTitle,
                help: "Review scoped per-show OCR correction rules learned from repeated manual edits, saved from Find & Replace or added by hand.",
                isExpanded: $isExpanded
            ) {
                VStack(alignment: .leading, spacing: Space.md) {
                    headerRow

                    if memory.rules.isEmpty {
                        Text("No OCR correction rules yet. Repeated manual OCR edits (2+ times) propose scoped rules here, or add one manually below.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: Space.sm) {
                            ForEach(memory.rules) { rule in
                                ruleRow(rule)
                            }
                        }
                    }

                    Divider()

                    addRuleForm
                }
                .padding(.top, Space.xs)
            }
        }
        .presetDraft(newRuleKey, new, isUnsaved: new.isComplete, commit: addManualRule)
        .sheet(isPresented: $showApplySheet) {
            if let job = activeJob {
                OCRCorrectionApplySheet(preset: preset, job: job)
                    .environment(model)
                    .sheetCanvas()
            }
        }
    }

    private var collapsedTitle: String {
        let count = memory.rules.count
        let enabled = memory.rules.count(where: \.isEnabled)
        if count == 0 {
            return "OCR Correction Memory (Empty)"
        }
        return "OCR Correction Memory (\(enabled)/\(count) active)"
    }

    private var headerRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Text("Scoped OCR Rules")
                .font(.subheadline.weight(.semibold))
            InfoPopoverButton(
                title: "Scoped OCR Correction Memory",
                message: "Learns repeated manual OCR fixes (2+ observations) isolated by release tag, visual style, OCR engine, and language so fansub-font quirks never bleed across releases. All replacements preserve ASS {…} override tags and \\N escapes, and apply strictly opt-in in one Command-Z step.\n\nRules marked Automatic were saved with “Also save to Season OCR Memory” in Find & Replace. They also correct new cues while an episode is read, and when you run Cleanup."
            )
            Spacer(minLength: Space.sm)
            Button("Apply Learned OCR Fixes…", systemImage: "wand.and.stars") {
                showApplySheet = true
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(memory.rules.filter(\.isEnabled).isEmpty || activeJob == nil)
            .help(
                activeJob == nil
                    ? "Select an episode with cues to preview and apply scoped OCR fixes"
                    : "Preview tag-safe Before → After OCR fixes on the active episode (strictly opt-in, one ⌘Z step)"
            )
            .accessibilityLabel("Apply Learned OCR Fixes")
        }
    }

    private func ruleRow(_ rule: OCRCorrectionRule) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
        return VStack(alignment: .leading, spacing: Space.xs) {
            HStack(alignment: .center, spacing: Space.sm) {
                Toggle(
                    "Enable rule \(rule.pattern) to \(rule.replacement)",
                    isOn: Binding(
                        get: { rule.isEnabled },
                        set: { enabled in updateRule(rule.id) { $0.isEnabled = enabled } }
                    )
                )
                .labelsHidden()
                .toggleStyle(.checkbox)
                .help("Enable or disable this OCR correction rule")

                Text("\(rule.pattern) → \(rule.replacement)")
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.tail)

                StatusBadge(title: rule.kind.title, symbol: "textformat.abc", tone: .neutral)

                if rule.appliesAutomatically {
                    StatusBadge(title: "Automatic", symbol: "bolt.fill", tone: .ready)
                        .help("Saved from Find & Replace. Corrects new cues in this season as they are read. Clear the checkbox to stop it")
                }

                if !rule.isUserConfirmed {
                    StatusBadge(
                        title: "Learned · \(rule.observationCount)×",
                        symbol: "sparkles",
                        tone: .info
                    )
                    .help("Proposed automatically after \(rule.observationCount) repeated manual edits")
                }

                Spacer(minLength: Space.xs)

                if !rule.isUserConfirmed {
                    Button("Confirm") {
                        updateRule(rule.id, actionName: "Confirm OCR Rule") { $0.isUserConfirmed = true }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Confirm this learned OCR correction rule")
                }

                Button("Scope") {
                    editingScopeRuleID = (editingScopeRuleID == rule.id) ? nil : rule.id
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("Edit release, visual style, OCR engine, and language scope for this rule")

                Button(role: .destructive) {
                    deleteRule(rule.id)
                } label: {
                    Label("Delete", systemImage: "trash")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("Delete this OCR correction rule (⌘Z to undo)")
                .accessibilityLabel("Delete OCR rule \(rule.pattern)")
            }

            Text("Scope: \(rule.scope.summaryLabel)")
                .font(.caption)
                .foregroundStyle(.secondary)

            if editingScopeRuleID == rule.id {
                OCRRuleScopeEditor(scope: rule.scope, draftKey: .init(presetUID: preset.uid, field: "ocr-scope-\(rule.id)")) { updatedScope in
                    updateRule(rule.id, actionName: "Edit OCR Rule Scope") { $0.scope = updatedScope }
                    editingScopeRuleID = nil
                } onCancel: {
                    editingScopeRuleID = nil
                }
                .padding(.top, Space.xs)
            }
        }
        .padding(Space.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
    }

    private var addRuleForm: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            Text("Add Manual Rule")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: Space.sm) {
                TextField("OCR Pattern (e.g. rn)", text: $new.pattern)
                    .textFieldStyle(.roundedBorder)
                    .help("Visible OCR text pattern to replace")
                TextField("Replacement (e.g. m)", text: $new.replacement)
                    .textFieldStyle(.roundedBorder)
                    .help("Replacement visible text")
                AdaptiveOptionPicker(
                    "Kind",
                    options: OCRCorrectionKind.allCases,
                    selection: $new.kind,
                    help: "Single Word matches whole words; Glyph Confusion and Repeated Phrase match exact visible text runs outside ASS tags"
                ) { $0.title }
                .labelsHidden()
                .fixedSize()
                Button("Add Rule", systemImage: "plus") { model.savePresetDraft(newRuleKey) }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(!new.isComplete)
                .help("Add a scoped OCR correction rule to this Show Preset (⌘Z to undo)")
            }

            HStack(spacing: Space.sm) {
                TextField("Release Tag (optional)", text: $new.releaseTag)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                TextField("Style Tag (optional)", text: $new.styleTag)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                TextField("OCR Engine (optional)", text: $new.engine)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                TextField("Language (optional)", text: $new.language)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
            }
        }
    }

    private func addManualRule(_ typed: NewRule) {
        let rule = OCRCorrectionRule(
            pattern: typed.pattern,
            replacement: typed.replacement,
            kind: typed.kind,
            scope: OCRCorrectionScope(
                sourceReleaseTag: typed.releaseTag,
                visualStyleTag: typed.styleTag,
                ocrEngine: typed.engine,
                languageCode: typed.language
            ),
            observationCount: 1,
            isEnabled: true,
            isUserConfirmed: true
        )
        var updated = memory
        updated.rules.append(rule)
        model.updatePresetOCRCorrectionMemory(
            updated,
            for: preset.uid,
            actionName: "Add OCR Correction Rule",
            undoManager: undoManager
        )
        new.pattern = ""
        new.replacement = ""
    }

    private func updateRule(
        _ id: UUID,
        actionName: String = "Update OCR Correction Rule",
        mutate: (inout OCRCorrectionRule) -> Void
    ) {
        var updated = memory
        guard let idx = updated.rules.firstIndex(where: { $0.id == id }) else { return }
        mutate(&updated.rules[idx])
        model.updatePresetOCRCorrectionMemory(
            updated,
            for: preset.uid,
            actionName: actionName,
            undoManager: undoManager
        )
    }

    private func deleteRule(_ id: UUID) {
        var updated = memory
        updated.rules.removeAll { $0.id == id }
        model.updatePresetOCRCorrectionMemory(
            updated,
            for: preset.uid,
            actionName: "Delete OCR Correction Rule",
            undoManager: undoManager
        )
    }
}

private struct OCRRuleScopeEditor: View {
    @Environment(AppModel.self) private var model

    let scope: OCRCorrectionScope
    let draftKey: PresetDrafts.Key
    @State private var releaseTag: String
    @State private var styleTag: String
    @State private var ocrEngine: String
    @State private var languageCode: String
    let onSave: (OCRCorrectionScope) -> Void
    let onCancel: () -> Void

    init(
        scope: OCRCorrectionScope,
        draftKey: PresetDrafts.Key,
        onSave: @escaping (OCRCorrectionScope) -> Void,
        onCancel: @escaping () -> Void
    ) {
        _releaseTag = State(initialValue: scope.sourceReleaseTag ?? "")
        _styleTag = State(initialValue: scope.visualStyleTag ?? "")
        _ocrEngine = State(initialValue: scope.ocrEngine ?? "")
        _languageCode = State(initialValue: scope.languageCode ?? "")
        self.scope = scope
        self.draftKey = draftKey
        self.onSave = onSave
        self.onCancel = onCancel
    }

    private var edited: OCRCorrectionScope {
        OCRCorrectionScope(sourceReleaseTag: releaseTag, visualStyleTag: styleTag, ocrEngine: ocrEngine, languageCode: languageCode)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                TextField("Release Tag", text: $releaseTag)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                TextField("Visual Style", text: $styleTag)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                TextField("OCR Engine", text: $ocrEngine)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                TextField("Language", text: $languageCode)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
            }
            HStack(spacing: Space.sm) {
                Spacer(minLength: 0)
                Button("Cancel") {
                    model.presetDrafts.drop(draftKey)
                    onCancel()
                }
                    .controlSize(.small)
                Button("Save Scope") {
                    model.presetDrafts.drop(draftKey)
                    onSave(edited)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .presetDraft(draftKey, edited, isUnsaved: edited != scope, commit: onSave)
    }
}

/// Opt-in Before → After preview sheet for applying scoped OCR correction rules to the active episode
/// in one single atomic `⌘Z` undo step.
private struct OCRCorrectionApplySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undoManager

    let preset: ShowPreset
    let job: ExtractionJob

    @State private var releaseTagFilter = ""
    @State private var styleTagFilter = ""
    @State private var includeUnconfirmed = true
    @State private var selectedCueIDs: Set<UUID> = []
    @State private var proposals: [OCRCorrectionProposal] = []

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                Label("Apply Learned OCR Fixes", systemImage: "wand.and.stars")
                    .font(.headline)
                Spacer(minLength: Space.sm)
                StatusBadge(title: "ASS-Tag Safe", symbol: "curlybraces", tone: .ready)
                    .help("All {…} override blocks and \\N/\\h escapes are preserved untouched")
            }

            Text("Episode: \(job.title) · Rules are filtered by active scope and apply strictly opt-in in one Command-Z step.")
                .font(.callout)
                .foregroundStyle(.secondary)

            HStack(spacing: Space.sm) {
                TextField("Active Release Tag (optional)", text: $releaseTagFilter)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                TextField("Active Style Tag (optional)", text: $styleTagFilter)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                Toggle("Include Unconfirmed Learned Rules", isOn: $includeUnconfirmed)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
            }

            if proposals.isEmpty {
                ContentUnavailableView(
                    "No Matching OCR Fixes",
                    systemImage: "checkmark.circle",
                    description: Text("No cues in \(job.title) matched enabled rules for this scope.")
                )
                .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                HStack(spacing: Space.sm) {
                    Text("\(selectedCueIDs.count) of \(proposals.count) \(proposals.count == 1 ? "cue" : "cues") selected")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button("Select All") {
                        selectedCueIDs = Set(proposals.map(\.cueID))
                    }
                    .controlSize(.small)
                    Button("Select None") {
                        selectedCueIDs.removeAll()
                    }
                    .controlSize(.small)
                }

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Space.sm) {
                        ForEach(proposals) { proposal in
                            proposalRow(proposal)
                        }
                    }
                }
                .frame(minHeight: 200, maxHeight: 360)
            }

            HStack(spacing: Space.sm) {
                Spacer(minLength: 0)
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Apply Selected (\(selectedCueIDs.count))") {
                    let chosen = proposals.filter { selectedCueIDs.contains($0.cueID) }
                    _ = model.applyOCRCorrectionProposals(chosen, jobUID: job.uid, undoManager: undoManager)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(selectedCueIDs.isEmpty)
                .help("Apply selected OCR fixes in one atomic Command-Z undo step")
            }
        }
        .padding(Space.margin)
        .frame(width: LayoutMetric.sheetWide)
        .noInitialFocus()
        .onAppear { recomputePreview() }
        .onChange(of: releaseTagFilter) { _, _ in recomputePreview() }
        .onChange(of: styleTagFilter) { _, _ in recomputePreview() }
        .onChange(of: includeUnconfirmed) { _, _ in recomputePreview() }
    }

    private func proposalRow(_ proposal: OCRCorrectionProposal) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
        let isSelected = selectedCueIDs.contains(proposal.cueID)
        return HStack(alignment: .top, spacing: Space.sm) {
            Toggle(
                "Select cue #\(proposal.cueIndex)",
                isOn: Binding(
                    get: { isSelected },
                    set: { checked in
                        if checked { selectedCueIDs.insert(proposal.cueID) } else { selectedCueIDs.remove(proposal.cueID) }
                    }
                )
            )
            .labelsHidden()
            .toggleStyle(.checkbox)

            VStack(alignment: .leading, spacing: Space.xs) {
                Text("#\(proposal.cueIndex) · \(SubtitleCue.formatMs(proposal.startMs))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text(proposal.beforeText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .strikethrough()
                Text(proposal.afterText)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(StatusTone.ready.foreground)
            }
            Spacer(minLength: 0)
        }
        .padding(Space.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
    }

    private func recomputePreview() {
        var scope = model.activeOCRCorrectionScope(for: job, preset: preset)
        let cleanedRelease = releaseTagFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedStyle = styleTagFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanedRelease.isEmpty { scope.sourceReleaseTag = cleanedRelease }
        if !cleanedStyle.isEmpty { scope.visualStyleTag = cleanedStyle }

        let items = model.fetchCues(for: job.uid)
            .filter { !$0.isNoise }
            .sorted { $0.index < $1.index }
            .map {
                FindReplaceItem(id: $0.uid, cueIndex: $0.index, startMs: $0.startMs, text: $0.editedText, episodeID: job.uid, episodeTitle: job.title)
            }
        let next = OCRCorrectionMemoryEngine.preview(
            items: items,
            memory: preset.ocrCorrectionMemory,
            activeScope: scope,
            includeUnconfirmed: includeUnconfirmed
        )
        proposals = next
        selectedCueIDs = Set(next.map(\.cueID))
    }
}
