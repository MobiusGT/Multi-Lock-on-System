import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19d The menus of the timing and karaoke tools

/// The waveform and the spectrogram above the rows, the table and the gallery. In **Classic** they have a pane of their own.
struct LineSoundPanels: View {
    @Environment(AppModel.self) private var model
    let cue: SubtitleCue
    let neighbors: [WaveformNeighborSpan]
    let showsWaveform: Bool

    var body: some View {
        let showsSpectrogram = model.subReviewTools.showsSpectrogram
        if showsWaveform || showsSpectrogram {
            CueWaveformPanel(
                cue: cue, neighbors: neighbors, showsFrames: true, sceneCutMs: model.sceneCuts(of: cue.jobUID),
                spectrogramHeight: showsSpectrogram ? LayoutMetric.spectrogramHeight : nil, showsWaveform: showsWaveform
            )
            .padding(.horizontal, Space.margin)
            .padding(.vertical, Space.sm)
        }
    }
}

/// The tools of the line in view, beside its tags. A sung line also has **Auto-Time Syllables** and **Retry Timing**.
struct LineToolButtons: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let cue: SubtitleCue

    var body: some View {
        if cue.song.isKaraoke || !cue.karaokeRaw.isEmpty {
            let isLocked = cue.cueLocks.isTimingLocked
            let isBusy = model.subReviewTools.activity != nil
            // Then the line shows and exports without karaoke, until its syllables are timed again.
            let isOutdated = cue.karaoke.map { !$0.fits(cue.editedText) } ?? false
            Button { model.autoTimeSyllables(of: [cue.uid], undoManager: undoManager) } label: {
                Label("Auto-Time Syllables", systemImage: isOutdated ? "metronome.fill" : "metronome")
                    .foregroundStyle(isOutdated ? AnyShapeStyle(Surface.warning) : AnyShapeStyle(.primary))
            }
            .labelStyle(.iconOnly)
            .disabled(isLocked || isBusy)
            .help(isLocked ? "Unlock the timing to time the syllables"
                : isOutdated ? "The text changed after its syllables were timed. Click to time them again (undo with ⌘Z)"
                : "Auto-Time Syllables: find when each one is sung, with a model on this Mac (undo with ⌘Z)")

            Menu("Retry Timing", systemImage: "arrow.clockwise") {
                KaraokeRetryTimingMenuItems(
                    availability: model.karaokeRetryAvailability(for: [cue.editedText], episode: cue.jobUID),
                    retryLabel: "Retry Line",
                    isDisabled: isLocked || isBusy
                ) { override in
                    model.retrySyllables(of: [cue.uid], override: override, undoManager: undoManager)
                }
            }
            .labelStyle(.iconOnly)
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(isLocked || isBusy)
            .help(isLocked
                ? "Unlock the timing to retry syllable alignment"
                : "Retry Timing: re-align this cue with the active aligner, alternate aligner, isolated vocals, or raw mix")
        }
        LineToolsMenu(lines: [cue.uid], cue: cue)
    }
}

/// **Timing Tools** as one small button.
struct LineToolsMenu: View {
    let lines: Set<UUID>
    /// The only line, for the marks beside its style and tag.
    var cue: SubtitleCue? = nil

    var body: some View {
        Menu("Timing Tools", systemImage: "timer") { LineToolItems(lines: lines, cue: cue) }
            .labelStyle(.iconOnly)
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Timing Tools: snap to scene cuts, split, shift and time the syllables of a song")
    }
}

