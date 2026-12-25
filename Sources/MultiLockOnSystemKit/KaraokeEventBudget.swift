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
        var animator = self, looks = looks
        // 19i: a line without them writes what it always did.
        if animation.choreography != nil || (Array(animation.entrances.keys) + Array(animation.exits.keys)).contains(where: \.isPassage) { animator.takeWays() }
        if animator.usesClips { animator.curtainFrame = curtain ?? curtainBox(looks: looks, pieces: layout.pieces) }
        // The shapes behind the syllables have the lowest layer for themselves.
        if hasBackdrop { looks = looks.map { look in Look(colors: look.colors, outline: look.outline, shadow: look.shadow, blur: look.blur, layer: look.layer + 1) } }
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
        var events = looks.map { look in
            let text = isSplit && !detail.isWhole && !(look.colors == nil && detail.hasWholeGlow) ? syllableEvents(layout.pieces, rows: layout.rows, look: look, escape: escape)
                : lineEvents(syllables, layout: layout, anchor: anchor, look: look, escape: escape)
            guard look.colors != nil, !detail.isWhole else { return text }
            // In the same layer, what comes first is below. The events of the glow keep to the text.
            return reflection(syllables, layout: layout, look: look, escape: escape) + echoes(layout.pieces, look: look, escape: escape) + text
                + copies(layout.pieces, rows: layout.rows, look: look, escape: escape) + ball(layout.pieces, look: look)
        }
        // Without room for the text alone, there is no need for the shapes.
        guard let place = looks.lastIndex(where: { $0.colors != nil }), detail.isLast || events.reduce(0, { $0 + $1.count }) <= eventLimit else { return events }
        var left = detail.isThin ? max(0, eventLimit - events.reduce(0) { $0 + $1.count }) : .max
        // Both kinds of shapes get their part.
        let behind = backdropEvents(layout.pieces, look: looks[place], limit: detail.isThin && animation.particles != nil ? left / 2 : left)
        left = detail.isThin ? left - behind.count : left
        events[place] = behind + events[place] + particleEvents(layout.pieces, look: looks[place], limit: min(particleLimit, left))
        return events
    }
}
