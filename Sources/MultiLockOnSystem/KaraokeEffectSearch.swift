import MultiLockOnSystemKit
import SwiftUI

extension KaraokeEffectBrowser {
    enum Role: String, CaseIterable {
        case entry = "Entry & Exit", transition = "Transitions & Handoffs", sung = "Sung Syllable FX"
        case elements = "Elemental Suite", guide = "Bounce Guide & Motion", tracks = "Guide Tracks & Impacts"
        case particles = "Particles, Backdrops & Scenes"
    }

    typealias Entry = KaraokeSearchEntry<Destination>
    typealias Apply = @MainActor (inout KaraokeAnimationChoice, _ exit: Bool) -> Void

    /// A control that needs more input opens its editor. Everything else uses the same change as its row.
    struct Destination: Sendable {
        let role: Role
        let row: Row
        let group: Group?
        let hasExit: Bool
        let apply: Apply?
    }

    static let entries: [Entry] = makeEntries()

    @MainActor private static func makeEntries() -> [Entry] {
        var entries = KaraokeSearchCatalog.effects.map { effect($0) }
        @MainActor func add(_ title: String, _ role: Role, _ part: Part?, _ group: Group? = nil, _ help: String = "", apply: Apply? = nil) {
            let section = part?.rawValue ?? KaraokeAudioReactiveEditor.title
            let location = group?.title ?? section
            let target = Destination(role: role, row: part.map(Row.part) ?? .sound, group: group, hasExit: false, apply: apply)
            entries.append(.init(id: "\(section).\(location).\(title)", title: title, subtitle: location, groupTitle: section,
                                 themeBucket: .packs, keywords: [help, role.rawValue], value: target))
        }
        for kind in KaraokeSignatureFXKind.allCases where kind.category == .iconic || kind.category == .creative || kind == .driveParticleSurge || kind == .rotateDown360 {
            for option in kind.options {
                let target = Destination(role: .sung, row: .part(.signature), group: .signature(kind.category), hasExit: false) { choice, _ in
                    choice.selectEffect(.signature(kind), exit: false)
                    choice.animation[signature: kind]?.setOption(option)
                }
                entries.append(.init(id: "option.\(kind.rawValue).\(option.rawValue)", title: option.title, subtitle: kind.title,
                                     groupTitle: kind.category.title, themeBucket: .iconic, keywords: [kind.title], value: target))
            }
        }
        for kind in KaraokeLineEffect.allCases {
            add(kind.title, .entry, .entrance, .entrance(kind.category), kind.help(isExit: false)) { choice, _ in
                if choice.animation.entrances[kind] == nil { choice.animation.entrances[kind] = .init() }
            }
            add(kind.title, .entry, .exit, .exit(kind.category), kind.help(isExit: true)) { choice, _ in
                if choice.animation.exits[kind] == nil { choice.animation.exits[kind] = .init() }
            }
        }
        for mode in KaraokeFillMode.allCases {
            add(mode.title, mode == .bouncingBallGuide ? .guide : .sung, .fill, .fill(mode.category), mode.help) { choice, _ in
                choice.selectFill(mode)
            }
        }
        for mode in GradientMode.allCases {
            add(mode.title, .sung, .fill, .fill(.gradients), mode.help) { choice, _ in
                if choice.animation.gradient == nil, let palette = KaraokeGradientPalette.builtIn.first {
                    choice.animation.gradient = KaraokeGradientConfig(palette)
                }
                choice.animation.gradient?.mode = mode
            }
        }
        for beat in KaraokeBeatEffect.allCases {
            add(beat.title, .sung, .beat, .beat(beat.category), beat.help) { choice, _ in
                if choice.animation.beats[beat] == nil { choice.animation.beats[beat] = .init() }
            }
        }
        for kind in PopReturnVariant.allCases {
            add(kind.title, .sung, .beat, .beat(.popReturn), kind.help) { choice, _ in
                choice.animation.popReturn = .init(kind, choice.animation.popReturn?.amount ?? .init())
            }
        }
        for kind in GlowOutlineVariant.allCases {
            add(kind.title, .sung, .beat, .beat(.glowOutline), kind.help) { choice, _ in
                choice.animation.glowOutline = .init(kind, choice.animation.glowOutline?.amount ?? .init())
            }
        }
        for kind in PopOffStructure.allCases {
            add(kind.title, .sung, .beat, .beat(.popOff), kind.help) { choice, _ in
                if choice.animation.popOff == nil { choice.animation.popOff = .init() }
                choice.animation.popOff?.structure = kind
            }
        }
        for kind in PopOffPhysics.allCases {
            add(kind.title, .sung, .beat, .beat(.popOff), kind.help) { choice, _ in
                if choice.animation.popOff == nil { choice.animation.popOff = .init() }
                choice.animation.popOff?.physics = kind
            }
        }
        for icon in KaraokeSearchCatalog.icons {
            let target = Destination(role: .guide, row: .part(.fill), group: .fill(.guides), hasExit: false) { choice, _ in
                choice.selectFill(.bouncingBallGuide)
                if choice.animation.guideIcon != icon.value { choice.animation.setGuideIcon(icon.value) }
            }
            entries.append(.init(id: icon.id, title: icon.title, subtitle: "Bounce Guide", groupTitle: icon.groupTitle,
                                 themeBucket: icon.themeBucket, keywords: icon.keywords, value: target))
        }
        for motion in KaraokeGuideMotionRow.parts {
            add(motion.title, .guide, .fill, .fill(.guides), motion.help) { choice, _ in
                choice.selectFill(.bouncingBallGuide)
                choice.animation.setGuide(motion.path, true)
            }
        }
        add(KaraokeFlutterDropEditor.title, .guide, .fill, .fill(.guides), KaraokeFlutterDropEditor.options.map(\.title).joined(separator: " ")) { choice, _ in
            choice.selectFill(.bouncingBallGuide)
            if choice.animation.guideMotion?.flutterDrop == nil { choice.animation.setFlutterDrop(.init()) }
        }
        for shape in KaraokeParticleShape.allCases {
            add(shape.title, .particles, .particles, .shape(shape.category)) { choice, _ in
                KaraokeAnimationEffects.setShape(&choice, shape)
                choice.animation.particles?.icon = nil
            }
        }
        for path in KaraokeParticlePath.allCases {
            add(path.title, .particles, .particles, .path(path.category), path.help) { choice, _ in
                if choice.animation.particles == nil { KaraokeAnimationEffects.setShape(&choice, .sparkle) }
                choice.animation.particles?.path = path
            }
        }
        for kind in BackdropPopVariant.allCases {
            add(kind.title, .particles, .backdrop, .backdrop(kind.category), kind.help) { choice, _ in
                KaraokeAnimationEffects.setBackdrop(&choice, kind)
            }
        }
        for shape in KaraokeBackdropShape.allCases {
            add(shape.title, .particles, .backdrop, nil, "Backdrop Shape") { choice, _ in
                if choice.animation.backdrop?.variant.usesShape != true { KaraokeAnimationEffects.setBackdrop(&choice, .hollowExpandingRipple) }
                choice.animation.backdrop?.icon = nil
                choice.animation.backdrop?.shape = shape
            }
        }
        // Open the existing editors for controls that require a second choice (timings, pairs, audio).
        for option in KaraokeChoreographyEditor.options { add(option.title, .entry, .choreography, nil, option.help) }
        let cuts = Set(entries.filter { $0.value.role == .transition }.map(\.title))
        for option in KaraokeTransitionEditor.options where !cuts.contains(option.title) {
            add(option.title, .transition, .transition, nil, option.help)
        }
        for option in KaraokePairedTrackEditor.options { add(option.title, .transition, .paired, nil, option.help) }
        for option in KaraokeAudioReactiveEditor.options { add(option.title, .sung, nil, nil, option.help) }
        return entries
    }

