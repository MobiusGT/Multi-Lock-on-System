import AppKit
import MultiLockOnSystemKit
import UniformTypeIdentifiers

// MARK: - 19d-3b Songs with an effect of their own

/// One of the templates of the app with its two colors.
nonisolated struct KaraokeTemplateChoice: Equatable, Sendable {
    var preset = KaraokeTemplatePreset.sparkleTrail
    /// Fills what was sung.
    var primaryHex = KaraokeStyle().primaryHex
    /// Of the shapes.
    var accentHex = "#FFE08A"
}

/// The songs of the episodes, and what their cards show. They are saved with the karaoke of an episode. Nothing here changes one.
@MainActor
@Observable
final class KaraokeSongShelf {
    /// Of a video that was attached to the Karaoke page without an episode. Its songs are not saved.
    static let looseEpisode = UUID(uuid: (0x4B, 0x41, 0x52, 0x41, 0x4F, 0x4B, 0x45, 0, 0, 0, 0, 0, 0, 0, 0, 1))

    struct Message: Equatable {
        let text: String
        var isError = false
    }

    /// A lyric line on the waveform of the Karaoke page.
    struct LinePlace: Equatable {
        let song: UUID
        let line: UUID
    }

    struct VocalistRequest: Identifiable {
        let song: UUID
        let episode: UUID
        let profile: UUID
        var id: UUID { profile }
    }

    struct KanjiRequest: Identifiable {
        let song: UUID
        let episode: UUID
        /// The line in romaji or kana.
        let line: UUID
        var id: UUID { line }
    }

    struct Picture: Equatable {
        let ms: Int
        /// From 0 for black to 1 for white.
        let luminance: Double
    }

    struct CarryRequest: Identifiable {
        let song: UUID
        let episode: UUID
        var id: UUID { song }
    }

    private(set) var songs: [UUID: [ImportedKaraokeBlock]] = [:]
    /// Counts the changes, for views that draw a song and must not compare all of its rows.
    private(set) var revision = 0
    /// By the `id` of the song. Missing until it was counted.
    fileprivate(set) var summaries: [UUID: ImportedKaraokeSummary] = [:]
    /// What a template said when it was applied last.
    fileprivate(set) var notes: [UUID: [String]] = [:]
    /// Of the lyric lines, by their `id`.
    fileprivate(set) var locks: [UUID: CueLockFlags] = [:]
    /// The song that work is going on for. There is one at a time.
    private(set) var working: UUID?
    var message: Message?
    var selected: LinePlace?
    var carrying: CarryRequest?
    /// 19i: the song that the sheet for frame rates is open for.
    var resyncing: CarryRequest?
    /// The cards that are open. A song starts closed.
    var open: Set<UUID> = []
    /// For the next song.
    var template = KaraokeTemplateChoice()
    /// 19i: what the next chorus line gets.
    var chorus = KaraokeLineChoreography.usualChorus
    /// 19j: the vocalist whose effects are open in a sheet.
    var dressing: VocalistRequest?
    /// 19j: the line whose kanji get their times.
    var kanji: KanjiRequest?
    /// 19j: the song with handles on the video of the Karaoke page.
    var placing: UUID?
    /// 19j: how bright the video was behind a song when someone checked it last.
    var pictures: [UUID: Picture] = [:]

    /// 20n-QA2: the opening and ending as they are in Sub Review.
    let cues = KaraokeCueShelf()

    @ObservationIgnored private var task: Task<Void, Never>?

    func isLoaded(_ episode: UUID) -> Bool { songs[episode] != nil }

    func install(_ blocks: [ImportedKaraokeBlock], for episode: UUID) {
        songs[episode] = blocks
        revision &+= 1
        if let selected, !songs.values.contains(where: { $0.contains { $0.id == selected.song && $0.lines.contains { $0.id == selected.line } } }) {
            self.selected = nil
        }
    }

    /// Reads them from the disk again the next time.
    func forget(_ episode: UUID) {
        guard songs.removeValue(forKey: episode) != nil else { return }
        revision &+= 1
    }

    fileprivate func run(_ song: UUID, _ work: @escaping @MainActor () async -> Void) {
        guard working == nil else { return }
        (working, message) = (song, nil)
        task = Task { [weak self] in
            await work()
            guard !Task.isCancelled, let self else { return }
            (working, task) = (nil, nil)
        }
    }

