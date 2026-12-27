import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19j The vocalists of a Song Block

/// Who sings in a song and what each of them looks like. The lyrics have a menu for who sings them, and the song changes on the video
/// when it is drawn again.
struct KaraokeSongVocalists: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let song: ImportedKaraokeBlock
    let episode: UUID
    @State private var isOpen = false
    /// The vocalist whose look is open.
    @State private var shown: UUID?
    @State private var speakerMappingRequest: EpisodeSpeakerAssignmentRequest?

    var body: some View {
        let cast = song.cast ?? KaraokeVocalistCast(), names = cast.profiles.map(\.name).joined(separator: ", ")
        FullRowDisclosure(
            "Vocalists", collapsedTitle: "Vocalists · \(names.isEmpty ? "None" : names)", help: "Give each singer a font, colors and effects of their own", isExpanded: $isOpen
        ) {
            VStack(alignment: .leading, spacing: Space.md) {
                if cast.profiles.isEmpty {
                    KaraokeSongNote("Add a vocalist for each voice of the song. Then choose who sings a lyric with the button beside it, also for single syllables or for several voices together.")
                }
                ForEach(cast.profiles) { profile in
                    KaraokeVocalistRow(
                        profile: profile, lineCount: lineCount(of: profile.id, in: cast), song: song, episode: episode,
                        isOpen: Binding(get: { shown == profile.id }, set: { shown = $0 ? profile.id : nil })
                    )
                }
                WrappingRow(spacing: Space.sm) {
                    addMenu(cast)
                    if !cast.profiles.isEmpty {
                        if song.lines.contains(where: { !$0.event.actor.isEmpty && cast.assignments[$0.id] == nil }) {
                            Button("Choose by Script Names", systemImage: "person.text.rectangle") { model.assignVocalistsByName(in: song.id, of: episode, undoManager: undoManager) }
                                .help("Lines whose Name field in the script is one of these vocalists get that singer. “Aki & Ren” gives a line to both (undo with ⌘Z)")
                        }
                        Button("Draw Song", systemImage: "wand.and.stars") { model.reapplyKaraokeSong(song.id, of: episode, undoManager: undoManager) }
                            .disabled(model.subReviewTools.songs.working != nil || !song.hasVocalists || !song.needsReapply)
                            .help("Draw every line in the look of its vocalist, in one step (undo with ⌘Z)")
                    }
                    if !cast.profiles.isEmpty || !song.templates.isEmpty {
                        Button("Save as Preset", systemImage: "square.and.arrow.down.on.square") { model.saveSongPreset(of: song.id, in: episode, undoManager: undoManager) }
                            .help("Keep these vocalists, the template and the choreography under Custom in the Karaoke Library, for other shows. Lyrics are not in it")
                    }
                    if episode != KaraokeSongShelf.looseEpisode && model.hasMOSSSpeakers(for: episode) {
                        Button("Map [Sxx] Speakers…", systemImage: "person.wave.2") {
                            speakerMappingRequest = EpisodeSpeakerAssignmentRequest(jobUID: episode)
                        }
                        .help("Map canonical MOSS [Sxx] speaker tags to Character Sheet entries or custom names across cues and Song Block vocalists (⌘Z)")
                    }
                }
                .controlSize(.small)
                if !cast.profiles.isEmpty {
                    settings(cast)
                    contrast(cast)
                }
            }
        }
        .sheet(item: $speakerMappingRequest) { request in
            EpisodeSpeakerAssignmentSheet(request: request, parentUndoManager: undoManager)
                .sheetCanvas()
        }
    }

    private func lineCount(of profile: UUID, in cast: KaraokeVocalistCast) -> Int {
        song.lines.count { line in cast.assignments[line.id].map { $0.singers.contains(profile) || $0.syllables.values.contains { $0.contains(profile) } } == true }
    }

    // MARK: New ones

    private func addMenu(_ cast: KaraokeVocalistCast) -> some View {
        let known = Set(cast.profiles.compactMap(\.characterID)), characters = model.songCharacters(of: episode).filter { !known.contains($0.id) }
        let presets = model.subReviewTools.animations.saved.filter { $0.extras?.isForSongs == true }
        func add(_ role: KaraokeVocalistRole, _ character: CharacterSheetEntry? = nil) { model.addVocalist(role, as: character, to: song.id, of: episode, undoManager: undoManager) }
        return Menu("Add Vocalist", systemImage: "plus") {
            Button("Vocalist") { add(.lead) }
            Button("Backing") { add(.backing) }
            Button("Chorus") { add(.chorus) }
            if !characters.isEmpty {
                Section("Character Sheet") { ForEach(characters) { character in Button(character.canonicalName) { add(.lead, character) } } }
            }
            if !presets.isEmpty {
                Section("From a Preset") { ForEach(presets) { preset in Button(preset.name) { model.useSongPreset(preset, for: song.id, of: episode, undoManager: undoManager) } } }
            }
        }
        .fixedSize()
        .disabled(cast.profiles.count >= KaraokeVocalistCast.maxProfiles || model.subReviewTools.songs.working != nil)
        .help("Add a voice of the song: a character of the show, a plain slot, or the vocalists of a saved preset (undo with ⌘Z)")
    }

    // MARK: All of them

    private func change(_ name: String, _ change: (inout KaraokeVocalistCast) -> Void) {
        model.changeVocalists(song.id, of: episode, name: name, undoManager: undoManager, change)
    }

    private func settings(_ cast: KaraokeVocalistCast) -> some View {
        WrappingRow(spacing: Space.md) {
            if cast.profiles.count > 1 {
                AdaptiveOptionPicker(
                    "Together", options: KaraokeUnisonLook.allCases, selection: Binding(get: { cast.unison }, set: { look in change("Change Unison Look") { $0.unison = look } }),
                    help: "What a lyric looks like that several vocalists sing together"
                ) { $0.title }
                .fixedSize()
            }
            Toggle("Signs", isOn: Binding(get: { cast.showsSymbols }, set: { isOn in change("Vocalist Signs") { $0.showsSymbols = isOn } }))
                .help("Put the sign of each vocalist in front of what they sing, so nobody has to tell the colors apart")
            Toggle("Rows for Duets", isOn: Binding(get: { cast.hasLanes }, set: { isOn in change("Rows for Duets") { $0.hasLanes = isOn } }))
                .help("Lyrics that are sung at the same time get a row each, and can be read a moment before and after. Lines of one row never overlap")
            if cast.hasLanes {
                lead("Lead-In", cast.leadInMs, help: "How long before it is sung a line is on screen, when its row is free") { value in change("Change Lead-In") { $0.leadInMs = value } }
                lead("Lead-Out", cast.leadOutMs, help: "How long after it was sung a line stays on screen, when its row is free") { value in change("Change Lead-Out") { $0.leadOutMs = value } }
            }
        }
        .toggleStyle(.checkbox)
        .controlSize(.small)
    }

    private func lead(_ title: String, _ ms: Int, help: String, _ set: @escaping (Int) -> Void) -> some View {
        Stepper(value: Binding(get: { ms }, set: { set($0) }), in: KaraokeVocalistCast.leadRange, step: 50) {
            Text("\(title) \(ms) ms")
                .monospacedDigit()
        }
        .fixedSize()
        .help(help)
    }

    // MARK: Can it be read

    private func contrast(_ cast: KaraokeVocalistCast) -> some View {
        let picture = model.subReviewTools.songs.pictures[song.id], findings = KaraokeReadability.findings(for: cast, frame: picture?.luminance)
        return VStack(alignment: .leading, spacing: Space.xs) {
            WrappingRow(spacing: Space.sm) {
                Button("Check Contrast on This Frame", systemImage: "circle.lefthalf.filled") { Task { await model.checkSongPicture(song.id, of: episode) } }
                    .disabled(model.karaokePreviewPlayer.loadedVideoURL == nil)
                    .help(model.karaokePreviewPlayer.loadedVideoURL == nil ? "Attach a video to check the colors on a picture of it"
                        : "Compare the brightness of each vocalist with the picture behind the lyrics that the preview shows now")
                if picture != nil {
                    Button("Check Any Picture") { model.subReviewTools.songs.pictures[song.id] = nil }
                        .buttonStyle(.link)
                        .help("Check against black, gray and white again")
                }
                Text(picture.map { "Without color, on the picture at \(ClassicTimeField.text($0.ms))" } ?? "Without color, on black, gray and white")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .controlSize(.small)
            if findings.isEmpty {
                KaraokeSongNote("Every vocalist can be read, and told apart by brightness\(cast.showsSymbols ? " or sign" : "").")
            } else {
                ForEach(findings) { KaraokeSongNote($0.message, isWarning: true) }
            }
        }
    }
}

