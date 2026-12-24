import AppKit
import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Presets & Glossary workspace: manage reusable Show Presets (identity, source language,
/// Crop Zones & Exclusion Masks summary, Target Style Samples, timing/cleanup defaults,
/// deterministic cache hashes, and inline editable Show Glossary table).
struct PresetsGlossaryPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Query(sort: \ShowPreset.createdAt, order: .reverse) private var presets: [ShowPreset]
    @Query(sort: \ExtractionJob.createdAt, order: .reverse) private var jobs: [ExtractionJob]

    @State private var bundleError: String?
    @State private var bundleTask: Task<Void, Never>?

    private func transferBundle(_ preset: ShowPreset? = nil) {
        guard bundleTask == nil else { return }
        model.savePresetDrafts()
        bundleTask = Task {
            defer { bundleTask = nil }
            do {
                if let preset {
                    let bundle = preset.shareableBundle
                    let opening = preset.openingTemplateASSPath
                    let ending = preset.endingTemplateASSPath
                    let panel = NSSavePanel()
                    panel.allowedContentTypes = [.json]
                    panel.nameFieldStringValue = "Show Preset.json"
                    guard await panel.begin() == .OK, let url = panel.url else { return }
                    try Task.checkCancellation()
                    try await bundle.write(to: url, openingPath: opening, endingPath: ending)
                } else {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.json]
                    panel.allowsMultipleSelection = false
                    guard await panel.begin() == .OK, let url = panel.url else { return }
                    try await model.importPresetBundle(from: url, undoManager: undoManager)
                }
            } catch is CancellationError {
                return
            } catch {
                bundleError = error.localizedDescription
            }
        }
    }

    private var filteredPresets: [ShowPreset] {
        guard !model.searchText.isEmpty else { return presets }
        return presets.filter { preset in
            preset.name.localizedStandardContains(model.searchText)
                || preset.glossaryEntries.contains(where: {
                    $0.term.localizedStandardContains(model.searchText)
                        || $0.readingOrAlias.localizedStandardContains(model.searchText)
                })
                || preset.characterSheet.characters.contains(where: {
                    $0.canonicalName.localizedStandardContains(model.searchText)
                        || ($0.japaneseName?.localizedStandardContains(model.searchText) == true)
                        || $0.aliases.contains(where: { $0.localizedStandardContains(model.searchText) })
                })
        }
    }

    private var selectedPreset: ShowPreset? {
        if let uid = model.selectedPresetUID, let match = presets.first(where: { $0.uid == uid }) {
            return match
        }
        return filteredPresets.first ?? presets.first
    }

    private var selectedJob: ExtractionJob? {
        if let uid = model.selectedJobUID, let match = jobs.first(where: { $0.uid == uid }) {
            return match
        }
        return jobs.first
    }

    private var subtitleText: String {
        presets.isEmpty ? "No presets saved" : "\(presets.count) show \(presets.count == 1 ? "preset" : "presets")"
    }

    var body: some View {
        let activeID = selectedPreset?.uid
        return Group {
            if presets.isEmpty {
                VStack(alignment: .leading, spacing: Space.lg) {
                    ContentUnavailableView {
                        Label("No Show Presets", systemImage: SidebarItem.presetsGlossary.symbol)
                    } description: {
                        Text("Save crop zones, exclusion masks, target style samples, timing rules, and glossary terms once to reuse across episodes.")
                    } actions: {
                        Button("New Preset…") { model.presetNameRequest = PresetNameRequest() }
                        .buttonStyle(.borderedProminent)
                        .help("Create a new reusable Show Preset (⌘Z to undo)")
                        AnimeCastImportButton(presetUID: nil)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .gridProbe("empty", area: "page")
                }
                .padding(Space.margin)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .gridArea("page")
            } else {
                HStack(alignment: .top, spacing: Space.lg) {
                    // Left column: Show Preset list
                    ScrollView {
                        VStack(alignment: .leading, spacing: Space.sm) {
                            ForEach(filteredPresets, id: \.uid) { preset in
                                PresetListRowCard(
                                    preset: preset,
                                    isSelected: activeID == preset.uid,
                                    onSelect: { model.selectedPresetUID = preset.uid },
                                    onRename: { rename(preset) }
                                )
                                .contextMenu {
                                    Button("Rename…") { rename(preset) }
                                    Button("Duplicate") { duplicate(preset) }
                                    if selectedJob != nil {
                                        Button("Apply to Selected Job") { apply(preset) }
                                    }
                                    Divider()
                                    Button("Delete", role: .destructive) {
                                        model.deletePreset(uid: preset.uid, undoManager: undoManager)
                                    }
                                }
                            }
                        }
                    }
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        VStack(spacing: Space.sm) {
                            Button("New Preset…", systemImage: "plus") { model.presetNameRequest = PresetNameRequest() }
                            .buttonStyle(.plain)
                            .padding(.horizontal, Space.md)
                            .padding(.vertical, Space.sm)
                            .kitGlassPill()
                            .help("Create a reusable Show Preset")

                            clearCustomEntriesButton
                        }
                        .padding(.vertical, Space.sm)
                    }
                    .frame(width: LayoutMetric.presetListWidth)
                    .gridProbe("presets", area: "page", edge: "list")

                    // Right column: Selected Show Preset editor + inline Show Glossary table
                    if let preset = selectedPreset {
                        VStack(alignment: .leading, spacing: Space.lg) {
                            PresetHeaderCard(
                                preset: preset,
                                selectedJobTitle: selectedJob?.title,
                                onApplyToJob: selectedJob == nil ? nil : { apply(preset) },
                                onDuplicate: { duplicate(preset) },
                                onDelete: {
                                    model.deletePreset(uid: preset.uid, undoManager: undoManager)
                                }
                            )
                            .gridProbe("header", area: "page", edge: "editor")
                            ScrollView {
                                PresetDetailEditor(
                                    preset: preset,
                                    onEditZonesInCapture: {
                                        if let job = selectedJob {
                                            model.assignPreset(preset, to: job.uid, undoManager: undoManager)
                                        }
                                        model.sidebar = .captureQueue
                                    }
                                )
                            }
                        }
                        .id(preset.uid)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                }
                .padding(Space.margin)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .gridArea("page")
            }
        }
        .onChange(of: activeID) { model.savePresetDrafts() }
        .onDisappear {
            model.savePresetDrafts()
            bundleTask?.cancel()
            // Stop audio previews when leaving; `teardownAllPlaybackControllers()` releases media on close and quit.
            model.activeGlossarySnippetTimestampMs = nil
            model.glossarySnippetPlayer.pause()
            model.voiceClipAudition.stop()
        }
        .alert("Show Preset Transfer Failed", isPresented: Binding(
            get: { bundleError != nil }, set: { if !$0 { bundleError = nil } }
        )) {
            Button("OK") { bundleError = nil }
        } message: {
            Text(bundleError ?? "")
        }
        .kitMotion(.smooth, value: activeID)
        .sheet(item: Bindable(model).presetNameRequest) { request in
            PresetNameSheetView(request: request, undoManager: undoManager)
                .environment(model)
                .sheetCanvas()
        }
        .sheet(item: Bindable(model).animeCastImport) { session in
            AnimeCastImportSheetView(session: session, undoManager: undoManager)
                .environment(model)
                .sheetCanvas()
        }
        .navigationTitle(SidebarItem.presetsGlossary.title)
        .navigationSubtitle(subtitleText)
        .toolbar {
            ToolbarItem(placement: .principal) {
                PipelinePresetToolbarMenu()
            }
            ToolbarSpacer(.flexible)
            ToolbarItemGroup {
                Button("Import JSON…", systemImage: "square.and.arrow.down") { transferBundle() }
                    .disabled(bundleTask != nil)
                    .help("Import a Show Preset and Show Glossary as a new preset. Reconnect local templates after import.")
                if let preset = selectedPreset {
                    Button("Export JSON…", systemImage: "square.and.arrow.up") { transferBundle(preset) }
                        .disabled(bundleTask != nil)
                        .help("Share settings, styles, and Show Glossary without credentials, local files, or media paths")
                    Button("Duplicate", systemImage: "plus.square.on.square") { duplicate(preset) }
                    .help("Duplicate the selected Show Preset including zones, masks, style samples, and glossary")
                }
                Button("New Preset…", systemImage: "plus") { model.presetNameRequest = PresetNameRequest() }
                .help("Create a reusable Show Preset")
            }
        }
    }
}

