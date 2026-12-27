import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI

// MARK: - 20n-QA2 Beside the video of the Karaoke page

/// Everything that fills the stage beside the video: the design that plays over and over, the quick choices for it, and the syllables of
/// the line in view.
struct KaraokeStageTools: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let loop: KaraokeDesignLoop
    @Binding var animationName: String
    /// Changing this resets the design preview zoom cleanly (e.g., on song or cue switch).
    var zoomResetID: AnyHashable? = nil
    /// Opens the **Customize** page with everything that is chosen.
    let customize: () -> Void

    var body: some View {
        let choice = model.karaokeAnimationChoice, scene = scene(of: choice)
        VStack(alignment: .leading, spacing: Space.sm) {
            KaraokeDesignLoopView(loop: loop, resetID: zoomResetID)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .help("Your design over and over. Pinch or scroll to zoom, drag to pan")
            KaraokeQuickControls(choice: choice, name: $animationName, keep: keep, customize: customize)
            KaraokeLineRibbon()
        }
        .onChange(of: scene, initial: true) { loop.show(scene) }
        .onDisappear { loop.stop() }
    }

    /// The line in view, or the word of the app until there is a song.
    private func scene(of choice: KaraokeAnimationChoice) -> KaraokeBackdropScene {
        if let song = KaraokeSongLoop(document: model.karaokeDocument, selected: model.karaokeSelectedLineIndex, config: model.karaokeRenderInputConfig()) { return .song(song) }
        let look = KaraokeAnimationPreset(name: "Stage", fill: choice.fill, animation: choice.animation)
        return .sample(KaraokePreviewSample(look, palette: model.karaokePageColors))
    }

    private func keep(_ before: KaraokeAnimationChoice) {
        model.keepKaraokeAnimation(from: before, undoManager: undoManager)
        let shelf = model.subReviewTools.animations
        shelf.noteUse(of: model.karaokeAnimationChoice, named: animationName)
        // The rows of **Customize** follow what was chosen here.
        if shelf.gallery.page == .customize { shelf.gallery.effects.open(for: model.karaokeAnimationChoice) }
        model.loopKaraokeLine()
    }
}

/// A preset, a fill and colors without a way down the page, and the button that takes all of it to **Customize**.
private struct KaraokeQuickControls: View {
    @Environment(AppModel.self) private var model
    let choice: KaraokeAnimationChoice
    @Binding var name: String
    let keep: @MainActor (KaraokeAnimationChoice) -> Void
    let customize: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(isRoomy: true)
            row(isRoomy: false)
        }
        .controlSize(.small)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(isRoomy: Bool) -> some View {
        HStack(spacing: Space.sm) {
            KaraokeQuickPresetMenu(title: title, use: use)
            if isRoomy {
                menu("Syllable Fill", value: choice.fillMode.title, help: "How a syllable takes on its color") {
                    ForEach(KaraokeFillMode.allCases, id: \.self) { mode in
                        Toggle(mode.title, isOn: Binding(get: { choice.fillMode == mode }, set: { _ in change { $0.selectFill(mode) } }))
                    }
                }
                menu("Line Colors", value: choice.palette.map { $0.name.isEmpty ? "Custom" : $0.name } ?? "Own Colors", help: "The colors of the line and its shapes") {
                    Toggle("Own Colors", isOn: Binding(get: { choice.palette == nil }, set: { _ in paint(nil) }))
                    Divider()
                    ForEach(KaraokeColorPalette.builtIn) { palette in
                        Toggle(palette.name, isOn: Binding(get: { choice.palette?.looks(like: palette) == true }, set: { _ in paint(palette) }))
                    }
                }
            }
            Spacer(minLength: 0)
            KaraokeCustomizeButton(hasPreset: !choice.animation.isEmpty, isShort: !isRoomy, action: customize)
        }
    }

    private var title: String {
        choice.animation.isEmpty ? "None" : model.subReviewTools.animations.preset(for: choice, named: name)?.name ?? "Custom"
    }

    private func menu(_ title: String, value: String, help: String, @ViewBuilder items: () -> some View) -> some View {
        Menu(value, content: items)
            .fixedSize()
            .accessibilityLabel(title)
            .accessibilityValue(value)
            .help(help)
    }

    private func use(_ preset: KaraokeAnimationPreset) {
        name = preset.animation.isEmpty ? "" : preset.name
        change { $0.use(preset) }
    }

    private func paint(_ palette: KaraokeColorPalette?) {
        let preset = model.subReviewTools.animations.preset(for: choice)
        change { $0.paint(palette, preset: preset) }
    }

    /// One `⌘Z` step.
    private func change(_ make: (inout KaraokeAnimationChoice) -> Void) {
        let before = model.karaokeAnimationChoice
        var new = before
        make(&new)
        guard new != before else { return }
        model.karaokeAnimationChoice = new
        keep(before)
    }
}