extension KaraokeUnisonLook {
    var title: String {
        switch self {
        case .splitColors: "Colors of All"
        case .chorusStyle: "Style of the Chorus"
        }
    }
}

// MARK: - One vocalist

/// Two dots: the color of a vocalist, and what is left of it without color.
private struct KaraokeVocalistDot: View {
    let profile: KaraokeVocalistStyleProfile
    var showsGray = false

    var body: some View {
        HStack(spacing: 2) {
            dot(profile.style.primaryHex)
            if showsGray, let gray = KaraokeReadability.gray(profile.style.primaryHex) { dot(gray) }
        }
        .accessibilityHidden(true)
    }

    private func dot(_ hex: String) -> some View {
        Circle()
            .fill(Color(cgColor: KaraokeThemeColors.color(hex)))
            .overlay { Circle().strokeBorder(Surface.hairline) }
            .frame(width: Space.md, height: Space.md)
    }
}

/// The name, the place in the show and the look of a vocalist. Each change is one undo step.
private struct KaraokeVocalistRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let profile: KaraokeVocalistStyleProfile
    let lineCount: Int
    let song: ImportedKaraokeBlock
    let episode: UUID
    @Binding var isOpen: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                KaraokeVocalistDot(profile: profile, showsGray: true)
                    // In the middle of the letters beside it.
                    .alignmentGuide(.firstTextBaseline) { $0.height - 1 }
                    .help("The color of \(profile.name), and the same without color")
                FullRowDisclosure(
                    "\(profile.symbol.map { $0.text + " " } ?? "")\(profile.name) · \(profile.role.title) · \(lineCount) \(lineCount == 1 ? "line" : "lines")",
                    help: "Show the name, colors and effects of \(profile.name)", isExpanded: $isOpen
                ) { EmptyView() }
                Menu("Lines of \(profile.name)", systemImage: "text.badge.plus") {
                    Button("Sings Every Line") { assign(song.lines) }
                    Button("Sings Lines Without a Singer") { assign(song.lines.filter { song.cast?.assignments[$0.id]?.isEmpty != false }) }
                }
                .labelStyle(.iconOnly)
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Give many lyrics to \(profile.name) at once. Lines with locked text stay as they are (undo with ⌘Z)")
                Button("Remove \(profile.name)", systemImage: "trash", role: .destructive) {
                    model.changeVocalists(song.id, of: episode, name: "Remove Vocalist", undoManager: undoManager) { $0.remove(profile.id) }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Take \(profile.name) out of the song. Their lines get the look of the song (undo with ⌘Z)")
            }
            if isOpen { editor.padding(.leading, Space.xl) }
        }
    }

    private func assign(_ lines: [ImportedKaraokeLine]) {
        model.assignVocalists([profile.id], to: Set(lines.filter(\.isTimed).map(\.id)), in: song.id, of: episode, undoManager: undoManager)
    }

    private func change(_ name: String, _ change: (inout KaraokeVocalistStyleProfile) -> Void) {
        model.changeVocalists(song.id, of: episode, name: name, undoManager: undoManager) { cast in
            guard let place = cast.profiles.firstIndex(where: { $0.id == profile.id }) else { return }
            change(&cast.profiles[place])
        }
    }

    private func rename(_ name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        change("Rename Vocalist") { ($0.name, $0.style.name) = (name, name) }
    }

    // MARK: The look

    private var editor: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            WrappingRow(spacing: Space.md) {
                KaraokeDraftField(title: "Vocalist Name", text: profile.name, help: "The name of this vocalist (undo with ⌘Z)", commit: rename)
                    .frame(width: LayoutMetric.stageEditorMinWidth / 2)
                character
                AdaptiveOptionPicker("Part", options: KaraokeVocalistRole.allCases, selection: Binding(get: { profile.role }, set: { role in change("Change Part") { $0.role = role } }), help: "What this voice does in the song. The Chorus can be the look of everything that is sung together") { $0.title }
                    .fixedSize()
                AdaptiveOptionPicker(
                    "Sign", options: [nil] + KaraokeVocalistSymbol.allCases.map(Optional.some), selection: Binding(get: { profile.symbol }, set: { symbol in change("Change Sign") { $0.symbol = symbol } }),
                    help: "Shown in front of what this vocalist sings while Signs is on"
                ) { $0?.text ?? "None" }
                .fixedSize()
            }
            KaraokeFontEditor(style: Binding(get: { profile.style }, set: { style in change("Change Vocalist Font") { $0.style = style } }))
            WrappingRow(spacing: Space.md) {
                shade("Sung", \.primaryHex, help: "Syllables that were sung")
                shade("Next", \.secondaryHex, help: "Syllables that come next")
                shade("Outline", \.outlineHex, help: "The edge of every letter")
                Toggle("Glow", isOn: Binding(get: { profile.style.hasGlow }, set: { isOn in
                    change("Vocalist Glow") { ($0.style.glowHex, $0.style.glowSize) = isOn ? ($0.style.primaryHex, max(4, $0.style.glowSize)) : ("", 0) }
                }))
                .toggleStyle(.checkbox)
                .help("A soft light around the letters")
                if profile.style.hasGlow { shade("Glow Color", \.glowHex, help: "The color of the light around the letters") }
            }
            WrappingRow(spacing: Space.sm) {
                Button("Effects…", systemImage: "wand.and.sparkles") { model.subReviewTools.songs.dressing = .init(song: song.id, episode: episode, profile: profile.id) }
                    .help("Choose a preset, a gradient, a choreography or single effects for \(profile.name)")
                template
                Text(effects)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(effects)
            }
        }
        .controlSize(.small)
    }

    private var effects: String {
        if !profile.templates.isEmpty { return "A Lua template with \(profile.templates.count) \(profile.templates.count == 1 ? "row" : "rows") draws the lines that \(profile.name) sings alone" }
        let animation = profile.style.animation
        let name = model.subReviewTools.animations.preset(for: .init(fill: profile.fill, animation: animation))?.name
        return name ?? (animation.isEmpty ? "No movement, only the fill" : KaraokeAnimationPreset(name: "", animation: animation).summary)
    }

    @ViewBuilder
    private var character: some View {
        let characters = model.songCharacters(of: episode)
        if !characters.isEmpty {
            AdaptiveOptionPicker("Character", options: [nil] + characters.map { Optional($0.id) }, selection: Binding(get: { profile.characterID }, set: { id in
                change("Change Character") { profile in
                    profile.characterID = id
                    if let name = characters.first(where: { $0.id == id })?.canonicalName { (profile.name, profile.style.name) = (name, name) }
                }
            }), help: "The character of the Character Sheet who sings this") { id in characters.first { $0.id == id }?.canonicalName ?? "None" }
                .fixedSize()
        }
    }

    private func shade(_ title: String, _ path: WritableKeyPath<KaraokeStyle, String>, help: String) -> some View {
        KaraokeShadePicker(title: title, hex: profile.style[keyPath: path], help: "\(help) (undo with ⌘Z)") { hex in change("Change Vocalist Color") { $0.style[keyPath: path] = hex } }
    }

    /// 19j: a script draws a vocalist in place of the effects.
    private var template: some View {
        let presets = model.subReviewTools.animations.saved.filter { $0.extras?.templates.isEmpty == false }
        func use(_ rows: [KaraokeScriptEvent]) { change("Change Vocalist Template") { $0.templates = rows } }
        return Menu(profile.templates.isEmpty ? "Template: None" : "Template: Lua") {
            Button("None") { use([]) }
            ForEach(KaraokeTemplatePreset.allCases, id: \.self) { preset in
                Button(preset.title) { use(preset.templates(styles: [profile.name], primaryHex: profile.style.primaryHex, accentHex: model.subReviewTools.songs.template.accentHex)) }
            }
            if !song.templates.isEmpty { Button("The Template of This Song") { use(song.templates) } }
            if !presets.isEmpty { Section("From a Preset") { ForEach(presets) { preset in Button(preset.name) { use(preset.extras?.templates ?? []) } } } }
        }
        .fixedSize()
        .help("Let a Lua template draw the lines that \(profile.name) sings alone, in the sandbox. Effects draw all other lines (undo with ⌘Z)")
    }
}

