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
                        Button("New Show Preset") {
                            model.addPreset(undoManager: undoManager)
                        }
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
                                    onSelect: { model.selectedPresetUID = preset.uid }
                                )
                                .contextMenu {
                                    Button("Duplicate") {
                                        model.duplicatePreset(uid: preset.uid, undoManager: undoManager)
                                    }
                                    if selectedJob != nil {
                                        Button("Apply to Selected Job") {
                                            model.applyPresetToSelectedJob(preset, undoManager: undoManager)
                                        }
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
                            Button("New Show Preset", systemImage: "plus") {
                                model.addPreset(undoManager: undoManager)
                            }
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
                        ScrollView {
                            PresetDetailEditor(
                                preset: preset,
                                selectedJobTitle: selectedJob?.title,
                                onApplyToJob: selectedJob == nil ? nil : {
                                    model.applyPresetToSelectedJob(preset, undoManager: undoManager)
                                },
                                onDuplicate: {
                                    model.duplicatePreset(uid: preset.uid, undoManager: undoManager)
                                },
                                onDelete: {
                                    model.deletePreset(uid: preset.uid, undoManager: undoManager)
                                },
                                onEditZonesInCapture: {
                                    if let job = selectedJob {
                                        model.assignPreset(preset, to: job.uid, undoManager: undoManager)
                                    }
                                    model.sidebar = .captureQueue
                                }
                            )
                            .id(preset.uid)
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                }
                .padding(Space.margin)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .gridArea("page")
            }
        }
        .onDisappear {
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
        .sheet(item: Bindable(model).animeCastImport) { session in
            AnimeCastImportSheetView(session: session, undoManager: undoManager)
                .environment(model)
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
                    Button("Duplicate", systemImage: "plus.square.on.square") {
                        model.duplicatePreset(uid: preset.uid, undoManager: undoManager)
                    }
                    .help("Duplicate the selected Show Preset including zones, masks, style samples, and glossary")
                }
                Button("New Show Preset", systemImage: "plus") {
                    model.addPreset(undoManager: undoManager)
                }
                .help("Create a reusable Show Preset")
            }
        }
    }
}

extension PresetsGlossaryPage {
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
                        .lineLimit(1)
                    Spacer(minLength: Space.xs)
                    StatusBadge(
                        title: preset.sourceLanguage.uppercased(),
                        symbol: "globe",
                        tone: isSelected ? .info : .neutral
                    )
                    .fixedSize()
                }

                Text(summaryLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(2)
            }
            .padding(Space.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Surface.card, in: shape)
            .overlay(shape.strokeBorder(border, lineWidth: isSelected ? 2 : 1))
        }
        .buttonStyle(.plain)
        .help("Select \(preset.name) to inspect or edit its zones, style samples, timing rules, and glossary")
    }

    private var summaryLine: String {
        let zones = preset.hasTopZone ? "2 zones" : "1 zone"
        let masks = "\(preset.exclusionMaskCount) \(preset.exclusionMaskCount == 1 ? "mask" : "masks")"
        let samples = "\(preset.styleSamples.count) \(preset.styleSamples.count == 1 ? "sample" : "samples")"
        let terms = "\(preset.glossaryEntries.count) \(preset.glossaryEntries.count == 1 ? "term" : "terms")"
        return "\(zones) • \(masks) • \(samples) • \(terms)"
    }
}

