import AppKit
import CoreText
import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI

/// The episode video behind the ASS Typography live preview.
struct ASSStylePreviewSource: Equatable {
    let url: URL
    let jobTitle: String
    let videoWidth: Int
    let videoHeight: Int
    let durationMs: Int

    /// Paused frames away from the cold open and OP. `step` cycles through them.
    func frameMs(step: Int) -> Int {
        let fractions = [0.3, 0.45, 0.6, 0.75, 0.15]
        guard durationMs > 0 else { return 0 }
        return Int(Double(durationMs) * fractions[abs(step) % fractions.count])
    }
}

/// 12-14a per-show ASS Typography & Styles for `Default`, `Top`, `Secondary` and `Typeset`: starter
/// presets, coalesced `⌘Z` undo and a live PsychoFrame (or Core Text fallback) preview.
/// Typography is export-only, so no edit here marks a stage cache stale.
struct ASSStyleEditorSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    let preset: ShowPreset

    /// Follow-up ticks of one continuous edit (a drag or repeated steps) share the first tick's undo step.
    private struct EditSession {
        var key: String
        var lastChange: ContinuousClock.Instant
        var hasUnsavedTicks = false
    }

    private static let coalesceWindow: Duration = .milliseconds(900)
    private static let saveDelay: Duration = .milliseconds(300)

    private enum StyleColorTarget: String, Equatable {
        case primary
        case outline
        case shadow

        var title: String {
            switch self {
            case .primary: "Primary"
            case .outline: "Outline"
            case .shadow: "Shadow"
            }
        }
    }

    @State private var isExpanded = false
    @State private var role: ASSStyleRole = .default
    @State private var draft = ShowPresetASSStyleProfile.mlsDefault()
    @State private var savedJSON: String?
    @State private var session: EditSession?
    @State private var saveTask: Task<Void, Never>?
    @State private var fontNameDraft: String?
    @FocusState private var isFontNameFocused: Bool
    @State private var fontStatus: ASSFontStatus = .checking
    @State private var previewSource: ASSStylePreviewSource?
    @State private var activeEyedropperTarget: StyleColorTarget? = nil
    @State private var eyedropperRadius: SubtitleColorSampleRadius = .average3x3
    @State private var lastSampledColor: SampledSubtitleColor? = nil
    @State private var eyedropperError: String? = nil

    private var style: ASSStyleDefinition { draft[role] }
    private var stylesKey: PresetDrafts.Key { .init(presetUID: preset.uid, field: "ass-styles") }
    private var fontNameKey: PresetDrafts.Key { .init(presetUID: preset.uid, field: "ass-style-font") }
    private var hasSavedProfile: Bool { savedJSON != nil }

    private var styleSetName: String {
        guard hasSavedProfile else { return "Built-in" }
        guard let starter = draft.starterPreset else { return "Custom" }
        return draft.matchesStarterPreset ? starter.title : "\(starter.title), Edited"
    }

    private var collapsedTitle: String {
        let base = draft.defaultStyle
        return "ASS Typography & Styles (\(styleSetName) • \(base.sanitizedFontName) \(ASSNumber.format(base.fontSize)))"
    }

    var body: some View {
        SectionCard {
            FullRowDisclosure(
                "ASS Typography & Styles",
                collapsedTitle: collapsedTitle,
                help: "Expand or collapse the per-show Default, Top, Secondary and Typeset ASS styles with a live preview",
                isExpanded: $isExpanded
            ) {
                VStack(alignment: .leading, spacing: Space.md) {
                    intro
                    starterBar
                    AdaptiveOptionPicker(
                        "Style Role",
                        options: ASSStyleRole.allCases,
                        selection: $role,
                        help: "Choose the [V4+ Styles] entry to edit: Default dialogue, Top (\\an8) lines, Secondary overlapping speakers or Typeset signs"
                    ) { $0.title }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .accessibilityLabel("Style Role")
                    ASSStylePreviewCard(
                        profile: draft,
                        role: role,
                        source: previewSource,
                        player: model.assStylePreviewPlayer,
                        isEyedropperActive: activeEyedropperTarget != nil,
                        eyedropperPrompt: activeEyedropperTarget.map {
                            "Click any pixel in the preview frame to sample \($0.title) color (\(role.styleName))."
                        },
                        sampleRadius: $eyedropperRadius,
                        lastSample: lastSampledColor,
                        eyedropperError: eyedropperError,
                        onColorSampled: { sampled in
                            eyedropperError = nil
                            lastSampledColor = sampled
                            applySampledStyleColor(sampled)
                        },
                        onEyedropperError: { message in
                            eyedropperError = message
                        },
                        onDismissEyedropper: {
                            activeEyedropperTarget = nil
                            eyedropperError = nil
                        }
                    )
                    controls
                }
            }
        }
        .onAppear { resync() }
        .onDisappear { endSession() }
        .onChange(of: preset.assStyleProfileJSON) { _, updated in
            // Undo, redo, a JSON or .zgmfx import replaced the saved styles.
            if updated != savedJSON { resync() }
        }
        .onChange(of: preset.assStyleOptions) { _, _ in
            if !hasSavedProfile { resync() }
        }
        .onChange(of: role) { previous, _ in
            endSession()
            if let typed = fontNameDraft { commitFontName(typed, for: previous) }
        }
        .presetDraft(stylesKey, draft, isUnsaved: session?.hasUnsavedTicks == true) { _ in saveUnsavedTicks() }
        .presetDraft(fontNameKey, fontNameDraft, isUnsaved: fontNameDraft != nil) { [role] typed in
            commitFontName(typed ?? "", for: role)
        }
        .onChange(of: isExpanded) { _, expanded in
            if !expanded {
                endSession()
                activeEyedropperTarget = nil
                eyedropperError = nil
            }
        }
        .task(id: isExpanded) {
            guard isExpanded else { return }
            FontFamilyCatalog.shared.loadIfNeeded()
            previewSource = model.assStylePreviewSource(for: preset.uid)
        }
        .task(id: ASSFontQuery(style)) {
            let status = await ASSFontStatus.check(style)
            guard !Task.isCancelled else { return }
            fontStatus = status
        }
    }

    // MARK: Header

    private var intro: some View {
        HStack(spacing: Space.xs) {
            Text("Per-show fonts, colors and layout for exported .ass files, including dual eng/enm sidecars. No stage re-runs.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            InfoPopoverButton(
                title: "ASS Typography & Styles",
                message: "Sizes, borders and margins are authored at 1080p and scaled to each episode's PlayRes on export. Blur is written as a \\blur tag on each line of that style. Reset to MLS Default restores the built-in styles from ASS Styling & Timing, so exports match earlier releases. Typography never changes Stage 1–3.5 caches. Starter styles, resets and each finished edit are one ⌘Z step."
            )
        }
    }

    private var starterBar: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.sm) {
                    ForEach(ASSStyleStarterPreset.allCases) { starterButton($0) }
                    resetButton
                }
                VStack(alignment: .leading, spacing: Space.sm) {
                    HStack(spacing: Space.sm) {
                        starterButton(.classicFansub)
                        starterButton(.cleanStreaming)
                    }
                    HStack(spacing: Space.sm) {
                        starterButton(.bluRaySerif)
                        resetButton
                    }
                }
            }
            HStack(spacing: Space.sm) {
                StatusBadge(
                    title: styleSetName,
                    symbol: hasSavedProfile ? "textformat" : "shippingbox",
                    tone: hasSavedProfile ? .info : .neutral
                )
                Text(hasSavedProfile
                    ? "Exports use these four styles."
                    : "Exports use the built-in styles from ASS Styling & Timing.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func starterButton(_ starter: ASSStyleStarterPreset) -> some View {
        let isActive = hasSavedProfile && draft.starterPreset == starter && draft.matchesStarterPreset
        return Button {
            replaceAll { model.applyASSStyleStarterPreset(starter, to: preset.uid, undoManager: undoManager) }
        } label: {
            Label(starter.title, systemImage: isActive ? "checkmark.circle.fill" : "textformat")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .help("\(starter.summary) Replaces all four styles (⌘Z to undo).")
        .accessibilityLabel("Apply \(starter.title) starter styles")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private var resetButton: some View {
        Button("Reset to MLS Default", systemImage: "arrow.uturn.backward") {
            replaceAll {
                model.updatePresetASSStyleProfile(
                    nil, for: preset.uid, actionName: "Reset ASS Typography", undoManager: undoManager
                )
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(!hasSavedProfile)
        .help("Return to the built-in styles so exports match earlier releases (⌘Z to undo)")
    }

    // MARK: Controls

    private var controls: some View {
        Grid(alignment: .leading, horizontalSpacing: Space.md, verticalSpacing: Space.sm) {
            GridRow {
                rowLabel("Font")
                fontRow
            }
            GridRow {
                rowLabel("Face")
                HStack(spacing: Space.lg) {
                    Toggle("Bold", isOn: Binding(
                        get: { style.bold },
                        set: { value in edit("bold", action: "Change Bold", coalesce: false) { $0.bold = value } }
                    ))
                    .toggleStyle(.checkbox)
                    .accessibilityLabel("\(role.styleName) bold")
                    .help("Write Bold -1 for this style")
                    Toggle("Italic", isOn: Binding(
                        get: { style.italic },
                        set: { value in edit("italic", action: "Change Italic", coalesce: false) { $0.italic = value } }
                    ))
                    .toggleStyle(.checkbox)
                    .accessibilityLabel("\(role.styleName) italic")
                    .help("Write Italic -1 for this style. Italic lines still add \\i1.")
                }
            }
            GridRow {
                rowLabel("Size")
                slider("Size", key: "fontSize", value: style.fontSize, range: ASSStyleDefinition.fontSizeRange, step: 1,
                       unit: "px", help: "Fontsize at 1080p, scaled to the episode's PlayRes on export") { $0.fontSize = $1 }
            }
            GridRow {
                rowLabel("Outline")
                slider("Outline", key: "outline", value: style.outlineWidth, range: ASSStyleDefinition.outlineRange, step: 0.1,
                       unit: "px", help: "Border thickness at 1080p") { $0.outlineWidth = $1 }
            }
            GridRow {
                rowLabel("Shadow")
                slider("Shadow", key: "shadow", value: style.shadowDepth, range: ASSStyleDefinition.shadowRange, step: 0.1,
                       unit: "px", help: "Drop shadow depth at 1080p") { $0.shadowDepth = $1 }
            }
            GridRow {
                rowLabel("Blur")
                slider("Blur", key: "blur", value: style.blur, range: ASSStyleDefinition.blurRange, step: 0.1,
                       unit: "", help: "Default \\blur on this style's lines. 0 writes no tag.") { $0.blur = $1 }
            }
            GridRow {
                rowLabel("Colors")
                HStack(spacing: Space.lg) {
                    colorPicker("Primary", key: "primary", target: .primary, color: style.primaryColor,
                                help: "PrimaryColour: the text fill") { $0.primaryColor = $1 }
                    colorPicker("Outline", key: "outlineColor", target: .outline, color: style.outlineColor,
                                help: "OutlineColour: the border") { $0.outlineColor = $1 }
                    colorPicker("Shadow", key: "shadowColor", target: .shadow, color: style.backColor,
                                help: "BackColour: the drop shadow") { $0.backColor = $1 }
                }
            }
            GridRow {
                rowLabel("Margins")
                HStack(spacing: Space.md) {
                    marginStepper("L", key: "marginL", value: style.marginL,
                                  help: "MarginL at 1080p: space from the left edge") { $0.marginL = $1 }
                    marginStepper("R", key: "marginR", value: style.marginR,
                                  help: "MarginR at 1080p: space from the right edge") { $0.marginR = $1 }
                    marginStepper("V", key: "marginV", value: style.marginV,
                                  help: "MarginV at 1080p: space from the bottom or top edge") { $0.marginV = $1 }
                }
            }
            GridRow {
                rowLabel("Alignment")
                AdaptiveOptionPicker(
                    "Alignment",
                    options: Array(ASSStyleDefinition.alignmentRange),
                    selection: Binding(
                        get: { style.alignment },
                        set: { value in edit("alignment", action: "Change Alignment", coalesce: false) { $0.alignment = value } }
                    ),
                    help: "Numpad position written to the style (\\an1–\\an9)"
                ) { Self.alignmentLabel($0) }
                .labelsHidden()
                .fixedSize()
                .accessibilityLabel("\(role.styleName) alignment")
            }
        }
    }

    private func rowLabel(_ title: String) -> some View {
        Text(title)
            .font(.callout)
            .foregroundStyle(.secondary)
    }

    private var fontRow: some View {
        HStack(spacing: Space.sm) {
            TextField("Font family", text: $fontNameDraft.editing(style.fontName))
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: LayoutMetric.styleSampleThumbWidth)
                .focused($isFontNameFocused)
                .onSubmit { model.savePresetDraft(fontNameKey) }
                .onChange(of: isFontNameFocused) { _, focused in
                    if !focused { model.savePresetDraft(fontNameKey) }
                }
                .accessibilityLabel("\(role.styleName) font family")
                .help("Fontname for this style. Press Return to apply (⌘Z to undo).")
            InstalledFontMenu(families: FontFamilyCatalog.shared.families) { family in
                commitFontName(family, for: role)
            }
            .equatable()
            fontStatusBadge
        }
    }

    @ViewBuilder
    private var fontStatusBadge: some View {
        switch fontStatus {
        case .checking:
            ProgressView()
                .controlSize(.mini)
                .accessibilityLabel("Checking font")
        case .installed:
            StatusBadge(title: "Installed", symbol: "checkmark.circle.fill", tone: .ready)
                .help("\(style.sanitizedFontName) is installed on this Mac")
        case .synthesizedFace(let label):
            StatusBadge(title: "Face Synthesized", symbol: "textformat", tone: .info)
                .help("\(label) isn’t installed, so players synthesize it from another face of the family")
        case .missing(let family):
            let note = draft.starterPreset.map { " \($0.fontFallbackNote)" } ?? ""
            StatusBadge(title: "Not Installed", symbol: "exclamationmark.triangle.fill", tone: .warning)
                .help("\(family) isn’t installed on this Mac. Players substitute a fallback until it’s installed or attached.\(note)")
                .accessibilityLabel("\(family) not installed")
        }
    }

    private func slider(
        _ title: String,
        key: String,
        value: Double,
        range: ClosedRange<Double>,
        step: Double,
        unit: String,
        help: String,
        set: @escaping (inout ASSStyleDefinition, Double) -> Void
    ) -> some View {
        let readout = unit.isEmpty ? ASSNumber.format(value) : "\(ASSNumber.format(value)) \(unit)"
        return HStack(spacing: Space.sm) {
            Slider(
                value: Binding(
                    get: { value },
                    set: { newValue in edit(key, action: "Change \(title)") { set(&$0, newValue) } }
                ),
                in: range,
                step: step
            ) {
                Text(title)
            }
            .labelsHidden()
            .frame(maxWidth: LayoutMetric.styleSampleThumbWidth)
            .accessibilityLabel("\(role.styleName) \(title.lowercased())")
            .accessibilityValue(readout)
            Text(readout)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .help(help)
    }

    private func colorPicker(
        _ title: String,
        key: String,
        target: StyleColorTarget,
        color: ASSColor,
        help: String,
        set: @escaping (inout ASSStyleDefinition, ASSColor) -> Void
    ) -> some View {
        let canPickFromVideo = previewSource != nil && model.assStylePreviewPlayer.isFileLoaded && !model.assStylePreviewPlayer.isLoadingMedia
        return HStack(spacing: Space.xs) {
            ColorPicker(
                title,
                selection: Binding(
                    get: { color.cgColor },
                    set: { newValue in edit(key, action: "Change \(title) Color") { set(&$0, ASSColor(cgColor: newValue)) } }
                ),
                supportsOpacity: true
            )
            .help("\(help) (\(color.assHex))")
            .accessibilityLabel("\(role.styleName) \(title.lowercased()) color")
            .accessibilityValue(color.assHex)

            PickFromVideoFrameButton(
                roleLabel: "\(role.styleName) \(title)",
                isDisabled: !canPickFromVideo,
                disabledReason: previewSource == nil
                    ? "Queue a video with this Show Preset to sample \(title) color from a frame"
                    : "Wait for the preview video frame to finish loading before sampling",
                isActive: activeEyedropperTarget == target
            ) {
                if activeEyedropperTarget == target {
                    activeEyedropperTarget = nil
                    eyedropperError = nil
                } else {
                    activeEyedropperTarget = target
                    eyedropperError = nil
                }
            }
        }
    }

    private func applySampledStyleColor(_ sampled: SampledSubtitleColor) {
        guard let target = activeEyedropperTarget else { return }
        switch target {
        case .primary:
            let sampledColor = ASSColor(
                red: sampled.assColor.red,
                green: sampled.assColor.green,
                blue: sampled.assColor.blue,
                alpha: style.primaryColor.alpha
            )
            edit("primary", action: "Sample Primary Color", coalesce: false) { $0.primaryColor = sampledColor }
        case .outline:
            let sampledColor = ASSColor(
                red: sampled.assColor.red,
                green: sampled.assColor.green,
                blue: sampled.assColor.blue,
                alpha: style.outlineColor.alpha
            )
            edit("outlineColor", action: "Sample Outline Color", coalesce: false) { $0.outlineColor = sampledColor }
        case .shadow:
            let sampledColor = ASSColor(
                red: sampled.assColor.red,
                green: sampled.assColor.green,
                blue: sampled.assColor.blue,
                alpha: style.backColor.alpha
            )
            edit("shadowColor", action: "Sample Shadow Color", coalesce: false) { $0.backColor = sampledColor }
        }
    }

    private func marginStepper(
        _ title: String,
        key: String,
        value: Int,
        help: String,
        set: @escaping (inout ASSStyleDefinition, Int) -> Void
    ) -> some View {
        Stepper(
            value: Binding(
                get: { value },
                set: { newValue in edit(key, action: "Change Margins") { set(&$0, newValue) } }
            ),
            in: ASSStyleDefinition.marginRange,
            step: 4
        ) {
            Text("\(title) \(value)")
                .font(.callout.monospacedDigit())
        }
        .help(help)
        .accessibilityLabel("\(role.styleName) margin \(title)")
        .accessibilityValue("\(value) pixels")
    }

    static func alignmentLabel(_ alignment: Int) -> String {
        let names = ["Bottom Left", "Bottom Center", "Bottom Right", "Middle Left", "Center", "Middle Right",
                     "Top Left", "Top Center", "Top Right"]
        let index = min(max(alignment, 1), 9) - 1
        return "\\an\(alignment) · \(names[index])"
    }

    // MARK: Edits & Coalesced Undo

    /// A blank name keeps the old font.
    private func commitFontName(_ typed: String, for role: ASSStyleRole) {
        fontNameDraft = nil
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        edit("fontName", in: role, action: "Change Font", coalesce: false) { $0.fontName = trimmed }
    }

    /// Applies `change` to the selected role. The first tick of an edit saves with one undo step; ticks
    /// within `coalesceWindow` on the same control update the preview at once and save without new steps.
    private func edit(
        _ key: String,
        in editedRole: ASSStyleRole? = nil,
        action: String,
        coalesce: Bool = true,
        _ change: (inout ASSStyleDefinition) -> Void
    ) {
        let role = editedRole ?? role
        let sessionKey = "\(role.rawValue).\(key)"
        let now = ContinuousClock.now
        let continuing = coalesce && session.map { $0.key == sessionKey && now - $0.lastChange < Self.coalesceWindow } == true
        if !continuing { endSession() }

        var updated = draft
        change(&updated[role])
        updated[role].clamp()
        guard updated != draft else { return }
        draft = updated

        if continuing, var current = session {
            current.lastChange = now
            current.hasUnsavedTicks = true
            session = current
            saveTask?.cancel()
            saveTask = Task {
                try? await Task.sleep(for: Self.saveDelay)
                guard !Task.isCancelled else { return }
                saveUnsavedTicks()
            }
        } else {
            save(updated, actionName: "\(action) (\(role.styleName))", registersUndo: true)
            session = coalesce ? EditSession(key: sessionKey, lastChange: now) : nil
        }
    }

    /// Saves follow-up ticks without a new undo step. Undo, redo or an import meanwhile wins over them.
    private func saveUnsavedTicks() {
        saveTask?.cancel()
        saveTask = nil
        guard var current = session, current.hasUnsavedTicks else { return }
        current.hasUnsavedTicks = false
        session = current
        guard preset.assStyleProfileJSON == savedJSON else {
            resync()
            return
        }
        save(draft, actionName: "", registersUndo: false)
    }

    private func endSession() {
        saveUnsavedTicks()
        session = nil
    }

    private func save(_ profile: ShowPresetASSStyleProfile?, actionName: String, registersUndo: Bool) {
        model.updatePresetASSStyleProfile(
            profile, for: preset.uid, actionName: actionName, registersUndo: registersUndo, undoManager: undoManager
        )
        savedJSON = preset.assStyleProfileJSON
    }

    /// Starters and resets replace all four styles as one undo step.
    private func replaceAll(_ perform: () -> Void) {
        endSession()
        perform()
        resync()
    }

    private func resync() {
        saveTask?.cancel()
        saveTask = nil
        session = nil
        draft = preset.effectiveASSStyleProfile
        savedJSON = preset.assStyleProfileJSON
    }
}

// MARK: - Font Catalog & Status

/// Installed font families, read once off the main actor and cached for the session.
@Observable
final class FontFamilyCatalog {
    static let shared = FontFamilyCatalog()

    private(set) var families: [String] = []
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    func loadIfNeeded() {
        guard families.isEmpty, loadTask == nil else { return }
        loadTask = Task { [weak self] in
            let names = await Self.availableFamilies()
            self?.families = names
        }
    }

    @concurrent
    private nonisolated static func availableFamilies() async -> [String] {
        let names = CTFontManagerCopyAvailableFontFamilyNames() as? [String] ?? []
        return names
            .filter { !$0.hasPrefix(".") }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

private struct ASSFontQuery: Hashable {
    let family: String
    let bold: Bool
    let italic: Bool

    init(_ style: ASSStyleDefinition) {
        family = style.sanitizedFontName
        bold = style.bold
        italic = style.italic
    }
}

/// Inline font warning for the selected style, checked with `ASSFontInspector` off the main actor.
enum ASSFontStatus: Equatable {
    case checking
    case installed
    case synthesizedFace(String)
    case missing(String)

    static func check(_ style: ASSStyleDefinition) async -> ASSFontStatus {
        let script = "[V4+ Styles]\n\(ASSExporter.styleFormatLine)\n\(style.styleLine(name: "Check"))\n"
        guard let result = (try? await ASSFontInspector.inspect(ass: script))?.first else { return .installed }
        if !result.installed { return .missing(result.face.family) }
        if !result.matchingFace { return .synthesizedFace(result.face.label) }
        return .installed
    }
}

/// Isolated so the long family list is not rebuilt on every slider tick.
struct InstalledFontMenu: View, Equatable {
    let families: [String]
    let onPick: (String) -> Void

    static func == (lhs: InstalledFontMenu, rhs: InstalledFontMenu) -> Bool {
        lhs.families == rhs.families
    }

    var body: some View {
        Menu {
            ForEach(families, id: \.self) { family in
                Button(family) { onPick(family) }
            }
        } label: {
            Label("Installed Fonts", systemImage: "textformat.size")
        }
        .fixedSize()
        .disabled(families.isEmpty)
        .help(families.isEmpty ? "Loading installed font families…" : "Choose one of \(families.count) installed font families")
        .accessibilityLabel("Installed font families")
    }
}

// MARK: - Preview

/// Live preview card: the sample script over an episode frame in PsychoFrame, or a Core Text
/// rendering on the video scrim when no episode video is available.
private struct ASSStylePreviewCard: View {
    let profile: ShowPresetASSStyleProfile
    let role: ASSStyleRole
    let source: ASSStylePreviewSource?
    let player: PsychoFramePlayerController
    let isEyedropperActive: Bool
    let eyedropperPrompt: String?
    @Binding var sampleRadius: SubtitleColorSampleRadius
    let lastSample: SampledSubtitleColor?
    let eyedropperError: String?
    let onColorSampled: (SampledSubtitleColor) -> Void
    let onEyedropperError: (String) -> Void
    let onDismissEyedropper: () -> Void

    @State private var frameStep = 0
    @State private var videoContentRect: CGRect = .zero

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        VStack(alignment: .leading, spacing: Space.sm) {
            ZStack {
                Surface.videoCanvas
                if let source {
                    ASSStyleVideoPreview(
                        player: player,
                        source: source,
                        script: profile.renderSamplePreviewASS(
                            playResX: source.videoWidth,
                            playResY: source.videoHeight,
                            includeTypesetSample: role == .typeset
                        ),
                        frameMs: source.frameMs(step: frameStep),
                        onVideoRectChange: { rect in
                            videoContentRect = rect
                        }
                    )
                    if isEyedropperActive {
                        VideoFrameEyedropperOverlay(
                            controller: player,
                            videoContentRect: videoContentRect,
                            sampleRadius: sampleRadius,
                            samplingSpace: .renderedOutput,
                            averagingMode: .linearLight,
                            lastSample: lastSample,
                            onSampled: onColorSampled,
                            onError: onEyedropperError
                        )
                    }
                } else {
                    ASSTypographyFallbackPreview(profile: profile, includeTypesetSample: role == .typeset)
                }
            }
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .clipShape(shape)
            .overlay(shape.strokeBorder(isEyedropperActive ? Palette.accent : Surface.hairline, lineWidth: isEyedropperActive ? 2 : 1))
            .frame(maxWidth: .infinity, maxHeight: LayoutMetric.videoCanvasMaxHeight, alignment: .leading)

            if isEyedropperActive {
                HDRColorSwatchReadout(
                    sample: lastSample,
                    sampleRadius: $sampleRadius,
                    errorMessage: eyedropperError,
                    promptText: eyedropperPrompt ?? "Click any pixel in the preview frame to sample its color.",
                    onDismiss: onDismissEyedropper
                )
            }

            footer
        }
    }

    @ViewBuilder
    private var footer: some View {
        if let source {
            HStack(spacing: Space.sm) {
                Label("Live PsychoFrame preview · \(source.jobTitle)", systemImage: "play.rectangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: Space.sm)
                if let note = player.statusNote, !note.isEmpty {
                    StatusBadge(title: "Preview Issue", symbol: "exclamationmark.triangle.fill", tone: .warning)
                        .help(note)
                }
                Button("Another Frame", systemImage: "photo.on.rectangle.angled") { frameStep += 1 }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(player.isLoadingMedia || !player.isFileLoaded)
                    .help("Preview the styles over a different paused frame of \(source.jobTitle)")
                PlayerHDROutputControl(controller: player)
            }
        } else {
            Label("Core Text preview. Queue a video with this Show Preset to preview over an episode frame.",
                  systemImage: "textformat")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Paused episode frame with the sample script in the primary live slot.
private struct ASSStyleVideoPreview: View {
    let player: PsychoFramePlayerController
    let source: ASSStylePreviewSource
    let script: String
    let frameMs: Int
    let onVideoRectChange: (CGRect) -> Void

    var body: some View {
        PsychoFrameViewport(controller: player.engine, onVideoRectChange: onVideoRectChange)
            .overlay {
                if player.isLoadingMedia {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Loading preview frame")
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("ASS typography preview over \(source.jobTitle)")
            .task(id: source.url) {
                await ASSStylePreviewSession.run(player: player, source: source, script: script, frameMs: frameMs)
            }
            .task(id: script) {
                // Debounce live reloads while a control is dragged.
                try? await Task.sleep(for: .milliseconds(160))
                guard !Task.isCancelled else { return }
                player.setLiveASSScript(script)
            }
            .onChange(of: frameMs) { _, newValue in
                player.seek(toMs: newValue)
            }
    }
}

/// One preview owner at a time, so a replacement view's open is never torn down by the previous view.
private enum ASSStylePreviewSession {
    private static var owner: UUID?

    /// Opens the paused frame, then holds the media until the view's task is cancelled and tears it down.
    /// `AppModel.teardownAllPlaybackControllers()` covers window close and quit.
    static func run(player: PsychoFramePlayerController, source: ASSStylePreviewSource, script: String, frameMs: Int) async {
        let token = UUID()
        owner = token
        player.setLiveASSScript(script)
        if player.loadedVideoURL != source.url || !player.isFileLoaded {
            player.openVideo(url: source.url, initialSeekMs: frameMs)
        } else {
            player.seek(toMs: frameMs)
        }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3_600))
        }
        guard owner == token else { return }
        owner = nil
        await player.teardown()
    }
}

/// Core Text rendering of the sample lines on the video scrim, approximating libass outline, shadow,
/// blur, margins, alignment and bottom/top collision stacking.
private struct ASSTypographyFallbackPreview: View {
    let profile: ShowPresetASSStyleProfile
    let includeTypesetSample: Bool

    var body: some View {
        let events = ShowPresetASSStyleProfile.sampleEvents(includeTypesetSample: includeTypesetSample)
        Canvas { context, size in
            context.withCGContext { cg in
                ASSTypographyRenderer.draw(profile, events: events, in: cg, size: size)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("ASS typography preview")
        .accessibilityValue(events.map { "\($0.role.styleName): \($0.text)" }.joined(separator: ". "))
    }
}

private enum ASSTypographyRenderer {
    static func draw(_ profile: ShowPresetASSStyleProfile, events: [ASSSampleEvent], in cg: CGContext, size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let scale = size.height / CGFloat(ShowPresetASSStyleProfile.referencePlayResY)
        var placed: [CGRect] = []
        for event in events {
            let style = profile[event.role]
            let font = makeFont(style, italic: style.italic || event.italic, size: CGFloat(style.fontSize) * scale)
            let attributes: [CFString: Any] = [
                kCTFontAttributeName: font,
                kCTForegroundColorFromContextAttributeName: true,
            ]
            guard let text = CFAttributedStringCreate(nil, event.text as CFString, attributes as CFDictionary) else { continue }
            let line = CTLineCreateWithAttributedString(text)
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
            let height = ascent + descent

            let alignment = event.isCentered ? 5 : (event.alignmentOverride ?? style.alignment)
            let column = (alignment - 1) % 3
            let row = (alignment - 1) / 3
            let marginL = CGFloat(style.marginL) * scale
            let marginR = CGFloat(style.marginR) * scale
            let marginV = CGFloat(style.marginV) * scale
            let x: CGFloat = switch column {
            case 0: marginL
            case 2: size.width - marginR - width
            default: marginL + (size.width - marginL - marginR - width) / 2
            }
            let y: CGFloat = switch row {
            case 0: size.height - marginV - height
            case 2: marginV
            default: (size.height - height) / 2
            }
            var rect = CGRect(x: x, y: y, width: width, height: height)
            if !event.isCentered, row != 1 {
                // Like libass: bottom lines stack upward and top lines downward past earlier lines.
                while let hit = placed.first(where: { $0.intersects(rect) }) {
                    rect.origin.y = row == 0 ? hit.minY - height : hit.maxY
                }
                placed.append(rect)
            }
            drawLine(line, style: style, scale: scale, baseline: CGPoint(x: rect.minX, y: rect.minY + ascent), in: cg)
        }
    }

    /// Shadow (BackColour, offset down-right), then the border (OutlineColour, twice the outline width as a
    /// round-joined stroke), then the fill. Each pass is one transparency layer so overlaps don't darken.
    private static func drawLine(_ line: CTLine, style: ASSStyleDefinition, scale: CGFloat, baseline: CGPoint, in cg: CGContext) {
        let outline = CGFloat(style.outlineWidth) * scale
        let shadow = CGFloat(style.shadowDepth) * scale
        let blur = CGFloat(style.blur) * scale

        func pass(_ color: ASSColor, offset: CGFloat, mode: CGTextDrawingMode, soften: Bool) {
            guard color.alpha < 0xFF else { return }
            let ink = ASSColor(red: color.red, green: color.green, blue: color.blue).cgColor
            cg.saveGState()
            cg.setAlpha(CGFloat(color.opacity))
            cg.beginTransparencyLayer(auxiliaryInfo: nil)
            cg.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            cg.setFillColor(ink)
            cg.setStrokeColor(ink)
            cg.setLineWidth(outline * 2)
            cg.setLineJoin(.round)
            cg.setTextDrawingMode(mode)
            if soften, blur > 0 {
                cg.setShadow(offset: .zero, blur: blur * 2, color: ink)
            }
            cg.textPosition = CGPoint(x: baseline.x + offset, y: baseline.y + offset)
            CTLineDraw(line, cg)
            cg.endTransparencyLayer()
            cg.restoreGState()
        }

        if shadow > 0 {
            pass(style.backColor, offset: shadow, mode: outline > 0 ? .fillStroke : .fill, soften: true)
        }
        if outline > 0 {
            pass(style.outlineColor, offset: 0, mode: .stroke, soften: true)
        }
        pass(style.primaryColor, offset: 0, mode: .fill, soften: outline == 0)
    }

    /// ASS `Fontsize` is the line height (ascent + descent), not the em size. A missing italic face gets
    /// the oblique slant renderers synthesize.
    private static func makeFont(_ style: ASSStyleDefinition, italic: Bool, size: CGFloat) -> CTFont {
        let family = String(style.sanitizedFontName.drop { $0 == "@" })
        let size = max(1, size)
        let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: family] as CFDictionary)
        var font = CTFontCreateWithFontDescriptor(descriptor, size, nil)
        var needsOblique = italic
        var wanted: [CTFontSymbolicTraits] = []
        if style.bold { wanted.append(.traitBold) }
        if italic { wanted.append(.traitItalic) }
        for trait in wanted {
            guard let styled = CTFontCreateCopyWithSymbolicTraits(font, size, nil, trait, trait) else { continue }
            font = styled
            if trait == .traitItalic { needsOblique = false }
        }
        let lineHeight = CTFontGetAscent(font) + CTFontGetDescent(font)
        var matrix = needsOblique ? CGAffineTransform(a: 1, b: 0, c: 0.21, d: 1, tx: 0, ty: 0) : .identity
        return CTFontCreateCopyWithAttributes(font, lineHeight > 0 ? size * size / lineHeight : size, &matrix, nil)
    }
}
