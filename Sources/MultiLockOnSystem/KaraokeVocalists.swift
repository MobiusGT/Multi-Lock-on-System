import AppKit
import MultiLockOnSystemKit

// MARK: - 19j Several vocalists in a Song Block

extension AppModel {
    /// Changes the vocalists of a song in one step. The song is drawn with them when someone asks for it, as with other lyrics.
    @discardableResult
    func changeVocalists(_ id: UUID, of episode: UUID, name: String, undoManager: UndoManager?, _ change: (inout KaraokeVocalistCast) -> Void) -> Bool {
        changeKaraokeSong(id, of: episode, name: name, undoManager: undoManager) { song in
            let before = song
            var cast = song.cast ?? KaraokeVocalistCast()
            change(&cast)
            guard cast != song.cast, !(song.cast == nil && cast == KaraokeVocalistCast()) else { return }
            if cast.profiles.isEmpty { return song.removeVocalists() }
            song.cast = cast
            guard !song.hasVocalists else { return }
            // Nobody sings, so the song looks as it did without vocalists.
            song = before
            if before.hasVocalists { song.removeVocalists() }
            let isStale = song.needsReapply
            song.cast = cast
            song.needsReapply = isStale
        }
    }

    /// The characters of the show, for new vocalists.
    func songCharacters(of episode: UUID) -> [CharacterSheetEntry] {
        guard let job = fetchJob(uid: episode) else { return [] }
        return (seriesPreset(for: job)?.characterSheet.characters ?? []).filter { !$0.canonicalName.isEmpty }
    }

    /// Adds a vocalist with a color and a sign that no other one has. A character keeps the color that its dialogue has.
    func addVocalist(_ role: KaraokeVocalistRole, as character: CharacterSheetEntry? = nil, to id: UUID, of episode: UUID, undoManager: UndoManager?) {
        guard let song = karaokeSong(id, of: episode) else { return }
        changeVocalists(id, of: episode, name: "Add Vocalist", undoManager: undoManager) { cast in
            guard cast.profiles.count < KaraokeVocalistCast.maxProfiles else { return }
            var profile = KaraokeVocalistStyleProfile.next(in: cast.profiles, role: role, name: character?.canonicalName ?? "", characterID: character?.id, base: song.look())
            if let hex = character?.dialogueStyleOverride?.primaryColorHex, CharacterDialogueStyleOverride.parseColor(hex) != nil { profile.style.primaryHex = hex }
            cast.profiles.append(profile)
        }
    }

    // MARK: Who sings what

    /// The lines of a song that may change, and a word about those that are locked.
    private func openLines(_ lines: Set<UUID>, in song: ImportedKaraokeBlock, of episode: UUID) -> (open: [UUID], locked: Int) {
        let locks = songLocks(song, of: episode), own = song.lines.map(\.id).filter(lines.contains), open = own.filter { locks[$0]?.isTextLocked != true }
        return (open, own.count - open.count)
    }

    /// Gives whole lines to some singers. Two of them sing together. Lines with locked text stay as they are.
    @discardableResult
    func assignVocalists(_ singers: [UUID], to lines: Set<UUID>, in id: UUID, of episode: UUID, undoManager: UndoManager?) -> Bool {
        guard let song = karaokeSong(id, of: episode) else { return false }
        let (open, locked) = openLines(lines, in: song, of: episode)
        let isChanged = changeVocalists(id, of: episode, name: singers.isEmpty ? "Remove Singer" : "Choose Singer", undoManager: undoManager) { $0.assign(singers, to: open) }
        if locked > 0 { subReviewTools.songs.message = .init(text: locked == 1 ? "1 line is locked in Sub Review and stays as it is." : "\(locked) lines are locked in Sub Review and stay as they are.", isError: open.isEmpty) }
        return isChanged
    }

    /// Gives syllables of one line to other singers than the rest of it.
    @discardableResult
    func assignVocalists(_ singers: [UUID], toSyllables places: Range<Int>, of line: UUID, in id: UUID, of episode: UUID, undoManager: UndoManager?) -> Bool {
        guard let song = karaokeSong(id, of: episode) else { return false }
        guard !openLines([line], in: song, of: episode).open.isEmpty else {
            subReviewTools.songs.message = .init(text: "This line is locked in Sub Review.", isError: true)
            return false
        }
        return changeVocalists(id, of: episode, name: "Choose Singer", undoManager: undoManager) { $0.assign(singers, toSyllables: places, of: line) }
    }