struct LineToolItems: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let lines: Set<UUID>
    let cue: SubtitleCue?

    var body: some View {
        let tools = model.subReviewTools, hasCuts = tools.episode.map { !model.sceneCuts(of: $0).isEmpty } ?? false
        Section("Timing") {
            Button("Snap to Scene Cuts", systemImage: "scissors") { model.snapToSceneCuts(lines, undoManager: undoManager) }
                .disabled(!hasCuts)
                .help(hasCuts ? "Move the start and end to a scene cut close by, with the usual lead-in and lead-out" : "Find the scene cuts of the video first")
            if !hasCuts {
                Button("Find Scene Cuts", systemImage: "film") { if let episode = tools.episode { model.findSceneCuts(of: episode) } }
                    .disabled(tools.episode == nil || tools.activity != nil)
                    .help("Read the whole video once with FFmpeg. The cuts are kept for the next time")
            }
            Button("Split Cue at Playhead", systemImage: "square.split.2x1") { model.splitCueAtPlayhead(undoManager: undoManager) }
                .disabled(lines.count != 1 || !model.isGalleryVideoReady)
                .help("Start a new cue at the frame that the video shows")
            Button("Shift Times…", systemImage: "arrow.left.and.right") {
                if let episode = tools.episode { tools.shift = .init(lines: lines, jobUID: episode) }
            }
            .help("Move by milliseconds or frames")
        }
        Section("Karaoke") {
            Button("Auto-Time Syllables", systemImage: "metronome") { model.autoTimeSyllables(of: lines, undoManager: undoManager) }
                .disabled(tools.activity != nil)
                .help("Find when each syllable is sung, with a model on this Mac")
            Menu("Retry Timing", systemImage: "arrow.clockwise") {
                let texts = cue.map { [$0.editedText] } ?? lines.compactMap { model.fetchCue(uid: $0)?.editedText }
                let allLocked = cue.map(\.cueLocks.isTimingLocked) ?? lines.allSatisfy { model.fetchCue(uid: $0)?.cueLocks.isTimingLocked == true }
                KaraokeRetryTimingMenuItems(
                    availability: model.karaokeRetryAvailability(for: texts, episode: cue?.jobUID ?? tools.episode),
                    retryLabel: lines.count > 1 ? "Retry Selected Lines" : "Retry Line",
                    isDisabled: allLocked || tools.activity != nil
                ) { override in
                    model.retrySyllables(of: lines, override: override, undoManager: undoManager)
                }
            }
            .disabled(tools.activity != nil)
            Button("Space Syllables Evenly", systemImage: "equal") { model.spaceSyllablesEvenly(in: lines, undoManager: undoManager) }
                .help("Give every syllable the same time")
            styleMenu
            tagMenu
            animationMenu
            Menu("Karaoke Lines", systemImage: "text.line.first.and.arrowtriangle.forward") {
                KaraokeLineItems(model: model, lines: { lines }, cue: cue, undoManager: { undoManager })
            }
            Button("Remove Karaoke Timing", systemImage: "xmark") { model.removeKaraokeTiming(from: lines, undoManager: undoManager) }
                .disabled(cue?.karaokeRaw.isEmpty == true)
                .help("Show the line without karaoke again. Its text stays")
        }
    }

    private var animationMenu: some View { KaraokeAnimationMenu(lines: lines, cue: cue) }

    private var styleMenu: some View {
        let tools = model.subReviewTools, current = cue?.karaoke?.style ?? tools.style
        return Menu("Karaoke Style", systemImage: "paintpalette") {
            ForEach(tools.styles) { style in
                Toggle(style.name, isOn: Binding(get: { style.replacing(current) == current }, set: { _ in model.setKaraokeStyle(style, of: lines, undoManager: undoManager) }))
            }
            Divider()
            Button("Edit Style…") {
                if let episode = tools.episode { tools.styling = .init(lines: lines, jobUID: episode) }
            }
        }
    }

    private var tagMenu: some View {
        let current = cue?.karaoke?.tagStyle ?? model.subReviewTools.tagStyle
        return Menu("Karaoke Tag", systemImage: "character.cursor.ibeam") {
            ForEach(KaraokeTagStyle.allCases, id: \.self) { tag in
                Toggle(tag.title, isOn: Binding(get: { tag == current }, set: { _ in model.setKaraokeTag(tag, of: lines, undoManager: undoManager) }))
            }
        }
    }
}

