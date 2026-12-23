import AppKit
import MultiLockOnSystemKit
import SwiftData

/// 18e: the New Series sheet, the files of a series in Capture & Queue, and the season's opening and names in STT Compare.
/// Every show, name and song is made up, and the answers of the anime services come from here.
extension Snapshot {
    static func captureSeries(model: AppModel, dir: String, mode: String) async {
        guard let window = NSApp.windows.first(where: { $0.canBecomeMain && !$0.isSheet }) else { return }
        let context = model.container.mainContext, previous = (job: model.selectedJobUID, preset: model.selectedPresetUID)
        let known = Set(model.fetchPresets().map(\.uid))
        /// `sheet` is the grid area of the sheet to capture.
        func shot(_ name: String, sheet: String? = nil, scrolled: Bool = false) async {
            if sheet != nil { for _ in 0..<30 where window.attachedSheet == nil { try? await Task.sleep(for: .seconds(0.1)) } }
            try? await Task.sleep(for: .seconds(1.2))
            guard sheet == nil || window.attachedSheet != nil else { return print("SNAPSHOT missing \(name)-\(mode)") }
            capture(to: "\(dir)/\(name)-\(mode).png", window: sheet == nil ? window : window.attachedSheet, scrolled: scrolled, area: sheet)
        }
        func closed() async { _ = await wait { window.attachedSheet == nil } }

        // MARK: The sheet
        model.sidebar = .captureQueue
        let session = SeriesSetupSession(engine: AnimeCastImportEngine { SeriesSample.answer($0) })
        model.seriesSetup = session
        await shot("series-sheet-empty", sheet: "series-sheet")
        session.lookup.input = "Sample Hunter Academy"
        session.search()
        _ = await wait { !session.lookup.results.isEmpty }
        await shot("series-sheet-results", sheet: "series-sheet")
        if let first = session.lookup.results.first { session.choose(first) }
        _ = await wait { session.lookup.cast != nil && session.themePhase == .loaded }
        session.add(SeriesSample.files)
        await shot("series-sheet", sheet: "series-sheet")
        let uid = model.saveSeries(session, undoManager: nil)
        model.seriesSetup = nil
        await closed()

        // MARK: Capture & Queue
        guard let uid, let preset = model.fetchPresets().first(where: { $0.uid == uid }) else {
            return print("SNAPSHOT missing series-queue-\(mode): the series was not saved")
        }
        let first = SeriesSample.episode(1, of: preset, lines: SeriesSample.clean, songStartMs: 72_000)
        let second = SeriesSample.episode(2, of: preset, lines: SeriesSample.garbled, songStartMs: 102_000)
        for sample in [first, second] {
            context.insert(sample.job)
            sample.cues.forEach(context.insert)
        }
        try? context.save()
        model.seriesOffer = SeriesOffer(urls: [URL(filePath: "/tmp/Sample Hunter Academy Season 2", directoryHint: .isDirectory)], isFolder: true)
        await shot("series-queue-offer")
        model.seriesOffer = nil
        try? await Task.sleep(for: .seconds(0.6))
        scrollToEnd(of: window, orTo: "series-card")
        await shot("series-queue", scrolled: true)
        // Before the first episode is queued, the page has only the series. The rollback brings the seeded jobs back.
        context.autosaveEnabled = false
        model.fetchJobs().forEach(context.delete)
        await shot("series-queue-empty")
        context.rollback()
        context.autosaveEnabled = true

        // MARK: STT Compare
        let lyrics = first.cues.filter { cue in SeriesSample.clean.contains { $0.text == cue.editedText } }
        model.setTag(.op, true, on: Set(lyrics.map(\.uid)))
        model.setTag(.karaoke, true, on: Set(lyrics.filter { $0.zoneRaw == ZoneKind.top.rawValue }.map(\.uid)))
        model.sidebar = .sttCompare
        (model.sttCompareMode, model.sttCompareLayout, model.selectedJobUID) = (.list, .cards, second.job.uid)
        report("series-apply-\(mode)", model.autoApplySeasonThemes(to: second.job.uid)?.title == "Applied OP1 from Ep 1 at 01:42",
               model.seasonThemeNotices[second.job.uid]?.title ?? "nothing was applied")
        model.selectedCueUID = model.fetchCues(for: second.job.uid).min { $0.startMs < $1.startMs }?.uid
        _ = await wait { !model.nameConflicts(in: second.job.uid).isEmpty }
        await shot("series-stt")
        if let conflict = model.nameConflicts(in: second.job.uid).first {
            model.settleName(conflict, as: .subtitles, for: uid, undoManager: nil)
        }
        await shot("series-stt-applied")
        model.seasonThemeSheet = SeasonThemeSheetRequest(jobUID: second.job.uid)
        await shot("series-apply-sheet", sheet: "season-theme-sheet")
        model.seasonThemeSheet = nil
        await closed()

        // MARK: Clean up
        await model.waitForCacheWrites()
        for sample in [first, second] {
            model.seasonThemeNotices[sample.job.uid] = nil
            model.fetchCues(for: sample.job.uid).forEach(context.delete)
            context.delete(sample.job)
        }
        for made in model.fetchPresets() where !known.contains(made.uid) { context.delete(made) }
        try? context.save()
        (model.selectedJobUID, model.selectedPresetUID) = previous
        model.sidebar = .captureQueue
        try? await Task.sleep(for: .seconds(0.4))
    }
}