    /// The song keeps the rows that it has.
    func stop() {
        task?.cancel()
        (working, task) = (nil, nil)
    }

    /// For tests.
    func finish() async { await task?.value }
}

// MARK: - Reading and saving

extension AppModel {
    /// The episode whose songs the Karaoke page shows.
    var karaokeSongEpisode: UUID { karaokeJobUID ?? KaraokeSongShelf.looseEpisode }

    func karaokeSongs(of episode: UUID) -> [ImportedKaraokeBlock] { subReviewTools.songs.songs[episode] ?? [] }

    func karaokeSong(_ id: UUID, of episode: UUID) -> ImportedKaraokeBlock? { karaokeSongs(of: episode).first { $0.id == id } }

    /// Reads the songs of an episode once.
    func loadKaraokeSongs(of episode: UUID) async {
        let shelf = subReviewTools.songs, store = zgmfxStore, files = sessionFiles
        guard !shelf.isLoaded(episode), episode != KaraokeSongShelf.looseEpisode else { return }
        let blocks = await BackgroundIO.run {
            // A change of a moment ago can still be on its way to the disk.
            files.sync {}
            return store.loadKaraokeState(jobUID: episode)?.importedBlocks ?? []
        }
        guard !Task.isCancelled, !shelf.isLoaded(episode) else { return }
        shelf.install(blocks, for: episode)
    }

    /// Counts what the songs consist of and looks for their fonts, away from the main thread.
    func readKaraokeSongs(of episode: UUID) async {
        let shelf = subReviewTools.songs, songs = karaokeSongs(of: episode), folders = songFontFolders(of: episode)
        refreshSongLocks(of: episode)
        guard !songs.isEmpty else { return }
        let summaries = await BackgroundIO.run {
            let fonts = SongFonts.read(folders)
            return songs.map { ($0.id, ImportedKaraokeSummary($0, fonts: fonts)) }
        }
        guard !Task.isCancelled else { return }
        for (id, summary) in summaries where shelf.summaries[id] != summary { shelf.summaries[id] = summary }
    }

