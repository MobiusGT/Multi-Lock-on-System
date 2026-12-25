import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19d-2 The state of the animation library

/// How the syllables of a line fill with color, and how the line and its syllables move.
struct KaraokeAnimationChoice: Equatable, Sendable {
    var fill: KaraokeTagStyle = .kf
    var animation: KaraokeAnimation = .none

    func matches(_ preset: KaraokeAnimationPreset) -> Bool { preset.matches(fill: fill, animation: animation) }

    mutating func use(_ preset: KaraokeAnimationPreset) {
        fill = preset.fill ?? fill
        animation = preset.animation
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

    @ObservationIgnored private let defaults: UserDefaults?

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        saved = defaults?.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([KaraokeAnimationPreset].self, from: $0) } ?? []
    }

    // MARK: Combinations

    /// The combinations of the app, then the saved ones. A saved one with the name of another replaces it.
    var combinations: [KaraokeAnimationPreset] { open(KaraokeAnimationPreset.combos) + saved }
    /// One effect each.
    var singles: [KaraokeAnimationPreset] { open(KaraokeAnimationPreset.singles) }

    private func open(_ presets: [KaraokeAnimationPreset]) -> [KaraokeAnimationPreset] {
        presets.filter { preset in !saved.contains { $0.name == preset.name } }
    }

    /// 19d-3b: one of the app or a saved one. Nil when it was deleted.
    func preset(named name: String) -> KaraokeAnimationPreset? { (combinations + singles).first { $0.name == name } }

    func isSaved(_ name: String) -> Bool { saved.contains { $0.name == Self.trimmed(name) } }

    /// Whether there is a name, and something new to keep under it.
    func canSave(_ choice: KaraokeAnimationChoice, named name: String) -> Bool {
        let name = Self.trimmed(name)
        return !name.isEmpty && !saved.contains { $0.name == name && choice.matches($0) }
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
        let preset = KaraokeAnimationPreset(name: name, fill: choice.fill, animation: choice.animation)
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
    /// as they are. Without a fill, every line keeps its own.
    func setKaraokeAnimation(_ animation: KaraokeAnimation, fill: KaraokeTagStyle?, of lines: Set<UUID>, undoManager: UndoManager? = nil) {
        subReviewTools.style.animation = animation
        if let fill { subReviewTools.tagStyle = fill }
        restyle(lines, name: "Karaoke Animation", undoManager) { karaoke in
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
            choice: .init(fill: karaoke?.tagStyle ?? tools.tagStyle, animation: karaoke?.animation ?? tools.style.animation)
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
        karaoke?.tagStyle = draft.choice.fill
        karaoke?.animation = draft.choice.animation
        return karaoke
    }
}

// MARK: - The Karaoke page

extension AppModel {
    /// The same for every line of the song.
    var karaokeAnimationChoice: KaraokeAnimationChoice {
        get { KaraokeAnimationChoice(fill: karaokeRenderConfig.tagStyle, animation: karaokeRenderConfig.animation) }
        set {
            var config = karaokeRenderConfig
            (config.tagStyle, config.animation) = (newValue.fill, newValue.animation)
            karaokeRenderConfig = config
        }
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
        }
    }

    /// A fade and a wipe are complete at their start and end, so only their speed can change.
    var hasIntensity: Bool { self != .fade && self != .wipe }

    func help(isExit: Bool) -> String {
        switch self {
        case .fade: isExit ? "Turns transparent at the end" : "Appears out of nothing"
        case .blur: isExit ? "Goes out of focus" : "Comes into focus"
        case .tracking: isExit ? "The letters move apart at the end" : "The letters start close together and spread out"
        case .scale: isExit ? "Shrinks at the end" : "Grows to its size"
        case .slide: isExit ? "Moves out along the line" : "Moves in along the line"
        case .wipe: isExit ? "Closes like a curtain" : "Opens like a curtain"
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
        }
    }
}
