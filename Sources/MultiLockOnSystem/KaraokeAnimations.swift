import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19d-2 The state of the animation library

/// How the syllables of a line fill with color, and how the line and its syllables move.
struct KaraokeAnimationChoice: Equatable, Sendable {
    var fill: KaraokeTagStyle = .kf
    var animation: KaraokeAnimation = .none
    /// 19g: nil keeps the colors that each line has. Its shapes are then the ones of the preset.
    var palette: KaraokeColorPalette?

    /// 19g: the karaoke tag and what is on top of it, as one of six.
    var fillMode: KaraokeFillMode {
        get { KaraokeFillMode(tag: fill, effect: animation.fillEffect) }
        set { (fill, animation.fillEffect) = (newValue.tag, newValue.effect) }
    }

    /// 19g: chosen colors make no other preset of it.
    func matches(_ preset: KaraokeAnimationPreset) -> Bool {
        if let own = preset.palette, palette?.looks(like: own) != true { return false }
        return preset.matches(fill: fill, animation: animation)
            || palette.map { KaraokeAnimationPreset(name: "", fill: preset.fill, animation: $0.color(preset.animation)).matches(fill: fill, animation: animation) } == true
    }

    mutating func use(_ preset: KaraokeAnimationPreset) {
        fill = preset.fill ?? fill
        palette = preset.palette ?? palette
        animation = palette?.color(preset.animation) ?? preset.animation
    }

    /// 19g: other colors for the line and its shapes.
    /// - Parameter preset: What it looks like now. Without a palette its shapes get their own colors back.
    mutating func paint(_ palette: KaraokeColorPalette?, preset: KaraokeAnimationPreset? = nil) {
        self.palette = palette
        animation = palette?.color(animation) ?? preset?.animation ?? animation
    }
}

/// The saved combinations, and the one that someone tries out on the video of a line. Nothing here changes a line by itself.
@MainActor
@Observable
final class KaraokeAnimationShelf {
    static let key = "subReview.karaokeAnimations"

    /// What the lines of the sheet show on their video until it closes.
    struct Draft: Equatable {
        /// The lines that **Apply** changes. The ones with locked text are not among them.
        let lines: Set<UUID>
        var choice: KaraokeAnimationChoice
        /// 19d-3b: one with shapes in place of `choice`. It is not a look of the lines, so it makes a song block of them.
        var template: KaraokeTemplateChoice?
        /// Counts how often the line was asked to play. An entrance is over in a moment, and the video waits at the start of it.
        var plays = 0
    }

    private(set) var saved: [KaraokeAnimationPreset] {
        didSet { defaults?.set(try? JSONEncoder().encode(saved), forKey: Self.key) }
    }
    /// The lines that the sheet is open for. Their video belongs to the sheet for as long.
    var editing: SubReviewTools.LinesRequest? { didSet { if editing == nil { draft = nil } } }
    var draft: Draft?
    /// 19g: what the library shows of all this.
    let gallery = KaraokeGallery()
    /// 19g: the colors that someone chose for the Karaoke page in the library, and the ones that it had before.
    fileprivate var pagePalette: KaraokeColorPalette?
    @ObservationIgnored fileprivate var pageColors: KaraokeColorPalette?