    /// Every change of a song goes through here: one `⌘Z` step, saved at once.
    func setKaraokeSongs(_ songs: [ImportedKaraokeBlock], of episode: UUID, name: String, undoManager: UndoManager?) {
        let old = karaokeSongs(of: episode)
        guard songs != old else { return }
        putKaraokeSongs(songs, of: episode)
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.setKaraokeSongs(old, of: episode, name: name, undoManager: undoManager)
        }
        undoManager?.setActionName(name)
    }

    /// Without an undo step: for `setKaraokeSongs`, and for a checkpoint, which has one for all that it restores.
    func putKaraokeSongs(_ songs: [ImportedKaraokeBlock], of episode: UUID) {
        subReviewTools.songs.install(songs, for: episode)
        persistKaraokeSongs(of: episode)
        invalidateExportContext()
        if episode == karaokeSongEpisode { refreshKaraokeRender() }
        refreshSongLocks(of: episode)
    }

    /// 19g: what a checkpoint changes. A song stays as it is while a line of it is locked in Sub Review and would come back different.
    /// - Returns: Nil when nothing changes.
    func checkpointSongRestore(_ saved: [ImportedKaraokeBlock], of episode: UUID) -> CheckpointSongRestore? {
        let current = karaokeSongs(of: episode)
        let kept = current.filter { song in
            let locks = songLocks(song, of: episode)
            let lines = Dictionary(saved.flatMap(\.lines).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return song.lines.contains { line in
                guard let lock = locks[line.id] else { return false }
                guard let old = lines[line.id] else { return true }
                let isRetimed = old.karaoke != line.karaoke
                return !lock.permits(text: old.text != line.text, start: isRetimed || old.startMs != line.startMs, end: isRetimed || old.endMs != line.endMs)
            }
        }
        let ids = Set(kept.map(\.id)), names = Set(kept.map(\.name))
        let restored = Self.inOrder(saved.filter { !ids.contains($0.id) && !names.contains($0.name) } + kept)
        return restored == current ? nil : CheckpointSongRestore(previous: current, restored: restored)
    }

    private func persistKaraokeSongs(of episode: UUID) {
        guard episode != KaraokeSongShelf.looseEpisode else { return }
        markProjectEdited()
        if episode == karaokeJobUID, !isKaraokePersistenceSuspended { return persistKaraokeState() }
        let store = zgmfxStore, songs = karaokeSongs(of: episode)
        let save: @Sendable () throws -> Void = {
            // The lyrics of the Karaoke page are in the same file.
            var state = store.loadKaraokeState(jobUID: episode) ?? ZGMFXKaraokeState(rawLyrics: "", songStartMs: 0, songEndMs: 0)
            state.importedBlocks = songs.isEmpty ? nil : songs
            try store.saveKaraokeState(state, jobUID: episode, isActive: false)
        }
        guard Store.isOverridden else { return sessionFiles.async { try? save() } }
        do { try save() } catch { subReviewTools.songs.message = .init(text: error.localizedDescription, isError: true) }
    }

    // MARK: Locks

    /// A lyric line has the locks of the same line in Sub Review.
    func songLocks(_ song: ImportedKaraokeBlock, of episode: UUID) -> [UUID: CueLockFlags] {
        guard episode != KaraokeSongShelf.looseEpisode else { return [:] }
        return song.locks(from: fetchCues(for: episode).filter { !$0.cueLocks.isEmpty }.map {
            .init(text: $0.editedText, startMs: $0.startMs, endMs: $0.endMs, locks: $0.cueLocks, pauseBeforeMs: $0.karaoke?.pauseBeforeMs ?? 0, cueID: $0.uid)
        })
    }

    private func refreshSongLocks(of episode: UUID) {
        let locks = karaokeSongs(of: episode).reduce(into: [UUID: CueLockFlags]()) { $0.merge(songLocks($1, of: episode)) { $0.union($1) } }
        if subReviewTools.songs.locks != locks { subReviewTools.songs.locks = locks }
    }

    // MARK: The video

    /// Where the fonts of a video lie that nobody installed: beside it, as an export looks for them too.
    private func songFontFolders(of episode: UUID) -> [URL] {
        let path = episode == karaokeSongEpisode ? karaokeVideoURL?.path : fetchJob(uid: episode)?.effectiveMediaPath
        guard let path, !path.isEmpty else { return [] }
        let folder = URL(fileURLWithPath: path).deletingLastPathComponent()
        return ["fonts", "Fonts", "attachments"].map { folder.appending(path: $0, directoryHint: .isDirectory) }
    }

    private func songVideo(of episode: UUID) -> KaraokeVideoShape {
        let job = fetchJob(uid: episode)
        guard episode == karaokeSongEpisode else {
            return KaraokeVideoShape(width: job?.videoWidth ?? 0, height: job?.videoHeight ?? 0, framesPerSecond: job?.frameRate)
        }
        return KaraokeVideoShape(width: karaokeVideoWidth, height: karaokeVideoHeight, framesPerSecond: job?.frameRate)
    }
}

/// The font files beside a video.
nonisolated enum SongFonts {
    static func read(_ folders: [URL]) -> [SubtitleFontFile] {
        var seen: Set<String> = []
        // `fonts` and `Fonts` are one folder on most disks.
        return folders.flatMap { (try? SubtitleFontFile.files(in: $0)) ?? [] }.filter { seen.insert($0.name).inserted }
    }
}

// MARK: - Import

extension AppModel {
    func pickKaraokeScript(undoManager: UndoManager?) {
        let panel = NSOpenPanel()
        panel.title = "Import Karaoke .ass"
        panel.allowedContentTypes = ["ass", "ssa"].compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let episode = karaokeSongEpisode
        Task { await importKaraokeScript(at: url, to: episode, undoManager: undoManager) }
    }