    /// Takes the singers from the `Name` field of the script, for lines that have nobody yet.
    func assignVocalistsByName(in id: UUID, of episode: UUID, undoManager: UndoManager?) {
        guard let song = karaokeSong(id, of: episode) else { return }
        let open = Set(openLines(Set(song.lines.map(\.id)), in: song, of: episode).open)
        var count = 0
        changeVocalists(id, of: episode, name: "Choose Singers by Name", undoManager: undoManager) { count = $0.assignByActor(song.lines.filter { open.contains($0.id) }) }
        subReviewTools.songs.message = .init(
            text: count == 0 ? "No other line has the name of a vocalist." : "\(count) \(count == 1 ? "line has" : "lines have") a singer from the script now. Draw the song to see it.")
    }

    // MARK: Presets of songs

    /// Gives a song the vocalists and the script of a saved preset, and draws it when that says how. Lines keep the singers that are still there.
    func useSongPreset(_ preset: KaraokeAnimationPreset, for id: UUID, of episode: UUID, undoManager: UndoManager?) {
        guard var song = karaokeSong(id, of: episode), let extras = preset.extras, extras.isForSongs else { return }
        if !extras.vocalists.isEmpty {
            var cast = song.cast ?? KaraokeVocalistCast()
            let known = Set(cast.profiles.map { $0.name.lowercased() })
            for profile in extras.vocalists where !known.contains(profile.name.lowercased()) && cast.profiles.count < KaraokeVocalistCast.maxProfiles {
                var profile = profile
                // The preset can be used in many songs.
                if cast.profile(profile.id) != nil { profile.id = UUID() }
                cast.profiles.append(profile)
            }
            // One with the same name gets the look of the preset.
            for profile in extras.vocalists {
                guard let place = cast.profiles.firstIndex(where: { $0.name.lowercased() == profile.name.lowercased() }) else { continue }
                (cast.profiles[place].style, cast.profiles[place].fill, cast.profiles[place].templates) = (profile.style, profile.fill, profile.templates)
            }
            song.cast = cast
        }
        subReviewTools.animations.pins.noteUse(of: preset.name)
        guard extras.templates.isEmpty else {
            song.removeChoreography()
            song.adoptTemplates(extras.templates)
            return makeEffect(of: song, for: episode, name: preset.name, undoManager: undoManager)
        }
        changeVocalists(id, of: episode, name: "Add Vocalists", undoManager: undoManager) { if let cast = song.cast { $0 = cast } }
    }

    /// Keeps the vocalists, the script and the choreography of a song as a preset for other shows. No lyric goes into it.
    /// - Returns: The name of the preset.
    @discardableResult
    func saveSongPreset(of id: UUID, in episode: UUID, undoManager: UndoManager?) -> String? {
        guard let song = karaokeSong(id, of: episode), song.cast?.profiles.isEmpty == false || !song.templates.isEmpty else { return nil }
        let shelf = subReviewTools.animations, name = shelf.freeName("\(song.name) Style")
        let vocalists = (song.cast?.profiles ?? []).map { profile in
            var profile = profile
            profile.characterID = nil
            return profile
        }
        shelf.put(KaraokeAnimationPreset(
            name: name, animation: KaraokeAnimation(choreography: song.choreography), extras: KaraokePresetExtras(vocalists: vocalists, templates: song.templates)
        ), undoManager: undoManager)
        subReviewTools.songs.message = .init(text: "Saved as “\(name)”. Find it under Custom in the Karaoke Library.")
        return name
    }

    // MARK: Can it be read

    /// Measures how bright the video is behind the lyrics of a song, at the moment that the preview shows.
    func checkSongPicture(_ id: UUID, of episode: UUID) async {
        guard let song = karaokeSong(id, of: episode), karaokePreviewPlayer.isFileLoaded, !karaokePreviewPlayer.isPreviewMode else { return }
        let ms = karaokePreviewPlayer.currentPlayheadMs(), engine = karaokePreviewPlayer.engine
        guard let image = try? await engine.captureFrame(atMs: Double(ms), includeSubtitles: false) else {
            subReviewTools.songs.message = .init(text: "Couldn’t read the picture at \(ClassicTimeField.text(ms)).", isError: true)
            return
        }
        let luminance = await BackgroundIO.run { KaraokePicture.luminance(of: image, behind: song.lyricBox(song.startMs...max(song.startMs, song.endMs))) }
        guard !Task.isCancelled, let luminance else { return }
        subReviewTools.songs.pictures[id] = .init(ms: ms, luminance: luminance)
    }