/// 19d-2: how the syllables of the lines move, in one click.
private struct KaraokeAnimationMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let lines: Set<UUID>
    let cue: SubtitleCue?

    var body: some View {
        let tools = model.subReviewTools, karaoke = cue?.karaoke
        let current = tools.animations.choice(fill: karaoke?.tagStyle ?? tools.tagStyle, style: karaoke?.style ?? tools.style)
        Menu("Karaoke Animation", systemImage: "circle.dotted.and.circle") {
            Toggle("None", isOn: Binding(get: { current.animation.isEmpty }, set: { _ in
                model.setKaraokeAnimation(.none, fill: nil, of: lines, undoManager: undoManager)
            }))
            items(tools.animations.saved.filter { !$0.isOnlyForSongs }, current)
            Divider()
            // 19i
            let pins = tools.animations.pins, favorites = tools.animations.presets(named: pins.favorites), recent = tools.animations.presets(named: pins.recent)
            if !favorites.isEmpty { Menu("Favorites") { items(favorites, current) } }
            if !recent.isEmpty { Menu("Recently Used") { items(recent, current) } }
            // 19g: 36 in one list are too many to look through.
            ForEach(KaraokePresetCategory.allCases, id: \.self) { category in
                Menu(category.title) { items(tools.animations.open(category.presets), current) }
            }
            Menu("More Combinations") { items(tools.animations.open(KaraokeAnimationPreset.combos), current) }
            Menu("Single Effects") { items(tools.animations.singles, current) }
            Divider()
            Button("Edit Animation…") { model.editKaraokeAnimation(of: lines) }
        }
    }

    private func items(_ presets: [KaraokeAnimationPreset], _ current: KaraokeAnimationChoice) -> some View {
        ForEach(presets) { preset in
            Toggle(preset.name, isOn: Binding(get: { current.matches(preset) }, set: { _ in
                model.setKaraokeAnimation(preset.animation, fill: preset.fill, palette: preset.palette, look: preset.extras?.style, of: lines, undoManager: undoManager)
            }))
        }
    }
}

/// **Cue ▸ Timing Tools**, for the selected lines or the line in view.
struct TimingToolCommands: View {
    let model: AppModel
    let isEnabled: Bool
    @ObservedObject private var state = SubReviewMenuState.shared

    var body: some View {
        Menu("Timing Tools") {
            Button("Snap to Scene Cuts") { model.snapToSceneCuts(model.subReviewTargets, undoManager: undoManager) }
                .disabled(!state.hasSceneCuts)
            Button(state.activity == .findingSceneCuts ? "Stop Finding Scene Cuts" : "Find Scene Cuts") {
                if model.subReviewTools.activity == .findingSceneCuts {
                    model.subReviewTools.stop()
                } else if let episode = model.subReviewTools.episode {
                    model.findSceneCuts(of: episode)
                }
            }
            .disabled(state.activity != nil && state.activity != .findingSceneCuts)
            Button("Split Cue at Playhead") { model.splitCueAtPlayhead(undoManager: undoManager) }
            Button("Shift Times…") {
                if let episode = model.subReviewTools.episode {
                    model.subReviewTools.shift = .init(lines: model.subReviewTargets, jobUID: episode)
                }
            }
            Divider()
            Button("Auto-Time Syllables") { model.autoTimeSyllables(of: model.subReviewTargets, undoManager: undoManager) }
                .disabled(state.activity != nil)
            Button("Space Syllables Evenly") { model.spaceSyllablesEvenly(in: model.subReviewTargets, undoManager: undoManager) }
            Button("Karaoke Animation…") { model.editKaraokeAnimation(of: model.subReviewTargets) }
            Menu("Karaoke Lines") { KaraokeLineItems(model: model, lines: { model.subReviewTargets }, undoManager: { undoManager }) }
            Button("Remove Karaoke Timing") { model.removeKaraokeTiming(from: model.subReviewTargets, undoManager: undoManager) }
        }
        .disabled(!isEnabled)
    }

