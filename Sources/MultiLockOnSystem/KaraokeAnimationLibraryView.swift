import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19d-2 The combinations

/// Every combination in one click.
struct KaraokeAnimationPresets: View {
    @Environment(AppModel.self) private var model
    @Binding var choice: KaraokeAnimationChoice
    /// Of the combination that was clicked last, for `KaraokeAnimationNameRow`.
    @Binding var name: String
    /// 19d-3b: false while a template is chosen, so no combination looks like the chosen one.
    var isChosen = true
    /// After each change, with what was there before.
    let settle: @MainActor (KaraokeAnimationChoice) -> Void

    var body: some View {
        let shelf = model.subReviewTools.animations, current = isChosen ? shelf.preset(for: choice, named: name)?.name : nil
        VStack(alignment: .leading, spacing: Space.sm) {
            row("Combinations", [KaraokeAnimationPreset(name: "None", animation: .none)] + shelf.combinations, current)
            row("Single Effects", shelf.singles, current)
        }
        .onAppear { if name.isEmpty { name = current ?? "" } }
    }

    private func row(_ title: String, _ presets: [KaraokeAnimationPreset], _ current: String?) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            WrappingRow(spacing: Space.xs) {
                ForEach(presets) { preset in
                    let isNone = preset.animation.isEmpty
                    Toggle(preset.name, isOn: Binding(
                        get: { isNone ? isChosen && choice.animation.isEmpty : preset.name == current }, set: { _ in use(preset) }
                    ))
                    .toggleStyle(.button)
                    .help(isNone ? "No movement. The syllables only fill with color" : preset.summary)
                }
            }
            .controlSize(.small)
        }
    }

    private func use(_ preset: KaraokeAnimationPreset) {
        let before = choice
        name = preset.animation.isEmpty ? "" : preset.name
        choice.use(preset)
        settle(before)
    }
}

/// Keeps the effects under a name, and copies or deletes a saved combination.
struct KaraokeAnimationNameRow: View {
    @Environment(AppModel.self) private var model
    let choice: KaraokeAnimationChoice
    @Binding var name: String

    var body: some View {
        let shelf = model.subReviewTools.animations, isSaved = shelf.isSaved(name)
        HStack(spacing: Space.sm) {
            TextField("Name", text: $name, prompt: Text("Name of your combination"))
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: LayoutMetric.inspectorMin)
                .help("Save keeps the effects under this name, for every episode")
            Button("Save") { shelf.save(choice, named: name) }
                .disabled(choice.animation.isEmpty || !shelf.canSave(choice, named: name))
                .help(isSaved ? "Replace the saved combination with this name" : "Keep these effects under this name")
            Button("Duplicate") { name = shelf.duplicate(choice, named: name) }
                .disabled(choice.animation.isEmpty)
                .help("Save a copy under a name of its own")
            Button("Delete", role: .destructive) { shelf.delete(named: name) }
                .disabled(!isSaved)
                .help("Take the saved combination out of the list. Lines that use it keep their effects")
        }
    }
}

extension KaraokeAnimationPreset {
    /// `Entrance: Soft Fade · Beat: Glow Surge, Scale Pulse`.
    var summary: String {
        [
            ("Entrance", KaraokeLineEffect.allCases.filter { animation.entrances[$0] != nil }.map(\.title)),
            ("Exit", KaraokeLineEffect.allCases.filter { animation.exits[$0] != nil }.map(\.title)),
            ("Beat", KaraokeBeatEffect.allCases.filter { animation.beats[$0] != nil }.map(\.title)),
        ].filter { !$0.1.isEmpty }.map { "\($0.0): \($0.1.joined(separator: ", "))" }.joined(separator: " · ")
    }
}

// MARK: - The effects

/// Every effect to switch on and mix, with its strength and speed.
struct KaraokeAnimationEffects: View {
    enum Part: String, CaseIterable { case entrance = "Entrance", exit = "Exit", beat = "Beat" }

    @Binding var choice: KaraokeAnimationChoice
    /// Off where the page has a picker for the tag already.
    var showsFill = true
    let settle: @MainActor (KaraokeAnimationChoice) -> Void
    @State private var open: Set<Part>