/// **Customize This Preset**, wherever a preset can be chosen.
struct KaraokeCustomizeButton: View {
    /// Without one it opens the page with nothing chosen.
    let hasPreset: Bool
    var isShort = false
    let action: () -> Void

    static let title = "Customize This Preset"

    var body: some View {
        let title = hasPreset ? Self.title : "Customize"
        Button(isShort ? "Customize" : title, systemImage: "slider.horizontal.3", action: action)
            .fixedSize()
            .accessibilityLabel(title)
            .help(hasPreset ? "Open Customize with every setting of this preset: its colors, fill, guide, effects, transitions and scene" : "Put effects together by hand")
    }
}

/// Every preset by its category, with the favorites and the last ones on top.
private struct KaraokeQuickPresetMenu: View {
    @Environment(AppModel.self) private var model
    let title: String
    let use: (KaraokeAnimationPreset) -> Void

    var body: some View {
        Menu {
            let shelf = model.subReviewTools.animations
            Button("None") { use(KaraokeGallery.none) }
            section("Favorites", shelf.presets(named: shelf.pins.favorites))
            section("Recently Used", shelf.presets(named: shelf.pins.recent))
            Section("Presets") {
                ForEach(KaraokePresetCategory.allCases, id: \.self) { category in
                    Menu(category.title) { buttons(shelf.open(category.presets)) }
                }
                if !shelf.saved.isEmpty { Menu("Custom") { buttons(shelf.saved.filter { !$0.isOnlyForSongs }) } }
            }
        } label: {
            Text(title)
        }
        .frame(maxWidth: LayoutMetric.karaokeCardWidth, alignment: .leading)
        .fixedSize()
        .accessibilityLabel("Quick Presets")
        .accessibilityValue(title)
        .help("Choose a preset. The design preview and the video follow at once (undo with ⌘Z)")
    }

    @ViewBuilder
    private func section(_ title: String, _ presets: [KaraokeAnimationPreset]) -> some View {
        if !presets.isEmpty { Section(title) { buttons(presets) } }
    }

    private func buttons(_ presets: [KaraokeAnimationPreset]) -> some View {
        ForEach(presets) { preset in Button(preset.name) { use(preset) } }
    }
}

// MARK: - The syllables of the line in view

/// The line that is chosen, one cell for each syllable and as wide as it is long. A click goes there on the video.
private struct KaraokeLineRibbon: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let lines = model.karaokeDocument?.lines ?? [], place = lines.firstIndex { $0.index == model.karaokeSelectedLineIndex } ?? 0
        HStack(spacing: Space.xs) {
            if lines.indices.contains(place) {
                let line = lines[place]
                step("Line Before", "chevron.left", to: place - 1, of: lines, help: "Go to the line before this one")
                KaraokeSyllableCells(line: line, clock: model.karaokePreviewPlayer.clock) { ms in
                    model.karaokeSelectedLineIndex = line.index
                    model.ensureKaraokeVideoLoaded()
                    model.karaokePreviewPlayer.seek(toMs: ms)
                }
                step("Line After", "chevron.right", to: place + 1, of: lines, help: "Go to the line after this one")
            } else {
                Text("The syllables of your lines appear here once they are timed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: LayoutMetric.rowActionSize)
    }

    private func step(_ title: String, _ symbol: String, to place: Int, of lines: [KaraokeLine], help: String) -> some View {
        Button(title, systemImage: symbol) { if lines.indices.contains(place) { model.selectKaraokeLine(lines[place].index) } }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .disabled(!lines.indices.contains(place))
            .help(help)
    }
}

private struct KaraokeSyllableCells: View {
    let line: KaraokeLine
    let clock: PlaybackClock
    let seek: (Int) -> Void

    private struct Cell: Identifiable {
        let id: Int
        let text: String
        let startMs: Int
        let durationCs: Int
    }

    private var cells: (leadMs: Int, items: [Cell]) {
        let resolved = KaraokeEngine.resolvedTiming(for: line)
        let leadMs = resolved.leadCs * 10
        var ms = line.startMs + leadMs
        let items = line.syllables.enumerated().compactMap { place, syllable -> Cell? in
            let durationCs = resolved.durations[place]
            guard syllable.moraCount > 0 || durationCs > 0 else { return nil }
            defer { ms += durationCs * 10 }
            let romaji = syllable.romaji.trimmingCharacters(in: .whitespaces)
            return Cell(id: place, text: romaji.isEmpty ? syllable.text : romaji, startMs: ms, durationCs: durationCs)
        }
        return (leadMs, items)
    }

    var body: some View {
        let computed = cells, cells = computed.items, totalMs = max(1, cells.reduce(0) { $0 + $1.durationCs } * 10)
        WeightedRow(spacing: 1) {
            ForEach(cells) { cell in
                Button { seek(cell.startMs) } label: {
                    Text(cell.text)
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Surface.logBackground)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .layoutValue(key: WeightedRow.Weight.self, value: CGFloat(max(1, cell.durationCs)))
                .accessibilityLabel("Syllable \(cell.text)")
                .help("\(cell.text), \(cell.durationCs * 10) ms. Click to go there on the video")
            }
        }
        .overlay { KaraokeSyllablePlayhead(startMs: line.startMs + computed.leadMs, durationMs: totalMs, clock: clock) }
        .clipShape(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: Radius.xs, style: .continuous).strokeBorder(Surface.hairline) }
        .frame(maxWidth: .infinity)
    }
}

