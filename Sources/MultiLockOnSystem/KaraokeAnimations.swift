import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19d-2 The state of the animation library

/// How the syllables of a line fill with color, and how the line and its syllables move.
struct KaraokeAnimationChoice: Equatable, Sendable {
    var fill: KaraokeTagStyle = .kf
    var animation: KaraokeAnimation = .none
    /// 19g: nil keeps the colors that each line has. Its shapes are then the ones of the preset.
    var palette: KaraokeColorPalette?
    /// 19j: the font, the size and the edges of a saved preset. Nil keeps those that each line has.
    var look: KaraokeStyle?

    /// 19g: the karaoke tag and what is on top of it. 21g: completely independent of the bouncing guide.
    var fillMode: KaraokeFillMode {
        get { KaraokeFillMode(tag: fill, effect: animation.fillEffect) }
        set {
            if newValue == .bouncingBallGuide {
                animation.hasGuide = true
            } else {
                (fill, animation.fillEffect) = (newValue.tag, newValue.effect)
            }
        }
    }

    /// 19g: chosen colors make no other preset of it.
    func matches(_ preset: KaraokeAnimationPreset) -> Bool {
        if let own = preset.palette, palette?.looks(like: own) != true { return false }
        if let own = preset.extras?.style, look != own { return false }
        return preset.matches(fill: fill, animation: animation)
            || palette.map { KaraokeAnimationPreset(name: "", fill: preset.fill, animation: $0.color(preset.animation)).matches(fill: fill, animation: animation) } == true
    }

    mutating func use(_ preset: KaraokeAnimationPreset) {
        fill = preset.fill ?? fill
        palette = preset.palette ?? palette
        look = preset.extras?.style
        animation = palette?.color(preset.animation) ?? preset.animation
    }

    /// 19j: the style of a line with the font and the colors of this. The animation is not in it.
    func dressing(_ style: KaraokeStyle) -> KaraokeStyle {
        let dressed = look?.dressing(style) ?? style
        return palette?.color(dressed) ?? dressed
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
    }

    private(set) var saved: [KaraokeAnimationPreset]
    /// 19j: why the presets could not be read or kept, or what an import did.
    var message: KaraokeSongShelf.Message?
    /// 19j: the files that wait for **Import**.
    var importing: KaraokePresetImport?
    /// 19j: the saved preset whose details are open.
    var describing: KaraokePresetDetailsRequest?
    /// The lines that the sheet is open for. Their video belongs to the sheet for as long.
    var editing: SubReviewTools.LinesRequest? { didSet { if editing == nil { draft = nil } } }
    var draft: Draft?

    /// Keep intermediate choices in the sheet's history. Only Apply writes to the parent window.
    func recordDraftChange<Value: Equatable>(
        from before: Value, to after: Value, undoManager: UndoManager?,
        restore: @escaping @MainActor (KaraokeAnimationShelf, Value) -> Void
    ) {
        guard before != after, let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { [weak undoManager] shelf in
            restore(shelf, before)
            shelf.recordDraftChange(from: after, to: before, undoManager: undoManager, restore: restore)
        }
        undoManager.setActionName("Karaoke Animation")
    }

