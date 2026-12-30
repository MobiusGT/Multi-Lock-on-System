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
        /// 21c: turns the effect off, or puts a setting of one back to its default.
        let clear: Apply?
        var resetTo: String? = nil
        var addsRecipe = false
        var sungPackID: String?

        @MainActor func atCapacity(in choice: KaraokeAnimationChoice) -> Bool {
            guard let sungPackID else { return addsRecipe && choice.animation.customRecipes.count >= KaraokeCustomEffectRecipe.maxRecipes }
            let effects = choice.animation.packSungFX
            return effects.count >= KaraokePackSungFX.maxPerAnimation && !effects.contains { $0.id == sungPackID }
        }

        /// Whether a choice has it already, so using it would change nothing.
        @MainActor func isOn(in choice: KaraokeAnimationChoice, exit: Bool = false) -> Bool {
            if let sungPackID { return choice.animation.packSungFX.contains { $0.id == sungPackID } }
            guard !addsRecipe, let apply else { return false }
            var copy = choice
            apply(&copy, exit)
            return copy == choice
        }

        /// Whether a click can take it back. A default stays, because clearing it changes nothing.
        @MainActor func canClear(in choice: KaraokeAnimationChoice, exit: Bool = false) -> Bool {
            guard let clear, isOn(in: choice, exit: exit) else { return false }
            var copy = choice
            clear(&copy, exit)
            return copy != choice
        }
    }

    static let entries: [Entry] = makeEntries()

    @MainActor private static func makeEntries() -> [Entry] {
        var entries = KaraokeSearchCatalog.effects.map { effect($0) }
        @MainActor func add(_ title: String, _ role: Role, _ part: Part?, _ group: Group? = nil, _ help: String = "", resetTo: String? = nil, clear: Apply? = nil, apply: Apply? = nil) {
            let section = part?.rawValue ?? KaraokeAudioReactiveEditor.title
            let location = group?.title ?? section
            let target = Destination(role: role, row: part.map(Row.part) ?? .sound, group: group, hasExit: false, apply: apply, clear: clear, resetTo: resetTo)
            entries.append(.init(id: "\(section).\(location).\(title)", title: title, subtitle: location, groupTitle: section,
                                 themeBucket: .packs, keywords: [help, role.rawValue], value: target))
        }
        for kind in KaraokeSignatureFXKind.allCases where kind.category == .iconic || kind.category == .creative || kind == .driveParticleSurge || kind == .rotateDown360 {
            let usual = KaraokeSignatureFX(kind).option
            for option in kind.options {
                let target = Destination(role: .sung, row: .part(.signature), group: .signature(kind.category), hasExit: false, apply: { choice, _ in
                    choice.selectEffect(.signature(kind), exit: false)
                    choice.animation[signature: kind]?.setOption(option)
                }, clear: { choice, _ in if let usual { choice.animation[signature: kind]?.setOption(usual) } }, resetTo: usual?.title)
                entries.append(.init(id: "option.\(kind.rawValue).\(option.rawValue)", title: option.title, subtitle: kind.title,
                                     groupTitle: kind.category.title, themeBucket: .iconic, keywords: [kind.title], value: target))
            }
        }
        for kind in KaraokeLineEffect.allCases {
            add(kind.title, .entry, .entrance, .entrance(kind.category), kind.help(isExit: false), clear: { choice, _ in choice.animation.entrances[kind] = nil }) { choice, _ in
                if choice.animation.entrances[kind] == nil { choice.animation.entrances[kind] = .init() }
            }
            add(kind.title, .entry, .exit, .exit(kind.category), kind.help(isExit: true), clear: { choice, _ in choice.animation.exits[kind] = nil }) { choice, _ in
                if choice.animation.exits[kind] == nil { choice.animation.exits[kind] = .init() }
            }
        }
        for mode in KaraokeFillMode.allCases {
            add(mode.title, .sung, .fill, .fill(mode.category), mode.help, resetTo: KaraokeAnimationChoice.defaultFill.title,
                clear: { choice, _ in choice.selectFill(KaraokeAnimationChoice.defaultFill) }) { choice, _ in
                choice.selectFill(mode)
            }
        }
        let classicBall = Destination(role: .guide, row: .part(.fill), group: .fill(.guides), hasExit: false, apply: { choice, _ in
            choice.animation.setGuideEnabled(true)
            choice.animation.setGuideIcon(nil)
        }, clear: { choice, _ in
            choice.animation.setGuideEnabled(false)
        })
        entries.append(.init(
            id: "guide.classicBall", title: "Classic Ball", subtitle: "Bounce Guide", groupTitle: "Guide Icon",
            themeBucket: .packs, keywords: ["Bouncing Ball", "bounce", "guide", "hop", "ball", KaraokeFillMode.bouncingBallGuide.help, Role.guide.rawValue],
            value: classicBall
        ))
        for mode in GradientMode.allCases {
            let usual = KaraokeGradientConfig(stops: []).mode
            add(mode.title, .sung, .fill, .fill(.gradients), mode.help, resetTo: usual.title, clear: { choice, _ in choice.animation.gradient?.mode = usual }) { choice, _ in
                if choice.animation.gradient == nil, let palette = KaraokeGradientPalette.builtIn.first {
                    choice.animation.gradient = KaraokeGradientConfig(palette)
                }
                choice.animation.gradient?.mode = mode
            }
        }
        for beat in KaraokeBeatEffect.allCases {
            add(beat.title, .sung, .beat, .beat(beat.category), beat.help, clear: { choice, _ in choice.animation.beats[beat] = nil }) { choice, _ in
                if choice.animation.beats[beat] == nil { choice.animation.beats[beat] = .init() }
            }
        }
        for kind in PopReturnVariant.allCases {
            add(kind.title, .sung, .beat, .beat(.popReturn), kind.help, clear: { choice, _ in choice.animation.popReturn = nil }) { choice, _ in
                choice.animation.popReturn = .init(kind, choice.animation.popReturn?.amount ?? .init())
            }
        }
        for kind in GlowOutlineVariant.allCases {
            add(kind.title, .sung, .beat, .beat(.glowOutline), kind.help, clear: { choice, _ in choice.animation.glowOutline = nil }) { choice, _ in
                choice.animation.glowOutline = .init(kind, choice.animation.glowOutline?.amount ?? .init())
            }
        }
        for kind in PopOffStructure.allCases {
            add(kind.title, .sung, .beat, .beat(.popOff), kind.help, clear: { choice, _ in choice.animation.popOff = nil }) { choice, _ in
                if choice.animation.popOff == nil { choice.animation.popOff = PopOffFallConfig(structure: kind) }
                else { choice.animation.popOff?.structure = kind }
            }
        }
        for kind in PopOffPhysics.allCases {
            let usual = PopOffFallConfig().physics
            add(kind.title, .sung, .beat, .beat(.popOff), kind.help, resetTo: usual.title, clear: { choice, _ in choice.animation.popOff?.physics = usual }) { choice, _ in
                if choice.animation.popOff == nil { choice.animation.popOff = PopOffFallConfig(structure: .detachOnly, physics: kind) }
                else { choice.animation.popOff?.physics = kind }
            }
        }
        for icon in KaraokeSearchCatalog.icons {
            let target = Destination(role: .guide, row: .part(.fill), group: .fill(.guides), hasExit: false, apply: { choice, _ in
                choice.animation.setGuideEnabled(true)
                if choice.animation.guideIcon != icon.value { choice.animation.setGuideIcon(icon.value) }
            }, clear: { choice, _ in choice.animation.setGuideEnabled(false) })
            entries.append(.init(id: icon.id, title: icon.title, subtitle: "Bounce Guide", groupTitle: icon.groupTitle,
                                 themeBucket: icon.themeBucket, keywords: icon.keywords, value: target))
        }
        for motion in KaraokeGuideMotionRow.parts {
            add(motion.title, .guide, .fill, .fill(.guides), motion.help, clear: { choice, _ in choice.animation.setGuide(motion.path, false) }) { choice, _ in
                choice.animation.setGuideEnabled(true)
                choice.animation.setGuide(motion.path, true)
            }
        }
        add(KaraokeFlutterDropEditor.title, .guide, .fill, .fill(.guides), KaraokeFlutterDropEditor.options.map(\.title).joined(separator: " "),
            clear: { choice, _ in choice.animation.setFlutterDrop(nil) }) { choice, _ in
            choice.animation.setGuideEnabled(true)
            if choice.animation.guideMotion?.flutterDrop == nil { choice.animation.setFlutterDrop(.init()) }
        }
        for shape in KaraokeParticleShape.allCases {
            add(shape.title, .particles, .particles, .shape(shape.category), clear: { choice, _ in choice.animation.particles = nil }) { choice, _ in
                KaraokeAnimationEffects.setShape(&choice, shape)
                choice.animation.particles?.icon = nil
            }
        }
        for path in KaraokeParticlePath.allCases {
            let usual = KaraokeParticleLayer().path
            add(path.title, .particles, .particles, .path(path.category), path.help, resetTo: usual.title, clear: { choice, _ in choice.animation.particles?.path = usual }) { choice, _ in
                if choice.animation.particles == nil { KaraokeAnimationEffects.setShape(&choice, .sparkle) }
                choice.animation.particles?.path = path
            }
        }
        for kind in BackdropPopVariant.allCases {
            add(kind.title, .particles, .backdrop, .backdrop(kind.category), kind.help, clear: { choice, _ in choice.animation.backdrop = nil }) { choice, _ in
                KaraokeAnimationEffects.setBackdrop(&choice, kind)
            }
        }
        for shape in KaraokeBackdropShape.allCases {
            add(shape.title, .particles, .backdrop, nil, "Backdrop Shape", resetTo: BehindSyllableBackdrop().shape.title, clear: { choice, _ in choice.clearBackdropShape() }) { choice, _ in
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

    nonisolated static func packEntry(_ item: KaraokePackSearchItem) -> Entry {
        let effect = KaraokeSearchCatalog.effect(for: item)
        switch item.value {
        case .sungFX(let spec): return packDestination(item, effect, .sung, "Pack Sung FX", sungPackID: spec.id)
        case .transition: return packDestination(item, effect, .transition, "Pack Transition")
        case .handoff: return packDestination(item, effect, .transition, "Pack Handoff")
        case .guide: return packDestination(item, effect, .guide, "Pack Guide")
        case .movement: return packDestination(item, effect, .guide, "Pack Movement")
        case .trail: return packDestination(item, effect, .tracks, "Pack Trail")
        case .recipe: return packDestination(item, effect, .particles, "Pack Recipe", addsRecipe: true)
        }
    }

    nonisolated private static func packDestination(_ item: some KaraokeSearchableItem, _ effect: KaraokeSearchCatalog.Effect,
                                                    _ role: Role, _ label: String, addsRecipe: Bool = false, sungPackID: String? = nil) -> Entry {
        let row: Row = sungPackID != nil ? .part(.sung) : addsRecipe ? .customStudio : .part(role == .transition ? .transition : .fill)
        let hasExit = if case .packTransition = effect { true } else { false }
        let target = Destination(role: role, row: row, group: nil, hasExit: hasExit, apply: { choice, exit in
            choice.selectEffect(effect, exit: exit)
        }, clear: { choice, exit in choice.clearEffect(effect, exit: exit) }, addsRecipe: addsRecipe, sungPackID: sungPackID)
        return Entry(id: "pack." + item.id, title: item.title, subtitle: item.groupTitle.isEmpty ? label : item.groupTitle,
                     groupTitle: label, themeBucket: item.themeBucket, value: target)
    }

    private static func effect(_ item: KaraokeSearchCatalog.EffectItem) -> Entry {
        let role: Role, part: Part, group: Group?
        var hasExit = false
        var resetTo: String?
        var keywords = item.keywords
        switch item.value {
        case .signature(let kind):
            (role, part, group) = (.sung, .signature, .signature(kind.category))
            keywords.append(kind.help)
        case .style:
            resetTo = KaraokeAnimationChoice.defaultElement.title
            (role, part, group) = (.elements, .signature, .signature(.creative))
        case .foodAnimal(let kind): (role, part, group) = (.sung, .foodAnimal, .foodAnimal(kind.category))
        case .thematic(let kind): (role, part, group) = (.sung, .thematic, kind.category.map(Group.thematic))
        case .packSungFX(let spec): return packDestination(item, item.value, .sung, "Pack Sung FX", sungPackID: spec.id)
        case .packTransition: return packDestination(item, item.value, .transition, "Pack Transition")
        case .packHandoff: return packDestination(item, item.value, .transition, "Pack Handoff")
        case .packGuide: return packDestination(item, item.value, .guide, "Pack Guide")
        case .packMovement: return packDestination(item, item.value, .guide, "Pack Movement")
        case .packTrail: return packDestination(item, item.value, .tracks, "Pack Trail")
        case .packRecipe: return packDestination(item, item.value, .particles, "Pack Recipe", addsRecipe: true)
        case .movement:
            resetTo = KaraokeGuideMovement.classicHop.title
            (role, part, group) = (.guide, .fill, .fill(.guides))
        case .track, .impact: (role, part, group) = (.tracks, .fill, .fill(.guides))
        case .handoff: (role, part, group) = (.transition, .transition, nil)
        case .scene: (role, part, group) = (.particles, .scene, nil)
        case .sung(let kind): (role, part, group) = (kind.isLineWide ? .particles : .sung, .sung, .sung(kind.family))
        case .transition, .beam, .emitter:
            (role, part, group, hasExit) = (.transition, .transition, nil, true)
            if case .transition(let cut) = item.value { keywords += [cut.help(isExit: false), cut.help(isExit: true)] }
            else { resetTo = "the default" }
        }
        let target = Destination(role: role, row: .part(part), group: group, hasExit: hasExit, apply: { choice, exit in
            choice.selectEffect(item.value, exit: exit)
        }, clear: { choice, exit in choice.clearEffect(item.value, exit: exit) }, resetTo: resetTo)
        return Entry(id: item.id, title: item.title, subtitle: item.groupTitle, groupTitle: part.rawValue, themeBucket: item.themeBucket,
                     keywords: keywords + [role.rawValue], value: target)
    }
}

extension KaraokeAnimationChoice {
    /// 21c: a line always has a fill, so clearing one gives it this.
    static let defaultFill = KaraokeFillMode.instant

    static let defaultElement = KaraokeSignatureFX(.elementalForce).element

    mutating func resetElement() {
        animation[signature: .elementalForce]?.setElement(Self.defaultElement)
    }

    mutating func selectFill(_ mode: KaraokeFillMode) {
        if mode == .bouncingBallGuide {
            animation.setGuideEnabled(true)
            return
        }
        fillMode = mode
    }

    /// Transitions and pairs are kept with the choreography but have tabs of their own, so they stay.
    mutating func clearChoreography() {
        let (transition, paired) = (animation.lineTransition, animation.pairedTrackFX)
        animation.choreography = nil
        if let transition { animation.lineTransition = transition }
        if let paired { animation.pairedTrackFX = paired }
    }

    mutating func clearBackdropShape() {
        animation.backdrop?.icon = nil
        animation.backdrop?.shape = BehindSyllableBackdrop().shape
    }

    /// 21c: the same as the **None** tile of an effect. A setting of one goes back to its default.
    fileprivate mutating func clearEffect(_ effect: KaraokeSearchCatalog.Effect, exit: Bool) {
        switch effect {
        case .signature(let kind): animation[signature: kind] = nil
        case .style: resetElement()
        case .foodAnimal(let kind): animation[foodAnimal: kind] = nil
        case .thematic(let kind): animation[thematic: kind] = nil
        case .scene: animation.setScene(nil)
        case .sung(let kind): animation[sung: kind] = nil
        case .packSungFX(let spec): animation.removePackSungFX(id: spec.id)
        case .movement, .packMovement: animation.setGuide(\.movement, .classicHop)
        case .track, .packTrail: animation.setGuideTrack(.none)
        case .packGuide: animation.setGuideEnabled(false)
        case .packRecipe: break
        case .impact: animation.setBounceImpact(.none)
        case .handoff, .packHandoff, .packTransition, .transition, .beam, .emitter:
            guard var line = animation.lineTransition else { return }
            switch effect {
            case .handoff: line.handoffMode = .none
            case .packHandoff: line.packHandoff = nil
            case .packTransition:
                if exit { line.packExitTransition = nil } else { line.packEntryTransition = nil }
            case .beam: line.beamPalette = nil
            case .emitter: line.emitter = nil
            default: if exit { line.exitTransition = nil } else { line.entryTransition = nil }
            }
            animation.lineTransition = line
        }
    }

    mutating func selectEffect(_ effect: KaraokeSearchCatalog.Effect, exit: Bool) {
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
        case .packSungFX(let spec):
            if !animation.packSungFX.contains(where: { $0.id == spec.id }) { animation.togglePackSungFX(spec) }
        case .packGuide(let guide):
            animation.setGuideEnabled(true)
            if animation.guideIcon != guide.icon { animation.setGuideIcon(guide.icon) }
        case .packMovement(let spec): animation.setGuidePackMovement(spec)
        case .packTrail(let spec): animation.setGuidePackTrail(spec)
        case .packRecipe(let item):
            guard animation.customRecipes.count < KaraokeCustomEffectRecipe.maxRecipes else { return }
            animation.customRecipes.append(item.recipe.clamped())
        case .movement(let movement):
            animation.setGuideEnabled(true)
            animation.setGuide(\.movement, movement)
        case .track(let track):
            animation.setGuideEnabled(true)
            animation.setGuideTrack(track)
        case .impact(let impact):
            animation.setGuideEnabled(true)
            if animation.guideMotion?.impact.kind != impact { animation.setBounceImpact(impact) }
        case .packTransition(let pack):
            var line = animation.lineTransition ?? .init()
            if exit { line.packExitTransition = pack } else { line.packEntryTransition = pack }
            animation.lineTransition = line
        case .packHandoff(let pack):
            var line = animation.lineTransition ?? .init()
            line.packHandoff = pack
            animation.lineTransition = line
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
