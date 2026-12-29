import CoreGraphics
import Foundation

// MARK: - 19h How much one line may draw

/// 20b: What one line of karaoke may draw, with all of its slots, texts and shapes together.
public enum KaraokeEventBudget {
    /// No line ever has more than this, so nothing can stop a player or this app. Shapes have no smaller limit of their own.
    public static let hardEventCeiling = 5_000
    /// Above this, mpv, IINA and VLC may drop frames, most of all in 4K. It is only a warning.
    public static let playbackWarningThreshold = 1_500

    public static func isHeavy(_ events: Int) -> Bool { events > playbackWarningThreshold }

    /// Divides `limit` so that nobody gets less than it wants while somebody else has more than that. What is left over goes to the first ones.
    static func shares(_ wanted: [Int], of limit: Int) -> [Int] {
        var shares = wanted.map { _ in 0 }, left = max(0, limit)
        let order = wanted.indices.sorted { (wanted[$0], $1) < (wanted[$1], $0) }
        for (place, number) in order.enumerated() {
            shares[number] = min(max(0, wanted[number]), left / (order.count - place))
            left -= shares[number]
        }
        return shares
    }

    /// Include each strand and landing in the guide share before allocating other effects.
    static func trailShares(_ trail: KaraokePackTrail, hops: [KaraokeGuideHopArc], limit: Int) -> [Int] {
        let wanted = hops.map { hop in
            if trail.renderStyle == .landingMarkers { return 1 }
            let slices = max(trail.density, hop.path.count - 1)
            let count = slices * trail.strands + (trail.landingBurst ? 1 : 0)
            return trail.loose ? min(KaraokeParticleLayer.maxPerSyllable, count) : count
        }
        return shares(wanted, of: limit)
    }

    /// The shapes of several effects on one syllable, in their order. Each effect keeps its first ones, which are the most important.
    static func fairly<Item>(_ effects: [[Item]], limit: Int = KaraokeParticleLayer.maxPerSyllable) -> [Item] {
        guard effects.reduce(0, { $0 + $1.count }) > limit else { return effects.flatMap(\.self) }
        // With more effects than shapes, each still has one.
        let effects = effects.filter { !$0.isEmpty }
        return zip(effects, shares(effects.map(\.count), of: max(limit, effects.count))).flatMap { $0.prefix($1) }
    }
}

extension KaraokeAnimation {
    /// For all five slots together.
    public static let maxEventsPerLine = KaraokeEventBudget.hardEventCeiling
    /// 19l: for `\blur`, in pixels of the script. mpv and IINA keep every blurred picture, and a wider one no longer fits into that.
    public static let maxBlur = 10.0
}

extension KaraokeLineAnimator {
    static func blurTag(_ size: Double) -> String { "\\blur\(pixels(min(KaraokeAnimation.maxBlur, size)))" }

    /// What a line with too many events goes without, step by step. Its text always stays.
    struct Detail: Equatable {
        /// At most, for one syllable or line.
        var bands = Int.max
        /// Whether shapes only get what the text leaves.
        var isThin = false
        /// Whether letters can move alone.
        var hasLetters = true
        /// Whether the glow below the line is one text.
        var hasWholeGlow = false
        /// Whether the line is one text, without anything that belongs to single syllables.
        var isWhole = false

        static let full = Self()
        /// First fewer bands, then fewer shapes, and only then a simpler text.
        static let ladder = [
            full, Self(bands: 8), Self(bands: 4), Self(bands: 4, isThin: true), Self(bands: 4, isThin: true, hasLetters: false),
            Self(bands: 1, isThin: true, hasLetters: false, hasWholeGlow: true), Self(bands: 1, isThin: true, hasLetters: false, hasWholeGlow: true, isWhole: true),
        ]

        /// Whether there is nothing left to go without.
        var isLast: Bool { isWhole }
    }

    // MARK: All of a line

    /// The events of every look of a line, from the lowest layer up, never more than `eventLimit`.
    func events(
        _ syllables: [KaraokeTimedText], layout: KaraokeLineLayout, anchor: Anchor, looks: [Look], curtain: CGRect? = nil, escape: (String) -> String = { $0 }
    ) -> [[KaraokeAnimatedEvent]] {
        var animator = self, looks = paired(looks)
        // 19i: a line without them writes what it always did.
        if animation.choreography != nil || (Array(animation.entrances.keys) + Array(animation.exits.keys)).contains(where: \.isPassage) { animator.takeWays() }
        // 19n: what the line does on each syllable, and which one comes when.
        // 20j: a syllable that leans away from the one beside it has to know when that is.
        if !animation.signatures.isEmpty || animation.sungFX.contains(where: \.kind.movesText) { animator.pulses = layout.pieces.filter { $0.endCs > $0.startCs } }
        if animator.usesClips { animator.curtainFrame = curtain ?? curtainBox(looks: looks, pieces: layout.pieces) }
        // The shapes behind the syllables have the lowest layer for themselves.
        // 20e: and so does a scene, also for the texts that it is not drawn with.
        // 20j: and so do the sung effects, whose shapes may be as large as the syllables beside them.
        // 21i: particles have one between them and the glow, see `KaraokeLayerOrder`.
        func raise(_ looks: [Look], by layers: Int = 1) -> [Look] {
            looks.map { look in Look(colors: look.colors, outline: look.outline, shadow: look.shadow, blur: look.blur, layer: look.layer + layers, tags: look.tags) }
        }
        looks = raise(looks, by: KaraokeLayerOrder.room(hasStage: hasBackdrop || hasSungShapes || (isOnStage ?? (animation.staged != nil)), hasParticles: drawsOverParticles))
        // 20n: and so do the drawings of a transition that runs while the line is sung, and those of a handoff, above all of those.
        animator.hasBackLayer = animator.handsOverBehind || animator.singsOverPack(layout.pieces, rows: layout.rows)
        if animator.hasBackLayer { looks = raise(looks) }
        var events: [[KaraokeAnimatedEvent]] = []
        for detail in Detail.ladder {
            animator.detail = detail
            events = animator.everything(syllables, layout: layout, anchor: anchor, looks: looks, escape: escape)
            if events.reduce(0, { $0 + $1.count }) <= eventLimit { break }
        }
        // 20e: the scene only gets what the rest of the line leaves, so it is the first to have less.
        if let place = looks.lastIndex(where: { $0.colors != nil }) {
            let scene = sceneEvents(layout, above: looks[place].layer, beside: events.reduce(0) { $0 + $1.count })
            events[place] = scene.below + events[place] + scene.above
        }
        return events
    }