extension PresetsGlossaryPage {
    private func rename(_ preset: ShowPreset) {
        model.savePresetDrafts()
        model.presetNameRequest = PresetNameRequest(presetUID: preset.uid, name: preset.name)
    }

    private func duplicate(_ preset: ShowPreset) {
        model.savePresetDrafts()
        model.duplicatePreset(uid: preset.uid, undoManager: undoManager)
    }

    private func apply(_ preset: ShowPreset) {
        model.savePresetDrafts()
        model.applyPresetToSelectedJob(preset, undoManager: undoManager)
    }

    fileprivate var clearCustomEntriesButton: some View {
        let preset = selectedPreset
        let terms = preset?.glossaryEntries.count ?? 0
        let count = presets.count
        let all = count == 1 ? "the Show Preset" : "all \(count) Show Presets"
        return ClearContentsButton(
            title: "Clear Custom Entries", isDisabled: presets.isEmpty,
            help: "Clear this show’s glossary terms, or every Show Preset you made",
            message: "Clear Glossary Terms removes the \(terms) \(terms == 1 ? "term" : "terms") in “\(preset?.name ?? "")”.\n\n"
                + "Delete Show Presets removes \(all) with zones, styles and terms.\n\n"
                + "Built-in pipeline presets and default styles always stay. ⌘Z brings everything back."
        ) {
            if let preset, terms > 0 {
                Button("Clear Glossary Terms", role: .destructive) {
                    model.clearCustomEntries(glossaryOf: preset.uid, undoManager: undoManager)
                }
            }
            Button("Delete Show Presets", role: .destructive) {
                model.clearCustomEntries(glossaryOf: nil, undoManager: undoManager)
            }
        }
    }
}

private struct PresetListRowCard: View {
    @Environment(\.appearsActive) private var appearsActive

    let preset: ShowPreset
    let isSelected: Bool
    let onSelect: () -> Void
    let onRename: () -> Void

    private var renameButton: some View {
        Button("Rename…", systemImage: "pencil", action: onRename)
            .buttonStyle(.borderless)
            .controlSize(.small)
            .fixedSize()
            .accessibilityLabel("Rename \(preset.name)…")
            .help("Give this Show Preset another name")
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        let border: Color = isSelected
            ? (appearsActive ? Palette.accent : Surface.hairline)
            : Surface.hairline

        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                    Text(preset.name)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: Space.xs)
                    StatusBadge(
                        title: preset.sourceLanguage.uppercased(),
                        symbol: "globe",
                        tone: isSelected ? .info : .neutral
                    )
                    .fixedSize()
                }

                HStack(alignment: .bottom, spacing: Space.sm) {
                    Text(summaryLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    // Keeps the place of the button, which lies above the card.
                    renameButton.hidden()
                }
            }
            .padding(Space.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Surface.card, in: shape)
            .overlay(shape.strokeBorder(border, lineWidth: isSelected ? 2 : 1))
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottomTrailing) { renameButton.padding(Space.md) }
        .help("Select \(preset.name) to inspect or edit its zones, style samples, timing rules, and glossary")
    }

    private var summaryLine: String {
        let zones = preset.hasTopZone ? "2 zones" : "1 zone"
        let masks = "\(preset.exclusionMaskCount) \(preset.exclusionMaskCount == 1 ? "mask" : "masks")"
        let samples = "\(preset.styleSamples.count) \(preset.styleSamples.count == 1 ? "sample" : "samples")"
        let terms = "\(preset.glossaryEntries.count) \(preset.glossaryEntries.count == 1 ? "term" : "terms")"
        return "\(zones) • \(masks)\n\(samples) • \(terms)"
    }
}

