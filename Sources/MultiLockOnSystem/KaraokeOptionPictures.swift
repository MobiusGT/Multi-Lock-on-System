import CoreGraphics
import MultiLockOnSystemKit
import SwiftUI

// MARK: - 20n-QA2 A picture for every option

/// One option of the **Customize** page on its own: the word of the app with nothing but this effect, in the colors that are chosen.
struct KaraokeOptionLook: Hashable, Sendable {
    /// When an option shows best what it does.
    enum Moment: String, Sendable {
        case sung, entrance, exit, handoff

        /// The pictures of the strip that can stand for it.
        nonisolated var frames: [Int] {
            switch self {
            case .sung: [5, 6, 7]
            case .entrance: [0, 1, 2, 3, 4]
            case .exit: [8, 9, 10, 11]
            case .handoff: [0, 1, 2, 3, 9, 10, 11]
            }
        }
    }

    let sample: KaraokePreviewSample
    let moment: Moment

    init(_ name: String, _ moment: Moment = .sung, colors: KaraokeColorPalette?, _ make: (inout KaraokeAnimationChoice) -> Void) {
        var choice = KaraokeAnimationChoice(palette: colors)
        make(&choice)
        sample = KaraokePreviewSample(KaraokeAnimationPreset(name: name, fill: choice.fill, animation: choice.animation), palette: colors)
        self.moment = moment
    }

    /// The same word without the effect.
    nonisolated var plain: KaraokePreviewSample {
        KaraokePreviewSample(KaraokeAnimationPreset(name: "Plain", fill: .kf, animation: .none), palette: sample.palette)
    }

    /// The picture that differs most from the word without the effect, and still has enough on it to be read.
    nonisolated static func telling(_ frames: [CGImage], plain: [CGImage], moment: Moment) -> Int {
        let places = moment.frames.filter { frames.indices.contains($0) && plain.indices.contains($0) }
        let usual = plain.indices.contains(KaraokePreviewSample.restFrame) ? ink(pixels(of: plain[KaraokePreviewSample.restFrame])) : 0
        var best: (place: Int, difference: Int)?, fullest: (place: Int, ink: Int)?
        for place in places {
            let drawn = pixels(of: frames[place]), without = pixels(of: plain[place]), amount = ink(drawn)
            if amount > fullest?.ink ?? -1 { fullest = (place, amount) }
            guard amount * 2 >= usual else { continue }
            let difference = zip(drawn, without).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
            if difference > best?.difference ?? -1 { best = (place, difference) }
        }
        return best?.place ?? fullest?.place ?? KaraokePreviewSample.restFrame
    }

    nonisolated private static func ink(_ pixels: [UInt8]) -> Int { stride(from: 3, to: pixels.count, by: 4).reduce(0) { $0 + Int(pixels[$1]) } }

    /// Small enough to compare in no time.
    nonisolated private static func pixels(of image: CGImage) -> [UInt8] {
        let width = KaraokePreviewSample.tileWidth / 4, height = KaraokePreviewSample.tileHeight / 4
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { bytes in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
                data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return pixels
    }
}

/// The picture of an option. It moves while the pointer is over it. libass draws it once, away from the main thread, and it stays in memory.
struct KaraokeOptionPicture: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    let look: KaraokeOptionLook
    /// An example of something that is not chosen.
    var isDimmed = false
    var width = LayoutMetric.karaokeOptionPicture.width
    @State private var still: CGImage?
    @State private var frames: [CGImage] = []
    @State private var place = 0
    @State private var isHovered = false

    private struct Motion: Equatable {
        let look: KaraokeOptionLook
        let isOn: Bool
    }

    static func canAnimate(isHovered: Bool, reducesMotion: Bool, isScrolling: @autoclosure () -> Bool) -> Bool {
        isHovered && !reducesMotion && !isScrolling()
    }

    private var canMove: Bool {
        Self.canAnimate(isHovered: isHovered, reducesMotion: reducesMotion, isScrolling: model.subReviewTools.animations.gallery.isScrolling)
    }

