import Foundation
import MultiLockOnSystemKit
import SwiftData
import Synchronization
import Testing
@testable import MultiLockOnSystem

/// Series, season songs and names in the app, with the real store on disk, so a reload is a real reload.
@Suite("18e Series, season openings and endings, and names", .serialized)
@MainActor
final class SeriesAppTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "mls-18e-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let model: AppModel
    private let preset: ShowPreset
    private let undo = UndoManager()

    init() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        model = try Self.model(in: root)
        preset = ShowPreset(name: "Sample Show")
        model.container.mainContext.insert(preset)
        try model.container.mainContext.save()
        model.selectedPresetUID = preset.uid
        model.mainUndoManager = undo
        undo.groupsByEvent = false
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private static func model(in root: URL) throws -> AppModel {
        let container = try ModelContainer(
            for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self, configurations: ModelConfiguration(url: root.appending(path: "test.store"))
        )
        return AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root.appending(path: "assets"))
    }

    /// What one event of the app would be, which opens the undo group there.
    private func step<Value>(_ body: () -> Value) -> Value {
        undo.beginUndoGrouping()
        defer { undo.endUndoGrouping() }
        return body()
    }

    // MARK: Data

    /// Each verse is sung in romaji at the top and translated at the bottom.
    private static let verses: [(romaji: String, english: String, start: Int, end: Int)] = [
        ("Kaze no naka de kikoeru", "I can hear it in the wind", 0, 4_200),
        ("Tooi umi no koe ga", "The voice of a distant sea", 4_500, 9_000),
        ("Mada minu asa e to", "Toward a morning still unseen", 9_800, 13_900),
        ("Hashiri tsuzukeru bokura", "We keep on running", 14_000, 18_700),
        ("Kizutsuita tsubasa demo", "Even with these wounded wings", 21_000, 25_600),
        ("Itsuka todoku hazu sa", "Someday we are sure to reach it", 25_700, 30_400),
    ]
    /// What OCR made of it: wrong letters, two lines in halves, and one that it missed.
    private static let garbled: [(text: String, start: Int, end: Int, zone: ZoneKind)] = [
        ("Kaze n0 naka dc kikocru", 40, 4_160, .top), ("I can hcar it in thc wind", 40, 4_160, .bottom),
        ("Tooi umi", 4_500, 6_700, .top), ("no koc qa", 6_700, 9_000, .top), ("Thc voicc of a distant sca", 4_520, 9_000, .bottom),
        ("Mada rninu asa c to", 9_800, 13_880, .top), ("Toward a rnorning", 9_800, 11_900, .bottom), ("still unsccn", 11_900, 13_900, .bottom),
        ("Wc kccp on runninq", 14_000, 18_700, .bottom),
        ("Kizutsuila tsubasa dcmo", 21_000, 25_600, .top), ("Evcn with thcsc woundcd winqs", 21_000, 25_600, .bottom),
        ("ltsuka todoku hazu sa", 25_700, 30_400, .top), ("Somcday wc arc surc to rcach il", 25_700, 30_360, .bottom),
    ]
    private static let clean = verses.flatMap { [$0.romaji, $0.english] }

    private func episode(_ number: Int) -> ExtractionJob {
        let job = ExtractionJob(
            title: "Sample Show \(number)", sourcePath: "/tmp/mls-18e/Sample Show - \(String(format: "%02d", number)).mkv",
            status: .completed, presetUID: preset.uid, presetName: preset.name
        )
        job.durationSeconds = 1_420
        model.container.mainContext.insert(job)
        return job
    }

    private func add(_ text: String, _ start: Int, _ end: Int, to job: ExtractionJob, zone: ZoneKind = .bottom) {
        let cue = SubtitleCue(
            jobUID: job.uid, index: model.fetchCues(for: job.uid).count + 1, startMs: start, endMs: end,
            engineAText: text, engineBText: "", editedText: text
        )
        cue.zoneRaw = zone.rawValue
        model.container.mainContext.insert(cue)
    }

    /// The first episode, with its opening at 12 s and every lyric tagged as in STT Compare.
    @discardableResult
    private func tagged(_ number: Int = 1, verses: [(romaji: String, english: String, start: Int, end: Int)] = verses) throws -> ExtractionJob {
        let job = episode(number)
        add("Previously on this show.", 2_000, 5_000, to: job)
        for verse in verses {
            add(verse.romaji, 12_000 + verse.start, 12_000 + verse.end, to: job, zone: .top)
            add(verse.english, 12_000 + verse.start, 12_000 + verse.end, to: job)
        }
        add("Good morning, everyone.", 60_000, 62_000, to: job)
        try model.container.mainContext.save()
        let cues = lines(of: job), romaji = Set(verses.map(\.romaji)), english = Set(verses.map(\.english))
        model.setTag(.op, true, on: Set(cues.filter { romaji.contains($0.editedText) || english.contains($0.editedText) }.map(\.uid)))
        model.setTag(.karaoke, true, on: Set(cues.filter { romaji.contains($0.editedText) }.map(\.uid)))
        return job
    }

    /// Another episode with a cold open of 95 s, or without the opening.
    private func garbled(_ number: Int, hasOpening: Bool = true) throws -> ExtractionJob {
        let job = episode(number)
        for (text, start) in [("We have to leave now.", 3_000), ("The gate is open.", 40_000), ("Wait for me!", 80_000)] {
            add(text, start, start + 2_000, to: job)
        }
        if hasOpening { for line in Self.garbled { add(line.text, 95_000 + line.start, 95_000 + line.end, to: job, zone: line.zone) } }
        for (text, start) in [("Where did they go?", 130_000), ("I told you not to come here.", 132_500)] { add(text, start, start + 2_000, to: job) }
        try model.container.mainContext.save()
        return job
    }

    private func lines(of job: ExtractionJob) -> [SubtitleCue] {
        model.fetchCues(for: job.uid).sorted { ($0.startMs, $0.zoneRaw == "top" ? 0 : 1) < ($1.startMs, $1.zoneRaw == "top" ? 0 : 1) }
    }
    private func texts(of job: ExtractionJob) -> [String] { lines(of: job).map(\.editedText) }
    private func states(of job: ExtractionJob) -> [CueEditState] { lines(of: job).map(CueEditState.init).sorted { $0.uid.uuidString < $1.uid.uuidString } }

    private func set(openings: [ClosedRange<Int>]) {
        var series = preset.series
        series.themes = AnimeThemes(openings: openings.enumerated().map {
            AnimeTheme(title: "Song \($0.offset + 1)", episodes: [EpisodeSpan(first: $0.element.lowerBound, last: $0.element.upperBound)])
        })
        preset.series = series
    }

    private static func items(_ count: Int, in folder: URL) -> [DiscoveredBatchItem] {
        (1...count).map {
            let name = "Sample Show - \(String(format: "%02d", $0)).mkv"
            return DiscoveredBatchItem(displayName: name, sourceKind: .burnedInVideo, primaryPath: folder.appending(path: name).path)
        }
    }

    // MARK: Series

    private nonisolated static let cast = """
    {"data":{"Media":{"id":2196,"idMal":1412,"title":{"romaji":"Sample Show"},"characters":{"pageInfo":{"hasNextPage":false},"edges":[
      {"role":"MAIN","node":{"id":1,"name":{"full":"Youko Sample","first":"Youko","last":"Sample"}}}
    ]}}}}
    """
    private nonisolated static let results = """
    {"data":{"Page":{"media":[{"id":2196,"idMal":1412,"title":{"romaji":"Sample Show"}},{"id":7,"title":{"romaji":"Sample Show OVA"}}]}}}
    """
    private nonisolated static let themes = #"{"data":{"openings":["1: \"First\" by Sample Band (eps 1-6)","2: \"Second\" by Sample Band (eps 7-12)"],"endings":["\"Last\" by Someone"]}}"#

    @Test("One sheet finds the show, its cast and its songs, and saves them with every file as one ⌘Z step")
    func setsUpSeries() async throws {
        let asked = Mutex<[String]>([])
        let session = SeriesSetupSession(engine: AnimeCastImportEngine { request in
            let url = request.url?.absoluteString ?? ""
            asked.withLock { $0.append(url) }
            if url.hasSuffix("/themes") {
                guard url.contains("jikan") else { throw URLError(.cannotConnectToHost) }
                return Data(Self.themes.utf8)
            }
            return Data((String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains("SEARCH_MATCH") ? Self.results : Self.cast).utf8)
        })
        #expect(!session.canSave)
        session.lookup.input = "Sample Show"
        session.search()
        await session.lookup.task?.value
        #expect(session.lookup.results.map(\.title) == ["Sample Show", "Sample Show OVA"] && session.series.themes.isEmpty)
        session.choose(session.lookup.results[0])
        await session.lookup.task?.value
        await session.themeTask?.value
        #expect(session.themePhase == .loaded && session.presetName == "Sample Show" && session.lookup.cast?.members.count == 1)
        #expect(asked.withLock { $0.filter { $0.hasSuffix("/anime/1412/themes") }.count } == 2, "Tenrai is asked first, then jikan-edge")

        let folder = root.appending(path: "Season")
        session.add(Self.items(12, in: folder))
        #expect(session.series.episodes.map(\.number) == Array(1...12) && session.checkedItems.map(\.displayName) == ["Sample Show - 01.mkv"])
        let slots = session.series.episodes.map { session.series.theme(.op, fileName: $0.fileName, episode: $0.number).slot?.title }
        #expect(slots == Array(repeating: "OP1", count: 6) + Array(repeating: "OP2", count: 6))

        session.presetName = "Sample Series"
        let uid = try #require(model.saveSeries(session, undoManager: undo))
        let made = try #require(model.fetchPresets().first { $0.uid == uid })
        #expect(made.name == "Sample Series" && made.series.episodes.count == 12 && made.series.themes.openings.count == 2)
        #expect(made.characterSheet.characters.map(\.canonicalName) == ["Youko Sample"] && made.glossaryEntries.contains { $0.term == "Youko" })
        #expect(model.fetchJobs().isEmpty, "Saving queues nothing")
        undo.undo()
        #expect(model.fetchPresets().map(\.name) == ["Sample Show"] && !undo.canUndo)
        undo.redo()
        #expect(model.fetchPresets().first { $0.uid == uid }?.series.episodes.count == 12)
    }

    @Test("18i: A series names the preset that still has a default name, also without its cast", arguments: [
        ("New Show Preset", "Sample Show (2)"), ("My Custom Preset", "My Custom Preset"),
    ])
    func namesDefaultPreset(old: String, new: String) async throws {
        model.addPreset(name: old)
        let uid = try #require(model.selectedPresetUID), made = try #require(model.fetchPresets().first { $0.uid == uid })
        let session = SeriesSetupSession(preset: made, engine: AnimeCastImportEngine { request in
            guard String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains("SEARCH_MATCH") else { throw URLError(.timedOut) }
            return Data(Self.results.utf8)
        })
        session.lookup.input = "Sample Show"
        session.search()
        await session.lookup.task?.value
        session.choose(session.lookup.results[0])
        await session.lookup.task?.value
        #expect(session.lookup.cast == nil && session.series.title == "Sample Show")
        #expect(model.saveSeries(session, undoManager: undo) == uid)
        #expect(made.name == new && made.series.anime != nil, "The preset of the tests has the title already")
        undo.undo()
        #expect(made.name == old && made.series.anime == nil && !undo.canUndo)
        // Without an anime there is no title to take.
        #expect(model.saveSeries(SeriesSetupSession(preset: made), undoManager: undo) == uid && made.name == old)
    }

    @Test("One of 12 files goes to the Queue, all 12 stay with the series, and both are there after a reload")
    func queuesOne() async throws {
        let folder = root.appending(path: "Season")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let items = Self.items(12, in: folder)
        for item in items { try Data("not a video".utf8).write(to: URL(filePath: item.primaryPath)) }
        var series = preset.series
        series.addEpisodes(items.map { SeriesEpisode(item: $0) })
        model.updatePresetSeries(series, for: preset.uid, actionName: "New Series", undoManager: nil)

        let added = await model.queueEpisodes([items[0]], of: preset.uid, undoManager: nil)
        #expect(added.count == 1 && model.fetchJobs().map(\.sourcePath) == [items[0].primaryPath])
        #expect(model.fetchJobs().first?.presetUID == preset.uid && preset.series.episodes.count == 12)
        #expect(await model.queueEpisodes([items[0]], of: preset.uid, undoManager: nil).isEmpty, "It is there already")

        let reloaded = try Self.model(in: root), saved = try #require(reloaded.fetchPresets().first { $0.uid == preset.uid })
        #expect(saved.series == preset.series && saved.series.episodes.map(\.number) == Array(1...12))
        #expect(reloaded.fetchJobs().count == 1)
        // A later one needs no more than its name, and a file that is gone says so.
        #expect(await reloaded.queueEpisodes([saved.series.episodes[6].item], of: saved.uid, undoManager: nil).count == 1)
        try FileManager.default.removeItem(atPath: items[8].primaryPath)
        #expect(await reloaded.queueEpisodes([items[8]], of: saved.uid, undoManager: nil).isEmpty)
        #expect(reloaded.probeErrorMessage?.contains("Sample Show - 09.mkv") == true)
        // A file of the series that is dropped on the Queue brings its Show Preset along.
        reloaded.addPreset(name: "Another Show")
        #expect(await reloaded.enqueueBatchItems([items[10]]).count == 1)
        #expect(reloaded.fetchJobs().first { $0.sourcePath == items[10].primaryPath }?.presetUID == saved.uid)
    }

    @Test("Only a folder or several videos offer a new series, and files of a known one do not")
    func offers() {
        let folder = URL(filePath: "/tmp/mls-18e/Season", directoryHint: .isDirectory), items = Self.items(3, in: folder), urls = items.map { URL(filePath: $0.primaryPath) }
        model.offerSeriesSetup(for: [urls[0]])
        #expect(model.seriesOffer == nil, "One video asks nothing")
        model.offerSeriesSetup(for: urls)
        #expect(model.seriesOffer == SeriesOffer(urls: urls, isFolder: false))
        model.offerSeriesSetup(for: [folder], isFolder: true)
        #expect(model.seriesOffer?.isFolder == true)
        var series = preset.series
        series.addEpisodes(items.map { SeriesEpisode(item: $0) })
        preset.series = series
        for isFolder in [true, false] {
            model.offerSeriesSetup(for: isFolder ? [folder] : urls, isFolder: isFolder)
            #expect(model.seriesOffer == nil)
        }
        model.offerSeriesSetup(for: urls + [folder.appending(path: "Sample Show - 04.mkv")])
        #expect(model.seriesOffer != nil, "A new file among them does")
    }

    // MARK: Openings and endings

    @Test("Tags save the opening for the season, follow every change of a tag, and go with the last one")
    func savesTemplate() throws {
        let first = try tagged(), template = try #require(preset.series.templates.first)
        #expect(preset.series.templates.count == 1 && template.slot == ThemeSlot(.op, 1) && template.episodeLabel == "Ep 1")
        #expect(template.lines.map(\.text) == Self.clean && template.lines[0].relativeStart == 0 && template.lines[0].zone == .top)
        #expect(template.lines.map(\.song.isKaraoke) == Self.verses.flatMap { _ in [true, false] })
        let uid = lines(of: first)[1].uid
        _ = step { model.setTag(.op, false, on: [uid], undoManager: undo) }
        #expect(preset.series.templates.first?.lines.count == 11)
        undo.undo()
        #expect(preset.series.templates.first?.lines.count == 12, "⌘Z of the tag brings the line back here too")
        // A longer one from another episode wins, and without tags the song comes from the episode that still has it.
        let third = try tagged(3, verses: Array(Self.verses.prefix(3)))
        #expect(preset.series.templates.map(\.episodeID) == [first.uid])
        model.setTag(.op, false, on: Set(lines(of: first).map(\.uid)))
        #expect(preset.series.templates.map(\.episodeID) == [third.uid])
        model.setTag(.op, false, on: Set(lines(of: third).map(\.uid)))
        #expect(preset.series.templates.isEmpty)
    }

    @Test("After a cold open of 95 s the garbled opening becomes the clean one, with a banner and one ⌘Z step")
    func appliesToSecondEpisode() throws {
        try tagged()
        let second = try garbled(2), before = states(of: second)
        #expect(model.hasSeasonThemes(for: second.uid))
        let notice = try #require(model.autoApplySeasonThemes(to: second.uid))
        #expect(notice.title == "Applied OP1 from Ep 1 at 01:35" || notice.title == "Applied OP from Ep 1 at 01:35")
        #expect(model.seasonThemeNotices[second.uid] == notice)
        let song = lines(of: second).filter { $0.song.section == .op }
        #expect(song.map(\.editedText) == Self.clean && song.map(\.song.isKaraoke) == Self.verses.flatMap { _ in [true, false] })
        #expect(song.map(\.zoneRaw) == Self.verses.flatMap { _ in ["top", "bottom"] })
        #expect(zip(song, Self.verses.flatMap { [$0, $0] }).allSatisfy { abs($0.startMs - 95_000 - $1.start) <= 20 && $0.endMs - $0.startMs == $1.end - $1.start })
        #expect(lines(of: second).filter { $0.song.isEmpty }.map(\.editedText) == [
            "We have to leave now.", "The gate is open.", "Wait for me!", "Where did they go?", "I told you not to come here.",
        ])
        #expect(model.fetchCues(for: second.uid).map(\.index).sorted() == Array(1...17) && second.cueCount == 17)
        // OCR that runs again must not garble it again.
        #expect(song.allSatisfy(\.keepsSongText) && !lines(of: second).contains { $0.song.isEmpty && $0.keepsSongText })
        let after = states(of: second)

        undo.undo()
        #expect(states(of: second) == before && model.seasonThemeNotices[second.uid] == nil && !undo.canUndo)
        undo.redo()
        #expect(states(of: second) == after && model.seasonThemeNotices[second.uid] == notice)
        #expect(model.autoApplySeasonThemes(to: second.uid) == nil, "There is nothing left to do")
    }

    @Test("Undo in the banner brings back what OCR read, keeps later edits, and is a ⌘Z step itself")
    func bannerUndo() throws {
        try tagged()
        let second = try garbled(2)
        _ = try #require(model.autoApplySeasonThemes(to: second.uid))
        let edited = lines(of: second)[4]
        #expect(step { model.editLine("The voice of a far-off sea", uid: edited.uid, undoManager: undo) })
        let applied = states(of: second)
        #expect(model.removeAppliedSeasonThemes(from: second.uid, undoManager: undo) && model.seasonThemeNotices[second.uid] == nil)
        let now = texts(of: second)
        #expect(now.contains("Kaze n0 naka dc kikocru") && now.contains("still unsccn") && now.contains("The voice of a far-off sea"))
        #expect(!now.contains("Kaze no naka de kikoeru") && !now.contains("Hashiri tsuzukeru bokura"))
        undo.undo()
        #expect(states(of: second) == applied && model.seasonThemeNotices[second.uid] != nil)
    }

    @Test("Without its opening, with the switch off, or with tags of its own, an episode stays as it is")
    func declines() throws {
        try tagged()
        let skipped = try garbled(2, hasOpening: false), before = states(of: skipped)
        #expect(model.autoApplySeasonThemes(to: skipped.uid) == nil && states(of: skipped) == before && model.seasonThemeNotices.isEmpty)

        let third = try garbled(3), untouched = states(of: third)
        var series = preset.series
        series.appliesThemes = false
        preset.series = series
        #expect(model.autoApplySeasonThemes(to: third.uid) == nil && states(of: third) == untouched)
        series.appliesThemes = true
        preset.series = series
        model.setTag(.op, true, on: [lines(of: third)[3].uid])
        #expect(model.autoApplySeasonThemes(to: third.uid) == nil && texts(of: third).contains("Kaze n0 naka dc kikocru"))

        // The same words in an episode of another show.
        let other = ShowPreset(name: "Another Show"), foreign = try garbled(4)
        model.container.mainContext.insert(other)
        (foreign.presetUID, foreign.presetName) = (other.uid, other.name)
        #expect(!model.hasSeasonThemes(for: foreign.uid) && model.autoApplySeasonThemes(to: foreign.uid) == nil)
        foreign.presetUID = nil
        foreign.presetName = "Default"
        #expect(model.autoApplySeasonThemes(to: foreign.uid) == nil, "Without a Show Preset nothing is borrowed")
    }

    @Test("The first opening stays out of the episodes of the second one, unless a person says so")
    func slots() throws {
        set(openings: [1...13, 14...26])
        try tagged()
        #expect(preset.series.templates.map(\.slot) == [ThemeSlot(.op, 1)])
        let later = try garbled(14), before = states(of: later)
        #expect(model.autoApplySeasonThemes(to: later.uid) == nil && states(of: later) == before)
        #expect(model.seasonThemeMatches(.op, in: later.uid).isEmpty && model.seasonThemeMatches(.op, in: later.uid, everySong: true).count == 1)
        let last = try garbled(13)
        #expect(model.autoApplySeasonThemes(to: last.uid)?.title == "Applied OP1 from Ep 1 at 01:35")
        // MyAnimeList can be wrong.
        var series = preset.series
        series.choose(1, for: .op, fileName: (later.sourcePath as NSString).lastPathComponent)
        preset.series = series
        #expect(model.autoApplySeasonThemes(to: later.uid) != nil)
        #expect(lines(of: later).filter { $0.song.section == .op }.map(\.editedText) == Self.clean)
    }

    @Test("Locked cues keep their text and time, and the banner counts them")
    func locks() throws {
        try tagged()
        let second = try garbled(2), locked = try #require(lines(of: second).first { $0.editedText.hasPrefix("Thc voicc") })
        locked.cueLocks = [.text]
        let before = [locked.startMs, locked.endMs], notice = try #require(model.autoApplySeasonThemes(to: second.uid))
        #expect(notice.skippedLocked == 1 && locked.editedText == "Thc voicc of a distant sca")
        #expect([locked.startMs, locked.endMs] == before && locked.song.isEmpty)
        #expect(!texts(of: second).contains("The voice of a distant sea") && texts(of: second).contains("We keep on running"))
    }

    @Test("A song can be put at another time by hand")
    func appliesByHand() throws {
        try tagged()
        let second = try garbled(2, hasOpening: false), match = try #require(model.seasonThemeMatches(.op, in: second.uid).first)
        #expect(match.anchor?.isCertain != true)
        let notice = try #require(model.applySeasonThemes([(match.template, 95_250)], to: second.uid, undoManager: undo))
        #expect(notice.title.hasSuffix("from Ep 1 at 01:35") && notice.songs.map(\.startMs) == [95_250])
        #expect(lines(of: second).first { $0.song.section == .op }?.startMs == 95_250 && lines(of: second).count == 17)
        undo.undo()
        #expect(lines(of: second).count == 5)
    }

    @Test("Songs and tags survive a reload, a checkpoint and an archive, and a shared Show Preset has no paths")
    func persists() async throws {
        let first = try tagged()
        var series = preset.series
        series.addEpisodes(Self.items(3, in: root.appending(path: "Season")).map { SeriesEpisode(item: $0) })
        series.settle("Yohko", replacing: "Youko")
        preset.series = series
        let second = try garbled(2)
        _ = try #require(model.autoApplySeasonThemes(to: second.uid))
        try model.container.mainContext.save()
        let reloaded = try Self.model(in: root)
        #expect(reloaded.fetchPresets().first { $0.uid == preset.uid }?.series == preset.series)
        let snapshot = model.currentCheckpointCues(for: .job(second.uid))
        #expect(snapshot.count { $0.song?.section == .op } == 12 && snapshot.count { $0.song?.isKaraoke == true } == 6)

        let archive = root.appending(path: "episode.stts")
        try await model.exportProjectArchive(for: second, to: archive)
        let folder = root.appending(path: "other", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fresh = try Self.model(in: folder)
        let copy = try #require(try await fresh.restoreProjectArchive(from: archive)), restored = try #require(fresh.fetchPresets().first { $0.uid == copy.presetUID })
        // The files of the season stay on this Mac, because an archive holds no paths.
        #expect(restored.series.templates == preset.series.templates && preset.series.episodes.count == 3 && restored.series.episodes.isEmpty)
        #expect(restored.series.nameChoices == preset.series.nameChoices && fresh.fetchCues(for: copy.uid).count { $0.song.section == .op } == 12)

        let bundle = preset.shareableBundle, text = String(decoding: try JSONEncoder().encode(bundle), as: UTF8.self)
        #expect(bundle.series?.templates.map(\.lines) == preset.series.templates.map(\.lines) && bundle.series?.episodes.isEmpty == true)
        #expect(!text.contains(root.lastPathComponent) && !text.contains(first.sourcePath))
    }

    // MARK: Names

    private func dialogue(_ texts: [String], in number: Int) throws -> ExtractionJob {
        let job = episode(number)
        for (place, text) in texts.enumerated() { add(text, place * 3_000 + 1_000, place * 3_000 + 3_000, to: job) }
        try model.container.mainContext.save()
        return job
    }

    @Test("Stage 3 corrects garbled names and nothing else, except in locked lines, as one ⌘Z step")
    func fixesNames() throws {
        preset.glossaryEntries = [ShowGlossaryEntry(term: "Youko"), ShowGlossaryEntry(term: "Ran"), ShowGlossaryEntry(term: "Mai")]
        let job = try dialogue([
            "Ychko, wait!", "Where is Ychke?", "They ran, and you may check it.", "Ychko is locked.", "Yohko, come here.", "Ten of them came.",
        ], in: 1)
        lines(of: job)[3].cueLocks = [.text]
        step { model.runStage3Cleanup(for: job.uid) }
        #expect(texts(of: job) == [
            "Youko, wait!", "Where is Youko?", "They ran, and you may check it.", "Ychko is locked.", "Yohko, come here.", "Ten of them came.",
        ])
        #expect(undo.undoActionName == "Fix Names")
        undo.undo()
        #expect(texts(of: job).prefix(2) == ["Ychko, wait!", "Where is Ychke?"])
        undo.redo()
        #expect(texts(of: job).prefix(2) == ["Youko, wait!", "Where is Youko?"])
    }

    @Test("Two valid spellings are asked about once, and the answer holds for every episode and the next import")
    func settlesNames() async throws {
        preset.glossaryEntries = [ShowGlossaryEntry(term: "Youko")]
        preset.characterSheet = ShowCharacterSheet(characters: [CharacterSheetEntry(canonicalName: "Youko Sample")])
        let first = try dialogue(["Yohko, wait!", "YOHKO!", "Where is Yohko?"], in: 1), second = try dialogue(["Hello, Youko.", "Youko is locked."], in: 2)
        lines(of: second)[1].cueLocks = [.text]
        model.runStage3Cleanup(for: first.uid)
        #expect(texts(of: first) == ["Yohko, wait!", "YOHKO!", "Where is Yohko?"], "Never changed without asking")
        let conflict = try #require(model.nameConflicts(in: first.uid).first)
        #expect(conflict.inSubtitles == "Yohko" && conflict.listed == "Youko" && model.nameConflicts(in: second.uid).isEmpty)

        #expect(model.settleName(conflict, as: .listed, for: preset.uid, undoManager: undo) == 3)
        #expect(texts(of: first) == ["Youko, wait!", "YOUKO!", "Where is Youko?"] && model.nameConflicts(in: first.uid).isEmpty)
        undo.undo()
        #expect(texts(of: first) == ["Yohko, wait!", "YOHKO!", "Where is Yohko?"] && !undo.canUndo && model.nameConflicts(in: first.uid).count == 1)

        #expect(model.settleName(conflict, as: .subtitles, for: preset.uid, undoManager: undo) == 1)
        #expect(texts(of: second) == ["Hello, Yohko.", "Youko is locked."])
        #expect(preset.glossaryEntries.map(\.term) == ["Yohko"] && preset.characterSheet.characters.map(\.canonicalName) == ["Yohko Sample"])
        #expect(model.nameConflicts(in: first.uid).isEmpty)
        // Later episodes follow it, also when the anime service spells the name its own way again.
        let third = try dialogue(["Youko, look!", "Ychko!"], in: 3)
        step { model.runStage3Cleanup(for: third.uid) }
        #expect(texts(of: third) == ["Yohko, look!", "Yohko!"])
        let session = AnimeCastImportSession(presetUID: preset.uid, engine: AnimeCastImportEngine { _ in Data(Self.cast.utf8) })
        session.input = "https://anilist.co/anime/2196/"
        session.search()
        await session.task?.value
        model.importAnimeCast(session, undoManager: nil)
        #expect(preset.characterSheet.characters.map(\.canonicalName) == ["Yohko Sample"] && !preset.glossaryEntries.contains { $0.term.contains("Youko") })
    }

    @Test("Keep Both leaves every line alone and does not ask again")
    func keepsBothNames() throws {
        preset.glossaryEntries = [ShowGlossaryEntry(term: "Youko")]
        let job = try dialogue(["Yohko, wait!", "Hello, Youko."], in: 1), conflict = try #require(model.nameConflicts(in: job.uid).first)
        #expect(model.settleName(conflict, as: .both, for: preset.uid, undoManager: undo) == 0 && model.nameConflicts(in: job.uid).isEmpty)
        model.runStage3Cleanup(for: job.uid)
        #expect(texts(of: job) == ["Yohko, wait!", "Hello, Youko."])
        undo.undo()
        #expect(model.nameConflicts(in: job.uid).count == 1)
    }
}