    /// Takes the songs out of a script. Its other lines are left alone. A song with the name of another one takes its place.
    func importKaraokeScript(at url: URL, to episode: UUID, undoManager: UndoManager?) async {
        let shelf = subReviewTools.songs
        do {
            let (found, others) = try await BackgroundIO.run {
                let data = try ZGMFXLocalStore.readRegularFile(url, limit: ZGMFXBundle.maxFileBytes)
                let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) ?? String(decoding: data, as: UTF8.self)
                let parts = ImportedKaraokeBlockEngine.collapse(text)
                return (parts.blocks, parts.remainder.split(whereSeparator: \.isNewline).count { $0.hasPrefix("Dialogue:") })
            }
            guard !found.isEmpty else {
                shelf.message = .init(text: "\(url.lastPathComponent) has no karaoke effect: no fx rows, templates or karaoke lines.", isError: true)
                return
            }
            await loadKaraokeSongs(of: episode)
            let names = Set(found.map(\.name))
            let kept = karaokeSongs(of: episode).filter { !names.contains($0.name) }
            setKaraokeSongs(Self.inOrder(kept + found), of: episode, name: "Import Karaoke", undoManager: undoManager)
            let titles = found.map(\.name).formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
            let rest = others == 0 ? "" : " Its \(others == 1 ? "other line is" : "\(others) other lines are") not part of a song and stayed in the file."
            shelf.message = .init(text: "Imported \(titles) from \(url.lastPathComponent).\(rest)")
        } catch {
            shelf.message = .init(text: "Couldn’t read \(url.lastPathComponent). \(error.localizedDescription)", isError: true)
        }
    }

    private static func inOrder(_ songs: [ImportedKaraokeBlock]) -> [ImportedKaraokeBlock] { songs.sorted { ($0.startMs, $0.name) < ($1.startMs, $1.name) } }
}

// MARK: - Changes of a song

extension AppModel {
    /// Changes one song in one step.
    @discardableResult
    func changeKaraokeSong(
        _ id: UUID, of episode: UUID, name: String, undoManager: UndoManager?, _ change: (inout ImportedKaraokeBlock) -> Void
    ) -> Bool {
        var songs = karaokeSongs(of: episode)
        guard subReviewTools.songs.working != id, let place = songs.firstIndex(where: { $0.id == id }) else { return false }
        let old = songs[place]
        change(&songs[place])
        guard songs[place] != old else { return false }
        subReviewTools.songs.message = nil
        setKaraokeSongs(songs, of: episode, name: name, undoManager: undoManager)
        return true
    }

    /// - Parameter needed: What the change does to the line.
    private func changeSongLine(
        _ line: UUID, in id: UUID, of episode: UUID, name: String, needed: CueLockFlags, undoManager: UndoManager?,
        _ change: (inout ImportedKaraokeLine) -> Void
    ) -> Bool {
        guard let song = karaokeSong(id, of: episode) else { return false }
        guard (songLocks(song, of: episode)[line] ?? []).isDisjoint(with: needed) else {
            subReviewTools.songs.message = .init(text: "This line is locked in Sub Review.", isError: true)
            return false
        }
        return changeKaraokeSong(id, of: episode, name: name, undoManager: undoManager) { song in
            guard let place = song.lines.firstIndex(where: { $0.id == line }) else { return }
            change(&song.lines[place])
        }
    }