    /// 19g: the pictures of the cards. The app gives them a folder.
    @ObservationIgnored var previews = KaraokePreviewThumbnailCache(layout: nil)
    @ObservationIgnored private let defaults: UserDefaults?

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        saved = defaults?.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([KaraokeAnimationPreset].self, from: $0) } ?? []
    }

    // MARK: Combinations

    /// The gallery and the other combinations of the app, then the saved ones. A saved one with the name of another replaces it.
    var combinations: [KaraokeAnimationPreset] { open(KaraokeAnimationPreset.curated + KaraokeAnimationPreset.combos) + saved }
    /// One effect each.
    var singles: [KaraokeAnimationPreset] { open(KaraokeAnimationPreset.singles) }

    /// Without the ones that a saved one replaces.
    func open(_ presets: [KaraokeAnimationPreset]) -> [KaraokeAnimationPreset] {
        presets.filter { preset in !saved.contains { $0.name == preset.name } }
    }

    /// 19d-3b: one of the app or a saved one. Nil when it was deleted.
    func preset(named name: String) -> KaraokeAnimationPreset? { (combinations + singles).first { $0.name == name } }

    func isSaved(_ name: String) -> Bool { saved.contains { $0.name == Self.trimmed(name) } }

    /// Whether there is a name, and something new to keep under it.
    func canSave(_ choice: KaraokeAnimationChoice, named name: String) -> Bool {
        let name = Self.trimmed(name)
        return !name.isEmpty && !saved.contains { $0.name == name && $0.palette == choice.palette && choice.matches($0) }
    }

    /// 19g: what a line has. Its colors count when a saved combination has the same ones.
    func choice(fill: KaraokeTagStyle, style: KaraokeStyle) -> KaraokeAnimationChoice {
        let palette = saved.lazy.compactMap(\.palette).first { $0.color(style) == style }
        return KaraokeAnimationChoice(fill: fill, animation: style.animation, palette: palette)
    }

    /// The combination that looks like this. With two of them, the one with this name.
    func preset(for choice: KaraokeAnimationChoice, named name: String = "") -> KaraokeAnimationPreset? {
        guard !choice.animation.isEmpty else { return nil }
        let alike = (combinations + singles).filter(choice.matches), name = Self.trimmed(name)
        return alike.first { $0.name == name } ?? alike.first
    }

    /// Keeps a combination under its name, in the place of one that has it already.
    func save(_ choice: KaraokeAnimationChoice, named name: String) {
        let name = Self.trimmed(name)
        guard !name.isEmpty else { return }
        let preset = KaraokeAnimationPreset(name: name, fill: choice.fill, animation: choice.animation, palette: choice.palette)
        if let place = saved.firstIndex(where: { $0.name == name }) { saved[place] = preset } else { saved.append(preset) }
    }

    /// Saves it once more, as a start for another one. Returns the name of the copy.
    func duplicate(_ choice: KaraokeAnimationChoice, named name: String) -> String {
        let name = Self.trimmed(name), taken = Set((KaraokeAnimationPreset.builtIn + saved).map(\.name))
        let copy = KaraokeAnimationPreset.copyName(of: name.isEmpty ? "Combination" : name, taken: taken)
        save(choice, named: copy)
        return copy
    }

    /// The ones of the app stay, and one that was replaced comes back.
    func delete(named name: String) { saved.removeAll { $0.name == Self.trimmed(name) } }

    private static func trimmed(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
}

// MARK: - The karaoke of lines

extension AppModel {
    /// Changes how the karaoke of the lines moves, in one step. The next timed lines move the same way. Lines with locked text stay
    /// as they are. Without a fill or a palette, every line keeps its own.
    func setKaraokeAnimation(
        _ animation: KaraokeAnimation, fill: KaraokeTagStyle?, palette: KaraokeColorPalette? = nil, of lines: Set<UUID>, undoManager: UndoManager? = nil
    ) {
        subReviewTools.style = (palette?.color(subReviewTools.style) ?? subReviewTools.style).animated(animation)
        if let fill { subReviewTools.tagStyle = fill }
        restyle(lines, name: "Karaoke Animation", undoManager) { karaoke in
            if let palette { karaoke.style = palette.color(karaoke.style) }
            karaoke.animation = animation
            if let fill { karaoke.tagStyle = fill }
        }
    }

    /// Opens the library for some lines. It starts with what the first one of them has. The menu bar works while it is open, so a
    /// second time does nothing.
    func editKaraokeAnimation(of lines: Set<UUID>) {
        guard subReviewTools.animations.editing == nil else { return }
        let cues = lines.compactMap { fetchCue(uid: $0) }.sorted { ($0.startMs, $0.index) < ($1.startMs, $1.index) }
        guard flushPendingCueEdits(), let first = cues.first(where: { $0.uid == selectedCueUID }) ?? cues.first else { return }
        let karaoke = first.karaoke ?? cues.lazy.compactMap(\.karaoke).first, tools = subReviewTools
        tools.animations.draft = .init(
            lines: Set(cues.filter { !$0.cueLocks.isTextLocked }.map(\.uid)),
            choice: tools.animations.choice(fill: karaoke?.tagStyle ?? tools.tagStyle, style: karaoke?.style ?? tools.style)
        )
        // 19d-3b: the last colors stay for the next template.
        if tools.songs.template == .init() { tools.songs.template.primaryHex = (karaoke?.style ?? tools.style).primaryHex }
        if karaokePipeline.defaultEffect == .template {
            tools.songs.template.preset = karaokePipeline.template
            tools.animations.draft?.template = tools.songs.template
        }
        tools.animations.editing = .init(lines: lines, jobUID: first.jobUID)
    }