    /// 19g: what the library shows of all this.
    let gallery = KaraokeGallery()
    /// 19i: the presets with a star, and the ones that were used last.
    let pins: KaraokePins
    /// 19l: pictures that became icons.
    let icons = KaraokeIconShelf()
    // A shelf without a preset store belongs to an ephemeral window.
    @ObservationIgnored private var packLayout: ProjectStorageLayout?
    @ObservationIgnored private(set) lazy var packShelf = KaraokePackShelf(
        layout: packLayout ?? .init(baseURL: URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory))
    )
    /// 19g: the colors that someone chose for the Karaoke page in the library, and the ones that it had before.
    fileprivate var pagePalette: KaraokeColorPalette?
    @ObservationIgnored fileprivate var pageColors: KaraokeColorPalette?
    /// 19j: the same for the font.
    fileprivate var pageLook: KaraokeStyle?
    @ObservationIgnored fileprivate var pageFont: KaraokeStyle?

    /// 19g: the pictures of the cards. The app gives them a folder.
    @ObservationIgnored var previews = KaraokePreviewThumbnailCache(layout: nil)
    /// 20n-QA2: the pictures of the options under **Customize**. They stay in memory, because each of them is drawn in a moment.
    @ObservationIgnored var optionPictures = KaraokePreviewThumbnailCache(layout: nil, maxStills: 400)
    @ObservationIgnored private let defaults: UserDefaults?
    /// 19j: the file of the saved presets. Without one they are in the settings, as they were before.
    @ObservationIgnored private var files: KaraokeFileQueue<[KaraokeAnimationPreset]>?
    /// 20b: whether the file is still being read. What someone saves until then comes on top of it.
    @ObservationIgnored private(set) var isReading = false
    @ObservationIgnored private var arrived: [KaraokeAnimationPreset] = []
    @ObservationIgnored private var hasPendingPresetSave = false
    /// 22a: the fonts of the script on the video of the Karaoke page that were looked for last. Nil without a script.
    @ObservationIgnored fileprivate(set) var scriptFonts: KaraokeScriptFonts?

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        pins = KaraokePins(defaults: defaults)
        saved = defaults?.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([KaraokeAnimationPreset].self, from: $0) } ?? []
    }

    // MARK: 19j Where they are kept

    /// Reads the saved presets from their file, and moves those that are still in the settings into it. 20b: away from the main thread.
    func keep(in store: KaraokePresetStore) {
        packLayout = .init(baseURL: store.url.deletingLastPathComponent().deletingLastPathComponent())
        let queue = KaraokeFileQueue<[KaraokeAnimationPreset]> { try store.save($0) } report: { [weak self, defaults] error in
            // They stay in the settings until they are in the file.
            if error == nil { defaults?.removeObject(forKey: Self.key) }
            if let error { self?.message = .init(text: "Couldn’t save your karaoke presets. \(error.localizedDescription)", isError: true) }
        }
        (files, isReading) = (queue, true)
        queue.read({ try store.load() ?? [] }) { [weak self] found in
            guard let self else { return }
            isReading = false
            switch found {
            case .success(let presets): arrived = presets
            case .failure(let error):
                let folder = store.url.deletingLastPathComponent().path(percentEncoded: false)
                message = .init(text: "Couldn’t read your saved karaoke presets, so their file was put aside in \(folder). \(error.localizedDescription)", isError: true)
            }
            let own = saved
            if !arrived.isEmpty { saved = KaraokePresetLibrary.merge(own, into: arrived).presets }
            if !own.isEmpty || queue.isWaiting { queue.save(saved) }
        }
    }

    /// Every change of the saved presets goes through here: one `⌘Z` step, on its way to the file at once.
    func change(_ name: String, undoManager: UndoManager? = nil, _ make: (inout [KaraokeAnimationPreset]) -> Void) {
        let old = saved
        var new = old
        make(&new)
        guard new != old else { return }
        // What it said about the last change is over.
        (saved, message) = (new, nil)
        if let files { files.save(new) } else { saveInSettings() }
        let isEarly = isReading
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] shelf in
            // What came out of the file since then stays.
            shelf.change(name, undoManager: undoManager) { $0 = isEarly ? KaraokePresetLibrary.merge(old, into: shelf.arrived).presets : old }
        }
        undoManager?.setActionName(name)
    }

    private func saveInSettings() {
        do {
            defaults?.set(try JSONEncoder().encode(saved), forKey: Self.key)
            hasPendingPresetSave = false
        } catch {
            hasPendingPresetSave = true
            message = .init(text: "Couldn’t save your karaoke presets. \(error.localizedDescription)", isError: true)
        }
    }

    /// 19s: waits for the presets and icons that are not in their files yet, and tries again what failed, before a project archive is made.
    func flushPendingSaves() async throws {
        if let files { try await files.flush() } else if hasPendingPresetSave { saveInSettings() }
        try await icons.flushPendingSaves()
    }

    /// 20b: the same without another try, for the end of the app.
    func finishSaving() async {
        await files?.finish()
        await icons.finishSaving()
    }

    /// The packs that a saved preset belongs to, by their names.
    var packs: [String] { Set(saved.map(\.pack)).subtracting([""]).sorted { $0.localizedStandardCompare($1) == .orderedAscending } }

    func savedPreset(named name: String) -> KaraokeAnimationPreset? { saved.first { $0.name == Self.trimmed(name) } }

    /// A name that no preset has.
    func freeName(_ name: String) -> String {
        let taken = Set((KaraokeAnimationPreset.builtIn + saved).map(\.name))
        return taken.contains(name) ? KaraokeAnimationPreset.copyName(of: name, taken: taken) : name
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
        return !name.isEmpty && !saved.contains { $0.name == name && $0.palette == choice.palette && $0.extras?.style == choice.look && choice.matches($0) }
    }

    /// 19g: what a line has. Its colors count when a saved combination has the same ones.
    func choice(fill: KaraokeTagStyle, style: KaraokeStyle) -> KaraokeAnimationChoice {
        let palette = saved.lazy.compactMap(\.palette).first { $0.color(style) == style }, look = saved.lazy.compactMap(\.extras?.style).first { $0.dressing(style) == style }
        return KaraokeAnimationChoice(fill: fill, animation: style.animation, palette: palette, look: look)
    }

    /// The combination that looks like this. With two of them, the one with this name.
    func preset(for choice: KaraokeAnimationChoice, named name: String = "") -> KaraokeAnimationPreset? {
        guard !choice.animation.isEmpty else { return nil }
        let alike = (combinations + singles).filter(choice.matches), name = Self.trimmed(name)
        return alike.first { $0.name == name } ?? alike.first
    }

    /// Keeps a combination under its name, in the place of one that has it already. That one keeps its pack and its notes.
    func save(_ choice: KaraokeAnimationChoice, named name: String, undoManager: UndoManager? = nil) {
        let name = Self.trimmed(name)
        guard !name.isEmpty else { return }
        put(preset(of: choice, named: name, extras: savedPreset(named: name)?.extras), undoManager: undoManager)
    }

    private func preset(of choice: KaraokeAnimationChoice, named name: String, extras: KaraokePresetExtras?) -> KaraokeAnimationPreset {
        var extras = extras ?? KaraokePresetExtras()
        extras.style = choice.look
        return KaraokeAnimationPreset(name: name, fill: choice.fill, animation: choice.animation, palette: choice.palette, extras: extras)
    }

    /// 19j: a preset in the place of the one with its name, or of another one that it was before.
    func put(_ preset: KaraokeAnimationPreset, for old: String? = nil, undoManager: UndoManager? = nil) {
        change("Save Preset", undoManager: undoManager) { saved in
            if let place = saved.firstIndex(where: { $0.name == old ?? preset.name }) { saved[place] = preset } else { saved.append(preset) }
        }
        if let old, old != preset.name { pins.rename(old, to: preset.name) }
    }

    /// Saves it once more, as a start for another one. Returns the name of the copy.
    func duplicate(_ choice: KaraokeAnimationChoice, named name: String, undoManager: UndoManager? = nil) -> String {
        let name = Self.trimmed(name), copy = copyName(of: name)
        put(preset(of: choice, named: copy, extras: savedPreset(named: name)?.extras), undoManager: undoManager)
        return copy
    }

    /// 19j: a copy of a preset, with everything that it brings.
    @discardableResult
    func duplicate(_ preset: KaraokeAnimationPreset, undoManager: UndoManager? = nil) -> String {
        var copy = preset
        copy.name = copyName(of: preset.name)
        put(copy, undoManager: undoManager)
        return copy.name
    }

    private func copyName(of name: String) -> String {
        KaraokeAnimationPreset.copyName(of: name.isEmpty ? "Combination" : name, taken: Set((KaraokeAnimationPreset.builtIn + saved).map(\.name)))
    }

    /// The ones of the app stay, and one that was replaced comes back.
    func delete(named name: String, undoManager: UndoManager? = nil) {
        change("Delete Preset", undoManager: undoManager) { $0.removeAll { $0.name == Self.trimmed(name) } }
    }

    private static func trimmed(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
}