    /// Another lyric on the times of the old one. The effect stays as it is until the template is applied again.
    @discardableResult
    func setSongLyric(_ text: String, line: UUID, in song: UUID, of episode: UUID, undoManager: UndoManager?) -> Bool {
        let text = text.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return false }
        return changeSongLine(line, in: song, of: episode, name: "Edit Lyric", needed: .text, undoManager: undoManager) {
            if $0.text.trimmingCharacters(in: .whitespaces) != text { $0.text = text }
        }
    }

    @discardableResult
    func setSongSyllables(_ karaoke: CueKaraoke, line: UUID, in song: UUID, of episode: UUID, name: String, undoManager: UndoManager?) -> Bool {
        changeSongLine(line, in: song, of: episode, name: name, needed: .timing, undoManager: undoManager) { $0.setSyllables(karaoke) }
    }

    /// 19k: all times of a line in one step.
    /// - Parameter old: What the take was made from. A line that has other times by now keeps those.
    @discardableResult
    func setSongTake(_ take: KaraokeLineTake, from old: KaraokeLineTake, line: UUID, in song: UUID, of episode: UUID, name: String, undoManager: UndoManager?) -> Bool {
        guard let now = karaokeSong(song, of: episode)?.lines.first(where: { $0.id == line }), now.take == old, take != old else { return false }
        return changeSongLine(line, in: song, of: episode, name: name, needed: .timing, undoManager: undoManager) {
            (($0.event.startMs, $0.event.endMs), $0.karaoke) = ((take.startMs, take.endMs), take.karaoke)
        }
    }

    @discardableResult
    func setSongLineTimes(startMs: Int, endMs: Int, line: UUID, in song: UUID, of episode: UUID, undoManager: UndoManager?) -> Bool {
        changeSongLine(line, in: song, of: episode, name: "Adjust Lyric Timing", needed: .timing, undoManager: undoManager) {
            $0.setTimes(startMs: startMs, endMs: endMs)
        }
    }

    /// Moves a whole song with all of its rows. Its lines belong together, so one with locked times keeps the song in place.
    /// - Returns: How far it moved.
    @discardableResult
    func shiftKaraokeSong(_ id: UUID, of episode: UUID, byMs delta: Int, undoManager: UndoManager?) -> Int {
        guard let song = karaokeSong(id, of: episode) else { return 0 }
        let locked = songLocks(song, of: episode).values.count { $0.isTimingLocked }
        guard locked == 0 else {
            let lines = locked == 1 ? "1 line has" : "\(locked) lines have"
            subReviewTools.songs.message = .init(text: "\(lines) locked timing in Sub Review, so \(song.name) stays where it is.", isError: true)
            return 0
        }
        var moved = 0
        changeKaraokeSong(id, of: episode, name: "Shift Song", undoManager: undoManager) { moved = $0.shift(byMs: delta) }
        if moved != delta { subReviewTools.songs.message = .init(text: "\(song.name) starts at the start of the video now.") }
        return moved
    }

    func setSongLayer(_ layer: ImportedKaraokeLayer, isMuted: Bool, in song: UUID, of episode: UUID, undoManager: UndoManager?) {
        changeKaraokeSong(song, of: episode, name: isMuted ? "Mute Layer" : "Unmute Layer", undoManager: undoManager) { $0.setMuted(isMuted, layer: layer) }
    }

    func deleteSongLayer(_ layer: ImportedKaraokeLayer, in song: UUID, of episode: UUID, undoManager: UndoManager?) {
        changeKaraokeSong(song, of: episode, name: "Delete Layer", undoManager: undoManager) { $0.deleteLayer(layer) }
    }

    /// - Parameter colors: From `#RRGGBB` to `#RRGGBB`.
    func replaceSongColors(_ colors: [String: String], in song: UUID, of episode: UUID, undoManager: UndoManager?) {
        changeKaraokeSong(song, of: episode, name: "Change Song Color", undoManager: undoManager) { $0.replaceColors(colors) }
    }

    func removeKaraokeSong(_ id: UUID, of episode: UUID, undoManager: UndoManager?) {
        guard subReviewTools.songs.working != id else { return }
        subReviewTools.songs.message = nil
        setKaraokeSongs(karaokeSongs(of: episode).filter { $0.id != id }, of: episode, name: "Remove Song Block", undoManager: undoManager)
    }

    // MARK: Effects

    /// Makes the rows of a song again from its lyrics. Only its own rows change, and no lyric line does. Someone asks for it each time.
    func reapplyKaraokeSong(_ id: UUID, of episode: UUID, undoManager: UndoManager?) {
        guard let song = karaokeSong(id, of: episode) else { return }
        makeEffect(of: song, for: episode, name: "Re-Apply Template", undoManager: undoManager)
    }

    /// Gives a song one of the templates of the app, and makes its rows with it, in one step.
    func useTemplate(_ choice: KaraokeTemplateChoice, for id: UUID, of episode: UUID, undoManager: UndoManager?) {
        guard var song = karaokeSong(id, of: episode) else { return }
        // 19i: a template draws the song itself.
        song.removeChoreography()
        song.setTemplates(choice.preset, primaryHex: choice.primaryHex, accentHex: choice.accentHex)
        makeEffect(of: song, for: episode, name: choice.preset.title, undoManager: undoManager)
    }

    // MARK: 19i Choreography

    /// Draws a song with a choreography of its own, in one step. The rows of its template wait until someone asks for them again.
    /// - Parameter chorus: For the lines that have one of their own already.
    func setSongChoreography(
        _ choreography: KaraokeLineChoreography, chorus: KaraokeLineChoreography?, for id: UUID, of episode: UUID, undoManager: UndoManager?
    ) {
        guard var song = karaokeSong(id, of: episode) else { return }
        let locked = Set(songLocks(song, of: episode).filter { !$0.value.isDisjoint(with: .text) }.keys)
        song.choreography = choreography
        // 20n: as for `setChorus`, a chorus line with locked text keeps its own way.
        song.lineChoreographyOverrides = Dictionary(uniqueKeysWithValues: song.lineChoreographyOverrides.map { line, own in
            (line, (locked.contains(line) ? own : chorus ?? own).following(choreography))
        })
        subReviewTools.animations.noteUse(of: KaraokeAnimationChoice(animation: KaraokeAnimation(choreography: choreography)))
        makeEffect(of: song, for: episode, name: "Song Choreography", undoManager: undoManager)
    }

    /// Gives one line the choreography of the chorus, or the one of the song again. The song is drawn again in the same step.
    @discardableResult
    func setChorus(_ chorus: KaraokeLineChoreography?, line: UUID, in id: UUID, of episode: UUID, undoManager: UndoManager?) -> Bool {
        guard var song = karaokeSong(id, of: episode), let choreography = song.choreography else { return false }
        guard (songLocks(song, of: episode)[line] ?? []).isDisjoint(with: .text) else {
            subReviewTools.songs.message = .init(text: "This line is locked in Sub Review.", isError: true)
            return false
        }
        let new = chorus?.following(choreography)
        guard song.lineChoreographyOverrides[line] != new else { return false }
        song.lineChoreographyOverrides[line] = new
        makeEffect(of: song, for: episode, name: new == nil ? "Remove Chorus Line" : "Mark Chorus Line", undoManager: undoManager)
        return true
    }

    /// The song looks as before its choreography.
    func removeSongChoreography(_ id: UUID, of episode: UUID, undoManager: UndoManager?) {
        changeKaraokeSong(id, of: episode, name: "Remove Song Choreography", undoManager: undoManager) { $0.removeChoreography() }
    }

    // MARK: 19i Times

    /// Starts lyrics a little earlier where there is time for it, so an entrance is over before the first syllable. Lines with locked
    /// times stay.
    func addSongLeadIns(_ id: UUID, of episode: UUID, undoManager: UndoManager?) {
        guard let song = karaokeSong(id, of: episode) else { return }
        let locked = Set(songLocks(song, of: episode).filter(\.value.isTimingLocked).keys)
        var changed = 0
        changeKaraokeSong(id, of: episode, name: "Add Lead-Ins", undoManager: undoManager) { changed = $0.normalizeLeadIns(except: locked) }
        let result = CueToolResult(changed: changed, skippedLocked: locked.count)
        subReviewTools.songs.message = .init(text: result.message("start earlier now", nothing: "Every line has a lead-in or no room for one") + (changed > 0 ? ". Draw the song again to see it." : ""))
    }

    /// Moves everything in a song to another frame rate. Its lines belong together, so one with locked times keeps the song as it is.
    @discardableResult
    func resyncKaraokeSong(_ id: UUID, of episode: UUID, by resync: KaraokeResync, undoManager: UndoManager?) -> Bool {
        guard let song = karaokeSong(id, of: episode) else { return false }
        let locked = songLocks(song, of: episode).values.count { $0.isTimingLocked }
        guard locked == 0 else {
            let lines = locked == 1 ? "1 line has" : "\(locked) lines have"
            subReviewTools.songs.message = .init(text: "\(lines) locked timing in Sub Review, so \(song.name) stays as it is.", isError: true)
            return false
        }
        let changed = changeKaraokeSong(id, of: episode, name: "Convert Frame Rate", undoManager: undoManager) { $0.resync(resync) }
        if changed { subReviewTools.songs.message = .init(text: "\(song.name) has the times of the other frame rate now.") }
        return changed
    }

    func makeEffect(
        of draft: ImportedKaraokeBlock, for episode: UUID, name: String, undoManager: UndoManager?, done: (@MainActor (String, Bool) -> Void)? = nil
    ) {
        let shelf = subReviewTools.songs, known = karaokeSong(draft.id, of: episode), folders = songFontFolders(of: episode), video = songVideo(of: episode)
        func say(_ text: String, isError: Bool = false) { if let done { done(text, isError) } else { shelf.message = .init(text: text, isError: isError) } }
        shelf.run(draft.id) { [weak self, weak undoManager] in
            do {
                let fonts = await BackgroundIO.run { SongFonts.read(folders) }
                guard let self else { return }
                let sound = await karaokeSound(for: draft, of: episode)
                let made = try await ImportedKaraokeBlockEngine.reapply(draft, fonts: fonts, video: video, sound: sound)
                try Task.checkCancellation()
                var songs = karaokeSongs(of: episode), block = made.block
                if let place = songs.firstIndex(where: { $0.id == draft.id }) {
                    // An undo step can change the song while the template runs.
                    guard let known, songs[place].lines == known.lines, songs[place].templates == known.templates, songs[place].choreography == known.choreography,
                          songs[place].lineChoreographyOverrides == known.lineChoreographyOverrides, songs[place].cast == known.cast, songs[place].placement == known.placement else {
                        return say("\(draft.name) changed in the meantime. Try it again.", isError: true)
                    }
                    // 19i: the rows of a choreography have layers of their own.
                    if block.choreography == nil, songs[place].choreography == nil, !block.hasVocalists, !songs[place].hasVocalists { block.mutedLayers = songs[place].mutedLayers }
                    songs[place] = block
                } else if known == nil {
                    songs = Self.inOrder(songs + [block])
                } else {
                    return
                }
                shelf.notes[block.id] = made.notes
                setKaraokeSongs(songs, of: episode, name: name, undoManager: undoManager)
                let rows = made.block.effects.count.formatted(.number.locale(Locale(identifier: "en_US")))
                say("\(block.name) has \(rows) fx rows now.")
            } catch {
                guard !Task.isCancelled else { return }
                say(error.localizedDescription, isError: true)
            }
        }
    }

    /// Reads the lyrics of a song that only has the rows of its effect. The rows stay as they are.
    func reconstructSongLyrics(_ id: UUID, of episode: UUID, undoManager: UndoManager?) {
        guard let song = karaokeSong(id, of: episode), song.lines.isEmpty else { return }
        let shelf = subReviewTools.songs, folders = songFontFolders(of: episode)
        shelf.run(id) { [weak self, weak undoManager] in
            let found = await BackgroundIO.run {
                var copy = song
                return copy.adoptReconstructedLyrics(fonts: SongFonts.read(folders)) ? copy.lines : []
            }
            guard !Task.isCancelled, let self else { return }
            var songs = karaokeSongs(of: episode)
            guard let place = songs.firstIndex(where: { $0.id == id }), songs[place].lines.isEmpty else { return }
            guard !found.isEmpty else {
                shelf.message = .init(text: "No lyrics found in the fx rows of \(song.name).", isError: true)
                return
            }
            songs[place].lines = found
            setKaraokeSongs(songs, of: episode, name: "Reconstruct Lyrics", undoManager: undoManager)
            shelf.message = .init(text: "Found \(found.count) lyric \(found.count == 1 ? "line" : "lines"). Compare them with the video, then choose a template.")
        }
    }

    /// Makes a song of lines that were timed in Sub Review. The lines stay there; an export shows the song in their place. A line without
    /// syllable times gets even ones. 20b: lines with locked text are left out and stay as they are.
    func makeKaraokeSong(from lines: Set<UUID>, with choice: KaraokeTemplateChoice, undoManager: UndoManager?) {
        let cues = lines.compactMap { fetchCue(uid: $0) }.sorted { ($0.startMs, $0.index) < ($1.startMs, $1.index) }
        guard flushPendingCueEdits(), let episode = cues.first?.jobUID, let options = lineSubtitleOptions(of: episode) else { return }
        let (fill, style) = (subReviewTools.tagStyle, subReviewTools.style.animated(.none))
        let locked = cues.count { $0.cueLocks.isTextLocked }
        let sung = cues.filter { !$0.isNoise && !$0.isDualSpeaker && !$0.cueLocks.isTextLocked }.map { cue in
            var line = ExportableSubtitleCue(record: cue)
            if line.karaoke?.fits(cue.editedText) != true {
                line.karaoke = CueKaraoke(evenly: cue.editedText, durationMs: cue.endMs - cue.startMs, tagStyle: fill, style: style)
            }
            return line
        }
        let section = cues.lazy.map(\.song.section).first { $0 != .none } ?? .none
        guard var song = ImportedKaraokeBlock(
            cues: sung, preset: choice.preset, primaryHex: choice.primaryHex, accentHex: choice.accentHex,
            name: section == .none ? "Song" : section.shortTitle, section: section, options: options
        ) else { return reportTool(CueToolResult(skippedLocked: locked).message("", nothing: "No line to make a song of"), on: lines) }
        let all = cues.map { ExportableSubtitleCue(record: $0) }
        Task { [weak self, weak undoManager] in
            guard let self else { return }
            await loadKaraokeSongs(of: episode)
            let known = karaokeSongs(of: episode)
            // The same lines once more are the same song with another template.
            if let same = known.first(where: { $0.consists(of: all) }) {
                (song.id, song.name) = (same.id, same.name)
            } else {
                let names = Set(known.map(\.name)), base = song.name
                var number = 2
                while names.contains(song.name) {
                    song.name = "\(base) (\(number))"
                    number += 1
                }
            }
            makeEffect(of: song, for: episode, name: "Make Song Block", undoManager: undoManager) { [weak self] text, isError in
                self?.reportTool(locked > 0 && !isError ? "\(text) \(CueToolResult(skippedLocked: locked).message("", nothing: ""))." : text, on: lines)
            }
        }
    }
}