    var body: some View {
        ZStack {
            Surface.videoCanvas
            if let image = frames.indices.contains(place) ? frames[place] : still {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
            }
        }
        .frame(width: width, height: width * LayoutMetric.karaokeOptionPicture.height / LayoutMetric.karaokeOptionPicture.width)
        .opacity(isDimmed && !isHovered ? 0.7 : 1)
        .clipShape(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: Radius.xs, style: .continuous).strokeBorder(Surface.hairline) }
        .accessibilityHidden(true)
        .onHover { isHovered = $0 }
        .task(id: look) {
            // A color that someone drags through its shades is drawn once it rests.
            if still != nil { do { try await Task.sleep(for: .milliseconds(300)) } catch { return } }
            guard let image = try? await model.subReviewTools.animations.optionPictures.picture(of: look), !Task.isCancelled else { return }
            still = image
        }
        .task(id: Motion(look: look, isOn: canMove)) { await move() }
    }

    private func move() async {
        guard canMove else { return frames = [] }
        do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
        guard canMove, !Task.isCancelled, let strip = try? await model.subReviewTools.animations.optionPictures.frames(of: look.sample), !Task.isCancelled else { return }
        (frames, place) = (strip, 0)
        while !Task.isCancelled {
            do { try await Task.sleep(for: .milliseconds(KaraokePreviewSample.frameMs)) } catch { return }
            place = (place + 1) % max(1, strip.count)
        }
    }
}

// MARK: - Controls with a picture

/// A checkbox with a picture of what it switches on. A click on the picture does the same.
struct KaraokePictureToggle: View {
    let title: String
    let help: String
    let look: KaraokeOptionLook
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: Space.sm) {
            KaraokeOptionPicture(look: look, isDimmed: !isOn)
                .onTapGesture { isOn.toggle() }
            Toggle(title, isOn: $isOn)
                .toggleStyle(.checkbox)
        }
        .help(help)
    }
}

/// One of several ways, with its picture above its name.
struct KaraokePicturePill: View {
    let title: String
    let isOn: Bool
    let help: String
    let look: KaraokeOptionLook
    let use: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        Button(action: use) {
            VStack(spacing: 2) {
                KaraokeOptionPicture(look: look)
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(isOn ? Palette.accentText : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: LayoutMetric.karaokeOptionPicture.width)
            }
            .padding(Space.xs)
            .background(isOn ? Palette.accentSoft : Surface.card, in: shape)
            .overlay { shape.strokeBorder(isOn ? Palette.accent : Surface.hairline) }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .help(help)
    }
}

/// Beside a menu: the picture of what is chosen. A click shows the pictures of everything that the menu has.
struct KaraokePictureWell<Value: Hashable>: View {
    /// Of the menu.
    let title: String
    let options: [Value]
    @Binding var selection: Value
    /// Shown while `selection` is not one of the options, such as **None**.
    let example: Value
    let name: (Value) -> String
    let help: (Value) -> String
    let look: (Value) -> KaraokeOptionLook
    @State private var isOpen = false

    var body: some View {
        let isChosen = options.contains(selection)
        Button { isOpen = true } label: { KaraokeOptionPicture(look: look(isChosen ? selection : example), isDimmed: !isChosen) }
            .buttonStyle(.plain)
            .accessibilityLabel("\(title) Pictures")
            .help("Choose \(title) by its picture")
            .popover(isPresented: $isOpen, arrowEdge: .bottom) {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: LayoutMetric.karaokeOptionPicture.width + 2 * Space.xs), spacing: Space.sm)], alignment: .leading, spacing: Space.sm) {
                        ForEach(options, id: \.self) { option in
                            KaraokePicturePill(title: name(option), isOn: option == selection, help: help(option), look: look(option)) {
                                isOpen = false
                                selection = option
                            }
                        }
                    }
                    .padding(Space.lg)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(width: LayoutMetric.sheetRegular)
                .frame(maxHeight: LayoutMetric.karaokeCardsHeight)
            }
    }
}

// MARK: - The rows of **Customize**

extension KaraokeEffectBrowser {
    /// What a part shows beside its name: its share of the design, or an example of it.
    static func look(of part: Part, in choice: KaraokeAnimationChoice) -> KaraokeOptionLook {
        let colors = choice.palette
        guard !part.used(in: choice).isEmpty else {
            switch part {
            case .choreography: return KaraokeOptionLook(part.rawValue, .entrance, colors: colors) { $0.animation.choreography = KaraokeLineChoreography() }
            case .transition: return KaraokeOptionLook(part.rawValue, .entrance, colors: colors) { $0.animation.lineTransition = KaraokeLineTransitionConfig(entry: .hyperBeamSweep) }
            case .paired: return KaraokeOptionLook(part.rawValue, colors: colors) { $0.animation.pairedTrackFX = KaraokePairedTrackFXConfig(opposingColorInversion: true, counterPanDeltaPx: 0) }
            case .scene: return KaraokeOptionLook(part.rawValue, colors: colors) { $0.animation.setScene(KaraokeLineSceneKind.allCases.first) }
            default:
                guard let group = part.groups.first else { return KaraokeOptionLook(part.rawValue, colors: colors) { _ in } }
                return look(of: group, of: part, in: choice)
            }
        }
        return KaraokeOptionLook(part.rawValue, moment(of: part, in: choice.animation), colors: colors) { copy(part, from: choice, to: &$0) }
    }