/// A color. The panel for colors reports every shade on the way, so one that stays for a moment is one undo step.
struct KaraokeShadePicker: View {
    let title: String
    let hex: String
    let help: String
    let commit: @MainActor (String) -> Void
    @State private var draft: String?

    var body: some View {
        ColorPicker(title, selection: Binding(
            get: { KaraokeThemeColors.color(draft ?? hex) }, set: { draft = CharacterDialogueStyleOverride.hexString(from: ASSColor(cgColor: $0)) }
        ), supportsOpacity: false)
        .fixedSize()
        .help(help)
        .accessibilityValue(draft ?? hex)
        .task(id: draft) {
            guard let draft, draft != hex else { return }
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { settle() }
        }
        .onChange(of: hex) { draft = nil }
        // 20b: a color that was picked just before it closes counts too.
        .onDisappear(perform: settle)
    }

    private func settle() {
        guard let shade = draft, shade != hex else { return }
        draft = nil
        commit(shade)
    }
}

// MARK: - Who sings a lyric

/// The items of a menu that chooses singers. Each one is on or off, so two of them sing together.
private struct KaraokeSingerItems: View {
    let cast: KaraokeVocalistCast
    let singers: [UUID]
    let nobody: String
    let choose: ([UUID]) -> Void

    var body: some View {
        ForEach(cast.profiles) { profile in
            Toggle("\(profile.symbol.map { $0.text + " " } ?? "")\(profile.name)", isOn: Binding(get: { singers.contains(profile.id) }, set: { isOn in
                choose(isOn ? singers + [profile.id] : singers.filter { $0 != profile.id })
            }))
        }
        Divider()
        if cast.profiles.count > 1 { Button("Everyone Together") { choose(cast.profiles.filter { $0.role != .chorus || cast.profiles.count < 3 }.map(\.id)) } }
        Button(nobody) { choose([]) }
            .disabled(singers.isEmpty)
    }
}