private struct PresetDetailEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    let preset: ShowPreset
    let onEditZonesInCapture: () -> Void

    @State private var showTimingRules: Bool = true
    @State private var showASSStyling: Bool = false
    @State private var showOPEDAutomation: Bool = false
    @State private var assFontDraft: String?
    @State private var newTerm = NewTerm()
    @FocusState private var isASSFontFocused: Bool
    @State private var showAutoExtractGlossary: Bool = false

    private struct NewTerm: Equatable {
        var term = ""
        var reading = ""
        var category = "Name"
        var isBlank: Bool { term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private var assFontKey: PresetDrafts.Key { .init(presetUID: preset.uid, field: "ass-font") }
    private var newTermKey: PresetDrafts.Key { .init(presetUID: preset.uid, field: "new-term") }

    private var languageCodes: [String] {
        ISO639Language.commonOptions.map(\.code)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            PresetThemeLyrics(preset: preset)
                .gridProbe("reference-lyrics", area: "page", edge: "editor")
            identityAndZonesCard
                .gridProbe("identity", area: "page", edge: "editor")
            styleSamplesCard
                .gridProbe("samples", area: "page", edge: "editor")
            timingRulesCard
                .gridProbe("timing", area: "page", edge: "editor")
            assStylingCard
                .gridProbe("ass-styling", area: "page", edge: "editor")
            ASSStyleEditorSection(preset: preset)
                .gridProbe("ass-typography", area: "page", edge: "editor")
            StaffCreditsAndFilenameTemplateCard(preset: preset)
                .gridProbe("staff-credits-template", area: "page", edge: "editor")
            opedAutomationCard
                .gridProbe("oped-automation", area: "page", edge: "editor")
            CharacterSheetSection(preset: preset)
                .gridProbe("character-sheet", area: "page", edge: "editor")
            glossaryCard
                .gridProbe("glossary", area: "page", edge: "editor")
            OCRCorrectionMemorySection(preset: preset)
                .gridProbe("ocr-correction-memory", area: "page", edge: "editor")
            ShowNoiseCard(preset: preset)
                .gridProbe("show-noise", area: "page", edge: "editor")
            CustomHonorificsCard(preset: preset)
                .gridProbe("custom-honorifics", area: "page", edge: "editor")
        }
        .presetDraft(assFontKey, assFontDraft, isUnsaved: assFontDraft != nil) { [model, undoManager] typed in
            let font = (typed ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            var updated = preset.assStyleOptions
            updated.assFontName = font.isEmpty ? "Arial" : font
            model.updatePresetASSStyle(updated, for: preset.uid, undoManager: undoManager)
            assFontDraft = nil
        }
        .presetDraft(newTermKey, newTerm, isUnsaved: !newTerm.isBlank) { [model, undoManager] typed in
            model.addGlossaryEntry(
                term: typed.term,
                readingOrAlias: typed.reading,
                category: typed.category,
                to: preset.uid,
                undoManager: undoManager
            )
            newTerm = NewTerm(category: typed.category)
        }
    }

    private var identityAndZonesCard: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.md) {
                Grid(alignment: .leading, horizontalSpacing: Space.md, verticalSpacing: Space.sm) {
                    GridRow {
                        Text("Source Language")
                            .font(.callout)
                            .foregroundStyle(.secondary)

                        AdaptiveOptionPicker(
                            "Source Language",
                            options: languageCodes,
                            selection: Binding(
                                get: {
                                    languageCodes.contains(preset.sourceLanguage) ? preset.sourceLanguage : "jpn"
                                },
                                set: { code in
                                    model.updatePresetSourceLanguage(code, for: preset.uid, undoManager: undoManager)
                                }
                            ),
                            help: "Primary spoken language used to auto-match unpinned Audio Tracks and guide Stage 1.5 STT"
                        ) { code in
                            ISO639Language.commonOptions.first(where: { $0.code == code })?.label ?? code.uppercased()
                        }
                        .labelsHidden()
                    }

                    GridRow {
                        Text("Zones & Masks")
                            .font(.callout)
                            .foregroundStyle(.secondary)

                        HStack(spacing: Space.sm) {
                            Text(zonesSummary)
                                .font(.callout)
                                .monospacedDigit()
                            Button("Edit in Capture & Queue") {
                                onEditZonesInCapture()
                            }
                            .buttonStyle(.link)
                            .controlSize(.small)
                            .help("Switch to Capture & Queue to adjust Crop Zones and red Exclusion Masks on a video frame")
                        }
                    }

                    GridRow {
                        HStack(spacing: Space.xs) {
                            Text("Cache Hashes")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            InfoPopoverButton(
                                title: "Deterministic Stage Cache Hashes",
                                message: "Multi Lock-on System hashes this preset's zones, masks, style samples, timing rules, and Show Glossary with SHA-256. Editing the Show Glossary changes the Glossary hash and automatically marks Stage 2, 2.5, and 3.5 caches stale on jobs using this preset while keeping Stage 1 and 1.5 valid."
                            )
                        }

                        HStack(spacing: Space.md) {
                            Text("Preset #\(preset.presetHash.prefix(8))")
                            Text("•")
                                .foregroundStyle(.tertiary)
                            Text("Glossary #\(preset.glossaryHash.prefix(8))")
                        }
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var styleSamplesCard: some View {
        SectionCard {
            StyleSampleStripView(
                preset: preset,
                canCapture: false,
                onCapture: nil,
                onRemove: { sampleID in
                    model.removeStyleSample(id: sampleID, for: preset.uid, undoManager: undoManager)
                }
            )
        }
    }

    private var timingRulesCard: some View {
        let rules = preset.timingRules
        return SectionCard {
            FullRowDisclosure(
                "Timing & Cleanup Defaults",
                collapsedTitle: "Timing & Cleanup Defaults (\(rules.minDisplayDurationMs) ms min • \(rules.mergeGapThresholdMs) ms gap merge)",
                help: "Expand or collapse Stage 3 subtitle timing and OCR cleanup defaults for this Show Preset",
                isExpanded: $showTimingRules
            ) {
                VStack(alignment: .leading, spacing: Space.md) {
                    Grid(alignment: .leading, horizontalSpacing: Space.md, verticalSpacing: Space.sm) {
                        GridRow {
                            Text("Min Display Duration")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            Stepper(
                                value: Binding(
                                    get: { preset.timingRules.minDisplayDurationMs },
                                    set: { val in
                                        var updated = preset.timingRules
                                        updated.minDisplayDurationMs = val
                                        model.updatePresetTimingRules(updated, for: preset.uid, undoManager: undoManager)
                                    }
                                ),
                                in: 200...5000,
                                step: 50
                            ) {
                                Text("\(rules.minDisplayDurationMs) ms")
                                    .font(.callout.monospacedDigit())
                            }
                            .help("Minimum subtitle on-screen duration enforced during Stage 3 timing polish")
                        }

                        GridRow {
                            Text("Merge Short Gaps")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            Stepper(
                                value: Binding(
                                    get: { preset.timingRules.mergeGapThresholdMs },
                                    set: { val in
                                        var updated = preset.timingRules
                                        updated.mergeGapThresholdMs = val
                                        model.updatePresetTimingRules(updated, for: preset.uid, undoManager: undoManager)
                                    }
                                ),
                                in: 0...1000,
                                step: 25
                            ) {
                                Text("\(rules.mergeGapThresholdMs) ms")
                                    .font(.callout.monospacedDigit())
                            }
                            .help("Maximum gap duration to bridge between adjacent identical cues")
                        }
                    }

                    Divider()

                    HStack(spacing: Space.lg) {
                        Toggle(
                            "Fix I / l / 1 swaps",
                            isOn: Binding(
                                get: { preset.timingRules.fixILLSwaps },
                                set: { val in
                                    var updated = preset.timingRules
                                    updated.fixILLSwaps = val
                                    model.updatePresetTimingRules(updated, for: preset.uid, undoManager: undoManager)
                                }
                            )
                        )
                        .help("Apply Subtitle Edit-style heuristics to resolve I, l, and 1 OCR confusions")

                        Toggle(
                            "Recover dropped spaces",
                            isOn: Binding(
                                get: { preset.timingRules.fixDroppedSpaces },
                                set: { val in
                                    var updated = preset.timingRules
                                    updated.fixDroppedSpaces = val
                                    model.updatePresetTimingRules(updated, for: preset.uid, undoManager: undoManager)
                                }
                            )
                        )
                        .help("Recover missing spaces after punctuation or merged OCR words")

                        Toggle(
                            "Resolve overlaps",
                            isOn: Binding(
                                get: { preset.timingRules.resolveOverlaps },
                                set: { val in
                                    var updated = preset.timingRules
                                    updated.resolveOverlaps = val
                                    model.updatePresetTimingRules(updated, for: preset.uid, undoManager: undoManager)
                                }
                            )
                        )
                        .help("Trim overlapping end timestamps automatically before export")
                    }
                    .font(.callout)
                }
            }
        }
    }

    private var assStylingCard: some View {
        let style = preset.assStyleOptions
        let offsetSummary = style.globalTimingOffsetMs == 0
            ? "0 ms offset"
            : "\(style.globalTimingOffsetMs > 0 ? "+" : "")\(style.globalTimingOffsetMs) ms offset"

        return SectionCard {
            FullRowDisclosure(
                "ASS Styling & Timing",
                collapsedTitle: "ASS Styling & Timing (\(style.assFontName) \(style.assFontSize) pt • \(offsetSummary))",
                help: "Expand or collapse default ASS v4+ typography, margins, and global ±ms timing offset for this Show Preset",
                isExpanded: $showASSStyling
            ) {
                VStack(alignment: .leading, spacing: Space.md) {
                    if preset.assStyleProfileJSON != nil {
                        Text("ASS Typography & Styles below sets this show’s fonts. Only Global Timing Offset applies from here until you reset it to MLS Default.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: Space.xs) {
                        Text("Applied to exported .ass styles and global SRT/ASS timing shifts (clamped at 0 ms).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        InfoPopoverButton(
                            title: "ASS Styling & Global Timing Offset",
                            message: "Customize the default ASS v4+ Fontname, Fontsize, Outline, Shadow, and MarginV saved with this Show Preset, plus a global ±ms timing shift applied to both .srt and .ass exports (timestamps never go below 0 ms). You can also override any of these values per export in the Export sheet (⌘E)."
                        )
                    }

                    Grid(alignment: .leading, horizontalSpacing: Space.md, verticalSpacing: Space.sm) {
                        GridRow {
                            Text("Font Name")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            HStack(spacing: Space.sm) {
                                TextField("Arial", text: $assFontDraft.editing(style.assFontName))
                                    .textFieldStyle(.roundedBorder)
                                    .frame(maxWidth: 224)
                                    .focused($isASSFontFocused)
                                    .onSubmit { model.savePresetDraft(assFontKey) }
                                    .onChange(of: isASSFontFocused) { _, focused in
                                        if !focused { model.savePresetDraft(assFontKey) }
                                    }
                                    .accessibilityLabel("ASS Font Name")
                                    .help("Font family written to ASS v4+ Style definitions (press Return to save)")

                                Button("Apply") { model.savePresetDraft(assFontKey) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(assFontDraft == nil)
                                .help("Save ASS font name to this Show Preset")
                            }
                        }

                        GridRow {
                            Text("Font Size")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            Stepper(
                                value: Binding(
                                    get: { preset.assStyleOptions.assFontSize },
                                    set: { val in
                                        var updated = preset.assStyleOptions
                                        updated.assFontSize = val
                                        model.updatePresetASSStyle(updated, for: preset.uid, undoManager: undoManager)
                                    }
                                ),
                                in: 12...144,
                                step: 2
                            ) {
                                Text("\(style.assFontSize) pt")
                                    .font(.callout.monospacedDigit())
                            }
                            .help("Default ASS v4+ font size at 1080p script resolution")
                        }

                        GridRow {
                            Text("Outline / Shadow")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            HStack(spacing: Space.lg) {
                                Stepper(
                                    value: Binding(
                                        get: { preset.assStyleOptions.assOutlineWidth },
                                        set: { val in
                                            var updated = preset.assStyleOptions
                                            updated.assOutlineWidth = (val * 10).rounded() / 10
                                            model.updatePresetASSStyle(updated, for: preset.uid, undoManager: undoManager)
                                        }
                                    ),
                                    in: 0.0...12.0,
                                    step: 0.5
                                ) {
                                    Text("Outline \(String(format: "%.1f", style.assOutlineWidth))")
                                        .font(.callout.monospacedDigit())
                                }
                                .help("ASS border outline thickness")

                                Stepper(
                                    value: Binding(
                                        get: { preset.assStyleOptions.assShadowDepth },
                                        set: { val in
                                            var updated = preset.assStyleOptions
                                            updated.assShadowDepth = (val * 10).rounded() / 10
                                            model.updatePresetASSStyle(updated, for: preset.uid, undoManager: undoManager)
                                        }
                                    ),
                                    in: 0.0...12.0,
                                    step: 0.5
                                ) {
                                    Text("Shadow \(String(format: "%.1f", style.assShadowDepth))")
                                        .font(.callout.monospacedDigit())
                                }
                                .help("ASS drop shadow depth")
                            }
                        }

                        GridRow {
                            Text("Vertical Margin")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            Stepper(
                                value: Binding(
                                    get: { preset.assStyleOptions.assMarginV },
                                    set: { val in
                                        var updated = preset.assStyleOptions
                                        updated.assMarginV = val
                                        model.updatePresetASSStyle(updated, for: preset.uid, undoManager: undoManager)
                                    }
                                ),
                                in: 0...300,
                                step: 4
                            ) {
                                Text("\(style.assMarginV) px")
                                    .font(.callout.monospacedDigit())
                            }
                            .help("Vertical safe margin (MarginV) from bottom/top frame edges")
                        }

                        GridRow {
                            Text("Global Timing Offset")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            HStack(spacing: Space.sm) {
                                Stepper(
                                    value: Binding(
                                        get: { preset.assStyleOptions.globalTimingOffsetMs },
                                        set: { val in
                                            var updated = preset.assStyleOptions
                                            updated.globalTimingOffsetMs = val
                                            model.updatePresetASSStyle(updated, for: preset.uid, undoManager: undoManager)
                                        }
                                    ),
                                    in: -10000...10000,
                                    step: 50
                                ) {
                                    Text("\(style.globalTimingOffsetMs > 0 ? "+" : "")\(style.globalTimingOffsetMs) ms")
                                        .font(.callout.monospacedDigit())
                                }
                                .help("Shift all exported SRT and ASS cue timestamps by ±ms (clamped ≥ 0 ms)")

                                if style.globalTimingOffsetMs != 0 {
                                    Button("Reset") {
                                        var updated = preset.assStyleOptions
                                        updated.globalTimingOffsetMs = 0
                                        model.updatePresetASSStyle(updated, for: preset.uid, undoManager: undoManager)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .help("Reset global timing offset back to 0 ms")
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var opedAutomationCard: some View {
        let hasOP = !(preset.openingTemplateASSPath ?? "").isEmpty
        let hasED = !(preset.endingTemplateASSPath ?? "").isEmpty
        let activeBits: [String] = [
            preset.skipOPEDChaptersInOCR ? "Skip OP/ED OCR" : nil,
            hasOP ? "OP Template" : nil,
            hasED ? "ED Template" : nil,
        ].compactMap { $0 }
        let collapsedLabel = activeBits.isEmpty
            ? "OP / ED Chapter Automation (Off)"
            : "OP / ED Chapter Automation (\(activeBits.joined(separator: " • ")))"

        return SectionCard {
            FullRowDisclosure(
                "OP / ED Chapter Automation",
                collapsedTitle: collapsedLabel,
                help: "Click anywhere on this row to configure MKV OP/ED chapter OCR skipping and reusable 0:00-anchored .ass templates",
                isExpanded: $showOPEDAutomation
            ) {
                VStack(alignment: .leading, spacing: Space.md) {
                    HStack(spacing: Space.xs) {
                        Toggle(
                            "Skip OP / ED chapters during OCR",
                            isOn: Binding(
                                get: { preset.skipOPEDChaptersInOCR },
                                set: { enabled in
                                    model.updatePresetOPEDAutomation(
                                        skipOPEDChaptersInOCR: enabled,
                                        openingTemplateASSPath: preset.openingTemplateASSPath,
                                        endingTemplateASSPath: preset.endingTemplateASSPath,
                                        for: preset.uid,
                                        undoManager: undoManager
                                    )
                                }
                            )
                        )
                        .help("Skip Stage 1 & Stage 2 OCR across detected MKV Opening and Ending chapters (45–150 s)")

                        InfoPopoverButton(
                            title: "MKV Chapter-Aware OP/ED OCR Skipping",
                            message: "When an MKV contains labeled Opening or Ending chapters (sanity-checked between 45 s and 150 s so misnamed episode acts are never skipped), Stage 1 & Stage 2 skip OCR inside those intervals to save scan time and Vision API credits.\n\nPair with reusable 0:00-anchored OP/ED .ass templates below to inject styled theme lyrics automatically at each episode's exact chapter timestamps on export."
                        )
                        Spacer()
                    }

                    Divider()

                    templateFileRow(
                        label: "Opening Template (.ass, 0:00-anchored)",
                        currentPath: preset.openingTemplateASSPath,
                        chooseHelp: "Choose a 0:00-anchored Opening .ass template to shift to each episode's OP chapter on export",
                        onChoose: {
                            if let chosen = pickASSTemplateFile(title: "Choose Opening .ass Template") {
                                model.updatePresetOPEDAutomation(
                                    skipOPEDChaptersInOCR: preset.skipOPEDChaptersInOCR,
                                    openingTemplateASSPath: chosen,
                                    endingTemplateASSPath: preset.endingTemplateASSPath,
                                    for: preset.uid,
                                    undoManager: undoManager
                                )
                            }
                        },
                        onClear: {
                            model.updatePresetOPEDAutomation(
                                skipOPEDChaptersInOCR: preset.skipOPEDChaptersInOCR,
                                openingTemplateASSPath: nil,
                                endingTemplateASSPath: preset.endingTemplateASSPath,
                                for: preset.uid,
                                undoManager: undoManager
                            )
                        }
                    )

                    templateFileRow(
                        label: "Ending Template (.ass, 0:00-anchored)",
                        currentPath: preset.endingTemplateASSPath,
                        chooseHelp: "Choose a 0:00-anchored Ending .ass template to shift to each episode's ED chapter on export",
                        onChoose: {
                            if let chosen = pickASSTemplateFile(title: "Choose Ending .ass Template") {
                                model.updatePresetOPEDAutomation(
                                    skipOPEDChaptersInOCR: preset.skipOPEDChaptersInOCR,
                                    openingTemplateASSPath: preset.openingTemplateASSPath,
                                    endingTemplateASSPath: chosen,
                                    for: preset.uid,
                                    undoManager: undoManager
                                )
                            }
                        },
                        onClear: {
                            model.updatePresetOPEDAutomation(
                                skipOPEDChaptersInOCR: preset.skipOPEDChaptersInOCR,
                                openingTemplateASSPath: preset.openingTemplateASSPath,
                                endingTemplateASSPath: nil,
                                for: preset.uid,
                                undoManager: undoManager
                            )
                        }
                    )
                }
            }
        }
    }

    private func templateFileRow(
        label: String,
        currentPath: String?,
        chooseHelp: String,
        onChoose: @escaping () -> Void,
        onClear: @escaping () -> Void
    ) -> some View {
        let trimmed = currentPath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return HStack(spacing: Space.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.callout.weight(.medium))
                TemplateFileStatus(trimmed: trimmed, label: label)
            }

            Spacer(minLength: Space.sm)

            Button("Choose .ass…", action: onChoose)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(chooseHelp)

            if !trimmed.isEmpty {
                Button("Clear", action: onClear)
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .foregroundStyle(.secondary)
                    .help("Remove this .ass template from the Show Preset")
            }
        }
    }

    private func pickASSTemplateFile(title: String) -> String? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = ["ass"].compactMap { UTType(filenameExtension: $0) }
        return panel.runModal() == .OK ? panel.url?.path : nil
    }

    private var glossaryCard: some View {
        let entries = preset.glossaryEntries
        return SectionCard {
            VStack(alignment: .leading, spacing: Space.md) {
                WrappingRow(spacing: Space.xs) {
                    Text("Show Glossary (\(entries.count))")
                        .font(.headline)
                        .monospacedDigit()
                    InfoPopoverButton(
                        title: "Show Glossary",
                        message: "Add character names, mecha, organizations, and recurring terms once per series. Stage 2 Vision OCR and Stage 2.5 STT Translation receive these canonical spellings automatically. Adding or editing a term registers an undo action and marks Stage 2, 2.5, and 3.5 caches stale on jobs using this preset."
                    )
                    AnimeCastImportButton(presetUID: preset.uid)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .rowTrailing()
                }

                // Honorifics Policy (S-039)
                HStack(spacing: Space.sm) {
                    AdaptiveOptionPicker(
                        "Honorifics Policy",
                        options: HonorificsPolicy.allCases,
                        selection: Binding(
                            get: { preset.honorificsPolicy },
                            set: { newPolicy in
                                model.updatePresetHonorificsPolicy(newPolicy, for: preset.uid, undoManager: undoManager)
                            }
                        ),
                        help: "Choose how Sub Compare's consistency linter checks honorifics (-san, -kun, -chan, Onii-chan vs Big Brother) across mixed tracks"
                    ) { $0.title }

                    InfoPopoverButton(
                        title: "Honorifics & Naming Consistency Policy",
                        message: "• Flag Mismatches Only (Default): Warns when the same character mixes honorifics (e.g. Tanaka-san vs Tanaka) or mixes Japanese and localized kinship terms (Onii-chan vs Big Brother).\n\n• Keep Honorifics: Flags bare occurrences of characters who use honorifics elsewhere.\n\n• Drop Honorifics: Flags any remaining Japanese honorifics or kinship terms with 1-click localization fixes."
                    )
                }

                // S-051 Compact Auto-Extract Glossary Workflow (Zero-AI Consensus + Opt-In AI + Play Snippet)
                autoExtractGlossaryPanel

                Divider()

                // Inline Add Term row
                HStack(spacing: Space.sm) {
                    TextField("Canonical term…", text: $newTerm.term)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(commitNewTerm)
                        .accessibilityLabel("New glossary term")
                        .help("Enter canonical proper noun or show-specific spelling")

                    TextField("Reading or alias (optional)", text: $newTerm.reading)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(commitNewTerm)
                        .accessibilityLabel("New glossary reading or alias")
                        .help("Optional source-language spelling, katakana reading, or alternate romanization")

                    AdaptiveOptionPicker(
                        "Category",
                        options: ShowGlossaryEntry.categories,
                        selection: $newTerm.category,
                        help: "Choose a category for the new glossary entry"
                    ) { $0 }
                    .labelsHidden()
                    .frame(width: LayoutMetric.glossaryCategoryWidth)

                    Button("Add Term") {
                        commitNewTerm()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(newTerm.isBlank)
                    .help("Add term to Show Glossary and invalidate downstream Stage 2/2.5/3.5 caches (⌘Z to undo)")
                }

                if entries.isEmpty {
                    Text("No glossary terms yet. Add character names or show-specific terminology above.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        HStack(spacing: Space.sm) {
                            Text("Term")
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text("Reading / Alias")
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text("Category")
                                .frame(width: LayoutMetric.glossaryCategoryWidth, alignment: .leading)
                            Spacer()
                                .frame(width: Space.xxl)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                        Divider()

                        ForEach(entries) { entry in
                            GlossaryEntryRow(
                                entry: entry,
                                draftKey: .init(presetUID: preset.uid, field: "term-\(entry.id)"),
                                onCommit: { edited in
                                    model.updateGlossaryEntry(edited, in: preset.uid, undoManager: undoManager)
                                },
                                onDelete: {
                                    model.removeGlossaryEntry(id: entry.id, from: preset.uid, undoManager: undoManager)
                                }
                            )
                        }
                    }
                }
            }
        }
    }

    private func commitNewTerm() {
        model.savePresetDraft(newTermKey)
    }

    private var zonesSummary: String {
        let zoneDesc = preset.hasTopZone ? "Bottom + Top (\\an8) Zones" : "Bottom Zone"
        let maskDesc = "\(preset.exclusionMaskCount) \(preset.exclusionMaskCount == 1 ? "Exclusion Mask" : "Exclusion Masks")"
        return "\(zoneDesc) • \(maskDesc)"
    }

    // MARK: - S-051 Auto-Extract Glossary Workflow

    private var autoExtractGlossaryPanel: some View {
        let sources = model.collectGlossaryExtractionSources()
        let activeCandidates = model.glossaryExtractTargetPresetUID == preset.uid ? model.glossaryExtractCandidates : []
        let selectedCount = activeCandidates.filter(\.isSelected).count
        let hasCompanionVideo = model.glossaryCompanionVideoURL() != nil
        let collapsedLabel = activeCandidates.isEmpty
            ? "Auto-Extract Glossary (\(sources.summaryLabel))"
            : "Auto-Extract Glossary (\(activeCandidates.count) candidates • \(selectedCount) selected)"

        return FullRowDisclosure(
            "Auto-Extract Glossary",
            collapsedTitle: collapsedLabel,
            help: "Click anywhere to scan episode cues and Sub Compare tracks for character names, terms, and honorific usage with 1-click pronunciation snippet playback",
            isExpanded: $showAutoExtractGlossary
        ) {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    Button {
                        _ = model.runGlossaryConsensusPrePass(for: preset.uid)
                    } label: {
                        Label("Quick Scan (Zero-AI)", systemImage: "magnifyingglass")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(model.isExtractingGlossary || (sources.cues.isEmpty && model.subCompareTracks.isEmpty))
                    .help("Instant zero-AI cross-track consensus scan across Sub Compare tracks and active job cues")

                    if model.isExtractingGlossary {
                        Button("Stop", systemImage: "stop.fill", role: .destructive) {
                            model.cancelGlossaryExtractBackgroundWork()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Cancel the active AI glossary extraction request")
                    } else {
                        Button {
                            model.runAIGlossaryExtraction(for: preset.uid)
                        } label: {
                            Label("AI Auto-Extract", systemImage: "sparkles")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(sources.cues.isEmpty && sources.subCompareCandidateStrings.isEmpty)
                        .help("Opt-in: combine zero-AI cross-track consensus with LLM extraction for names, places, terms, and honorific usage")
                    }

                    InfoPopoverButton(
                        title: "Glossary Auto-Extractor (S-051)",
                        message: "Quick Scan runs locally with zero AI to spot recurring proper nouns, honorific patterns, and spelling conflicts across Sub Compare tracks.\n\nAI Auto-Extract sends episode cues and cross-track disagreements to your configured LLM to suggest canonical spellings and readings. Click Play Snippet on any candidate to hear the spoken line via PsychoFrame before merging."
                    )

                    Spacer(minLength: Space.sm)

                    if !activeCandidates.isEmpty {
                        Button("Merge Selected (\(selectedCount))") {
                            _ = model.mergeSelectedGlossaryCandidates(into: preset.uid, undoManager: undoManager)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(selectedCount == 0)
                        .help("Merge checked candidates into “\(preset.name)” Show Glossary (⌘Z to undo)")

                        Button("Clear") {
                            model.stopGlossarySnippetPlayback()
                            model.glossaryExtractCandidates = []
                            model.glossaryExtractStatusMessage = nil
                            model.glossaryExtractErrorMessage = nil
                        }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                        .foregroundStyle(.secondary)
                        .help("Dismiss extracted glossary candidates")
                    }
                }

                if model.isExtractingGlossary {
                    HStack(spacing: Space.sm) {
                        ProgressView()
                            .controlSize(.small)
                        Text(model.glossaryExtractProgressText.isEmpty ? "Extracting glossary candidates…" : model.glossaryExtractProgressText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let error = model.glossaryExtractErrorMessage {
                    HStack(spacing: Space.xs) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Surface.danger)
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.primary)
                    }
                    .padding(Space.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Surface.dangerFill, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                } else if let status = model.glossaryExtractStatusMessage {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if !activeCandidates.isEmpty {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        ForEach(activeCandidates) { candidate in
                            ExtractedGlossaryCandidateRow(
                                candidate: bindingForCandidate(id: candidate.id, fallback: candidate),
                                hasCompanionVideo: hasCompanionVideo,
                                isPlayingSnippet: candidate.sampleTimestampsMs.first != nil
                                    && model.activeGlossarySnippetTimestampMs == candidate.sampleTimestampsMs.first,
                                onPlaySnippet: { ts in
                                    model.playGlossarySnippet(timestampMs: ts)
                                }
                            )
                        }
                    }
                }
            }
        }
    }

    private func bindingForCandidate(
        id: UUID,
        fallback: ExtractedGlossaryCandidate
    ) -> Binding<ExtractedGlossaryCandidate> {
        Binding(
            get: {
                model.glossaryExtractCandidates.first(where: { $0.id == id }) ?? fallback
            },
            set: { updated in
                if let idx = model.glossaryExtractCandidates.firstIndex(where: { $0.id == id }) {
                    model.glossaryExtractCandidates[idx] = updated
                }
            }
        )
    }
}

private struct ExtractedGlossaryCandidateRow: View {
    @Binding var candidate: ExtractedGlossaryCandidate
    let hasCompanionVideo: Bool
    let isPlayingSnippet: Bool
    let onPlaySnippet: (Int) -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.sm) {
                Toggle("", isOn: $candidate.isSelected)
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .help("Include “\(candidate.term)” when clicking Merge Selected")

                TextField("Canonical term", text: $candidate.term)
                    .textFieldStyle(.roundedBorder)
                    .font(.callout.weight(.medium))
                    .help("Edit suggested canonical spelling before merging")

                TextField("Reading / Alias", text: $candidate.readingOrAlias)
                    .textFieldStyle(.roundedBorder)
                    .font(.callout)
                    .help("Edit source-language reading or ASCII Modified Hepburn alias")

                AdaptiveOptionPicker(
                    "Category",
                    options: ShowGlossaryEntry.categories,
                    selection: Binding(
                        get: {
                            ShowGlossaryEntry.categories.contains(candidate.category) ? candidate.category : "Term"
                        },
                        set: { candidate.category = $0 }
                    ),
                    help: "Choose category for extracted candidate"
                ) { $0 }
                .labelsHidden()
                .frame(width: LayoutMetric.glossaryCategoryWidth)

                if let firstTs = candidate.sampleTimestampsMs.first {
                    Button {
                        onPlaySnippet(firstTs)
                    } label: {
                        Label(
                            isPlayingSnippet ? "Stop" : "Play Snippet",
                            systemImage: isPlayingSnippet ? "stop.fill" : "play.fill"
                        )
                        .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .tint(isPlayingSnippet ? Palette.accent : nil)
                    .controlSize(.small)
                    .disabled(!hasCompanionVideo)
                    .help(
                        hasCompanionVideo
                            ? "Play companion video around \(SubtitleCue.formatMs(firstTs)) via PsychoFrame to verify pronunciation"
                            : "Load a companion video to play pronunciation snippets"
                    )
                }
            }

            HStack(spacing: Space.xs) {
                StatusBadge(
                    title: "×\(candidate.occurrenceCount)",
                    symbol: "number",
                    tone: .neutral
                )
                .help("Observed \(candidate.occurrenceCount) times")

                StatusBadge(
                    title: candidate.sourceKind.label,
                    symbol: candidate.sourceKind == .consensus ? "square.split.2x2" : "sparkles",
                    tone: .info
                )

                if candidate.alreadyInGlossary {
                    StatusBadge(title: "In Glossary", symbol: "checkmark.circle", tone: .ready)
                }

                if candidate.hasVariantConflict {
                    StatusBadge(
                        title: "Variants: \(candidate.variants.prefix(3).joined(separator: " / "))",
                        symbol: "exclamationmark.triangle.fill",
                        tone: .warning
                    )
                    .help("Observed spelling variants: \(candidate.variants.joined(separator: ", "))")
                }

                if !candidate.honorificUsage.isEmpty {
                    StatusBadge(
                        title: "Honorifics: \(candidate.honorificUsage)",
                        symbol: "person.2.wave.2",
                        tone: .neutral
                    )
                }

                if !candidate.note.isEmpty {
                    Text(candidate.note)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: 0)
            }
        }
        .padding(Space.sm)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(candidate.hasVariantConflict ? Surface.warning.opacity(0.45) : Surface.hairline, lineWidth: 1))
    }
}

private struct GlossaryEntryRow: View {
    @Environment(AppModel.self) private var model

    let entry: ShowGlossaryEntry
    let draftKey: PresetDrafts.Key
    let onCommit: (ShowGlossaryEntry) -> Void
    let onDelete: () -> Void

    @State private var termDraft: String?
    @State private var readingDraft: String?
    @FocusState private var isFieldFocused: Bool

    /// The entry as typed. A blank term keeps the old one.
    private var edited: ShowGlossaryEntry {
        var updated = entry
        if let term = termDraft?.trimmingCharacters(in: .whitespacesAndNewlines), !term.isEmpty { updated.term = term }
        if let reading = readingDraft { updated.readingOrAlias = reading.trimmingCharacters(in: .whitespacesAndNewlines) }
        return updated
    }

    var body: some View {
        HStack(spacing: Space.sm) {
            TextField("Term", text: $termDraft.editing(entry.term))
                .textFieldStyle(.roundedBorder)
                .focused($isFieldFocused)
                .onSubmit { model.savePresetDraft(draftKey) }
                .accessibilityLabel("Glossary term \(entry.term)")
                .help("Edit canonical term and press Return (⌘Z to undo)")

            TextField("Reading / Alias", text: $readingDraft.editing(entry.readingOrAlias))
                .textFieldStyle(.roundedBorder)
                .focused($isFieldFocused)
                .onSubmit { model.savePresetDraft(draftKey) }
                .accessibilityLabel("Reading or alias for \(entry.term)")
                .help("Edit source-language reading or alias and press Return")

            AdaptiveOptionPicker(
                "Category",
                options: ShowGlossaryEntry.categories,
                selection: Binding(
                    get: {
                        ShowGlossaryEntry.categories.contains(entry.category) ? entry.category : "Term"
                    },
                    set: { nextCat in
                        var updated = edited
                        updated.category = nextCat
                        store(updated)
                    }
                ),
                help: "Change category for \(entry.term)"
            ) { $0 }
            .labelsHidden()
            .frame(width: LayoutMetric.glossaryCategoryWidth)

            Button(role: .destructive) {
                onDelete()
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .frame(width: Space.xxl)
            .accessibilityLabel("Delete glossary term \(entry.term)")
            .help("Remove \(entry.term) from Show Glossary (⌘Z to undo)")
        }
        .onChange(of: isFieldFocused) { _, focused in
            if !focused { model.savePresetDraft(draftKey) }
        }
        .presetDraft(draftKey, edited, isUnsaved: termDraft != nil || readingDraft != nil, commit: store)
    }

    private func store(_ updated: ShowGlossaryEntry) {
        onCommit(updated)
        termDraft = nil
        readingDraft = nil
    }
}

// MARK: - v1.2.0 Per-Show Custom Honorifics

private extension CustomHonorificAction {
    var title: String {
        switch self {
        case .strip: "Strip"
        case .keep: "Keep"
        case .replaceWith: "Replace With"
        }
    }
}

/// Per-show `ShowPreset.customHonorifics` editor. Every add, edit and delete is one `⌘Z` step.
private struct CustomHonorificsCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    let preset: ShowPreset

    @State private var isExpanded = false
    @State private var new = NewHonorific()

    private struct NewHonorific: Equatable {
        var suffix = ""
        var action: CustomHonorificAction = .strip
        var replacement = ""
    }

    private var newKey: PresetDrafts.Key { .init(presetUID: preset.uid, field: "new-honorific") }

    private var normalizedNewSuffix: String {
        CustomHonorificRule.normalizedSuffix(new.suffix)
    }

    private var isDuplicate: Bool {
        let key = normalizedNewSuffix.lowercased()
        return !key.isEmpty && preset.customHonorifics.contains { $0.suffix.lowercased() == key }
    }

    var body: some View {
        let rules = preset.customHonorifics
        SectionCard {
            FullRowDisclosure(
                "Custom Honorifics (\(rules.count))",
                collapsedTitle: rules.isEmpty
                    ? "Custom Honorifics"
                    : "Custom Honorifics (\(rules.count)) · \(rules.prefix(3).map { "-\($0.suffix)" }.joined(separator: ", "))",
                help: "Add, edit or remove show-specific honorific suffixes and how export handles them",
                isExpanded: $isExpanded
            ) {
                VStack(alignment: .leading, spacing: Space.md) {
                    HStack(spacing: Space.xs) {
                        Text("Add anime-specific suffixes like -paisen, -swan or -waka for dual eng/enm export.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        InfoPopoverButton(
                            title: "Custom Honorifics",
                            message: "Custom honorifics refine the Honorifics Policy for this show. Strip removes the suffix in the English track, Keep leaves it in place, and Replace With swaps it for your wording (for example -dono → Lord). A leading hyphen is optional: -paisen is stored as paisen. Rules travel with .zgmfx bundles and Season Carryover."
                        )
                        Spacer(minLength: 0)
                    }

                    addRow

                    if rules.isEmpty {
                        Text("No custom honorifics yet.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            columnHeader
                            Divider()
                            ForEach(rules) { rule in
                                CustomHonorificRow(
                                    rule: rule,
                                    draftKey: .init(presetUID: preset.uid, field: "honorific-\(rule.id)"),
                                    onCommit: { update($0) },
                                    onDelete: { delete(rule) }
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    private var addRow: some View {
        addFields
            .presetDraft(newKey, new, isUnsaved: !normalizedNewSuffix.isEmpty && !isDuplicate) { [model, undoManager] typed in
                let rule = CustomHonorificRule(
                    suffix: CustomHonorificRule.normalizedSuffix(typed.suffix),
                    action: typed.action,
                    replacement: typed.action == .replaceWith ? typed.replacement : ""
                )
                model.replaceCustomHonorifics(
                    preset.customHonorifics + [rule], for: preset.uid,
                    actionName: "Add Custom Honorific", undoManager: undoManager
                )
                new = NewHonorific(action: typed.action)
            }
    }

    private var addFields: some View {
        HStack(spacing: Space.sm) {
            TextField("Suffix", text: $new.suffix, prompt: Text("-paisen"))
                .textFieldStyle(.roundedBorder)
                .frame(width: LayoutMetric.glossaryCategoryWidth)
                .onSubmit(add)
                .accessibilityLabel("New honorific suffix")
                .help("Type a suffix with or without its leading hyphen and press Return")

            AdaptiveOptionPicker(
                "Action",
                options: CustomHonorificAction.allCases,
                selection: $new.action,
                help: "Choose whether export strips, keeps or replaces this suffix"
            ) { $0.title }
            .labelsHidden()
            .frame(width: LayoutMetric.glossaryCategoryWidth)

            TextField("Replacement", text: $new.replacement, prompt: Text("Replacement, e.g. Lord"))
                .textFieldStyle(.roundedBorder)
                .disabled(new.action != .replaceWith)
                .onSubmit(add)
                .accessibilityLabel("Replacement for the new honorific")
                .help(new.action == .replaceWith ? "Wording that replaces the suffix in the English track" : "Choose Replace With to enter a replacement")

            Button("Add Honorific", action: add)
                .controlSize(.small)
                .disabled(normalizedNewSuffix.isEmpty || isDuplicate)
                .help(isDuplicate
                    ? "-\(normalizedNewSuffix) already has a rule. Edit it below."
                    : "Add this custom honorific to the show preset (⌘Z to undo)")
        }
    }

    private var columnHeader: some View {
        HStack(spacing: Space.sm) {
            Text("Suffix")
                .frame(width: LayoutMetric.glossaryCategoryWidth, alignment: .leading)
            Text("Action")
                .frame(width: LayoutMetric.glossaryCategoryWidth, alignment: .leading)
            Text("Replacement")
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("Notes")
                .frame(maxWidth: .infinity, alignment: .leading)
            Spacer()
                .frame(width: Space.xxl)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
    }

    private func add() {
        model.savePresetDraft(newKey)
    }

    private func update(_ rule: CustomHonorificRule) {
        let updated = preset.customHonorifics.map { $0.id == rule.id ? rule : $0 }
        model.replaceCustomHonorifics(updated, for: preset.uid, actionName: "Edit Custom Honorific", undoManager: undoManager)
    }

    private func delete(_ rule: CustomHonorificRule) {
        let remaining = preset.customHonorifics.filter { $0.id != rule.id }
        model.replaceCustomHonorifics(remaining, for: preset.uid, actionName: "Delete Custom Honorific", undoManager: undoManager)
    }
}

private struct CustomHonorificRow: View {
    @Environment(AppModel.self) private var model

    let rule: CustomHonorificRule
    let draftKey: PresetDrafts.Key
    let onCommit: (CustomHonorificRule) -> Void
    let onDelete: () -> Void

    @State private var replacementDraft: String?
    @State private var notesDraft: String?
    @FocusState private var isFieldFocused: Bool

    private var edited: CustomHonorificRule {
        var updated = rule
        if let replacementDraft { updated.replacement = replacementDraft.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let notesDraft { updated.notes = notesDraft.trimmingCharacters(in: .whitespacesAndNewlines) }
        return updated
    }

    var body: some View {
        HStack(spacing: Space.sm) {
            Text("-\(rule.suffix)")
                .font(.body.monospaced())
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: LayoutMetric.glossaryCategoryWidth, alignment: .leading)
                .textSelection(.enabled)
                .help("Honorific suffix -\(rule.suffix)")

            AdaptiveOptionPicker(
                "Action",
                options: CustomHonorificAction.allCases,
                selection: Binding(
                    get: { rule.action },
                    set: { action in
                        var updated = edited
                        updated.action = action
                        store(updated)
                    }
                ),
                help: "Change how export handles -\(rule.suffix) (⌘Z to undo)"
            ) { $0.title }
            .labelsHidden()
            .frame(width: LayoutMetric.glossaryCategoryWidth)

            TextField("Replacement", text: $replacementDraft.editing(rule.replacement), prompt: Text("Replacement"))
                .textFieldStyle(.roundedBorder)
                .focused($isFieldFocused)
                .disabled(rule.action != .replaceWith)
                .onSubmit { model.savePresetDraft(draftKey) }
                .accessibilityLabel("Replacement for -\(rule.suffix)")
                .help(rule.action == .replaceWith
                    ? "Edit the wording that replaces -\(rule.suffix) and press Return (⌘Z to undo)"
                    : "Choose Replace With to enter a replacement")

            TextField("Notes", text: $notesDraft.editing(rule.notes), prompt: Text("Notes (optional)"))
                .textFieldStyle(.roundedBorder)
                .focused($isFieldFocused)
                .onSubmit { model.savePresetDraft(draftKey) }
                .accessibilityLabel("Notes for -\(rule.suffix)")
                .help("Optional note on who uses -\(rule.suffix) or why. Press Return to save.")

            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .frame(width: Space.xxl)
            .accessibilityLabel("Delete honorific -\(rule.suffix)")
            .help("Remove -\(rule.suffix) from this show's custom honorifics (⌘Z to undo)")
        }
        .onChange(of: isFieldFocused) { _, focused in
            if !focused { model.savePresetDraft(draftKey) }
        }
        .presetDraft(draftKey, edited, isUnsaved: replacementDraft != nil || notesDraft != nil, commit: store)
    }

    private func store(_ updated: CustomHonorificRule) {
        onCommit(updated)
        replacementDraft = nil
        notesDraft = nil
    }
}

private struct TemplateFileStatus: View {
    let trimmed: String
    let label: String
    @State private var exists = true

    var body: some View {
        let filename = trimmed.isEmpty ? "None selected" : URL(fileURLWithPath: trimmed).lastPathComponent
        HStack(spacing: Space.xs) {
            Text(filename)
                .font(.caption.monospaced())
                .foregroundStyle(trimmed.isEmpty ? .secondary : (exists ? .primary : Surface.warning))
                .lineLimit(1)
                .truncationMode(.middle)
                .help(trimmed.isEmpty ? label : trimmed)
            if !trimmed.isEmpty && !exists {
                Text("(missing)")
                    .font(.caption2)
                    .foregroundStyle(Surface.warning)
            }
        }
        .task(id: trimmed) {
            exists = true
            guard !trimmed.isEmpty else { return }
            let path = trimmed
            let found = await BackgroundIO.run { FileManager.default.fileExists(atPath: path) }
            if !Task.isCancelled { exists = found }
        }
    }
}

// MARK: - Staff Credits & Filename Template (12-15b-1)

private struct StaffCreditsAndFilenameTemplateCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    let preset: ShowPreset

    @State private var isExpanded = false
    @State private var draft = Draft()
    @FocusState private var isFieldFocused: Bool

    /// `nil` for a field that shows what is stored.
    private struct Draft: Equatable {
        var groupName: String?
        var translation: String?
        var editing: String?
        var timing: String?
        var qc: String?
        var template: String?
    }

    private struct Edited: Equatable {
        var credits: ShowStaffCredits
        var template: String
    }

    private var draftKey: PresetDrafts.Key { .init(presetUID: preset.uid, field: "staff-credits") }

    private var edited: Edited {
        let stored = preset.staffCredits
        return Edited(
            credits: ShowStaffCredits(
                translation: draft.translation ?? stored.translation,
                editing: draft.editing ?? stored.editing,
                timing: draft.timing ?? stored.timing,
                qc: draft.qc ?? stored.qc,
                groupName: draft.groupName ?? stored.groupName
            ),
            template: draft.template ?? preset.exportFilenameTemplate ?? ""
        )
    }

    private var summaryBadge: String {
        let hasCredits = !preset.staffCredits.isEmpty
        let hasTemplate = preset.resolvedExportFilenameTemplate != nil
        switch (hasCredits, hasTemplate) {
        case (true, true): return "Credits + Custom Template"
        case (true, false): return "Staff Credits Set"
        case (false, true): return "Custom Filename Template"
        case (false, false): return "Default"
        }
    }

    private var liveSamplePreview: String {
        let edited = edited
        let template = ExportFilenameTemplate(pattern: edited.template)
        let show = preset.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let context = ExportFilenameContext(
            show: show.isEmpty ? "Show Title" : show,
            episodeNumber: 1,
            group: (edited.credits.groupName ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            lang: "eng",
            track: "English (No Honorifics)",
            stem: "\(show.isEmpty ? "Episode" : show) - 01",
            ext: "ass"
        )
        return template.resolve(context: context, requiresLanguageDisambiguation: true)
    }

    var body: some View {
        let credits = preset.staffCredits
        SectionCard {
            FullRowDisclosure(
                "Staff Credits & Filename Template",
                collapsedTitle: "Staff Credits & Filename Template (\(summaryBadge))",
                help: "Configure optional ASS [Script Info] staff credits and export filename templates for this show (never invalidates Stage 1–3.5 caches)",
                isExpanded: $isExpanded
            ) {
                VStack(alignment: .leading, spacing: Space.md) {
                    HStack(spacing: Space.xs) {
                        Text("Written to exported ASS [Script Info] headers and filenames. Editing these never invalidates Stage 1–3.5 caches.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        InfoPopoverButton(
                            title: "Staff Credits & Filename Templates",
                            message: "Non-empty credit fields write standard Original Translation, Original Editing, Original Timing, and Script Updated By lines into ASS [Script Info]. Blank fields emit nothing.\n\nFilename templates support {show}, {ep}, {ep:02}, {ep:03}, {group}, {lang}, {track}, {stem}, and {ext}. Path separators are stripped so exports stay inside your chosen folder."
                        )
                    }

                    Grid(alignment: .leading, horizontalSpacing: Space.md, verticalSpacing: Space.sm) {
                        GridRow {
                            Text("Group Name")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            TextField("Optional fansub / release group ({group})", text: $draft.groupName.editing(credits.groupName ?? ""))
                                .textFieldStyle(.roundedBorder)
                                .focused($isFieldFocused)
                                .onSubmit { model.savePresetDraft(draftKey) }
                                .accessibilityLabel("Staff Group Name")
                                .help("Used for the {group} token in export filename templates")
                        }

                        GridRow {
                            Text("Translation")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            TextField("Original Translation", text: $draft.translation.editing(credits.translation ?? ""))
                                .textFieldStyle(.roundedBorder)
                                .focused($isFieldFocused)
                                .onSubmit { model.savePresetDraft(draftKey) }
                                .accessibilityLabel("Original Translation Credit")
                                .help("Written as Original Translation in ASS [Script Info]")
                        }

                        GridRow {
                            Text("Editing")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            TextField("Original Editing", text: $draft.editing.editing(credits.editing ?? ""))
                                .textFieldStyle(.roundedBorder)
                                .focused($isFieldFocused)
                                .onSubmit { model.savePresetDraft(draftKey) }
                                .accessibilityLabel("Original Editing Credit")
                                .help("Written as Original Editing in ASS [Script Info]")
                        }

                        GridRow {
                            Text("Timing")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            TextField("Original Timing", text: $draft.timing.editing(credits.timing ?? ""))
                                .textFieldStyle(.roundedBorder)
                                .focused($isFieldFocused)
                                .onSubmit { model.savePresetDraft(draftKey) }
                                .accessibilityLabel("Original Timing Credit")
                                .help("Written as Original Timing in ASS [Script Info]")
                        }

                        GridRow {
                            Text("QC")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            TextField("Script Updated By", text: $draft.qc.editing(credits.qc ?? ""))
                                .textFieldStyle(.roundedBorder)
                                .focused($isFieldFocused)
                                .onSubmit { model.savePresetDraft(draftKey) }
                                .accessibilityLabel("QC Credit")
                                .help("Written as Script Updated By in ASS [Script Info]")
                        }

                        GridRow {
                            Text("Filename Template")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: Space.xs) {
                                TextField(ExportFilenameTemplate.samplePattern, text: $draft.template.editing(preset.exportFilenameTemplate ?? ""))
                                    .textFieldStyle(.roundedBorder)
                                    .font(.callout.monospaced())
                                    .focused($isFieldFocused)
                                    .onSubmit { model.savePresetDraft(draftKey) }
                                    .accessibilityLabel("Export Filename Template")
                                    .help("Leave blank to use default MLS filenames. Press Return or click Save to apply.")
                                Text("Tokens: \(ExportFilenameTemplate.supportedTokensSummary)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                HStack(spacing: Space.xs) {
                                    Text("Preview:")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.secondary)
                                    Text(liveSamplePreview)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                        .help(liveSamplePreview)
                                }
                            }
                        }
                    }

                    HStack(spacing: Space.sm) {
                        Button("Save Credits & Template") { model.savePresetDraft(draftKey) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(draft == Draft())
                        .help("Save staff credits and filename template to this Show Preset (⌘Z to undo)")

                        if !edited.template.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || preset.exportFilenameTemplate != nil {
                            Button("Use Default Filenames") {
                                draft.template = nil
                                model.updatePresetExportFilenameTemplate(nil, for: preset.uid, undoManager: undoManager)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help("Clear custom filename template and fall back to default MLS filenames")
                        }

                        if !credits.isEmpty {
                            Button("Clear Credits") {
                                draft = Draft(template: draft.template)
                                model.updatePresetStaffCredits(.empty, for: preset.uid, undoManager: undoManager)
                            }
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                            .foregroundStyle(.secondary)
                            .help("Remove all saved staff credit fields from this Show Preset")
                        }

                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .onChange(of: isFieldFocused) { _, focused in
            if !focused { model.savePresetDraft(draftKey) }
        }
        .presetDraft(draftKey, edited, isUnsaved: draft != Draft()) { [model, undoManager, uid = preset.uid] typed in
            model.updatePresetStaffCredits(typed.credits, for: uid, undoManager: undoManager)
            model.updatePresetExportFilenameTemplate(typed.template, for: uid, undoManager: undoManager)
            draft = Draft()
        }
    }
}