    private static func effect(_ item: KaraokeSearchCatalog.EffectItem) -> Entry {
        let role: Role, part: Part, group: Group?
        var hasExit = false
        var keywords = item.keywords
        switch item.value {
        case .signature(let kind):
            (role, part, group) = (.sung, .signature, .signature(kind.category))
            keywords.append(kind.help)
        case .style: (role, part, group) = (.elements, .signature, .signature(.creative))
        case .foodAnimal(let kind): (role, part, group) = (.sung, .foodAnimal, .foodAnimal(kind.category))
        case .thematic(let kind): (role, part, group) = (.sung, .thematic, kind.category.map(Group.thematic))
        case .movement: (role, part, group) = (.guide, .fill, .fill(.guides))
        case .track, .impact: (role, part, group) = (.tracks, .fill, .fill(.guides))
        case .handoff: (role, part, group) = (.transition, .transition, nil)
        case .scene: (role, part, group) = (.particles, .scene, nil)
        case .sung(let kind): (role, part, group) = (kind.isLineWide ? .particles : .sung, .sung, .sung(kind.family))
        case .transition, .beam, .emitter:
            (role, part, group, hasExit) = (.transition, .transition, nil, true)
            if case .transition(let cut) = item.value { keywords += [cut.help(isExit: false), cut.help(isExit: true)] }
        }
        let target = Destination(role: role, row: .part(part), group: group, hasExit: hasExit) { choice, exit in
            choice.selectEffect(item.value, exit: exit)
        }
        return Entry(id: item.id, title: item.title, subtitle: item.groupTitle, groupTitle: part.rawValue, themeBucket: item.themeBucket,
                     keywords: keywords + [role.rawValue], value: target)
    }
}