    init(
        choice: Binding<KaraokeAnimationChoice>, showsFill: Bool = true, open: Set<Part> = [], settle: @escaping @MainActor (KaraokeAnimationChoice) -> Void
    ) {
        _choice = choice
        (self.showsFill, self.settle) = (showsFill, settle)
        // Only where it starts. What someone opens or closes later stays with the view.
        _open = State(initialValue: open)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            if showsFill {
                AdaptiveOptionPicker(
                    "Syllable Fill", options: KaraokeTagStyle.allCases, selection: Binding(get: { choice.fill }, set: { set(\.fill, $0) }),
                    help: "\\k colors each syllable at once. \\kf sweeps across it. \\ko shows its outline only once it is sung"
                ) { $0.title }
                .fixedSize()
            }
            part(.entrance, KaraokeLineEffect.allCases.filter { choice.animation.entrances[$0] != nil }.map(\.title), help: "How the line comes in") {
                ForEach(KaraokeLineEffect.allCases, id: \.self) { effect in
                    KaraokeEffectRow(
                        title: effect.title, help: effect.help(isExit: false), hasIntensity: effect.hasIntensity,
                        amount: amount(\.entrances[effect]), begin: begin, settle: settle
                    )
                }
            }
            part(.exit, KaraokeLineEffect.allCases.filter { choice.animation.exits[$0] != nil }.map(\.title), help: "How the line goes out") {
                ForEach(KaraokeLineEffect.allCases, id: \.self) { effect in
                    KaraokeEffectRow(
                        title: effect.title, help: effect.help(isExit: true), hasIntensity: effect.hasIntensity,
                        amount: amount(\.exits[effect]), begin: begin, settle: settle
                    )
                }
            }
            part(.beat, KaraokeBeatEffect.allCases.filter { choice.animation.beats[$0] != nil }.map(\.title), help: "What each syllable does while it is sung") {
                ForEach(KaraokeBeatEffect.allCases, id: \.self) { effect in
                    KaraokeEffectRow(
                        title: effect.title, help: effect.help, hasIntensity: true, amount: amount(\.beats[effect]), begin: begin, settle: settle
                    )
                }
            }
        }
    }

    private func part(_ part: Part, _ used: [String], help: String, @ViewBuilder _ rows: () -> some View) -> some View {
        FullRowDisclosure(
            part.rawValue, collapsedTitle: "\(part.rawValue) · \(used.isEmpty ? "None" : used.joined(separator: ", "))", help: help,
            isExpanded: Binding(get: { open.contains(part) }, set: { if $0 { open.insert(part) } else { open.remove(part) } })
        ) {
            VStack(alignment: .leading, spacing: Space.sm, content: rows)
        }
    }

    private func begin() -> KaraokeAnimationChoice { choice }

    private func set<Value>(_ part: WritableKeyPath<KaraokeAnimationChoice, Value>, _ value: Value) {
        let before = choice
        choice[keyPath: part] = value
        settle(before)
    }

    private func amount(_ part: WritableKeyPath<KaraokeAnimation, KaraokeEffectAmount?>) -> Binding<KaraokeEffectAmount?> {
        Binding(get: { choice.animation[keyPath: part] }, set: { choice.animation[keyPath: part] = $0 })
    }
}

/// One effect: a checkbox, and its sliders while it is on.
private struct KaraokeEffectRow: View {
    let title: String
    let help: String
    let hasIntensity: Bool
    @Binding var amount: KaraokeEffectAmount?
    /// What there is before a change.
    let begin: @MainActor () -> KaraokeAnimationChoice
    let settle: @MainActor (KaraokeAnimationChoice) -> Void
    /// While a slider is dragged. All of the drag is one change.
    @State private var beforeDrag: KaraokeAnimationChoice?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Toggle(title, isOn: Binding(get: { amount != nil }, set: { isOn in change { amount = isOn ? KaraokeEffectAmount() : nil } }))
                .toggleStyle(.checkbox)
                .help(help)
            if amount != nil {
                Grid(alignment: .leading, horizontalSpacing: Space.sm, verticalSpacing: Space.xs) {
                    if hasIntensity {
                        slider("Intensity", \.intensity, KaraokeEffectAmount.intensityRange, help: "How strong \(title) is") {
                            $0.formatted(.percent.precision(.fractionLength(0)))
                        }
                    }
                    slider("Speed", \.speed, KaraokeEffectAmount.speedRange, help: "How fast \(title) is") {
                        "\($0.formatted(.number.precision(.fractionLength(0...2))))×"
                    }
                }
                .font(.caption)
                .controlSize(.small)
                .padding(.leading, Space.xl)
            }
        }
    }

    private func slider(
        _ name: String, _ part: WritableKeyPath<KaraokeEffectAmount, Double>, _ range: ClosedRange<Double>, help: String, _ label: (Double) -> String
    ) -> some View {
        let value = amount?[keyPath: part] ?? 1
        return GridRow {
            Text(name)
                .foregroundStyle(.secondary)
                // The same for one slider and for two, so all of them start in one line.
                .frame(minWidth: Space.section + Space.xl, alignment: .leading)
                .accessibilityHidden(true)
            Slider(value: Binding(get: { value }, set: { new in
                // Steps of 5 %, without the marks that a slider with steps has.
                let rounded = (new * 20).rounded() / 20
                guard rounded != amount?[keyPath: part] else { return }
                if beforeDrag == nil { change { amount?[keyPath: part] = rounded } } else { amount?[keyPath: part] = rounded }
            }), in: range) { isDragging in
                if isDragging {
                    beforeDrag = begin()
                } else if let before = beforeDrag {
                    beforeDrag = nil
                    settle(before)
                }
            }
            .accessibilityLabel("\(title) \(name)")
            .accessibilityValue(label(value))
            .help(help)
            Text(label(value))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.trailing)
                .frame(minWidth: LayoutMetric.classicNumberWidth, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }

    private func change(_ make: () -> Void) {
        let before = begin()
        make()
        settle(before)
    }
}