    private func everything(
        _ syllables: [KaraokeTimedText], layout: KaraokeLineLayout, anchor: Anchor, looks: [Look], escape: (String) -> String
    ) -> [[KaraokeAnimatedEvent]] {
        // 19n: what is drawn around the syllables of a text that pans goes with it.
        let pieces = panned(layout.pieces)
        var guides = 0
        var events = looks.map { look in
            let text = isSplit && !detail.isWhole && !(look.colors == nil && detail.hasWholeGlow) ? syllableEvents(layout.pieces, rows: layout.rows, look: look, escape: escape)
                : lineEvents(syllables, layout: layout, anchor: anchor, look: look, escape: escape)
            guard look.colors != nil, !detail.isWhole else { return text }
            // In the same layer, what comes first is below. The events of the glow keep to the text.
            let guide = ball(pieces, look: look)
            guides += guide.count
            return reflection(syllables, layout: layout, look: look, escape: escape) + echoes(pieces, look: look, escape: escape) + text
                + copies(layout.pieces, rows: layout.rows, look: look, escape: escape) + guide
        }
        // Without room for the text alone, there is no need for the shapes.
        guard let place = looks.lastIndex(where: { $0.colors != nil }), detail.isLast || events.reduce(0, { $0 + $1.count }) <= eventLimit else { return events }
        // 20b: every shape of the line comes out of this one account, whichever effect draws it.
        var left = max(0, particleLimit - guides)
        if detail.isThin { left = min(left, max(0, eventLimit - events.reduce(0) { $0 + $1.count })) }
        // 19n: copies of the text come before every shape, because some effects are nothing without them.
        let frame = stageShapes(syllables, layout: layout, look: looks[place], limit: left, escape: escape)
        left = max(0, left - frame.below.count - frame.above.count)
        let ghosts = ghosts(pieces, rows: layout.rows, look: looks[place], limit: left, escape: escape)
        left = max(0, left - ghosts.below.count - ghosts.above.count)
        let hasCustom = animation.customRecipes.contains { !$0.emitters.isEmpty }
        let hasParticles = animation.particles != nil || hasCustom
        var waiting = [
            animation.signatures.contains(where: \.kind.hasShapes), !animation.foodAnimalFX.isEmpty, !animation.thematicFX.isEmpty, landsWithShapes,
            hasBackdrop, hasParticles, !animation.syllableSungFX.isEmpty,
        ].count(where: \.self)
        /// What the next kind of shapes may have. When there is not enough for all of them, each gets the same, and what it leaves goes to the others.
        func share(of isUsed: Bool) -> Int {
            guard isUsed else { return 0 }
            defer { waiting -= 1 }
            return detail.isThin ? left / max(1, waiting) : left
        }
        let drawn = signatureShapes(pieces, rows: layout.rows, look: looks[place], limit: share(of: animation.signatures.contains(where: \.kind.hasShapes)))
        left -= drawn.below.count + drawn.above.count
        let themed = foodAnimalFXEvents(pieces, rows: layout.rows, look: looks[place], limit: share(of: !animation.foodAnimalFX.isEmpty))
        left -= themed.below.count + themed.above.count
        let thematic = thematicFXEvents(pieces, rows: layout.rows, look: looks[place], limit: share(of: !animation.thematicFX.isEmpty))
        left -= thematic.below.count + thematic.above.count
        // 20j
        let sung = sungFXEvents(pieces, look: looks[place], limit: share(of: !animation.syllableSungFX.isEmpty), escape: escape)
        left -= sung.below.count + sung.above.count
        // 19r: what the guide sets off as it lands.
        let struck = landingEvents(pieces, look: looks[place], limit: share(of: landsWithShapes))
        left -= struck.below.count + struck.above.count
        let behind = backdropEvents(pieces, look: looks[place], limit: share(of: hasBackdrop))
        left -= behind.count
        let room = share(of: hasParticles)
        let particles = hasCustom ? recipeParticles(pieces, look: looks[place], limit: room) : particleEvents(pieces, look: looks[place], limit: room)
        events[place] = behind + frame.below + drawn.below + themed.below + thematic.below + sung.below + struck.below + ghosts.below + events[place] + struck.above + ghosts.above + drawn.above + themed.above + thematic.above + sung.above + frame.above
            + particles
        return events
    }
}
