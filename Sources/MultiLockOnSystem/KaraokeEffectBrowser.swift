import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19g The slots

extension KaraokeAnimationEffects {
    /// What an animation is made of, for its summary and the search.
    enum Slot: String, CaseIterable {
        /// 19i: this one is not a slot of its own. It moves all of the line, and the others go on top of it.
        case choreography = "Whole Line"
        case entrance = "Entrance", exit = "Exit", fill = "Fill", gradient = "Gradient", beat = "Beat", popReturn = "Pop & Return", glowOutline = "Glow Outline"
        case popOff = "Pop-Off & Fall", particles = "Particles", backdrop = "Backdrop"

        var help: String {
            switch self {
            case .choreography: "How the whole line comes in before it is sung and goes out after it"
            case .entrance: "How the line comes in"
            case .exit: "How the line goes out"
            case .fill: "How a syllable takes on its color"
            case .gradient: "Two to five colors in place of one"
            case .beat: "What each syllable does while it is sung"
            case .popReturn: "How each sung syllable jumps up and comes back"
            case .glowOutline: "How each sung syllable loses its inside and keeps its glowing edges"
            case .popOff: "How the letters of each sung syllable fall away"
            case .particles: "Small shapes around each sung syllable"
            case .backdrop: "A shape behind each sung syllable"
            }
        }

        /// What an animation has in this slot.
        func used(in animation: KaraokeAnimation) -> [String] {
            switch self {
            case .choreography:
                animation.choreography.map { choreography in
                    let ways = [choreography.entrance, choreography.shownExit].map { $0?.effect.title ?? "None" }
                    return [ways[0] == ways[1] ? ways[0] : ways.joined(separator: " → ")] + (choreography.staging == .none ? [] : [choreography.staging.title])
                } ?? []
            case .entrance: KaraokeLineEffect.allCases.filter { animation.entrances[$0] != nil }.map(\.title)
            case .exit: KaraokeLineEffect.allCases.filter { animation.exits[$0] != nil }.map(\.title)
            case .fill: animation.fillEffect.map { [KaraokeFillMode(tag: .kf, effect: $0).title] } ?? []
            case .gradient: animation.gradient.map { ["\($0.mode.title), \($0.target.title)"] } ?? []
            case .beat: KaraokeBeatEffect.allCases.filter { animation.beats[$0] != nil }.map(\.title)
            case .popReturn: animation.popReturn.map { [$0.kind.title] } ?? []
            case .glowOutline: animation.glowOutline.map { [$0.kind.title] } ?? []
            case .popOff: animation.popOff.map { ["\($0.structure.title), \($0.physics.title)"] } ?? []
            case .particles: animation.particles.map { ["\($0.shape.title), \($0.path.title)"] } ?? []
            case .backdrop: animation.backdrop.map { [$0.variant.usesShape ? "\($0.shape.title), \($0.variant.title)" : $0.variant.title] } ?? []
            }
        }

        /// The ones to open for an animation. Without any effect, the first one shows how it works.
        static func inUse(by animation: KaraokeAnimation) -> Set<Slot> {
            let used = allCases.filter { !$0.used(in: animation).isEmpty }
            return used.isEmpty ? [.entrance] : Set(used)
        }
    }
}

// MARK: - 19i Categories

/// The search and the open rows of the **Customize** page: seven parts, and the effects of each in categories.
@MainActor
@Observable
final class KaraokeEffectBrowser {
    /// The five slots, with both ends of the first one, and the whole line before them.
    enum Part: String, CaseIterable {
        case choreography = "Whole Line", entrance = "Entrance", exit = "Exit", fill = "Fill", beat = "Beat", particles = "Particles", backdrop = "Backdrop"

        /// The ones that this part shows together.
        var slots: [KaraokeAnimationEffects.Slot] {
            switch self {
            case .choreography: [.choreography]
            case .entrance: [.entrance]
            case .exit: [.exit]
            case .fill: [.fill, .gradient]
            case .beat: [.beat, .popReturn, .glowOutline, .popOff]
            case .particles: [.particles]
            case .backdrop: [.backdrop]
            }
        }