private nonisolated enum SeriesSample {
    typealias Line = (text: String, start: Int, end: Int, zone: ZoneKind)

    static let clean: [Line] = [
        ("Kaze no naka de kikoeru", 0, 4_200, .top), ("I can hear it in the wind", 0, 4_200, .bottom),
        ("Tooi umi no koe ga", 4_500, 9_000, .top), ("The voice of a distant sea", 4_500, 9_000, .bottom),
        ("Mada minu asa e to", 9_800, 13_900, .top), ("Toward a morning still unseen", 9_800, 13_900, .bottom),
        ("Hashiri tsuzukeru bokura", 14_000, 18_700, .top), ("We keep on running", 14_000, 18_700, .bottom),
    ]
    /// The same song as OCR read it.
    static let garbled: [Line] = [
        ("Kaze n0 naka dc kikocru", 0, 4_200, .top), ("I can hcar it in thc wind", 0, 4_200, .bottom),
        ("Tooi umi", 4_500, 6_700, .top), ("no koc qa", 6_700, 9_000, .top), ("Thc voicc of a distant sca", 4_500, 9_000, .bottom),
        ("Mada rninu asa c to", 9_800, 13_900, .top), ("Toward a rnorninq still unsccn", 9_800, 13_900, .bottom),
        ("Hashiri tsuzukcru bokura", 14_000, 18_700, .top), ("Wc kccp on runninq", 14_000, 18_700, .bottom),
    ]

    private static func path(_ number: Int) -> String {
        "/tmp/Sample Hunter Academy/[Sample] Sample Hunter Academy - \(number < 10 ? "0" : "")\(number) (1080p).mkv"
    }

    static let files = (1...26).map {
        DiscoveredBatchItem(displayName: "Sample Hunter Academy \($0)", sourceKind: .burnedInVideo, primaryPath: path($0))
    }

    @MainActor
    static func episode(_ number: Int, of preset: ShowPreset, lines: [Line], songStartMs: Int) -> (job: ExtractionJob, cues: [SubtitleCue]) {
        let job = ExtractionJob(
            title: "Sample Hunter Academy \(number)", sourcePath: path(number), status: .completed, presetUID: preset.uid, presetName: preset.name
        )
        job.durationSeconds = 1_420
        let talk: [Line] = [
            ("Yohko, the gate is open.", 3_000, 5_200, .bottom), ("Then we leave before dawn.", 5_600, 8_000, .bottom),
            ("Where is Yohko now?", 150_000, 152_000, .bottom), ("Down by the harbor.", 152_400, 154_000, .bottom),
        ]
        let song = lines.map { Line($0.text, $0.start + songStartMs, $0.end + songStartMs, $0.zone) }
        let cues = (talk.prefix(2) + song + talk.suffix(2)).enumerated().map { index, line in
            let cue = SubtitleCue(
                jobUID: job.uid, index: index + 1, startMs: line.start, endMs: line.end, engineAText: line.text, engineBText: line.text,
                editedText: line.text
            )
            cue.zoneRaw = line.zone.rawValue
            return cue
        }
        job.cueCount = cues.count
        return (job, cues)
    }

    // MARK: Answers of AniList and Tenrai

    static func answer(_ request: URLRequest) -> Data {
        if request.url?.lastPathComponent == "themes" { return themes }
        return String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains("SEARCH_MATCH") ? results : cast
    }

    private static let media = [
        #""id":1,"idMal":1,"title":{"english":"Sample Hunter Academy","romaji":"Mihon Hantaa Gakuen","native":"見本ハンター学園"},"format":"TV","seasonYear":1999,"episodes":26"#,
        #""id":2,"idMal":2,"title":{"english":"Sample Hunter Academy: The Movie - The Longest Night Before the School Festival","romaji":"Gekijouban Mihon Hantaa Gakuen","native":"劇場版 見本ハンター学園"},"format":"MOVIE","seasonYear":2001,"episodes":1"#,
        #""id":3,"idMal":3,"title":{"english":"Sample Hunter Academy Second Term","romaji":"Mihon Hantaa Gakuen: Ni Gakki","native":"見本ハンター学園 二学期"},"format":"TV","seasonYear":2003,"episodes":13"#,
    ]
    private static let results = Data(#"{"data":{"Page":{"media":[\#(media.map { "{\($0)}" }.joined(separator: ","))]}}}"#.utf8)
    private static let cast: Data = {
        let names = [("Youko Asagiri", "Youko", "Asagiri", "朝霧ようこ", "MAIN"), ("Yoni", "Yoni", "", "ヨニ", "MAIN"),
                     ("Lingam", "Lingam", "", "", "SUPPORTING"), ("Castle Guard", "", "", "", "BACKGROUND")]
        let edges = names.enumerated().map { index, name in
            #"{"role":"\#(name.4)","node":{"id":\#(index),"name":{"full":"\#(name.0)","first":"\#(name.1)","last":"\#(name.2)","native":"\#(name.3)"}}}"#
        }
        return Data(#"{"data":{"Media":{\#(media[0]),"characters":{"pageInfo":{"hasNextPage":false},"edges":[\#(edges.joined(separator: ","))]}}}}"#.utf8)
    }()
    private static let themes = Data(#"""
    {"data":{"openings":["1: \"Voices in the Wind\" by Sample Singers (eps 1-13)","2: \"The Longest Night Before the Festival\" by The Example Orchestra (eps 14-26)"],
             "endings":["1: \"Lantern\" by Sample Singers (eps 1-13)","2: \"Harbor\" by Sample Singers (eps 14-26)"]}}
    """#.utf8)
}