    private var undoManager: UndoManager? { NSApp.keyWindow?.undoManager }
}

// MARK: - What is going on

/// Local recovery information. Running tools are shown in the window activity bar.
struct SubReviewToolBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let tools = model.subReviewTools
        Group {
            if let failure = tools.failure {
                InlineBanner(
                    symbol: "exclamationmark.triangle.fill", title: failure.title, detail: failure.detail, tone: .error,
                    actionTitle: "Dismiss", actionHelp: "Hide this message"
                ) { tools.failure = nil }
            }
        }
        .gridProbe("sub-review-tool", area: "page")
        .padding(.horizontal, Space.margin)
        .padding(.vertical, Space.sm)
        .overlay(alignment: .bottom) { Divider() }
    }
}

/// Knows the scene cuts of the episode in view, and shows the sheets of the tools.
struct SubReviewToolSheets: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let jobUID: UUID?
    let showNote: @MainActor (String) -> Void

    func body(content: Content) -> some View {
        @Bindable var tools = model.subReviewTools
        content
            .task(id: jobUID) {
                tools.episode = jobUID
                if let jobUID {
                    await model.loadSceneCuts(of: jobUID)
                    await model.refreshEpisodeDryStemAvailability(for: jobUID)
                }
            }
            .onChange(of: tools.note) { if let note = tools.note { showNote(note.text) } }
            // The steps belong to the page, so ⌘Z works after the sheet is closed.
            .sheet(item: $tools.shift) { ShiftTimesSheet(request: $0, undoManager: undoManager).sheetCanvas() }
            .sheet(item: $tools.styling) { KaraokeStyleSheet(request: $0, undoManager: undoManager).sheetCanvas() }
            .sheet(item: $tools.resync) { request in
                let cues = request.lines.compactMap { model.fetchCue(uid: $0) }, open = cues.filter { !$0.cueLocks.isTimingLocked }
                KaraokeResyncSheet(
                    what: open.count == 1 ? "1 line" : "\(open.count) lines", firstMs: open.map(\.startMs).min() ?? 0, lastMs: open.map(\.endMs).max() ?? 0,
                    lockedCount: cues.count - open.count
                ) { model.resyncKaraoke(of: request.lines, by: $0, undoManager: undoManager) }
                .sheetCanvas()
            }
    }
}

// MARK: - Shift Times

struct ShiftTimesSheet: View {
    private enum Unit: String, CaseIterable {
        case milliseconds = "Milliseconds", frames = "Frames"
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let request: SubReviewTools.LinesRequest
    let undoManager: UndoManager?
    @State private var unit = Unit.milliseconds
    @State private var milliseconds = 0
    @State private var frames = 0
    @FocusState private var isAmountFocused: Bool