        var help: String { slots[0].help }

        var groups: [Group] {
            switch self {
            case .choreography: []
            case .entrance: KaraokeLineEffectCategory.allCases.map(Group.entrance)
            case .exit: KaraokeLineEffectCategory.allCases.map(Group.exit)
            case .fill: KaraokeFillCategory.allCases.map(Group.fill)
            case .beat: KaraokeBeatCategory.allCases.map(Group.beat)
            case .particles: KaraokeParticleShapeCategory.allCases.map(Group.shape) + KaraokeParticlePathCategory.allCases.map(Group.path)
            case .backdrop: KaraokeBackdropCategory.allCases.map(Group.backdrop)
            }
        }

        /// What is chosen in it.
        func used(in choice: KaraokeAnimationChoice) -> [String] {
            (self == .fill ? [choice.fillMode.title] : []) + slots.filter { $0 != .fill }.flatMap { $0.used(in: choice.animation) }
        }
    }

    /// One category of a part.
    enum Group: Hashable {
        case entrance(KaraokeLineEffectCategory), exit(KaraokeLineEffectCategory), fill(KaraokeFillCategory), beat(KaraokeBeatCategory)
        case shape(KaraokeParticleShapeCategory), path(KaraokeParticlePathCategory), backdrop(KaraokeBackdropCategory)

        var title: String {
            switch self {
            case .entrance(let category), .exit(let category): category.title
            case .fill(let category): category.title
            case .beat(let category): category.title
            case .shape(let category): category.title
            case .path(let category): category.title
            case .backdrop(let category): category.title
            }
        }

        /// Everything that can be chosen in it.
        var options: [Option] {
            switch self {
            case .entrance(let category): category.effects.map { Option($0.title, $0.help(isExit: false)) }
            case .exit(let category): category.effects.map { Option($0.title, $0.help(isExit: true)) }
            case .fill(let category):
                category.modes.map { Option($0.title, $0.help) }
                    + (category == .gradients ? [Option(KaraokeAnimationEffects.Slot.gradient)] + GradientMode.allCases.map { Option($0.title, $0.help) } : [])
            case .beat(let category): category.beats.map { Option($0.title, $0.help) } + category.variants
            case .shape(let category): category.shapes.map { Option($0.title) }
            case .path(let category): category.paths.map { Option($0.title, $0.help) }
            case .backdrop(let category): category.variants.map { Option($0.title, $0.help) }
            }
        }

        /// The names of the chosen ones.
        func used(in choice: KaraokeAnimationChoice) -> [String] {
            let animation = choice.animation
            switch self {
            case .entrance(let category): return category.effects.filter { animation.entrances[$0] != nil }.map(\.title)
            case .exit(let category): return category.effects.filter { animation.exits[$0] != nil }.map(\.title)
            case .fill(let category):
                return (choice.fillMode.category == category ? [choice.fillMode.title] : []) + (category == .gradients ? KaraokeAnimationEffects.Slot.gradient.used(in: animation) : [])
            case .beat(let category):
                let variant: [String] = switch category {
                case .popReturn: KaraokeAnimationEffects.Slot.popReturn.used(in: animation)
                case .glowOutline: KaraokeAnimationEffects.Slot.glowOutline.used(in: animation)
                case .popOff: KaraokeAnimationEffects.Slot.popOff.used(in: animation)
                case .kinetic, .color: []
                }
                return variant + category.beats.filter { animation.beats[$0] != nil }.map(\.title)
            case .shape(let category): return animation.particles.map { $0.shape.category == category ? [$0.shape.title] : [] } ?? []
            case .path(let category): return animation.particles.map { $0.path.category == category ? [$0.path.title] : [] } ?? []
            case .backdrop(let category): return animation.backdrop.map { $0.variant.category == category ? [$0.variant.title] : [] } ?? []
            }
        }
    }

    /// What the search looks at.
    struct Option: Equatable {
        let title: String
        let help: String