extension SeriesAppTests {
    @Test("18n Gallery selects the episode’s song, writes through to its preset and preserves episode-only lyrics until promoted")
    func galleryLyrics() async throws {
        set(openings: [1...12, 13...24])
        let job = episode(14), slot = ThemeSlot(.op, 2), ed = ThemeSlot(.ed, 1)
        let lyrics = ThemeLyrics(japaneseLyrics: "風の中で\n\n遠い海", romajiLyrics: "Kaze no naka de\n\nTooi umi",
                                 englishLyrics: "In the wind\n\nA distant sea")
        model.openThemeLyrics(for: job.uid, section: .op)
        let request = try #require(model.themeLyricsSheet)
        #expect(request.initial == slot)
        #expect(model.saveThemeLyrics([slot: lyrics], request: request))
        let later = episode(16)
        model.openThemeLyrics(for: later.uid, section: .op)
        #expect(model.themeLyricsSheet?.lyrics(slot) == lyrics)
        #expect(preset.series.themes[ThemeSlot(.op, 1)]?.lyrics.isEmpty == true)
        let localJob = episode(1)
        localJob.presetUID = nil
        localJob.presetName = ""
        model.openThemeLyrics(for: localJob.uid, section: .ed)
        let local = try #require(model.themeLyricsSheet)
        #expect(local.initial == ed && local.presetID == nil)
        #expect(model.saveThemeLyrics([ed: lyrics], request: local))
        #expect(preset.series.themes[ed] == nil)
        let reload = try Self.model(in: root)
        #expect(reload.fetchJob(uid: localJob.uid)?.localLyrics["ed"] == lyrics)
        #expect(reload.fetchPresets().first { $0.uid == preset.uid }?.series.themes[slot]?.lyrics == lyrics)
        model.assignPreset(preset, to: localJob.uid)
        model.openThemeLyrics(for: localJob.uid, section: .ed)
        let linked = try #require(model.themeLyricsSheet)
        #expect(linked.local["ed"] == lyrics)
        #expect(model.saveThemeLyrics([ed: lyrics], request: linked, promoting: [ed]))
        #expect(preset.series.themes[ed]?.lyrics == lyrics && localJob.localLyricsJSON == nil)
    }

