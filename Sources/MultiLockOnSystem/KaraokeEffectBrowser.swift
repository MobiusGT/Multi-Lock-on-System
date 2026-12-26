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
        // 19n: the last two belong to the choreography, but are chosen on their own.
        case signature = "Signature FX", foodAnimal = "Food & Animal FX", transition = "Transitions", paired = "Paired Tracks", thematic = "Themed Pack FX"
        // 20e: one for the whole line, behind all of its texts.
        case scene = "Line Scene"
        // 20j
        case sung = "Sung FX"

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
            case .signature: "Effects of well-known fansubs, such as ghosts, flips and mist"
            case .foodAnimal: "Playful food and animal impact effects with deterministic silhouette variation"
            case .thematic: "Music, festival, space, weather and gaming karaoke effects with deterministic variation"
            case .transition: KaraokeTransitionEditor.help
            case .paired: KaraokePairedTrackEditor.help
            case .scene: KaraokeLineSceneRow.help
            case .sung: KaraokeSungFXBar.help
            }
        }

        /// What an animation has in this slot.
        func used(in animation: KaraokeAnimation) -> [String] {
            switch self {
            case .choreography:
                animation.choreography.map { choreography in
                    let ways = [choreography.entrance, choreography.shownExit].map { $0?.effect.title ?? "None" }, staging = choreography.staging == .none ? [] : [choreography.staging.title]
                    // 19n: one that is only there for its transitions has nothing of its own.
                    if ways == ["None", "None"], choreography.transition != nil || choreography.pairedFX != nil { return staging }
                    return [ways[0] == ways[1] ? ways[0] : ways.joined(separator: " → ")] + staging
                } ?? []
            case .entrance: KaraokeLineEffect.allCases.filter { animation.entrances[$0] != nil }.map(\.title)
            case .exit: KaraokeLineEffect.allCases.filter { animation.exits[$0] != nil }.map(\.title)
            case .fill: animation.fillEffect.map { [KaraokeFillMode(tag: .kf, effect: $0).title] } ?? []
            case .gradient: animation.gradient.map { ["\($0.mode.title(isReversed: $0.isReversed)), \($0.target.title)"] } ?? []
            case .beat: KaraokeBeatEffect.allCases.filter { animation.beats[$0] != nil }.map(\.title)
            case .popReturn: animation.popReturn.map { [$0.kind.title] } ?? []
            case .glowOutline: animation.glowOutline.map { [$0.kind.title] } ?? []
            case .popOff: animation.popOff.map { ["\($0.structure.title), \($0.physics.title)"] } ?? []
            case .particles: animation.particles.map { ["\($0.shape.title), \($0.path.title)"] } ?? []
            case .backdrop: animation.backdrop.map { [$0.variant.usesShape ? "\($0.shape.title), \($0.variant.title)" : $0.variant.title] } ?? []
            case .signature: animation.signatures.map(\.kind.title)
            case .foodAnimal: animation.foodAnimalFX.map(\.kind.title)
            case .thematic: animation.thematicFX.map(\.kind.title)
            case .transition:
                animation.lineTransition.map { transition in
                    let ways = [transition.entryTransition, transition.exitTransition].map { $0?.title ?? "None" }
                    return (ways == ["None", "None"] ? [] : [ways[0] == ways[1] ? ways[0] : ways.joined(separator: " → ")])
                        + (transition.handoffMode == .none ? [] : [transition.handoffMode == .knockOff ? "\(transition.handoffMode.title) \(transition.knockOffDirection.title)" : transition.handoffMode.title])
                } ?? []
            case .paired:
                animation.pairedTrackFX.map { paired in (paired.opposingColorInversion ? ["Swapped Colors"] : []) + (paired.counterPanDeltaPx > 0 ? ["Counter-Pan"] : []) } ?? []
            case .scene: animation.scene.map { [$0.kind.title] } ?? []
            case .sung: animation.sungFX.map(\.kind.title)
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

/// The search and the open rows of the **Customize** page: ten parts, and the effects of each in categories.
@MainActor
@Observable
final class KaraokeEffectBrowser {
    /// The five slots, with both ends of the first one, and the whole line before them. 19n: signature effects are between them.
    enum Part: String, CaseIterable {
        case choreography = "Whole Line", transition = "Line Entry, Exit & Handoff", entrance = "Entrance", exit = "Exit", fill = "Fill", beat = "Beat"
        case signature = "Signature Kinetics", foodAnimal = "Food & Animal FX", particles = "Particles", backdrop = "Backdrop", scene = "Line Scene", paired = "Paired Track Counter-FX", thematic = "Themed Pack FX", sung = "Sung Effects"

        /// The ones that this part shows together.
        var slots: [KaraokeAnimationEffects.Slot] {
            switch self {
            case .choreography: [.choreography]
            case .transition: [.transition]
            case .signature: [.signature]
            case .foodAnimal: [.foodAnimal]
            case .thematic: [.thematic]
            case .paired: [.paired]
            case .entrance: [.entrance]
            case .exit: [.exit]
            case .fill: [.fill, .gradient]
            case .beat: [.beat, .popReturn, .glowOutline, .popOff]
            case .particles: [.particles]
            case .backdrop: [.backdrop]
            case .scene: [.scene]
            case .sung: [.sung]
            }
        }

        var help: String { slots[0].help }

        var groups: [Group] {
            switch self {
            case .choreography, .transition, .paired, .scene: []
            case .signature: KaraokeSignatureCategory.allCases.map(Group.signature)
            case .foodAnimal: KaraokeFoodAnimalFXCategory.allCases.map(Group.foodAnimal)
            case .thematic: KaraokeThematicFXCategory.allCases.map(Group.thematic)
            case .entrance: KaraokeLineEffectCategory.allCases.map(Group.entrance)
            case .exit: KaraokeLineEffectCategory.allCases.map(Group.exit)
            case .fill: KaraokeFillCategory.allCases.map(Group.fill)
            case .beat: KaraokeBeatCategory.allCases.map(Group.beat)
            case .particles: KaraokeParticleShapeCategory.allCases.map(Group.shape) + KaraokeParticlePathCategory.allCases.map(Group.path)
            case .backdrop: KaraokeBackdropCategory.allCases.map(Group.backdrop)
            case .sung: KaraokeSungFXKind.Family.allCases.map(Group.sung)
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
        case signature(KaraokeSignatureCategory)
        case foodAnimal(KaraokeFoodAnimalFXCategory)
        case thematic(KaraokeThematicFXCategory)
        case sung(KaraokeSungFXKind.Family)

        var title: String {
            switch self {
            case .entrance(let category), .exit(let category): category.title
            case .fill(let category): category.title
            case .beat(let category): category.title
            case .shape(let category): category.title
            case .path(let category): category.title
            case .backdrop(let category): category.title
            case .signature(let category): category.title
            case .foodAnimal(let category): category.title
            case .thematic(let category): category.title
            case .sung(let family): family.title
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
                    + (category.modes.contains(.bouncingBallGuide) ? KaraokeGuideMovement.allCases.map { Option($0.title, $0.help) }
                        + KaraokeGuideTrackKind.activeCases.map { Option($0.title, $0.help) } + KaraokeBounceImpactEditor.options + KaraokeFlutterDropEditor.options : [])
            case .beat(let category): category.beats.map { Option($0.title, $0.help) } + category.variants
            case .shape(let category): category.shapes.map { Option($0.title) }
            case .path(let category): category.paths.map { Option($0.title, $0.help) }
            case .backdrop(let category): category.variants.map { Option($0.title, $0.help) }
            case .signature(let category): category.kinds.map(\.searchOption)
            case .foodAnimal(let category): category.kinds.map { Option($0.title, $0.help) }
            case .thematic(let category): category.kinds.map { Option($0.title, $0.help) }
            case .sung(let family): family.kinds.map { Option($0.title, $0.help) }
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
            case .signature(let category): return animation.signatures.filter { $0.kind.category == category }.map(\.kind.title)
            case .foodAnimal(let category): return animation.foodAnimalFX.filter { $0.kind.category == category }.map(\.kind.title)
            case .thematic(let category): return animation.thematicFX.filter { $0.kind.category == category }.map(\.kind.title)
            case .sung(let family): return animation.sungFX.filter { $0.kind.family == family }.map(\.kind.title)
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
        /// 19r: parts of the guide, below its other settings.
        case bounceImpact, flutterDrop
    }

    private(set) var results: [KaraokeSearchResult<Entry>] = []
    @ObservationIgnored private var index: KaraokeSearchIndex<Entry>?

    func prepare() async {
        guard index == nil else { return }
        let loaded = await Self.makeIndex(Self.entries)
        if !Task.isCancelled { index = loaded }
    }

    @concurrent nonisolated private static func makeIndex(_ entries: [Entry]) async -> KaraokeSearchIndex<Entry> {
        KaraokeSearchIndex(entries)
    }

    var search = "" {
        didSet {
            guard search != oldValue else { return }
            folded = []
            guard isSearching else { results = []; return }
            if index == nil { index = KaraokeSearchIndex(Self.entries) }
            if let index { results = KaraokeSearchEngine.search(query: search, in: index) }
        }
    }
    /// 20b: the events of a usual line with what is chosen, and whether someone closed the warning about them. It stays closed until the
    /// app quits.
    fileprivate(set) var events = 0
    var hidesPlaybackWarning = false
    private var open: Set<Row> = []
    /// Everything that a search finds is open until someone closes it.
    private var folded: Set<Row> = []

    var isSearching: Bool { !KaraokeSearchEngine.tokens(search).isEmpty }

    func finds(_ option: Option, in group: Group, of part: Part) -> Bool {
        !isSearching || results.contains { $0.item.value.group == group && $0.item.title == option.title }
    }

    func groups(of part: Part) -> [Group] {
        isSearching ? part.groups.filter { group in results.contains { $0.item.value.group == group } } : part.groups
    }

    var parts: [Part] {
        isSearching ? Part.allCases.filter { part in results.contains { $0.item.value.row == .part(part) } } : Part.allCases
    }

    var showsSound: Bool { !isSearching || results.contains { $0.item.value.row == .sound } }

    var jump: Row?

    func select(_ entry: Entry, steps: KaraokeChoiceSteps, exit: Bool = false) {
        let destination = entry.value
        if let apply = destination.apply { steps.change { apply(&$0, exit) } }
        search = ""
        set(destination.row, isOpen: true, for: steps.now)
        if let group = destination.group { set(.group(group), isOpen: true, for: steps.now) }
        jump = destination.group.map(Row.group) ?? destination.row
    }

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
        if row == .part(.fill), choice.animation.fillEffect == .bouncingBallGuide, let motion = choice.animation.guideMotion {
            if motion.impact.isActive { open.insert(.bounceImpact) }
            if motion.flutterDrop != nil { open.insert(.flutterDrop) }
        }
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

// MARK: - 20b What a player has to draw

extension KaraokeEffectBrowser {
    /// What the number of events depends on.
    struct Styling: Equatable, Sendable {
        let fill: KaraokeTagStyle
        let animation: KaraokeAnimation

        init(_ choice: KaraokeAnimationChoice) { (fill, animation) = (choice.fill, choice.animation) }
    }

    /// Whether the banner is there. It only informs: every effect stays free to choose.
    var warnsAboutPlayback: Bool { !hidesPlaybackWarning && KaraokeEventBudget.isHeavy(events) }

    /// Counts the events of a usual line away from the main thread, and only the last time while someone drags a slider.
    func count(_ styling: Styling) async {
        guard !hidesPlaybackWarning else { return }
        try? await Task.sleep(for: .milliseconds(120))
        guard !Task.isCancelled else { return }
        let found = await Self.eventCount(of: styling)
        if !Task.isCancelled, found != events { events = found }
    }

    @concurrent nonisolated private static func eventCount(of styling: Styling) async -> Int { styling.animation.usualEventCount(fill: styling.fill) }

    static func playbackWarning(events: Int) -> String {
        "About \(((events + 50) / 100 * 100).formatted()) events on a usual line. Players such as mpv, IINA or VLC may drop frames or stutter, especially at 4K. Fewer effects, or a lower density, make it lighter."
    }
}