        init(_ title: String, _ help: String = "") { (self.title, self.help) = (title, help) }
        init(_ slot: KaraokeAnimationEffects.Slot) { self.init(slot.rawValue, slot.help) }
    }

    enum Row: Hashable {
        case part(Part), group(Group)
        /// 19k: what follows the sound. It is not a slot of its own but changes the others.
        case sound
    }

    var search = "" { didSet { if search != oldValue { folded = [] } } }
    private var open: Set<Row> = []
    /// Everything that a search finds is open until someone closes it.
    private var folded: Set<Row> = []

    private var words: [Substring] { search.split(whereSeparator: \.isWhitespace) }
    var isSearching: Bool { !words.isEmpty }

    // MARK: Search

    /// Whether every word is in the option or in the titles above it.
    func finds(_ option: Option, below titles: String...) -> Bool {
        let texts = titles + [option.title, option.help]
        return words.allSatisfy { word in texts.contains { $0.localizedStandardContains(word) } }
    }

    func finds(_ option: Option, in group: Group, of part: Part) -> Bool { finds(option, below: group.title, part.rawValue) }

    /// The categories with something to show.
    func groups(of part: Part) -> [Group] {
        isSearching ? part.groups.filter { group in group.options.contains { finds($0, in: group, of: part) } } : part.groups
    }

    /// The parts with something to show.
    var parts: [Part] {
        guard isSearching else { return Part.allCases }
        return Part.allCases.filter { !groups(of: $0).isEmpty || ($0 == .choreography && findsChoreography) || ($0 == .backdrop && findsBackdropShape) }
    }

    /// 19k
    var showsSound: Bool { !isSearching || KaraokeAudioReactiveEditor.options.contains { finds($0) } }

    /// The controls of the whole line stay together, so one of them brings all of them.
    private var findsChoreography: Bool {
        KaraokeChoreographyEditor.options.contains { finds($0, below: Part.choreography.rawValue) }
    }

    /// The shapes have a picker below the categories.
    var findsBackdropShape: Bool { KaraokeBackdropShape.allCases.contains { finds(Option($0.title), below: "Backdrop Shape") } }

    // MARK: Rows

    func isOpen(_ row: Row) -> Bool { isSearching ? !folded.contains(row) : open.contains(row) }

    /// A part opens with the categories that the animation uses.
    func set(_ row: Row, isOpen: Bool, for choice: KaraokeAnimationChoice) {
        guard !isSearching else {
            if isOpen { folded.remove(row) } else { folded.insert(row) }
            return
        }
        guard isOpen else {
            open.remove(row)
            return
        }
        open.insert(row)
        if case .part(let part) = row { open.formUnion(part.groups.filter { !$0.used(in: choice).isEmpty }.map(Row.group)) }
    }

    /// Opens only what an animation uses. Without any effect, the first category of the first slot shows how it works.
    func open(for choice: KaraokeAnimationChoice) {
        close()
        let slots = KaraokeAnimationEffects.Slot.inUse(by: choice.animation)
        for part in Part.allCases where !slots.isDisjoint(with: part.slots) { set(.part(part), isOpen: true, for: choice) }
        if choice.animation.audioReactive != nil { set(.sound, isOpen: true, for: choice) }
        if choice.animation.isEmpty { open.insert(.group(.entrance(.fades))) }
    }

    func close() { (open, folded, search) = ([], [], "") }
}

extension KaraokeBeatCategory {
    /// What the category has besides its beats.
    @MainActor fileprivate var variants: [KaraokeEffectBrowser.Option] {
        switch self {
        case .popReturn: [.init(.popReturn)] + PopReturnVariant.allCases.map { .init($0.title, $0.help) }
        case .glowOutline: [.init(.glowOutline)] + GlowOutlineVariant.allCases.map { .init($0.title, $0.help) }
        case .popOff: [.init(.popOff)] + PopOffStructure.allCases.map { .init($0.title, $0.help) } + PopOffPhysics.allCases.map { .init($0.title, $0.help) }
        case .kinetic, .color: []
        }
    }
}