    /// 19d-3b: the sung lines of the song that a line is in. A long pause or another section ends it.
    func sungLines(around uid: UUID) -> Set<UUID> {
        guard let cue = fetchCue(uid: uid) else { return [] }
        let section = cue.song.section
        let sung = fetchCues(for: cue.jobUID).filter { !$0.isNoise && ($0.uid == uid || (($0.song.isKaraoke || !$0.karaokeRaw.isEmpty) && $0.song.section == section)) }
            .sorted { $0.startMs < $1.startMs }
        guard let place = sung.firstIndex(where: { $0.uid == uid }) else { return [] }
        let isNext: (SubtitleCue, SubtitleCue) -> Bool = { $1.startMs - $0.endMs <= 30_000 }
        var first = place, last = place
        while first > 0, isNext(sung[first - 1], sung[first]) { first -= 1 }
        while last + 1 < sung.count, isNext(sung[last], sung[last + 1]) { last += 1 }
        return Set(sung[first...last].map(\.uid))
    }

    /// The syllables that the video of a line shows. While someone tries out an animation, a line without times gets even ones.
    func shownKaraoke(of cue: SubtitleCue) -> CueKaraoke? {
        guard let draft = subReviewTools.animations.draft, draft.lines.contains(cue.uid) else { return cue.karaoke }
        let timed = cue.karaoke.flatMap { $0.fits(cue.editedText) ? $0 : nil }, style = cue.karaoke?.style ?? subReviewTools.style
        var karaoke = timed ?? CueKaraoke(evenly: cue.editedText, durationMs: cue.endMs - cue.startMs, tagStyle: draft.choice.fill, style: style)
        if let palette = draft.choice.palette { karaoke?.style = palette.color(style) }
        karaoke?.tagStyle = draft.choice.fill
        karaoke?.animation = draft.choice.animation
        return karaoke
    }
}

// MARK: - The Karaoke page

extension AppModel {
    /// The same for every line of the song.
    var karaokeAnimationChoice: KaraokeAnimationChoice {
        get {
            let config = karaokeRenderConfig
            // A style that was chosen since then has colors of its own.
            let palette = subReviewTools.animations.pagePalette.flatMap { palette in
                var painted = config
                palette.color(&painted)
                return painted == config ? palette : nil
            }
            return KaraokeAnimationChoice(fill: config.tagStyle, animation: config.animation, palette: palette)
        }
        set {
            let shelf = subReviewTools.animations, old = karaokeAnimationChoice.palette
            var config = karaokeRenderConfig
            if newValue.palette != old {
                if old == nil { shelf.pageColors = karaokePageColors }
                (newValue.palette ?? shelf.pageColors)?.color(&config)
                shelf.pagePalette = newValue.palette
            }
            (config.tagStyle, config.animation) = (newValue.fill, newValue.animation)
            karaokeRenderConfig = config
        }
    }

    /// 19g: what the lines of the page look like.
    var karaokePageColors: KaraokeColorPalette {
        KaraokeColorPalette(of: karaokeRenderConfig.style(named: ""), particles: karaokeRenderConfig.animation.particles)
    }

    /// Makes one undo step of what changed since `before`, so a slider that was dragged is one step too.
    func keepKaraokeAnimation(from before: KaraokeAnimationChoice, undoManager: UndoManager?) {
        let video = karaokeVideoURL
        guard before != karaokeAnimationChoice, let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { [weak undoManager] model in
            // The song of another video has a look of its own.
            guard model.karaokeVideoURL == video else { return }
            let now = model.karaokeAnimationChoice
            model.karaokeAnimationChoice = before
            model.keepKaraokeAnimation(from: now, undoManager: undoManager)
        }
        undoManager.setActionName("Karaoke Animation")
    }