    /// What a category shows: the first one of it that is chosen, or its first one.
    static func look(of group: Group, of part: Part, in choice: KaraokeAnimationChoice) -> KaraokeOptionLook {
        let used = group.used(in: choice), known = examples[group] ?? [], moment = moment(of: part, in: .none)
        guard let example = used.isEmpty ? known.first : known.first(where: { used.contains($0.title) }), let apply = example.value.apply else {
            return KaraokeOptionLook(group.title, moment, colors: choice.palette) { copy(part, from: choice, to: &$0) }
        }
        return KaraokeOptionLook(example.title, moment, colors: choice.palette) { apply(&$0, false) }
    }

    /// The picture of something that the search found.
    static func look(of entry: Entry, colors: KaraokeColorPalette?) -> KaraokeOptionLook? {
        guard let apply = entry.value.apply else { return nil }
        let moment: KaraokeOptionLook.Moment = switch entry.value.row {
        case .part(.entrance), .part(.choreography): .entrance
        case .part(.exit): .exit
        case .part(.transition): entry.value.hasExit ? .entrance : .handoff
        default: .sung
        }
        return KaraokeOptionLook(entry.title, moment, colors: colors) { apply(&$0, false) }
    }

    private static let examples: [Group: [Entry]] = Dictionary(grouping: entries.filter { $0.value.group != nil && $0.value.apply != nil }) { $0.value.group ?? .fill(.classic) }

    private static func moment(of part: Part, in animation: KaraokeAnimation) -> KaraokeOptionLook.Moment {
        switch part {
        case .choreography, .entrance: return .entrance
        case .exit: return .exit
        case .transition:
            guard let line = animation.lineTransition else { return .entrance }
            return line.entryTransition != nil ? .entrance : line.exitTransition != nil ? .exit : .handoff
        default: return .sung
        }
    }

    /// The share that a part has of a design.
    private static func copy(_ part: Part, from choice: KaraokeAnimationChoice, to target: inout KaraokeAnimationChoice) {
        let from = choice.animation
        switch part {
        case .choreography:
            target.animation.choreography = from.choreography
            target.animation.choreography?.transition = nil
            target.animation.choreography?.pairedFX = nil
        case .transition: target.animation.lineTransition = from.lineTransition
        case .paired: target.animation.pairedTrackFX = from.pairedTrackFX
        case .entrance: target.animation.entrances = from.entrances
        case .exit: target.animation.exits = from.exits
        case .fill:
            target.fillMode = choice.fillMode
            (target.animation.gradient, target.animation.hasGuide, target.animation.guideIcon, target.animation.guideMotion) = (from.gradient, from.hasGuide, from.guideIcon, from.guideMotion)
        case .beat:
            (target.animation.beats, target.animation.popReturn) = (from.beats, from.popReturn)
            (target.animation.glowOutline, target.animation.popOff) = (from.glowOutline, from.popOff)
        case .signature: for effect in from.signatures { target.animation[signature: effect.kind] = effect }
        case .foodAnimal: for effect in from.foodAnimalFX { target.animation[foodAnimal: effect.kind] = effect }
        case .thematic: for effect in from.thematicFX { target.animation[thematic: effect.kind] = effect }
        case .sung: for effect in from.sungFX { target.animation[sung: effect.kind] = effect }
        case .particles: target.animation.particles = from.particles
        case .backdrop: target.animation.backdrop = from.backdrop
        case .scene: target.animation.scene = from.scene
        }
    }
}

extension KaraokeChoiceSteps {
    /// The picture of an option that this would choose, in the colors of now.
    func look(_ name: String, _ moment: KaraokeOptionLook.Moment = .sung, _ make: (inout KaraokeAnimationChoice) -> Void) -> KaraokeOptionLook {
        KaraokeOptionLook(name, moment, colors: now.palette, make)
    }
}