    // MARK: The place of a song

    /// Why a song may not be moved. All of its rows move together, so one line with locked text keeps it in its place.
    func placementLock(of song: ImportedKaraokeBlock, in episode: UUID) -> String? {
        Self.placementLock(of: song, songLocks(song, of: episode))
    }

    static func placementLock(of song: ImportedKaraokeBlock, _ locks: [UUID: CueLockFlags]) -> String? {
        let locked = song.lines.count { locks[$0.id]?.isTextLocked == true }
        return locked == 0 ? nil : "\(locked == 1 ? "1 line is" : "\(locked) lines are") locked in Sub Review, so \(song.name) stays in its place."
    }

    /// Moves a song in the picture, in one step. Its rows only need to be drawn again for another space between them.
    @discardableResult
    func placeKaraokeSong(_ id: UUID, of episode: UUID, at placement: KaraokeBlockPlacement, undoManager: UndoManager?) -> Bool {
        guard let song = karaokeSong(id, of: episode) else { return false }
        if let reason = placementLock(of: song, in: episode) {
            subReviewTools.songs.message = .init(text: reason, isError: true)
            return false
        }
        var moved = song
        moved.place(placement)
        guard moved != song, subReviewTools.songs.working == nil else { return false }
        guard moved.needsReapply, !song.needsReapply, moved.canReapply else {
            return changeKaraokeSong(id, of: episode, name: "Move Song", undoManager: undoManager) { $0 = moved }
        }
        makeEffect(of: moved, for: episode, name: "Move Song", undoManager: undoManager)
        return true
    }

    // MARK: Kanji

    /// Where the kanji of the Kanji Timer go.
    enum KanjiTarget: Hashable {
        /// The line of kanji that is sung at the same time.
        case line(UUID)
        /// A new line at the other edge of the picture.
        case newLine
        /// In the place of the romaji.
        case source
    }

    /// Gives a line its kanji with their times and readings, in one step.
    @discardableResult
    func setSongKanji(_ karaoke: CueKaraoke, from source: UUID, to target: KanjiTarget, in id: UUID, of episode: UUID, undoManager: UndoManager?) -> Bool {
        guard let song = karaokeSong(id, of: episode) else { return false }
        let changed: UUID? = switch target {
        case .line(let line): line
        case .source: source
        case .newLine: nil
        }
        if let changed, !(songLocks(song, of: episode)[changed] ?? []).isEmpty {
            subReviewTools.songs.message = .init(text: "This line is locked in Sub Review.", isError: true)
            return false
        }
        return changeKaraokeSong(id, of: episode, name: "Time Kanji", undoManager: undoManager) { song in
            if let changed { song.setKanji(karaoke, line: changed, from: source) } else { song.addKanji(karaoke, to: source) }
        }
    }
}

/// The part of a picture behind the lyrics.
nonisolated enum KaraokePicture {
    /// - Parameter box: In parts of the picture, from 0 to 1. Nil for its lowest quarter, where lyrics usually are.
    static func luminance(of image: CGImage, behind box: CGRect?) -> Double? {
        let whole = CGRect(x: 0, y: 0, width: 1, height: 1), part = (box ?? CGRect(x: 0, y: 0.75, width: 1, height: 0.25)).intersection(whole) // grid: ok parts of a picture
        guard !part.isNull, part.width > 0, part.height > 0 else { return nil }
        let pixels = CGRect(x: part.minX * CGFloat(image.width), y: part.minY * CGFloat(image.height), width: part.width * CGFloat(image.width), height: part.height * CGFloat(image.height)).integral
        guard let cut = image.cropping(to: pixels) else { return nil }
        // Small, so every pixel stands for many. The mean of the brightness is all that counts.
        let width = min(160, cut.width), height = max(1, min(90, cut.height)), bitmap = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let isDrawn = bytes.withUnsafeMutableBytes { buffer in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: bitmap
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(cut, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return isDrawn ? KaraokeReadability.averageLuminance(bgra: bytes) : nil
    }
}
