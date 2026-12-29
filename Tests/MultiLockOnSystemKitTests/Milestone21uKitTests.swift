import Foundation
import Testing
@testable import MultiLockOnSystemKit

struct Milestone21uKitTests {
    private let review = SubtitleExportOptions(includeReviewMetadata: true)

    @Test func nestedReviewEventsRejectOverflowAndReversedIntervals() throws {
        let script = ASSExporter.render([.init(index: 1, startMs: 500, endMs: 900, text: "Test")], options: review)
        let payload = try #require(script.split(whereSeparator: \.isNewline)
            .compactMap { KaraokeScriptEvent(line: $0) }.first { $0.effect == "mls:data" }?.text)
        let data = try #require(Data(base64Encoded: payload))
        var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var events = try #require(json["events"] as? [[String: Any]])
        func changed(_ start: Int, _ end: Int) throws -> String {
            events[0]["startMs"] = start
            events[0]["endMs"] = end
            json["events"] = events
            let encoded = try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys, .withoutEscapingSlashes]).base64EncodedString()
            return script.replacingOccurrences(of: payload, with: encoded)
        }
        for (start, end) in [(Int.min, 0), (0, Int.max), (21, 20), (0, SubtitleTime.limit + 1)] {
            let bad = try changed(start, end)
            #expect(throws: ASSReviewMetadata.ReadError.malformed) { try ASSReviewMetadata.readForImport(bad) }
            #expect(throws: ASSReviewMetadata.ReadError.malformed) { try ASSReviewMetadata.read(bad) }
        }
        #expect(try ASSReviewMetadata.readForImport(changed(3, 3)) != nil)
    }

    @Test func reviewMetadataRejectsPOSIXDriveUNCAndPunctuationPaths() throws {
        for path in ["/tmp/a", "[/Users/example/private.ass]", "…/Volumes/file", #"C:\private\a"#,
                     "D:/private/a", #"\\server\share\a"#, "file:/private/a", "~/a", "../a", "./a"] {
            let cue = ExportableSubtitleCue(index: 1, startMs: 0, endMs: 1000, text: "A/B",
                                            sttOriginal: path, sttEnglish: "A/B")
            let result = try #require(try ASSReviewMetadata.read(ASSExporter.render([cue], options: review)))
            #expect(result.records.first?.stt == "")
            #expect(result.records.first?.ai == "A/B")
        }
    }

    @Test func indexedASSRestorationMatches21k21lAndBoundsDenseInputs() throws {
        let cues = (0..<330).map { ExportableSubtitleCue(index: $0 + 1, startMs: 1000, endMs: 3000,
                                                          text: "Same", userApprovedText: true, cueID: UUID()) }
        let script = ASSExporter.render(cues, options: review)
        let exact = try SubtitleImportEngine.parse(content: script, fileName: "exact.ass")
        #expect(exact.summary.exactMetadataRestoredCount == cues.count)
        #expect(exact.cues.map(\.cueID) == cues.map(\.cueID))
        let edited = script.replacingOccurrences(of: ",,Same", with: ",,Edit")
        let plain = try SubtitleImportEngine.parse(content: edited, fileName: "dense.ass")
        #expect(plain.cues.count == cues.count && plain.summary.fuzzyMetadataRestoredCount == 0)
        #expect(plain.cues.allSatisfy { !$0.userApprovedText && $0.text == "Edit" })

        let one = ASSExporter.render([cues[0]], options: review)
        let moved = one.replacingOccurrences(of: "Dialogue: 0,0:00:01.00,0:00:03.00,Default",
                                             with: "Dialogue: 0,0:00:01.50,0:00:10.00,Other")
        let match = try SubtitleImportEngine.parse(content: moved, fileName: "overlap.ass")
        #expect(match.summary.fuzzyMetadataRestoredCount == 1 && match.cues.first?.cueID == cues[0].cueID)
    }

    @Test func secondaryEditsAndOneCentisecondRetimesInvalidateApprovals() throws {
        let cue = ExportableSubtitleCue(index: 1, startMs: 1000, endMs: 3000, text: "First",
            isDualSpeaker: true, secondaryText: "Second", userApprovedText: true, userApprovedTiming: true,
            frameTiming: .init(start: .init(ms: 1000, centiseconds: 100), end: .init(ms: 3000, centiseconds: 300)))
        let script = ASSExporter.render([cue], options: review)
        for (whereText, retime) in [("First", true), ("Second", true), ("Second", false)] {
            let edited = script.components(separatedBy: "\n").map { row in
                guard row.hasPrefix("Dialogue:"), row.hasSuffix(whereText) else { return row }
                return retime ? row.replacingOccurrences(of: "0:00:01.00", with: "0:00:01.01")
                    : String(row.dropLast(whereText.count)) + "Changed"
            }.joined(separator: "\n")
            let parsed = try SubtitleImportEngine.parse(content: edited, fileName: "dual.ass")
            let result = try #require(parsed.cues.first)
            #expect(parsed.cues.count == 1 && result.isDualSpeaker)
            #expect(result.userApprovedText == retime && result.userApprovedTiming != retime)
            #expect((result.frameTiming == nil) == retime)
            if !retime { #expect(result.secondaryText == "Changed") }
        }
    }

    @Test func themeSlotRejectsOverflowWithoutDroppingValidSongs() throws {
        let valid = ThemeSlot(.ed, 1000)
        #expect(ThemeSlot.parse(label: "OP") == ThemeSlot(.op, 1))
        #expect(ThemeSlot.parse(label: "ED" + String(repeating: "9", count: 60)) == nil)
        for invalid in [ThemeSlot(.op, .min), .init(.none, 1), .init(.ed, 1001), .init(.op, 0)] {
            #expect(AnimeThemes()[invalid] == nil)
            let series = ShowSeries(slotChoices: ["episode": .init(opening: 0)],
                                    karaokeBundles: [.init(slot: valid), .init(slot: invalid)])
            #expect(series.slotNumbers(.ed) == [1, 1000])
            let bytes = try JSONEncoder().encode(series)
            #expect(throws: DecodingError.self) { try JSONDecoder().decode(ShowSeries.self, from: bytes) }
        }
        let series = ShowSeries(slotChoices: ["episode": .init(opening: 0)], karaokeBundles: [.init(slot: valid)])
        let restored = try JSONDecoder().decode(ShowSeries.self, from: JSONEncoder().encode(series))
        #expect(restored.karaokeBundles.first?.slot == valid && restored.choice(.op, fileName: "episode") == 0)
    }

    @Test func carryoverPreservesLocalSongConsent() {
        let incoming = ShowSeries(themes: .init(openings: [.init(title: "Bright", applyAutomatically: true)]))
        let slot = ThemeSlot(.op, 1)
        for title in ["Bright", "Different"] {
            let local = ShowSeries(themes: .init(openings: [.init(title: title)]))
            #expect(!local.mergingCarryover(from: incoming).applyAutomatically(for: slot))
        }
        #expect(ShowSeries().mergingCarryover(from: incoming).applyAutomatically(for: slot))
        #expect(incoming.mergingCarryover(from: ShowSeries()).applyAutomatically(for: slot))
    }

    @Test func exactOverlayRespectsSpeakerPauseAndShortCue() {
        let a = ExactOverlayCueCandidate(startMs: 0, endMs: 500, zone: .bottom, ocrText: "No!", confidence: 1,
                                         foreignReferenceText: "A", actor: "One")
        var b = a
        b.startMs = 1100
        b.endMs = 1500
        #expect(ForeignReferenceGuideEngine.deduplicateAdjacentExactOverlayCues([a, b]).count == 2)
        b.startMs = 500
        b.actor = "Two"
        #expect(ForeignReferenceGuideEngine.deduplicateAdjacentExactOverlayCues([a, b]).count == 2)
        b.actor = "One"
        #expect(ForeignReferenceGuideEngine.deduplicateAdjacentExactOverlayCues([a, b]).count == 1)
        let times = ForeignReferenceGuideEngine.exactOverlaySampleTimestampsMs(startMs: 100, endMs: 160)
        #expect(times == [112, 130, 148])
    }

    @Test func extremeRenderConfigIsSafeForRestingGuideAndPopOff() throws {
        let track = try ForeignReferenceGuideEngine.parseAndClassify(
            content: #"""
            [Events]
            Dialogue: 0,0:00:01.00,0:00:03.00,OP_Romaji,,0,0,0,,{\k60}hi{\k70}ka{\k70}ri
            """#, fileName: "song.ass", formatHint: .ass)
        let song = try #require(ForeignReferenceGuideEngine.buildHarvestedKaraokeDocument(from: track.romajiKaraoke))
        var config = KaraokeRenderConfig()
        config.videoWidth = .min
        config.videoHeight = .max
        config.translationFontSize = 1e30
        config.japaneseFontSize = 1e100
        config.romajiFontSize = 1e50
        config = try JSONDecoder().decode(KaraokeRenderConfig.self, from: JSONEncoder().encode(config))
        config.applyMeasuredAdvanceRatios()
        #expect(KaraokeEngine.restingScript(for: song.document.lines[0], config: config).contains("Dialogue:"))
        for animation in [KaraokeAnimation(hasGuide: true), KaraokeAnimation(popOff: .init(physics: .floatUpEvaporate))] {
            config.animation = animation
            let script = KaraokeEngine.script(song.document, config: config)
            #expect(script.contains("PlayResY: 16384") && script.contains("Dialogue:"))
        }
    }

    /// 20o: a line that only looks like a path came back empty.
    @Test func portableArchiveKeepsTextAndCodeThatLookLikePaths() throws {
        let texts = [
            #"Alert:\NRun!"#, #"Plan B:\NGo\Nnow"#, #"Note:\hWait"#, "/whispers/ Come here.", #"{\i1}/Hey/{\i0}"#, "♪ /la la/ ♪", "../..", "D:/ no",
            "https://example.com/a", "and/or 24/7", #"Open the file:\NNow"#, #"code once,return string.format("{\\an5\\move(%d)\\t(\\frz9)}", (x)/2)"#,
        ]
        let paths = [
            "/Users/a b/c.mkv", "[/Volumes/Disk/c.mkv]", "~/Movies/c.mkv", #"C:\media\c.mkv"#, "D:/media/c.mkv", #"\\server\share\c"#,
            "file:///Users/a/c.mkv", "file:/tmp/a",
        ]
        func clean(_ value: [String: [String]]) throws -> [String: [String]] {
            try JSONDecoder().decode([String: [String]].self, from: ProjectArchiveEngine.portableJSON(JSONEncoder().encode(value)))
        }
        #expect(try clean(["editedText": texts]) == ["editedText": texts])
        #expect(try clean(["editedText": paths]) == ["editedText": paths.map { _ in "" }])
        #expect(try clean(["scriptInfoLines": ["Title: A", "Video File: ../b/c.mkv", "Audio File: /nas/c.mka"]]) == ["scriptInfoLines": ["Title: A", "", ""]])
    }

    // MARK: 20q (S-189)

    private static let textLikePaths = [
        #"Note:\NCome on"#, #"Alert:\NRun!"#, #"Note:\hWait"#, #"Plan B:\NGo"#, #"Plan B:\NGo\Nnow"#, #"A:\NNo way\nOh"#, #"A:\hHi{\i1} you{\i0}"#,
        "/whispers/", #"{\i1}/Hey/{\i0}"#, "♪ /la la/ ♪", "../..", "https://example.com/a?b=1#c", "https://ja.wikipedia.org/wiki/猫", "https://…",
        "Room:204", "EP:01", "Home:204", "Hmm...\\NYes", "Wait.../Go", "and/or 24/7", "Meet ~ /here", "models/actors", #"Open the file:\NNow"#,
        #"code once,return string.format("{\\an5\\move(%d)\\t(\\frz9)}", (x)/2)"#,
    ]
    private static let paths = [
        #"C:\NewFolder\ep01.mkv"#, #"C:\Home\user\ep01.mkv"#, #"D:\NAS\ep01.mkv"#, #"C:\New Folder\ep01.mkv"#, #"D:\NAS\Naru.mkv"#, #"C:\home\me\a"#,
        #"C:\media\c.mkv"#, "D:/media/c.mkv", #"\\server\share\c"#, "~/Anime/ep01.mkv", "~/Work/sub.ass", "~/Projects/x/a.ass", "Open (~/Movies/c.mkv)",
        "/Users/me/ep01.mkv", "[/Volumes/Disk/c.mkv]", "file:///Users/a/c.mkv", "file:/tmp/a",
    ]

    private func clean(_ value: [String: [String]]) throws -> [String: [String]] {
        try JSONDecoder().decode([String: [String]].self, from: ProjectArchiveEngine.portableJSON(JSONEncoder().encode(value)))
    }

    @Test func portableArchiveRemovesEveryHomeAndDriveFolderButNoText() throws {
        for text in Self.textLikePaths { #expect(try clean(["editedText": [text]]) == ["editedText": [text]], "\(text)") }
        for path in Self.paths { #expect(try clean(["editedText": [path]]) == ["editedText": [""]], "\(path)") }
        let fonts = ["Arial", "Hiragino Sans W3", "/nas/fonts/Custom.ttf", "~/Fonts/Custom.ttf", #"D:\NAS\Custom.otf"#, #"~\Fonts\Custom.ttf"#, "fonts/Custom.ttf"]
        #expect(try clean(["fontDependencies": fonts])["fontDependencies"]
            == ["Arial", "Hiragino Sans W3", "Custom.ttf", "Custom.ttf", "Custom.otf", "Custom.ttf", "Custom.ttf"])
    }

    @Test func fontsOfAnExportLeaveTheirFoldersBehind() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = ProjectStorageLayout(baseURL: root), job = UUID(), url = root.appending(path: "test.stts")
        try layout.project(job).exportHistory.save(EpisodeExportRecord(
            format: .ass, destinationPaths: ["/nas/out/a.ass"], subtitleRevision: 1, fontDependencies: ["Arial", "/nas/fonts/Custom.ttf", "~/Fonts/Own.ttf"]
        ))
        _ = try ProjectArchiveEngine.createArchive(
            projectID: job, projectTitle: "Test", episodeTitle: "One", appVersion: "1.3.0",
            stateSnapshot: .init(job: ArchivedExtractionJob(uid: job, title: "Episode", sourcePath: "a.mkv")), storageLayout: layout, to: url
        )
        let history = try #require(try SafeZipArchive.read(from: url).first { $0.path.contains("export_history/") })
        let text = String(decoding: history.data, as: UTF8.self)
        #expect(!text.contains("nas") && !text.contains("~/") && !text.contains("fonts/"))
        #expect(text.contains("Custom.ttf") && text.contains("Own.ttf") && text.contains("Arial"))
    }

    @Test func reviewCommentsKeepTextAndKaraokeThatLookLikePaths() throws {
        for text in Self.textLikePaths {
            let karaoke = CueKaraoke(syllables: [.init(text: text, durationCs: 100)], style: .init(name: "Song"))
            let cue = ExportableSubtitleCue(index: 1, startMs: 0, endMs: 1000, text: "Hi", speakerLabel: text, signComment: text,
                                            karaoke: karaoke, sttOriginal: text, sttRomanized: text, sttEnglish: text)
            let script = ASSExporter.render([cue], options: review)
            let read = try ASSReviewMetadata.read(script), record = try #require(read?.records.first)
            #expect([record.stt, record.romaji, record.ai, record.cue.speakerLabel, record.cue.signComment] == Array(repeating: text, count: 5), "\(text)")
            #expect(record.cue.karaoke == karaoke, "\(text)")
            let imported = try ASSReviewMetadata.readForImport(script), entry = try #require(imported?.entries.first)
            #expect(entry.stt == text && entry.cue.karaoke == karaoke, "\(text)")
        }
    }

    @Test func reviewCommentsStillLoseLocalPathsAndPrivateAddresses() throws {
        let addresses = [
            "http://localhost:9000/v1", "https://127.0.0.1/a", "http://[::1]:8080", "http://192.168.1.2:9876/v1", "http://nas/share", "http://gpu.local:8000/v1",
            "ws://box.lan/a", "smb://files.example.com/a", "https://me:pass@example.com/a", "localhost:9000", "nas.local:445", "10.0.0.2:80",
            "../a", "./a", "../../a", "../.hidden", #"..\media\a"#, #"~\Anime\a.mkv"#,
        ]
        for text in Self.paths + addresses {
            let karaoke = CueKaraoke(syllables: [.init(text: "Hi", durationCs: 100)], style: .init(name: text))
            let cue = ExportableSubtitleCue(index: 1, startMs: 0, endMs: 1000, text: "Hi", speakerLabel: text, karaoke: karaoke, sttOriginal: text, sttEnglish: "A/B")
            let read = try ASSReviewMetadata.read(ASSExporter.render([cue], options: review)), record = try #require(read?.records.first)
            #expect(record.stt.isEmpty && record.cue.speakerLabel.isEmpty && record.cue.karaoke == nil, "\(text)")
            #expect(record.ai == "A/B")
        }
    }

    @Test func portableArchiveContainsNoAbsolutePathsAndRetainsRelinkIdentity() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = ProjectStorageLayout(baseURL: root)
        let job = UUID(), url = root.appending(path: "test.stts")
        let privatePath = "/Users/secret group/media/"
        let fingerprint = ZGMFXMediaFingerprint(filename: "a.mkv", durationMs: 4000, byteSize: 272, partialHash: "abcd")
        let descriptor = MediaSourceDescriptor.bdmvPlaylist(bdmvRootPath: privatePath + "disc", playlistID: 7, angle: 2,
            provenance: .init(mediaFingerprint: fingerprint, originalBDMVRootPath: privatePath))
        let record = ArchivedExtractionJob(uid: job, title: "Episode", sourcePath: privatePath + "a.mkv",
            lastErrorMessage: "Missing [\(privatePath)film]", companionVideoPath: #"C:\secret group\v.mkv"#,
            companionIFOPath: privatePath + "v.ifo", companionSubPath: privatePath + "v.sub", mediaSourceDescriptor: descriptor,
            importedSubtitleDocument: .init(format: .ass, sourceFileName: privatePath + "a.ass",
                assHeader: .init(scriptInfoLines: ["Video File: \(privatePath)a.mkv"])),
            foreignReferenceConfig: .init(filePath: privatePath + "r.ass", fileName: "r.ass", format: .ass, contentDigest: "abc"))
        var comparison = SubCompareSession(attachedVideoPath: privatePath + "a.mkv")
        comparison.mediaSourceDescriptor = .dvdTitle(videoTSPath: privatePath + "VIDEO_TS", titleIndex: 3)
        comparison.tracks = [.init(slotIndex: 0, label: "A", sourcePath: privatePath + "a.srt", cues: [])]
        let snapshot = ProjectArchiveStateSnapshot(job: record, subCompareSession: comparison)
        let history = EpisodeExportRecord(format: .ass, destinationPaths: [privatePath + "out.ass"], subtitleRevision: 1,
            fontDependencies: ["Arial", privatePath + "a.ttf"], masteringInputsSummary: .init(fontAttachmentPaths: [privatePath + "a.ttf"]))
        try layout.project(job).exportHistory.save(history)
        let nested = String(decoding: try JSONEncoder().encode(["log": privatePath + "input"]), as: UTF8.self)
        try layout.project(job).checkpoints.save(.init(name: "Test", note: nested, sourceKind: .extractionJob, episodeTitle: "One", cues: []))
        let manifest = try ProjectArchiveEngine.createArchive(projectID: job, projectTitle: "Test", episodeTitle: "One",
            appVersion: "1.2.0", stateSnapshot: snapshot, storageLayout: layout, to: url)
        for entry in try SafeZipArchive.read(from: url) {
            #expect(!String(decoding: entry.data, as: UTF8.self).contains("secret group"))
            if let digest = manifest.files.first(where: { $0.relativePath == entry.path }) {
                #expect(digest.byteCount == entry.data.count && digest.sha256Hex == ProjectArchiveEngine.sha256Hex(entry.data))
            }
        }
        let copy = try ProjectArchiveEngine.restoreFiles(from: url, to: layout, existingProjectIDs: [job])
        let restored = try #require(copy.remappedSnapshot.job)
        #expect(restored.sourcePath == "a.mkv" && restored.companionVideoPath == "v.mkv")
        #expect(restored.foreignReferenceConfig?.filePath == "" && restored.foreignReferenceConfig?.contentDigest == "abc")
        #expect(restored.mediaSourceDescriptor?.provenance?.mediaFingerprint == fingerprint)
        #expect(restored.mediaSourceDescriptor?.provenance?.originalBDMVRootPath == nil)
        #expect(restored.mediaSourceDescriptor?.kind == .bdmvPlaylist(bdmvRootPath: "disc", playlistID: 7, angle: 2, chapterRange: nil))
        #expect(copy.remappedSnapshot.subCompareSession?.attachedVideoPath == nil)
        #expect(copy.remappedSnapshot.subCompareSession?.mediaSourceDescriptor?.kind == .dvdTitle(videoTSPath: "VIDEO_TS", titleIndex: 3))
        #expect(snapshot.job?.sourcePath == privatePath + "a.mkv")
    }
}