extension KaraokeAnimationChoice {
    mutating func selectFill(_ mode: KaraokeFillMode) {
        let before = animation.fillEffect
        fillMode = mode
        animation.guideChanged(from: before)
    }

    fileprivate mutating func selectEffect(_ effect: KaraokeSearchCatalog.Effect, exit: Bool) {
        switch effect {
        case .signature(let kind):
            if animation[signature: kind] == nil { animation[signature: kind] = .init(kind) }
        case .style(let style):
            var fx = animation[signature: .elementalForce] ?? KaraokeSignatureFX(.elementalForce)
            fx.setElement(style)
            animation[signature: .elementalForce] = fx
        case .foodAnimal(let kind):
            if animation[foodAnimal: kind] == nil { animation[foodAnimal: kind] = .init(kind) }
        case .thematic(let kind):
            if animation[thematic: kind] == nil { animation[thematic: kind] = .init(kind) }
        case .scene(let kind): animation.setScene(kind)
        case .sung(let kind):
            if animation[sung: kind] == nil { animation[sung: kind] = .init(kind) }
        case .movement(let movement):
            selectFill(.bouncingBallGuide)
            animation.setGuide(\.movement, movement)
        case .track(let track):
            selectFill(.bouncingBallGuide)
            animation.setGuideTrack(track)
        case .impact(let impact):
            selectFill(.bouncingBallGuide)
            if animation.guideMotion?.impact.kind != impact { animation.setBounceImpact(impact) }
        case .handoff(let mode):
            var line = animation.lineTransition ?? .init()
            line.handoffMode = mode
            animation.lineTransition = line
        case .transition, .beam, .emitter:
            var line = animation.lineTransition ?? .init()
            var cut = KaraokeWholeLineTransition.hyperBeamSweep
            if case .transition(let kind) = effect { cut = kind }
            if case .beam(let palette) = effect { line.beamPalette = palette }
            if case .emitter(let source) = effect { line.emitter = source }
            if exit { line.exitTransition = cut } else { line.entryTransition = cut }
            animation.lineTransition = line
        }
    }
}