    @Test("18n Episode one corrections, one ⌘Z, redo and notice Undo keep all other fields and update the 18e template")
    func lyricHistory() async throws {
        let job = try tagged(), cues = lines(of: job), slot = ThemeSlot(.op, 1)
        let lyrics = ThemeLyrics(romajiLyrics: Self.verses.map(\.romaji).joined(separator: "\n"),
                                 englishLyrics: Self.verses.map(\.english).joined(separator: "\n"))
        model.openThemeLyrics(for: job.uid, section: .op)
        let request = try #require(model.themeLyricsSheet)
        #expect(model.saveThemeLyrics([slot: lyrics], request: request))
        cues[1].editedText = #"{\an8}Kaze no naka de kikocru"#
        cues[1].cueLocks = .timing
        cues[2].editedText = "I can hcar it in the wind"
        cues[3].editedText = "Tooi umi no koc ga"
        cues[3].cueLocks = .text
        cues[4].isSignMarked = true
        cues[4].editedText = "The voicc of a distant sea"
        cues[0].editedText = cues[2].editedText
        try model.container.mainContext.save()
        model.syncSeasonThemes(with: job.uid)
        let before = states(of: job)
        let notice = try #require(try await model.fixThemeLyrics(slot, in: job.uid, undoManager: undo))
        #expect(notice.after.count == 2 && notice.skipped == 1 && undo.undoCount == 1)
        #expect(cues[1].editedText == #"{\an8}Kaze no naka de kikoeru"# && cues[2].editedText == Self.verses[0].english)
        #expect(cues[1].cueLocks == .timing && cues[1].isKaraoke && cues[1].startMs == 12_000)
        #expect(cues[0].editedText == "I can hcar it in the wind" && cues[3].editedText == "Tooi umi no koc ga")
        #expect(cues[4].editedText == "The voicc of a distant sea")
        #expect(preset.series.template(slot)?.lines.first?.text == cues[1].editedText)
        let after = states(of: job)
        undo.undo()
        #expect(states(of: job) == before && model.themeLyricsNotices[job.uid] == nil && !undo.canUndo)
        #expect(preset.series.template(slot)?.lines.first?.text == cues[1].editedText)
        undo.redo()
        #expect(states(of: job) == after && model.themeLyricsNotices[job.uid]?.after == notice.after)
        model.undoThemeLyrics(in: job.uid, undoManager: undo)
        #expect(states(of: job) == before && model.themeLyricsNotices[job.uid] == nil)
        undo.undo()
        #expect(states(of: job) == after)
        let second = try garbled(2)
        #expect(model.autoApplySeasonThemes(to: second.uid) != nil)
        #expect(lines(of: second).contains { $0.editedText == cues[1].editedText })
    }