    private var shift: CueShift { unit == .milliseconds ? .milliseconds(milliseconds) : .frames(frames) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Shift Times")
                .font(.headline)
            Picker("Unit", selection: $unit) {
                ForEach(Unit.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .help("Frames are those of the video, also when their lengths differ")
            HStack(spacing: Space.sm) {
                let amount = unit == .milliseconds ? $milliseconds : $frames
                TextField("Amount", value: amount, format: .number.grouping(.never).sign(strategy: .always(includingZero: false)))
                    .textFieldStyle(.roundedBorder)
                    .monospacedDigit()
                    .focused($isAmountFocused)
                    .help("Later with +, earlier with −")
                Stepper("Amount", value: amount, step: unit == .milliseconds ? 10 : 1)
                    .labelsHidden()
                Text(unit == .milliseconds ? "ms" : "frames")
                    .foregroundStyle(.secondary)
            }
            outcome
            HStack(spacing: Space.sm) {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Shift") {
                    dismiss()
                    model.shiftCues(request.lines, by: shift, undoManager: undoManager)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(plan.changes.isEmpty)
                .help("Move the lines in one step (undo with ⌘Z)")
            }
        }
        .padding(Space.xl)
        .frame(width: LayoutMetric.sheetCompact)
        .onAppear { isAmountFocused = true }
    }

    private var lines: [CueTimingSpan] {
        request.lines.compactMap { model.fetchCue(uid: $0) }
            .map { CueTimingSpan(id: $0.uid, startMs: $0.startMs, endMs: $0.endMs, locks: $0.cueLocks) }
            .sorted { $0.startMs < $1.startMs }
    }

    private var plan: CueTimingPlan { shift.plan(lines, selected: request.lines, timeline: model.episodeFrames(of: request.jobUID).timeline) }

    private var outcome: some View {
        let lines = lines, plan = plan, first = lines.first { !$0.isLocked }
        return VStack(alignment: .leading, spacing: Space.xs) {
            if let first {
                LabeledContent(lines.count == 1 ? "Start" : "First start") {
                    Text(verbatim: "\(SubtitleCue.formatMs(first.startMs)) → \(SubtitleCue.formatMs(plan.changes[first.id]?.lowerBound ?? first.startMs))")
                        .monospacedDigit()
                }
            }
            if plan.skippedLocked > 0 {
                Label(CueToolResult(skippedLocked: plan.skippedLocked).message("", nothing: ""), systemImage: "lock.fill")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
    }
}

// MARK: - Karaoke Style

struct KaraokeStyleSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let request: SubReviewTools.LinesRequest
    let undoManager: UndoManager?
    @State private var style = KaraokeStyle()

    private var isSaved: Bool { model.subReviewTools.savedStyles.contains { $0.name == style.name } }
    private var hasName: Bool { !style.name.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Karaoke Style")
                .font(.headline)
            preview
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Space.md, verticalSpacing: Space.sm) {
                GridRow {
                    Text("Name").gridColumnAlignment(.trailing)
                    TextField("Name", text: $style.name)
                        .textFieldStyle(.roundedBorder)
                        .help("Save Style keeps the style under this name")
                }
                GridRow {
                    Text("Font")
                    HStack(spacing: Space.md) {
                        AdaptiveOptionPicker(
                            "Font", options: KaraokeFontCatalog.options(KaraokeFontCatalog.latin + KaraokeFontCatalog.japanese, current: style.fontName),
                            selection: $style.fontName, help: "Font of the sung line"
                        ) { $0 }
                        .labelsHidden()
                        stepper("Size", $style.fontSize, 20...120, step: 2, help: "Size at 1080p. Other video sizes scale it")
                    }
                }
                GridRow {
                    Text("Look")
                    HStack(spacing: Space.md) {
                        Toggle("Bold", isOn: $style.isBold)
                        Toggle("Italic", isOn: $style.isItalic)
                        stepper("Outline", $style.outlineWidth, 0...8, step: 0.5, help: "Width of the outline")
                        stepper("Shadow", $style.shadowDepth, 0...8, step: 0.5, help: "Distance of the shadow")
                    }
                }
                GridRow {
                    Text("Colors")
                    HStack(spacing: Space.md) {
                        color("Sung", $style.primaryHex, help: "What was sung already")
                        color("Next", $style.secondaryHex, help: "What comes next")
                        color("Outline", $style.outlineHex, help: "Around the letters")
                    }
                }
                GridRow {
                    Text("Glow")
                    HStack(spacing: Space.md) {
                        Toggle("Glow", isOn: Binding(get: { style.hasGlow }, set: setGlow))
                            .labelsHidden()
                            .help("Put a blurred copy of the line below it")
                        if style.hasGlow {
                            color("Color", $style.glowHex, help: "Color of the glow")
                            stepper("Size", $style.glowSize, 1...20, step: 1, help: "How far the glow reaches")
                        }
                    }
                    .frame(minHeight: Space.xxl)
                }
            }
            .toggleStyle(.checkbox)
            footer
        }
        .padding(Space.xl)
        .frame(width: LayoutMetric.sheetRegular)
        .onAppear {
            let shown = request.lines.lazy.compactMap { model.fetchCue(uid: $0)?.karaoke?.style }.first ?? model.subReviewTools.style
            // 19d-2: this is only about the look. How each line moves stays as it is.
            style = shown.animated(.none)
        }
    }