    /// Puts the script on the video of the Karaoke page, or takes it away while **Subtitle on Video** is off.
    func drawKaraokeScript() {
        let isOn = UserDefaults.standard.object(forKey: LineSubtitles.storageKey) as? Bool ?? true
        guard isOn, !karaokePreviewScript.isEmpty else { return karaokePreviewPlayer.clearLiveASSScript(slot: .primary) }
        karaokePreviewPlayer.setLiveASSScript(
            karaokePreviewScript, slot: .primary, projectFontDirectories: karaokeVideoURL.map { [$0.deletingLastPathComponent()] } ?? []
        )
    }
}

// MARK: - Words

extension KaraokeLineEffect {
    var title: String {
        switch self {
        case .fade: "Soft Fade"
        case .blur: "Focus Pull"
        case .tracking: "Tracking Expand"
        case .scale: "Scale Pop"
        case .slide: "Slide"
        case .wipe: "Curtain Wipe"
        case .splitCharStagger: "Letter Stagger"
        case .flip3D: "Flip Open"
        case .dropBounce: "Drop & Settle"
        case .typewriterReveal: "Typewriter"
        case .diagonalWipe: "Diagonal Wipe"
        case .splitHalfConverge: "Meet in the Middle"
        }
    }

    func help(isExit: Bool) -> String {
        switch self {
        case .fade: isExit ? "Turns transparent at the end" : "Appears out of nothing"
        case .blur: isExit ? "Goes out of focus" : "Comes into focus"
        case .tracking: isExit ? "The letters move apart at the end" : "The letters start close together and spread out"
        case .scale: isExit ? "Shrinks at the end" : "Grows to its size"
        case .slide: isExit ? "Moves out along the line" : "Moves in along the line"
        case .wipe: isExit ? "Closes like a curtain" : "Opens like a curtain"
        case .splitCharStagger: isExit ? "The letters leave one after the other" : "The letters rise into place one after the other"
        case .flip3D: isExit ? "Folds away from you" : "Unfolds toward you"
        case .dropBounce: isExit ? "Falls out of its place" : "Falls into place and gives a little"
        case .typewriterReveal: isExit ? "Goes away letter by letter" : "Appears letter by letter"
        case .diagonalWipe: isExit ? "Closes with a slanted edge" : "Opens with a slanted edge"
        case .splitHalfConverge: isExit ? "Both halves move apart" : "Both halves come from the sides and meet"
        }
    }
}

extension KaraokeBeatEffect {
    var title: String {
        switch self {
        case .pop: "Scale Pulse"
        case .glow: "Glow Surge"
        case .flash: "Color Flash"
        case .breathe: "Letter Breathe"
        case .tilt: "Gentle Tilt"
        case .dimUnsung: "Dim Unsung"
        case .fadeSung: "Fade Sung"
        case .hop: "Syllable Hop"
        case .elasticSquashStretch: "Elastic Squash"
        case .shakeJitter: "Shake"
        case .spin3D: "3D Spin"
        case .ghostAfterimage: "Afterimage"
        case .rainbowHueCycle: "Rainbow"
        }
    }

    var help: String {
        switch self {
        case .pop: "Each syllable grows for a moment while it is sung"
        case .glow: "Each syllable lights up while it is sung"
        case .flash: "Each syllable flashes in a bright color when it starts"
        case .breathe: "The letters of a syllable move apart and back"
        case .tilt: "Each syllable leans to one side and back"
        case .dimUnsung: "Syllables that come next are faint"
        case .fadeSung: "Syllables that were sung become faint"
        case .hop: "Each syllable jumps up and lands"
        case .elasticSquashStretch: "Each syllable is squashed and springs back"
        case .shakeJitter: "Each syllable trembles while it is sung"
        case .spin3D: "Each syllable turns around once. A strong one tumbles over"
        case .ghostAfterimage: "A blurred copy of each syllable grows and goes away"
        case .rainbowHueCycle: "Each syllable goes once through the colors of the rainbow"
        }
    }
}