// MARK: - The rest of the season

/// Another episode that a song can go to.
struct KaraokeSongTarget: Identifiable, Equatable {
    let id: UUID
    let title: String
    /// Nil when the lyrics were not found there.
    let anchor: SeasonThemeAnchor?
    /// That episode has a song with this name, which the new one replaces.
    let replaces: Bool
}

extension AppModel {
    /// The other episodes of the same show, and where the song starts in them.
    func karaokeSongTargets(for song: ImportedKaraokeBlock, from episode: UUID) async -> [KaraokeSongTarget] {
        guard let job = fetchJob(uid: episode), let preset = seriesPreset(for: job) else { return [] }
        let theme = SeasonThemeTemplateEngine.theme(of: song, episodeID: episode, episodeTitle: job.title)
        var targets: [KaraokeSongTarget] = []
        for other in seriesJobs(of: preset) where other.uid != episode {
            let uid = other.uid, title = other.title, cues = themeCues(of: uid), duration = durationMs(of: other)
            await loadKaraokeSongs(of: uid)
            let anchor = await BackgroundIO.run { theme.flatMap { SeasonThemeTemplateEngine.anchor(of: $0, in: cues, durationMs: duration) } }
            guard !Task.isCancelled else { return [] }
            targets.append(.init(id: uid, title: title, anchor: anchor, replaces: karaokeSongs(of: uid).contains { $0.name == song.name }))
        }
        return targets.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// Puts copies of a song into other episodes, all in one step.
    /// - Parameter places: Where it starts in each episode, with the offset that someone added by ear.
    func carryKaraokeSong(_ id: UUID, from episode: UUID, to places: [UUID: (startMs: Int, offsetMs: Int)], undoManager: UndoManager?) {
        guard let song = karaokeSong(id, of: episode), !places.isEmpty else { return }
        inOneUndoStep(undoManager) {
            for (target, place) in places.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
                let kept = karaokeSongs(of: target).filter { $0.name != song.name }
                let copy = SeasonThemeTemplateEngine.carried(song, toStartMs: place.startMs, offsetMs: place.offsetMs)
                setKaraokeSongs(Self.inOrder(kept + [copy]), of: target, name: "Carry Song", undoManager: undoManager)
            }
            undoManager?.setActionName("Carry Song")
        }
        subReviewTools.songs.message = .init(text: "\(song.name) is in \(places.count) more \(places.count == 1 ? "episode" : "episodes") now.")
    }
}

extension ImportedKaraokeLine {
    /// 19k
    var take: KaraokeLineTake { KaraokeLineTake(startMs: startMs, endMs: endMs, karaoke: karaoke) }
}