extension KaraokeVocalistCast {
    /// `♦ Aki + ♥ Ren`
    fileprivate func names(of singers: [UUID]) -> String {
        let own = profiles(singers)
        return own.isEmpty ? "No Singer" : own.map { "\($0.symbol.map { $0.text + " " } ?? "")\($0.name)" }.joined(separator: " + ")
    }
}

/// Who sings a line.
struct KaraokeSingerMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let song: UUID
    let episode: UUID
    let line: ImportedKaraokeLine
    let isLocked: Bool

    var body: some View {
        if let block = model.karaokeSong(song, of: episode), let cast = block.cast, !cast.profiles.isEmpty, line.isTimed {
            let own = cast.assignments[line.id], singers = own?.singers ?? [], isMixed = own?.syllables.values.contains { !$0.isEmpty } == true
            let title = isMixed ? "Several" : cast.names(of: singers)
            Menu {
                KaraokeSingerItems(cast: cast, singers: singers, nobody: "No Singer") { model.assignVocalists($0, to: [line.id], in: song, of: episode, undoManager: undoManager) }
            } label: {
                Text(title)
                    .lineLimit(1)
            }
            .controlSize(.small)
            .fixedSize()
            .disabled(isLocked)
            .accessibilityLabel("Singer")
            .accessibilityValue(title)
            .help(isLocked ? "The text of this line is locked in Sub Review"
                : isMixed ? "Several vocalists sing parts of this line. Choose one here for all of it, or open its syllables to change a part (undo with ⌘Z)"
                : "Who sings this line. Choose two for a line that is sung together, or open its syllables to give a part to somebody else (undo with ⌘Z)")
        }
    }
}