private struct PresetDetailEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    let preset: ShowPreset
    let selectedJobTitle: String?
    let onApplyToJob: (() -> Void)?
    let onDuplicate: () -> Void
    let onDelete: () -> Void
    let onEditZonesInCapture: () -> Void

    @State private var nameDraft: String = ""
    @State private var showTimingRules: Bool = true
    @State private var showASSStyling: Bool = false
    @State private var showOPEDAutomation: Bool = false
    @State private var assFontDraft: String = "Arial"
    @State private var newTerm: String = ""
    @State private var newReading: String = ""
    @State private var newCategory: String = "Name"
    @State private var showAutoExtractGlossary: Bool = false

    private var languageCodes: [String] {
        ISO639Language.commonOptions.map(\.code)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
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
            CustomHonorificsCard(preset: preset)
                .gridProbe("custom-honorifics", area: "page", edge: "editor")
        }
        .onAppear {
            nameDraft = preset.name
            assFontDraft = preset.assStyleOptions.assFontName
        }
        .onChange(of: preset.name) { _, updated in
            if nameDraft != updated {
                nameDraft = updated
            }
        }
        .onChange(of: preset.assFontName) { _, updated in
            if assFontDraft != updated {
                assFontDraft = updated
            }
        }
    }

    private var identityAndZonesCard: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.md) {
                WrappingRow(spacing: Space.sm) {
                    TextField("Show Preset Name", text: $nameDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.headline)
                        .frame(idealWidth: LayoutMetric.sheetCompact)
                        .onSubmit {
                            model.renamePreset(nameDraft, for: preset.uid, undoManager: undoManager)
                        }
                        .accessibilityLabel("Show Preset Name")
                        .help("Press Return to rename this Show Preset (⌘Z to undo)")

                    if let onApplyToJob, let jobTitle = selectedJobTitle {
                        Button("Apply to Selected Job") {
                            onApplyToJob()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .rowTrailing()
                        .help("Assign this Show Preset to \(jobTitle)")
                    }

                    Button {
                        onDuplicate()
                    } label: {
                        Label("Duplicate", systemImage: "plus.square.on.square")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Create a copy of this Show Preset with its zones, masks, style samples, and glossary")

                    Button(role: .destructive) {
                        onDelete()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("Delete Show Preset")
                    .help("Delete this Show Preset (⌘Z to undo)")
                }

                Divider()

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
                                TextField("Arial", text: $assFontDraft)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(maxWidth: 224)
                                    .onSubmit {
                                        var updated = preset.assStyleOptions
                                        updated.assFontName = assFontDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Arial" : assFontDraft
                                        model.updatePresetASSStyle(updated, for: preset.uid, undoManager: undoManager)
                                    }
                                    .accessibilityLabel("ASS Font Name")
                                    .help("Font family written to ASS v4+ Style definitions (press Return to save)")

                                Button("Apply") {
                                    var updated = preset.assStyleOptions
                                    updated.assFontName = assFontDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Arial" : assFontDraft
                                    model.updatePresetASSStyle(updated, for: preset.uid, undoManager: undoManager)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(assFontDraft.trimmingCharacters(in: .whitespacesAndNewlines) == style.assFontName)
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
                    TextField("Canonical term…", text: $newTerm)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(commitNewTerm)
                        .accessibilityLabel("New glossary term")
                        .help("Enter canonical proper noun or show-specific spelling")

                    TextField("Reading or alias (optional)", text: $newReading)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(commitNewTerm)
                        .accessibilityLabel("New glossary reading or alias")
                        .help("Optional source-language spelling, katakana reading, or alternate romanization")

                    AdaptiveOptionPicker(
                        "Category",
                        options: ShowGlossaryEntry.categories,
                        selection: $newCategory,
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
                    .disabled(newTerm.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
        let trimmed = newTerm.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        model.addGlossaryEntry(
            term: trimmed,
            readingOrAlias: newReading,
            category: newCategory,
            to: preset.uid,
            undoManager: undoManager
        )
        newTerm = ""
        newReading = ""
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
    let entry: ShowGlossaryEntry
    let onCommit: (ShowGlossaryEntry) -> Void
    let onDelete: () -> Void

    @State private var termDraft: String = ""
    @State private var readingDraft: String = ""
    @FocusState private var isFieldFocused: Bool

    var body: some View {
        HStack(spacing: Space.sm) {
            TextField("Term", text: $termDraft)
                .textFieldStyle(.roundedBorder)
                .focused($isFieldFocused)
                .onSubmit(commitTextEdits)
                .accessibilityLabel("Glossary term \(entry.term)")
                .help("Edit canonical term and press Return (⌘Z to undo)")

            TextField("Reading / Alias", text: $readingDraft)
                .textFieldStyle(.roundedBorder)
                .focused($isFieldFocused)
                .onSubmit(commitTextEdits)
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
                        var updated = entry
                        updated.term = termDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? entry.term : termDraft
                        updated.readingOrAlias = readingDraft
                        updated.category = nextCat
                        onCommit(updated)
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
        .onAppear {
            termDraft = entry.term
            readingDraft = entry.readingOrAlias
        }
        .onChange(of: entry) { _, updated in
            if termDraft != updated.term { termDraft = updated.term }
            if readingDraft != updated.readingOrAlias { readingDraft = updated.readingOrAlias }
        }
        .onChange(of: isFieldFocused) { _, focused in
            if !focused {
                commitTextEdits()
            }
        }
    }

    private func commitTextEdits() {
        let trimmedTerm = termDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTerm.isEmpty else {
            termDraft = entry.term
            return
        }
        let trimmedReading = readingDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedTerm != entry.term || trimmedReading != entry.readingOrAlias else { return }
        var updated = entry
        updated.term = trimmedTerm
        updated.readingOrAlias = trimmedReading
        onCommit(updated)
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
    @State private var newSuffix = ""
    @State private var newAction: CustomHonorificAction = .strip
    @State private var newReplacement = ""

    private var normalizedNewSuffix: String {
        CustomHonorificRule.normalizedSuffix(newSuffix)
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
        HStack(spacing: Space.sm) {
            TextField("Suffix", text: $newSuffix, prompt: Text("-paisen"))
                .textFieldStyle(.roundedBorder)
                .frame(width: LayoutMetric.glossaryCategoryWidth)
                .onSubmit(add)
                .accessibilityLabel("New honorific suffix")
                .help("Type a suffix with or without its leading hyphen and press Return")

            AdaptiveOptionPicker(
                "Action",
                options: CustomHonorificAction.allCases,
                selection: $newAction,
                help: "Choose whether export strips, keeps or replaces this suffix"
            ) { $0.title }
            .labelsHidden()
            .frame(width: LayoutMetric.glossaryCategoryWidth)

            TextField("Replacement", text: $newReplacement, prompt: Text("Replacement, e.g. Lord"))
                .textFieldStyle(.roundedBorder)
                .disabled(newAction != .replaceWith)
                .onSubmit(add)
                .accessibilityLabel("Replacement for the new honorific")
                .help(newAction == .replaceWith ? "Wording that replaces the suffix in the English track" : "Choose Replace With to enter a replacement")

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
        let suffix = normalizedNewSuffix
        guard !suffix.isEmpty, !isDuplicate else { return }
        let rule = CustomHonorificRule(
            suffix: suffix,
            action: newAction,
            replacement: newAction == .replaceWith ? newReplacement : ""
        )
        model.replaceCustomHonorifics(
            preset.customHonorifics + [rule], for: preset.uid,
            actionName: "Add Custom Honorific", undoManager: undoManager
        )
        newSuffix = ""
        newReplacement = ""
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
    let rule: CustomHonorificRule
    let onCommit: (CustomHonorificRule) -> Void
    let onDelete: () -> Void

    @State private var replacementDraft = ""
    @State private var notesDraft = ""
    @FocusState private var isFieldFocused: Bool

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
                        var updated = rule
                        updated.action = action
                        updated.replacement = action == .replaceWith
                            ? replacementDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                            : rule.replacement
                        onCommit(updated)
                    }
                ),
                help: "Change how export handles -\(rule.suffix) (⌘Z to undo)"
            ) { $0.title }
            .labelsHidden()
            .frame(width: LayoutMetric.glossaryCategoryWidth)

            TextField("Replacement", text: $replacementDraft, prompt: Text("Replacement"))
                .textFieldStyle(.roundedBorder)
                .focused($isFieldFocused)
                .disabled(rule.action != .replaceWith)
                .onSubmit(commitTextEdits)
                .accessibilityLabel("Replacement for -\(rule.suffix)")
                .help(rule.action == .replaceWith
                    ? "Edit the wording that replaces -\(rule.suffix) and press Return (⌘Z to undo)"
                    : "Choose Replace With to enter a replacement")

            TextField("Notes", text: $notesDraft, prompt: Text("Notes (optional)"))
                .textFieldStyle(.roundedBorder)
                .focused($isFieldFocused)
                .onSubmit(commitTextEdits)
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
        .onAppear {
            replacementDraft = rule.replacement
            notesDraft = rule.notes
        }
        .onChange(of: rule) { _, updated in
            if replacementDraft != updated.replacement { replacementDraft = updated.replacement }
            if notesDraft != updated.notes { notesDraft = updated.notes }
        }
        .onChange(of: isFieldFocused) { _, focused in
            if !focused { commitTextEdits() }
        }
    }

    private func commitTextEdits() {
        let replacement = replacementDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let notes = notesDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard replacement != rule.replacement || notes != rule.notes else { return }
        var updated = rule
        updated.replacement = replacement
        updated.notes = notes
        onCommit(updated)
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
    @State private var groupNameDraft = ""
    @State private var translationDraft = ""
    @State private var editingDraft = ""
    @State private var timingDraft = ""
    @State private var qcDraft = ""
    @State private var templateDraft = ""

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
        let template = ExportFilenameTemplate(pattern: templateDraft)
        let show = preset.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let context = ExportFilenameContext(
            show: show.isEmpty ? "Show Title" : show,
            episodeNumber: 1,
            group: groupNameDraft.trimmingCharacters(in: .whitespacesAndNewlines),
            lang: "eng",
            track: "English (No Honorifics)",
            stem: "\(show.isEmpty ? "Episode" : show) - 01",
            ext: "ass"
        )
        return template.resolve(context: context, requiresLanguageDisambiguation: true)
    }

    private var hasUnsavedChanges: Bool {
        let draftCredits = ShowStaffCredits(
            translation: translationDraft,
            editing: editingDraft,
            timing: timingDraft,
            qc: qcDraft,
            groupName: groupNameDraft
        )
        let trimmedTemplate = templateDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedTemplate = trimmedTemplate.isEmpty ? nil : trimmedTemplate
        return draftCredits != preset.staffCredits || normalizedTemplate != preset.exportFilenameTemplate
    }

    var body: some View {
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
                            TextField("Optional fansub / release group ({group})", text: $groupNameDraft)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit(commitChanges)
                                .accessibilityLabel("Staff Group Name")
                                .help("Used for the {group} token in export filename templates")
                        }

                        GridRow {
                            Text("Translation")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            TextField("Original Translation", text: $translationDraft)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit(commitChanges)
                                .accessibilityLabel("Original Translation Credit")
                                .help("Written as Original Translation in ASS [Script Info]")
                        }

                        GridRow {
                            Text("Editing")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            TextField("Original Editing", text: $editingDraft)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit(commitChanges)
                                .accessibilityLabel("Original Editing Credit")
                                .help("Written as Original Editing in ASS [Script Info]")
                        }

                        GridRow {
                            Text("Timing")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            TextField("Original Timing", text: $timingDraft)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit(commitChanges)
                                .accessibilityLabel("Original Timing Credit")
                                .help("Written as Original Timing in ASS [Script Info]")
                        }

                        GridRow {
                            Text("QC")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            TextField("Script Updated By", text: $qcDraft)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit(commitChanges)
                                .accessibilityLabel("QC Credit")
                                .help("Written as Script Updated By in ASS [Script Info]")
                        }

                        GridRow {
                            Text("Filename Template")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: Space.xs) {
                                TextField(ExportFilenameTemplate.samplePattern, text: $templateDraft)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.callout.monospaced())
                                    .onSubmit(commitChanges)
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
                        Button("Save Credits & Template") {
                            commitChanges()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(!hasUnsavedChanges)
                        .help("Save staff credits and filename template to this Show Preset (⌘Z to undo)")

                        if !templateDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || preset.exportFilenameTemplate != nil {
                            Button("Use Default Filenames") {
                                templateDraft = ""
                                model.updatePresetExportFilenameTemplate(nil, for: preset.uid, undoManager: undoManager)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help("Clear custom filename template and fall back to default MLS filenames")
                        }

                        if !preset.staffCredits.isEmpty {
                            Button("Clear Credits") {
                                groupNameDraft = ""
                                translationDraft = ""
                                editingDraft = ""
                                timingDraft = ""
                                qcDraft = ""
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
        .onAppear(perform: syncFromPreset)
        .onChange(of: preset.staffCreditsJSON) { _, _ in syncFromPreset() }
        .onChange(of: preset.exportFilenameTemplate) { _, _ in syncFromPreset() }
    }

    private func syncFromPreset() {
        let credits = preset.staffCredits
        groupNameDraft = credits.groupName ?? ""
        translationDraft = credits.translation ?? ""
        editingDraft = credits.editing ?? ""
        timingDraft = credits.timing ?? ""
        qcDraft = credits.qc ?? ""
        templateDraft = preset.exportFilenameTemplate ?? ""
    }

    private func commitChanges() {
        let updatedCredits = ShowStaffCredits(
            translation: translationDraft,
            editing: editingDraft,
            timing: timingDraft,
            qc: qcDraft,
            groupName: groupNameDraft
        )
        model.updatePresetStaffCredits(updatedCredits, for: preset.uid, undoManager: undoManager)
        model.updatePresetExportFilenameTemplate(templateDraft, for: preset.uid, undoManager: undoManager)
    }
}