/// Only this follows the clock of the video.
private struct KaraokeSyllablePlayhead: View {
    let startMs: Int
    let durationMs: Int
    let clock: PlaybackClock
    /// From 0 to 1. Nil while the video is somewhere else.
    @State private var share: Double?

    var body: some View {
        Canvas { context, size in
            guard let share else { return }
            context.fill(Path(CGRect(x: 0, y: size.height - 2, width: size.width * share, height: 2)), with: .color(Palette.accent))
            context.fill(Path(CGRect(x: size.width * share - 1, y: 0, width: 2, height: size.height)), with: .color(Palette.accent))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: [startMs, durationMs]) {
            share = nil
            for await time in clock.ticks(every: .milliseconds(33)) {
                let now = (time.seconds * 1_000 - Double(startMs)) / Double(durationMs), new = now.isFinite && (0...1).contains(now) ? now : nil
                if new != share { share = new }
            }
        }
    }
}

/// Fills its width, and gives each view a share of it by its weight.
nonisolated struct WeightedRow: Layout {
    struct Weight: LayoutValueKey { static let defaultValue: CGFloat = 1 }

    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 240, height: 28))
        return CGSize(width: size.width.isFinite ? size.width : 240, height: size.height.isFinite ? size.height : 28)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let all = subviews.reduce(0) { $0 + $1[Weight.self] }, room = max(0, bounds.width - spacing * CGFloat(max(0, subviews.count - 1)))
        var x = bounds.minX
        for view in subviews {
            let width = all > 0 ? room * view[Weight.self] / all : 0
            view.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + spacing
        }
    }
}

// MARK: - A stage that stays in sight

/// Whether the stage stays at the top while the page scrolls, and how tall it is. The page only follows the first one of them.
@MainActor
@Observable
final class KaraokeStagePin {
    /// What has to be left for the page below the stage.
    static let roomBelow: CGFloat = 320

    private(set) var isPinned = false
    /// Of the stage. The rows of **Customize** come to rest below it.
    private(set) var height: CGFloat = 0
    @ObservationIgnored private var viewport: CGFloat = 0

    func measure(stage: CGFloat? = nil, viewport: CGFloat? = nil) {
        if let stage, stage != height { height = stage }
        if let viewport { self.viewport = viewport }
        let new = height > 0 && self.viewport >= height + Self.roomBelow
        if new != isPinned { isPinned = new }
    }

    /// Where a row comes to rest after a jump, as a part of the page: below the stage, or in the middle.
    var restingPlace: UnitPoint {
        guard isPinned, viewport > 0 else { return .center }
        return UnitPoint(x: 0.5, y: (height + (viewport - height) / 2) / viewport)
    }
}

/// Keeps a view at the top of its scroll view, over what scrolls below it. It is the same view all the time, so its video stays.
struct KaraokeStagePinning: ViewModifier {
    let pin: KaraokeStagePin

    func body(content: Content) -> some View {
        let isPinned = pin.isPinned
        content
            .background {
                Surface.canvas
                    .padding(.horizontal, -Space.margin)
                    .padding(.vertical, -Space.sm)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { pin.measure(stage: $0) }
            .visualEffect { content, proxy in
                content.offset(y: isPinned ? max(0, Space.sm - proxy.frame(in: .scrollView).minY) : 0) // grid: ok follows the scroll position
            }
            .zIndex(1)
    }
}

/// A place to jump to that is above its view by as much as the stage covers, so the view comes to rest right below the stage.
struct KaraokeJumpAnchor: ViewModifier {
    struct ID: Hashable {
        let target: AnyHashable
        init(_ target: some Hashable) { self.target = AnyHashable(target) }
    }

    @Environment(KaraokeStagePin.self) private var pin: KaraokeStagePin?
    let target: AnyHashable

    init(id: some Hashable) { target = AnyHashable(id) }

    func body(content: Content) -> some View {
        content.background(alignment: .top) {
            Color.clear
                .frame(height: pin.map { $0.isPinned ? $0.height + Space.lg : 1 } ?? 1)
                .alignmentGuide(.top) { $0[.bottom] }
                .id(ID(target))
        }
    }
}