/// The syllables of a line with who sings them, below its sound.
struct KaraokeSyllableSingers: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let song: UUID
    let episode: UUID
    let line: ImportedKaraokeLine

    var body: some View {
        if let block = model.karaokeSong(song, of: episode), let cast = block.cast, !cast.profiles.isEmpty, line.isTimed {
            let syllables = line.karaoke.syllables, own = cast.assignments[line.id] ?? KaraokeVocalistAssignment(), isLocked = model.subReviewTools.songs.locks[line.id]?.isTextLocked == true
            VStack(alignment: .leading, spacing: Space.xs) {
                KaraokeSlotNote("Who sings each syllable. Click one to give it, or all from there on, to somebody else.")
                WrappingRow(spacing: Space.xs) {
                    ForEach(Array(syllables.enumerated()), id: \.offset) { place, syllable in
                        // Kanji with several syllables are sung by one voice.
                        if syllable.joinsLast != true, !syllable.text.allSatisfy(\.isWhitespace) {
                            chip(place, syllable.text, singers: own.singers(ofSyllable: place), cast: cast, count: syllables.count, isLocked: isLocked)
                        }
                    }
                }
            }
        }
    }

    private func chip(_ place: Int, _ text: String, singers: [UUID], cast: KaraokeVocalistCast, count: Int, isLocked: Bool) -> some View {
        let names = cast.names(of: singers)
        func give(_ singers: [UUID], _ places: Range<Int>) { model.assignVocalists(singers, toSyllables: places, of: line.id, in: song, of: episode, undoManager: undoManager) }
        return Menu {
            Section("From Here On") { ForEach(cast.profiles) { profile in Button(cast.names(of: [profile.id])) { give([profile.id], place..<count) } } }
            Section("This Syllable") { KaraokeSingerItems(cast: cast, singers: singers, nobody: "As the Rest of the Line") { give($0, place..<(place + 1)) } }
        } label: {
            HStack(spacing: Space.xs) {
                ForEach(cast.profiles(singers)) { KaraokeVocalistDot(profile: $0) }
                Text(text.trimmingCharacters(in: .whitespaces))
            }
            .font(.callout)
            .padding(.horizontal, Space.sm)
            .padding(.vertical, 2)
            .background(Surface.card, in: Capsule())
            .overlay { Capsule().strokeBorder(Surface.hairline) }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(isLocked)
        .accessibilityLabel(text)
        .accessibilityValue(names)
        .help(isLocked ? "The text of this line is locked in Sub Review" : "\(names). Choose who sings this syllable (undo with ⌘Z)")
    }
}