// MARK: - The karaoke of lines

extension AppModel {
    /// Changes how the karaoke of the lines moves, in one step. The next timed lines move the same way. Lines with locked text stay
    /// as they are. Without a fill or a palette, every line keeps its own.
    /// - Parameter look: The font and the edges of a preset. Nil leaves every line its own.
    func setKaraokeAnimation(
        _ animation: KaraokeAnimation, fill: KaraokeTagStyle?, palette: KaraokeColorPalette? = nil, look: KaraokeStyle? = nil, of lines: Set<UUID>,
        undoManager: UndoManager? = nil
    ) {
        let choice = KaraokeAnimationChoice(fill: fill ?? subReviewTools.tagStyle, animation: animation, palette: palette, look: look)
        subReviewTools.style = choice.dressing(subReviewTools.style).animated(animation)
        if let fill { subReviewTools.tagStyle = fill }
        subReviewTools.animations.noteUse(of: choice)
        // 19k: effects that follow the sound wait for it, so all of it is still one step.
        let follows = animation.needsSound && lines.contains { fetchCue(uid: $0)?.karaokeRaw.isEmpty == false }
        withKaraokeSound(of: lines, isNeeded: follows, includePitch: animation.needsPitch) { [weak self, weak undoManager] in
            self?.restyle(lines, name: "Karaoke Animation", undoManager) { karaoke, cue in
                karaoke.style = choice.dressing(karaoke.style)
                karaoke.animation = animation
                karaoke.sound = follows ? self?.knownKaraokeSound(of: cue, includePitch: animation.needsPitch) : nil
                if let fill { karaoke.tagStyle = fill }
            }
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
        shownKaraoke(cue.karaoke, of: cue.uid, text: cue.editedText, durationMs: cue.endMs - cue.startMs)
    }

    func shownKaraoke(_ own: CueKaraoke?, of line: UUID, text: String, durationMs: Int) -> CueKaraoke? {
        guard let draft = subReviewTools.animations.draft, draft.lines.contains(line) else { return own }
        let timed = own.flatMap { $0.fits(text) ? $0 : nil }, style = own?.style ?? subReviewTools.style
        var karaoke = timed ?? CueKaraoke(evenly: text, durationMs: durationMs, tagStyle: draft.choice.fill, style: style)
        karaoke?.style = draft.choice.dressing(style)
        karaoke?.tagStyle = draft.choice.fill
        karaoke?.animation = draft.choice.animation
        // 19k
        if draft.choice.animation.needsSound, let sound = fetchCue(uid: line).flatMap({ knownKaraokeSound(of: $0, includePitch: draft.choice.animation.needsPitch) }) { karaoke?.sound = sound }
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
            // 19j: and so has another font.
            let look = subReviewTools.animations.pageLook.flatMap { look in
                let style = config.style(named: look.name)
                return look.dressing(style) == style ? look : nil
            }
            return KaraokeAnimationChoice(fill: config.tagStyle, animation: config.animation, palette: palette, look: look)
        }
        set {
            let shelf = subReviewTools.animations, before = karaokeAnimationChoice, old = before.palette
            var config = karaokeRenderConfig
            if newValue.look != before.look {
                if before.look == nil { shelf.pageFont = config.style(named: "") }
                if let look = newValue.look ?? shelf.pageFont { config.apply(look.dressing(config.style(named: ""))) }
                shelf.pageLook = newValue.look
            }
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
        KaraokeColorPalette(of: karaokeRenderConfig.style(named: ""), particles: karaokeRenderConfig.animation.particles, backdrop: karaokeRenderConfig.animation.backdrop)
    }

    /// Makes one undo step of what changed since `before`, so a slider that was dragged is one step too.
    func keepKaraokeAnimation(from before: KaraokeAnimationChoice, undoManager: UndoManager?) {
        let video = karaokeVideoURL, track = karaokeCues.trackList.selection
        guard before != karaokeAnimationChoice, let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { [weak undoManager] model in
            // The song of another video has a look of its own.
            guard model.karaokeVideoURL == video, model.karaokeCues.trackList.selection == track else { return }
            let now = model.karaokeAnimationChoice
            model.karaokeAnimationChoice = before
            model.keepKaraokeAnimation(from: now, undoManager: undoManager)
        }
        undoManager.setActionName("Karaoke Animation")
    }

    /// Puts the script on the video of the Karaoke page, or takes it away while **Subtitle on Video** is off.
    /// - Returns: 22a: whether the fonts of the script are looked for. A script in other colors or with other effects has the ones of before.
    @discardableResult
    func drawKaraokeScript() -> Bool {
        let isOn = UserDefaults.standard.object(forKey: LineSubtitles.storageKey) as? Bool ?? true, player = karaokePreviewPlayer, shelf = subReviewTools.animations
        guard isOn, !karaokePreviewScript.isEmpty else {
            shelf.scriptFonts = nil
            player.clearLiveASSScript(slot: .primary)
            return false
        }
        let fonts = KaraokeScriptFonts(script: karaokePreviewScript, video: player.loadedVideoURL, isVideoLoaded: player.isFileLoaded), findsFonts = fonts != shelf.scriptFonts
        shelf.scriptFonts = fonts
        player.setLiveASSScript(
            karaokePreviewScript, slot: .primary, projectFontDirectories: karaokeVideoURL.map { [$0.deletingLastPathComponent()] } ?? [], findsFonts: findsFonts
        )
        return findsFonts
    }
}

/// 22a: what decides which font files a video needs for a script: the fonts of all its styles, those of the songs that were imported among
/// them, the `\fn` tags, and the video. It is read from the script and not from the settings, which can be ahead of it.
nonisolated struct KaraokeScriptFonts: Equatable, Sendable {
    let faces: Set<ASSFontInspector.Face>
    /// Columns take `@` fonts.
    let isVertical: Bool
    let tags: Set<String>
    let video: URL?
    /// The player forgets its fonts with the video.
    let isVideoLoaded: Bool

    init(script: String, video: URL?, isVideoLoaded: Bool) {
        let header = Self.header(of: script)
        faces = Self.faces(in: header)
        isVertical = header.contains(",@")
        tags = Self.fontTags(in: script)
        (self.video, self.isVideoLoaded) = (video, isVideoLoaded)
    }

    static func styleFaces(of script: String) -> Set<ASSFontInspector.Face> { faces(in: header(of: script)) }

    /// A script can have thousands of events, and its styles are in front of them.
    private static func header(of script: String) -> String {
        script.range(of: "[Events]", options: .literal).map { String(script[..<$0.lowerBound]) } ?? script
    }

    private static func faces(in header: String) -> Set<ASSFontInspector.Face> { Set(ASSFontInspector.styleFaces(in: header).map(\.face)) }

    private static func fontTags(in script: String) -> Set<String> {
        var script = script, names: Set<String> = []
        script.withUTF8 { bytes in
            var place = 0
            while place + 3 < bytes.count, let hit = memchr(bytes.baseAddress! + place, 0x5C, bytes.count - place) {
                place = bytes.baseAddress!.distance(to: hit.assumingMemoryBound(to: UInt8.self)) + 1
                guard place + 1 < bytes.count, bytes[place] == 0x66, bytes[place + 1] == 0x6E else { continue }
                // Up to the next tag, or the end of all tags.
                let name = bytes[(place + 2)...].prefix { $0 != 0x5C && $0 != 0x7D && $0 != 0x0A }
                names.insert(String(decoding: name, as: UTF8.self))
            }
        }
        return names
    }
}