    private var footer: some View {
        HStack(spacing: Space.sm) {
            Button("Save Style") { model.subReviewTools.save(style) }
                .disabled(!hasName || model.subReviewTools.savedStyles.contains(style))
                .help(isSaved ? "Replace the saved style with this name" : "Keep this style for other lines and episodes")
            if isSaved {
                Button("Delete Style", role: .destructive) { model.subReviewTools.delete(styleNamed: style.name) }
                    .help("Take this style out of the list. Lines that use it keep their look")
            }
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Apply") {
                dismiss()
                model.setKaraokeStyle(style, of: request.lines, undoManager: undoManager)
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(!hasName)
            .help("Use it for these lines, and for the next ones that are timed (undo with ⌘Z)")
        }
    }

    /// About how it looks. The video shows it exactly, after **Apply**.
    private var preview: some View {
        let font = Font.custom(style.fontName, size: style.fontSize / 2).weight(style.isBold ? .bold : .regular)
        return HStack(spacing: 0) {
            Text("Kimi no ").foregroundStyle(Self.color(style.primaryHex))
            Text("koe ga").foregroundStyle(Self.color(style.secondaryHex))
        }
        .font(style.isItalic ? font.italic() : font)
        .shadow(color: Self.color(style.outlineHex), radius: style.outlineWidth / 4)
        .shadow(color: style.hasGlow ? Self.color(style.glowHex) : .clear, radius: style.glowSize / 2)
        .lineLimit(1)
        .frame(maxWidth: .infinity)
        .frame(height: LayoutMetric.spectrogramHeight)
        .background(Surface.videoCanvas, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of the karaoke style")
    }

    private func setGlow(_ isOn: Bool) {
        if !isOn { return style.glowHex = "" }
        style.glowHex = style.primaryHex
        style.glowSize = max(6, style.glowSize)
    }

    private func stepper(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, step: Double, help: String) -> some View {
        Stepper(value: value, in: range, step: step) {
            Text("\(title) \(value.wrappedValue.formatted(.number.precision(.fractionLength(0...1))))").monospacedDigit()
        }
        .fixedSize()
        .help(help)
    }

    private func color(_ title: String, _ hex: Binding<String>, help: String) -> some View {
        ColorPicker(title, selection: Binding(
            get: { Self.assColor(hex.wrappedValue).cgColor },
            set: { hex.wrappedValue = CharacterDialogueStyleOverride.hexString(from: ASSColor(cgColor: $0)) }
        ), supportsOpacity: false)
        .fixedSize()
        .help(help)
    }

    private static func assColor(_ hex: String) -> ASSColor { CharacterDialogueStyleOverride.parseColor(hex) ?? .solidWhite }
    private static func color(_ hex: String) -> Color { Color(cgColor: assColor(hex).cgColor) }
}

/// The same styles for every line of the Karaoke page.
struct KaraokeStylePresetPicker: View {
    @Environment(AppModel.self) private var model
    @Binding var config: KaraokeRenderConfig

    var body: some View {
        let styles = model.subReviewTools.styles, current = styles.first { config.matches($0) }?.name
        AdaptiveOptionPicker(
            "Style", options: (current == nil ? [nil] : []) + styles.map { Optional($0.name) },
            selection: Binding(get: { current }, set: { name in
                if let style = styles.first(where: { $0.name == name }) { config.apply(style) }
            }),
            help: "Colors, outline and glow of the karaoke. Styles that you saved in Sub Review are here too"
        ) { $0 ?? "Custom" }
        .fixedSize()
        .gridProbe("karaoke-style", area: "", edge: "=karaoke-style")
    }
}