    @Test("18n legacy preset JSON, draft flushes, and archive restore keep all three languages")
    func lyricDrafts() async throws {
        preset.seriesJSON = #"{"themes":{"openings":[{"title":"Departure","episodes":[]}],"endings":[]}}"#
        try model.container.mainContext.save()
        let slot = ThemeSlot(.op, 1), ed = ThemeSlot(.ed, 1)
        #expect(preset.series.themes[slot]?.lyrics == ThemeLyrics())
        let lyrics = ThemeLyrics(japaneseLyrics: "明日の空\n\n港の光", romajiLyrics: "Ashita no sora\n\nMinato no hikari",
                                 englishLyrics: "Tomorrow’s sky\n\nHarbor lights")
        model.holdThemeLyrics(lyrics, for: slot, preset: preset, undoManager: nil)
        #expect(model.presetDrafts.status == .unsaved)
        model.saveShowPreset()
        #expect(model.presetDrafts.status == .saved && preset.series.themes[slot]?.lyrics == lyrics)
        model.holdThemeLyrics(lyrics, for: ed, preset: preset, undoManager: nil)
        model.savePresetDrafts()
        let job = episode(1)
        job.localLyrics = ["ed": lyrics]
        try model.container.mainContext.save()
        let archive = root.appending(path: "lyrics.stts")
        try await model.exportProjectArchive(for: job, to: archive)
        let folder = root.appending(path: "restored", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fresh = try Self.model(in: folder)
        let copy = try #require(try await fresh.restoreProjectArchive(from: archive))
        let restored = try #require(fresh.fetchPresets().first { $0.uid == copy.presetUID })
        #expect(copy.localLyrics["ed"] == lyrics)
        #expect(restored.series.themes[slot]?.lyrics == lyrics && restored.series.themes[ed]?.lyrics == lyrics)
    }
}