// MARK: - The sheet of Sub Review

/// Tries out animations on the video of a line. The lines change only with **Apply**, in one step.
struct KaraokeAnimationSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage(LineSubtitles.storageKey) private var showsSubtitleOnVideo = true
    let request: SubReviewTools.LinesRequest
    let undoManager: UndoManager?
    @State private var name = ""
    /// 19d-3b: a template is for a whole song, and the sheet is often opened for the line in view.
    @State private var takesWholeSong = true

    var body: some View {
        let template = model.subReviewTools.animations.draft?.template
        let cues = cues, shown = cues.first { $0.uid == model.selectedCueUID } ?? cues.first
        let locked = cues.count { $0.cueLocks.isTextLocked }
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack(spacing: Space.md) {
                Text("Karaoke Animation")
                    .font(.headline)
                Text(cues.count == 1 ? "1 line" : "\(cues.count) lines")
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if locked > 0, template == nil {
                    Label(CueToolResult(skippedLocked: locked).message("", nothing: ""), systemImage: "lock.fill")
                        .foregroundStyle(.secondary)
                        .help("Lines with locked text stay as they are")
                }
            }
            HStack(alignment: .top, spacing: Space.xl) {
                VStack(alignment: .leading, spacing: Space.md) {
                    if let shown {
                        LineVideoView(cue: shown, size: Self.videoSize, probe: "animation-picture", area: "animation-sheet")
                        notes(of: shown)
                    }
                    ScrollView {
                        VStack(alignment: .leading, spacing: Space.sm) {
                            KaraokeAnimationPresets(choice: choice, name: $name, isChosen: template == nil, settle: play)
                            Text("Templates")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            KaraokeTemplatePresets(preset: Binding(get: { template?.preset }, set: { if let preset = $0 { use(preset) } }))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
                .frame(width: Self.videoSize.width)
                ScrollView {
                    Group {
                        if let template { options(of: template) } else {
                            KaraokeAnimationEffects(choice: choice, open: Set(KaraokeAnimationEffects.Part.allCases), settle: play)
                        }
                    }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        // The bar of a scroll view that always shows one must not cover the numbers.
                        .padding(.trailing, Space.md)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .frame(height: Self.contentHeight)
            HStack(spacing: Space.sm) {
                if template == nil { KaraokeAnimationNameRow(choice: choice.wrappedValue, name: $name) }
                Spacer(minLength: Space.md)
                Button("Cancel", role: .cancel) { close() }
                    .keyboardShortcut(.cancelAction)
                    .help("Close without a change (Esc)")
                if let template {
                    Button("Make Song Block") {
                        let lines = songLines
                        close()
                        model.makeKaraokeSong(from: lines, with: template, undoManager: undoManager)
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(cues.isEmpty || model.subReviewTools.songs.working != nil)
                    .help("Make a song of these lines with this template. The lines stay in Sub Review (undo with ⌘Z)")
                } else {
                    Button("Apply") {
                        let picked = choice.wrappedValue
                        close()
                        model.setKaraokeAnimation(picked.animation, fill: picked.fill, of: request.lines, undoManager: undoManager)
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(cues.isEmpty || locked == cues.count)
                    .help("Use it for these lines, and for the next ones that are timed (undo with ⌘Z)")
                }
            }
        }
        .padding(Space.xl)
        .frame(width: LayoutMetric.sheetSeries)
        .gridArea("animation-sheet")
        .noInitialFocus()
        .modifier(LineVideoOwner(cue: shown, isAnimationSheet: true))
    }

    /// The smallest window has room for the sheet.
    private static let videoSize = CGSize(width: 384, height: 216)
    private static let contentHeight: CGFloat = 400

    private var cues: [SubtitleCue] {
        request.lines.compactMap { model.fetchCue(uid: $0) }.sorted { ($0.startMs, $0.index) < ($1.startMs, $1.index) }
    }

    private var choice: Binding<KaraokeAnimationChoice> {
        let shelf = model.subReviewTools.animations
        return Binding(get: { shelf.draft?.choice ?? KaraokeAnimationChoice() }, set: { shelf.draft?.choice = $0 })
    }

    private func play(_ before: KaraokeAnimationChoice) {
        model.subReviewTools.animations.draft?.template = nil
        model.subReviewTools.animations.draft?.plays += 1
    }

    // MARK: 19d-3b Templates

    private func use(_ preset: KaraokeTemplatePreset) {
        let tools = model.subReviewTools
        tools.songs.template.preset = preset
        tools.animations.draft?.template = tools.songs.template
        tools.animations.draft?.plays += 1
    }

    /// All lines of the song when the sheet was opened for one of them.
    private var songLines: Set<UUID> {
        guard request.lines.count == 1, takesWholeSong, let line = request.lines.first else { return request.lines }
        return model.sungLines(around: line)
    }

    private func options(of template: KaraokeTemplateChoice) -> some View {
        let tools = model.subReviewTools, all = request.lines.count == 1 ? request.lines.first.map { model.sungLines(around: $0).count } ?? 1 : 1
        return VStack(alignment: .leading, spacing: Space.md) {
            Text(template.preset.title)
                .font(.callout.weight(.semibold))
            Text(template.preset.help + ".")
                .foregroundStyle(.secondary)
            HStack(spacing: Space.lg) {
                KaraokeTemplateColors(choice: Binding(get: { template }, set: {
                    // The video follows each shade without playing the line again.
                    tools.songs.template = $0
                    tools.animations.draft?.template = $0
                }))
            }
            if all > 1 {
                Toggle("Whole song (\(all) lines)", isOn: $takesWholeSong)
                    .toggleStyle(.checkbox)
                    .help("Off makes a block of the chosen line only")
            }
            KaraokeSongNote("Make Song Block draws the effect as fx rows, as Aegisub does. The video and every .ass export show them in place of the lines, which stay in Sub Review. Change lyrics and colors later under Song Blocks on the Karaoke page.")
        }
    }

    /// The sheet takes a moment to slide away, and its video must not be heard while it does.
    private func close() {
        model.galleryPlayer.pause()
        dismiss()
    }

    /// Why the video does not show what **Apply** does.
    @ViewBuilder
    private func notes(of cue: SubtitleCue) -> some View {
        if !showsSubtitleOnVideo {
            HStack(spacing: Space.sm) {
                Label("Subtitle on Video is off.", systemImage: "captions.bubble")
                Button("Turn On") { showsSubtitleOnVideo = true }
                    .buttonStyle(.link)
                    .help("Show the line on its video, here and in Sub Review")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        } else if !(cue.karaoke?.fits(cue.editedText) ?? false) {
            Label("No syllable times yet, so the video shows even ones.", systemImage: "metronome")
                .font(.caption)
                .foregroundStyle(.secondary)
                .help("Close the sheet and use Auto-Time Syllables or Space Syllables Evenly. Apply keeps the effects for the next timed line")
        }
    }
}

/// Opens the sheet over Sub Review, or over **Frame & Subtitle** while that one is open.
struct KaraokeAnimationSheetHost: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    var isActive = true

    func body(content: Content) -> some View {
        let shelf = model.subReviewTools.animations
        // The step belongs to the page, so ⌘Z works after the sheet is closed.
        content.sheet(item: Binding(get: { isActive ? shelf.editing : nil }, set: { if isActive { shelf.editing = $0 } })) {
            KaraokeAnimationSheet(request: $0, undoManager: undoManager).sheetCanvas()
        }
    }
}
