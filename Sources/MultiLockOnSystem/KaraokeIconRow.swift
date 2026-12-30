import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19j A picture in place of a shape

/// 19l: an icon of the app, or one from a picture or an SVG file, as the shape of a guide, of particles or of what pops up behind a
/// syllable. Its colors can be changed.
struct KaraokeIconRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    /// What the icon is there for, such as `the ball`.
    let use: String
    let icon: CompositeVectorIcon?
    let steps: KaraokeChoiceSteps
    /// 19q: whether parts with names keep their colors beside the icon, as the guide does.
    var hasPartColors = false
    let set: (inout KaraokeAnimationChoice, CompositeVectorIcon?) -> Void
    @State private var notes: [String] = []
    @State private var problem: String?
    @State private var isChoosing = false

    var body: some View {
        let shelf = model.subReviewTools.animations.icons, paintsParts = hasPartColors && icon?.layers.contains { $0.partLabel != nil } == true
        VStack(alignment: .leading, spacing: Space.xs) {
            WrappingRow(spacing: Space.sm) {
                if let icon {
                    KaraokeIconPicture(icon: paintsParts ? steps.now.animation.paintedGuide ?? icon : icon)
                        .frame(width: Space.section, height: Space.section)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(icon.name.isEmpty ? "Custom Icon" : icon.name)
                            .lineLimit(1)
                        Text(icon.size)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    KaraokeComplexityBadge(complexity: icon.weight, help: icon.weight.iconHelp)
                }
                Button("Choose Icon…", systemImage: "square.grid.2x2") { isChoosing = true }
                    .help("Draw \(use) as an icon of the app or one of your own")
                    .popover(isPresented: $isChoosing, arrowEdge: .bottom) {
                        KaraokeIconChooser(shelf: shelf, current: icon, undoManager: undoManager) { chosen in
                            isChoosing = false
                            change(chosen)
                        }
                    }
                if hasPartColors { KaraokePackButton(slot: .guide, steps: steps) }
                Button("Import…", systemImage: "square.and.arrow.down") { if let url = KaraokeIconShelf.pickFile() { Task { await read(url) } } }
                    .help("Draw \(use) as a PNG, WebP, JPEG or SVG picture, in up to \(CompositeVectorIcon.maxLayers) colors. You can also drop the file here")
                if icon != nil {
                    Button("Remove", systemImage: "trash") { change(nil) }
                        .help("Draw \(use) as a shape of the app again")
                }
            }
            OnboardingInlineTipView(
                tip: OnboardingTips.karaokeCustomIcon,
                guideChapter: .karaokeStudio
            )
            if let icon, paintsParts {
                KaraokeGuidePartColors(icon: icon, steps: steps)
            } else if let icon {
                WrappingRow(spacing: Space.xs) {
                    ForEach(Array(icon.layers.enumerated()), id: \.offset) { place, layer in
                        let name = icon.partLabel(ofLayer: place)
                        KaraokeShadePicker(title: name, hex: layer.colorHex.isEmpty ? "#FFFFFF" : layer.colorHex, help: layer.colorHex.isEmpty ? "\(name) has the color of the line. Choose one of its own" : "The color of \(name)") { hex in
                            recolor { $0.setColor(hex, ofLayer: place) }
                        }
                        .labelsHidden()
                    }
                    if !icon.colors.isEmpty {
                        Button("Colors of the Line") { recolor { icon in for place in icon.layers.indices { icon.setColor("", ofLayer: place) } } }
                            .help("Let every layer follow the colors that \(use) would have without an icon")
                    }
                }
            }
            if let problem { KaraokeSongNote(problem, isWarning: true) }
            ForEach(notes, id: \.self) { KaraokeSongNote($0) }
        }
        .controlSize(.small)
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: KaraokeIconFile.accepts) else { return false }
            Task { await read(url) }
            return true
        }
    }

    private func change(_ icon: CompositeVectorIcon?, notes: [String] = []) {
        (self.notes, problem) = (notes, nil)
        steps.change { set(&$0, icon) }
    }

    private func recolor(_ make: (inout CompositeVectorIcon) -> Void) {
        guard var icon else { return }
        make(&icon)
        steps.change { set(&$0, icon) }
    }

    /// The icon also goes to My Icons, in the same `⌘Z` step.
    private func read(_ url: URL) async {
        do {
            try await model.subReviewTools.animations.icons.open(url, for: use, undoManager: undoManager) { icon, notes in change(icon, notes: notes) }
        } catch {
            problem = "Couldn’t use \(url.lastPathComponent). \(error.localizedDescription)"
        }
    }
}

/// 19l: what the ball or the icon does as it lands. Each part is one `⌘Z` step.
struct KaraokeGuideMotionRow: View {
    let steps: KaraokeChoiceSteps

    struct Part {
        let title: String
        let help: String
        let path: WritableKeyPath<KaraokeGuideMotion, Bool>
    }

    static let parts = [
        Part(title: "Push Syllables Down", help: "It stands on each syllable for a moment and presses it down. The syllable springs back as it leaves", path: \.pushesDown),
        Part(title: "Squash & Stretch", help: "It gives way as it lands and gets tall as it leaves", path: \.squashes),
        Part(title: "Spin", help: "It turns once on every hop", path: \.spins),
        Part(title: "Impact Flash", help: "A short white light where it lands", path: \.flashes),
        Part(title: "Catch Wobble", help: "On the last syllable it rocks from side to side, and three small stars fly up", path: \.wobbles),
    ]

    var body: some View {
        WrappingRow(spacing: Space.md) {
            ForEach(Self.parts, id: \.title) { part in
                KaraokePictureToggle(
                    title: part.title, help: part.help,
                    look: steps.look(part.title) {
                        $0.animation.setGuideEnabled(true)
                        $0.animation.setGuide(part.path, true)
                    }, isOn: steps.binding({ $0.animation.guideMotion?[keyPath: part.path] ?? false }, { $0.animation.setGuide(part.path, $1) })
                )
            }
        }
        .controlSize(.small)
    }
}

/// An icon as a player draws it, on a dark backdrop.
struct KaraokeIconPicture: View {
    let icon: CompositeVectorIcon

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / CGFloat(CompositeVectorIcon.side)
            let place = CGAffineTransform(translationX: size.width / 2, y: size.height / 2).scaledBy(x: scale, y: scale)
            for layer in icon.layers {
                let color = layer.colorHex.isEmpty ? KitInk.scrimText : Color(cgColor: KaraokeThemeColors.color(layer.colorHex))
                context.fill(Path(layer.path).applying(place), with: .color(color.opacity(layer.opacity)))
            }
        }
        .padding(2)
        .background(Surface.videoCanvas, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
        .accessibilityLabel(icon.name.isEmpty ? "Custom icon" : icon.name)
    }
}
