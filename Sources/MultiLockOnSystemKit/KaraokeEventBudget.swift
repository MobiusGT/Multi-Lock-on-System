import CoreGraphics
import Foundation

// MARK: - 19h How much one line may draw

extension KaraokeAnimation {
    /// For all five slots together. More than this is more than libass draws in time.
    public static let maxEventsPerLine = 600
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
        if !animation.signatures.isEmpty { animator.pulses = layout.pieces.filter { $0.endCs > $0.startCs } }
        if animator.usesClips { animator.curtainFrame = curtain ?? curtainBox(looks: looks, pieces: layout.pieces) }
        // The shapes behind the syllables have the lowest layer for themselves.
        if hasBackdrop { looks = looks.map { look in Look(colors: look.colors, outline: look.outline, shadow: look.shadow, blur: look.blur, layer: look.layer + 1, tags: look.tags) } }
        var events: [[KaraokeAnimatedEvent]] = []
        for detail in Detail.ladder {
            animator.detail = detail
            events = animator.everything(syllables, layout: layout, anchor: anchor, looks: looks, escape: escape)
            if events.reduce(0, { $0 + $1.count }) <= eventLimit { break }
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
        var left = detail.isThin ? max(0, eventLimit - events.reduce(0) { $0 + $1.count }) : .max
        // 19t/19x: a stage, the scene behind it, thematic FX and the particles selected alongside them share one track allowance.
        let sharesShapes = animation.usesIconicArt || !animation.thematicFX.isEmpty
        let room = max(0, particleLimit - guides)
        // 19n: copies of the text come before every shape, because some effects are nothing without them.
        let frame = stageShapes(syllables, layout: layout, look: looks[place], limit: sharesShapes ? min(left, room) : left, escape: escape)
        left = detail.isThin ? left - frame.below.count - frame.above.count : left
        let ghosts = ghosts(pieces, rows: layout.rows, look: looks[place], limit: left, escape: escape)
        left = detail.isThin ? left - ghosts.below.count - ghosts.above.count : left
        if sharesShapes { left = min(left, max(0, room - frame.below.count - frame.above.count)) }
        let bounded = detail.isThin || sharesShapes
        let shared = bounded && (animation.particles != nil || hasBackdrop || !animation.foodAnimalFX.isEmpty || !animation.thematicFX.isEmpty)
        let drawn = signatureShapes(pieces, rows: layout.rows, look: looks[place], limit: shared ? left / 2 : left)
        if bounded { left = max(0, left - drawn.below.count - drawn.above.count) }
        // 19w: Food & Animal impact FX share the shape budget fairly.
        let themedRoom = bounded && (animation.particles != nil || hasBackdrop || !animation.thematicFX.isEmpty) ? left / 2 : left
        let themed = foodAnimalFXEvents(pieces, rows: layout.rows, look: looks[place], limit: min(themedRoom, room))
        if bounded { left = max(0, left - themed.below.count - themed.above.count) }
        // 19x: Thematic Pack FX share the shape budget fairly within <= 400 bilingual shapes & <= 600 events/line.
        let thematicRoom = bounded && (animation.particles != nil || hasBackdrop) ? left / 2 : left
        let thematic = thematicFXEvents(pieces, rows: layout.rows, look: looks[place], limit: min(thematicRoom, room))
        if bounded { left = max(0, left - thematic.below.count - thematic.above.count) }
        // 19r: what the guide sets off as it lands. Together with the guide and its track it stays below the limit for shapes.
        let struck = landingEvents(pieces, look: looks[place], limit: min(room, bounded && (animation.particles != nil || hasBackdrop) ? left / 2 : left))
        if bounded { left = max(0, left - struck.below.count - struck.above.count) }
        // Both kinds of shapes get their part.
        let behind = backdropEvents(pieces, look: looks[place], limit: bounded && animation.particles != nil ? left / 2 : left)
        if bounded { left = max(0, left - behind.count) }
        events[place] = behind + frame.below + drawn.below + themed.below + thematic.below + struck.below + ghosts.below + events[place] + struck.above + ghosts.above + drawn.above + themed.above + thematic.above + frame.above
            + particleEvents(pieces, look: looks[place], limit: min(particleLimit, left))
        return events
    }
}