// MARK: - The effects of a vocalist

/// The library for one vocalist, with a picture that moves in their colors. The song changes only with **Apply**, in one step.
struct KaraokeVocalistEffectsSheet: View {
    @Environment(\.undoManager) private var draftUndoManager
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let request: KaraokeSongShelf.VocalistRequest
    let undoManager: UndoManager?
    @State private var choice: KaraokeAnimationChoice?
    @State private var name = ""

    var body: some View {
        if let profile = model.karaokeSong(request.song, of: request.episode)?.cast?.profile(request.profile) {
            let choice = choice ?? KaraokeAnimationChoice(fill: profile.fill, animation: profile.style.animation), style = choice.dressing(profile.style)
            let colors = KaraokeColorPalette(of: style, particles: choice.animation.particles, backdrop: choice.animation.backdrop)
            let shown = Binding(get: { self.choice ?? choice }, set: { self.choice = $0 })
            let settle: @MainActor (KaraokeAnimationChoice) -> Void = { before in
                model.subReviewTools.animations.recordDraftChange(from: before, to: shown.wrappedValue, undoManager: draftUndoManager) { _, value in
                    shown.wrappedValue = value
                }
            }
            VStack(alignment: .leading, spacing: Space.lg) {
                Text("Effects of \(profile.name)")
                    .font(.headline)
                HStack(alignment: .top, spacing: Space.xl) {
                    VStack(alignment: .leading, spacing: Space.md) {
                        KaraokeBackdropStage(
                            scene: .sample(KaraokePreviewSample(KaraokeAnimationPreset(name: "Stage", fill: choice.fill, animation: choice.animation), palette: colors)), size: LayoutMetric.karaokeStage,
                            note: "A sample in the colors of \(profile.name)."
                        )
                        ScrollView {
                            KaraokeThemeColors(choice: shown, base: colors, video: nil, settle: settle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                    }
                    .frame(width: LayoutMetric.karaokeStage.width)
                    KaraokeAnimationLibraryView(choice: shown, name: $name, settle: settle)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .frame(height: Self.contentHeight)
                HStack(spacing: Space.sm) {
                    KaraokeAnimationNameRow(choice: choice, name: $name)
                    Spacer(minLength: Space.md)
                    Button("Cancel", role: .cancel) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                        .help("Close without a change (Esc)")
                    Button("Apply") {
                        apply(choice, to: profile)
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .help("Use it for everything that \(profile.name) sings. Then draw the song (undo with ⌘Z)")
                }
            }
            .padding(Space.xl)
            .frame(width: LayoutMetric.sheetSeries)
            .gridArea("vocalist-effects")
            .noInitialFocus()
        }
    }

    private static let contentHeight: CGFloat = 400

    private func apply(_ choice: KaraokeAnimationChoice, to profile: KaraokeVocalistStyleProfile) {
        model.subReviewTools.animations.noteUse(of: choice, named: name)
        model.changeVocalists(request.song, of: request.episode, name: "Vocalist Effects", undoManager: undoManager) { cast in
            guard let place = cast.profiles.firstIndex(where: { $0.id == profile.id }) else { return }
            var style = choice.dressing(cast.profiles[place].style).animated(choice.animation)
            style.name = profile.name
            // The effects draw the lines now, and not a script.
            (cast.profiles[place].style, cast.profiles[place].fill, cast.profiles[place].templates) = (style, choice.fill, [])
        }
    }
}
