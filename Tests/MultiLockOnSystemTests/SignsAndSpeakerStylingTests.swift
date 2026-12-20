import Foundation
@testable import MultiLockOnSystem
import MultiLockOnSystemKit
import Testing

@Suite("12-20b-1 Signs & Songs Track Builder and Speaker-Aware Subtitle Styling")
struct SignsAndSpeakerStylingTests {

    // MARK: - Signs & Songs Track Builder

    @Test("Deterministic filtering across all 6 output track kinds and MKV metadata")
    func deterministicFilteringAcrossSixTracks() throws {
        let dialogueID = UUID()
        let signID = UUID()
        let forcedID = UUID()
        let foreignID = UUID()
        let songID = UUID()
        let noiseID = UUID()

        let inputs: [TrackBuilderCueInput] = [
            TrackBuilderCueInput(
                id: dialogueID,
                cue: ExportableSubtitleCue(
                    index: 1, startMs: 1_000, endMs: 3_000,
                    text: "Good morning, Aki-chan!",
                    speakerLabel: "Haru"
                ),
                sttJapanese: "おはよう、アキちゃん！",
                romajiText: "Ohayou, Aki-chan!"
            ),
            TrackBuilderCueInput(
                id: signID,
                cue: ExportableSubtitleCue(
                    index: 2, startMs: 4_000, endMs: 6_000,
                    text: "NORTH STATION",
                    isTypeset: true,
                    typesetCategory: "sign",
                    typesetBounds: NormalizedRect(x: 0.2, y: 0.1, width: 0.4, height: 0.1)
                )
            ),
            TrackBuilderCueInput(
                id: forcedID,
                cue: ExportableSubtitleCue(
                    index: 3, startMs: 7_000, endMs: 9_000,
                    text: "Chapter 1: Departure"
                ),
                isForced: true
            ),
            TrackBuilderCueInput(
                id: foreignID,
                cue: ExportableSubtitleCue(
                    index: 4, startMs: 10_000, endMs: 12_000,
                    text: "C'est la vie."
                ),
                isUntranslatedForeignDialogue: true
            ),
            TrackBuilderCueInput(
                id: songID,
                cue: ExportableSubtitleCue(
                    index: 5, startMs: 13_000, endMs: 17_000,
                    text: "{\\kf40}Star{\\kf60}light",
                    isTypeset: true,
                    typesetCategory: "op"
                ),
                isSongOrKaraoke: true,
                sttJapanese: "スターライト",
                romajiText: "Sutaaraito"
            ),
            TrackBuilderCueInput(
                id: noiseID,
                cue: ExportableSubtitleCue(
                    index: 6, startMs: 18_000, endMs: 19_000,
                    text: "ARTIFACT",
                    isNoise: true
                )
            ),
        ]

        let honorificsEngine = HonorificsExportEngine(policy: .drop)
        let tracks = try SubtitleTrackBuilderEngine.buildTracks(
            SubtitleOutputTrackKind.allCases,
            from: inputs,
            overrides: [],
            honorificsEngine: honorificsEngine,
            honorificsPolicy: .drop
        )
        #expect(tracks.count == 6)

        let byKind = Dictionary(uniqueKeysWithValues: tracks.map { ($0.kind, $0) })

        // 1. English Full Dialogue (eng) — paired with Honorifics strips -chan in eng track
        let full = try #require(byKind[.englishFullDialogue])
        #expect(full.languageCode == "eng")
        #expect(full.title == "English (No Honorifics)")
        #expect(full.isDefault == true)
        #expect(full.matchedCueIDs == [dialogueID, signID, forcedID, foreignID, songID])
        #expect(full.cues.first?.text == "Good morning, Aki!")

        // 2. English Honorifics (enm) — keeps -chan and intentional enm metadata
        let honorifics = try #require(byKind[.englishHonorifics])
        #expect(honorifics.languageCode == "enm")
        #expect(honorifics.title == "English (Honorifics)")
        #expect(honorifics.isDefault == false)
        #expect(honorifics.matchedCueIDs == [dialogueID, signID, forcedID, foreignID, songID])
        #expect(honorifics.cues.first?.text == "Good morning, Aki-chan!")

        // 3. English Signs & Songs (eng) — includes signs, forced, foreign dialogue, and songs (excludes normal dialogue + noise)
        let signsAndSongs = try #require(byKind[.englishSignsAndSongs])
        #expect(signsAndSongs.languageCode == "eng")
        #expect(signsAndSongs.title == "English (Signs & Songs)")
        #expect(signsAndSongs.matchedCueIDs == [signID, forcedID, foreignID, songID])

        // 4. English Signs Only (eng) — includes signs + forced ONLY, strictly excluding songs/karaoke & dialogue
        let signsOnly = try #require(byKind[.englishSignsOnly])
        #expect(signsOnly.languageCode == "eng")
        #expect(signsOnly.title == "English (Signs Only)")
        #expect(signsOnly.matchedCueIDs == [signID, forcedID])

        // 5. Japanese Original (jpn) — pulls sttJapanese only where present
        let jp = try #require(byKind[.japaneseOriginal])
        #expect(jp.languageCode == "jpn")
        #expect(jp.title == "Japanese")
        #expect(jp.matchedCueIDs == [dialogueID, songID])
        #expect(jp.cues.map(\.text) == ["おはよう、アキちゃん！", "スターライト"])

        // 6. Romaji (jpn, Japanese (Romaji)) — pulls romajiText only where present
        let romaji = try #require(byKind[.romaji])
        #expect(romaji.languageCode == "jpn")
        #expect(romaji.title == "Japanese (Romaji)")
        #expect(romaji.matchedCueIDs == [dialogueID, songID])
        #expect(romaji.cues.map(\.text) == ["Ohayou, Aki-chan!", "Sutaaraito"])

        // MKV track specs preserve exact language/title metadata
        let dummyURL = URL(fileURLWithPath: "/tmp/test.ass")
        #expect(honorifics.muxInput(url: dummyURL).languageCode == "enm")
        #expect(honorifics.muxInput(url: dummyURL).title == "English (Honorifics)")
        #expect(signsAndSongs.muxInput(url: dummyURL).languageCode == "eng")
        #expect(signsAndSongs.muxInput(url: dummyURL).title == "English (Signs & Songs)")
        #expect(signsOnly.muxInput(url: dummyURL).languageCode == "eng")
        #expect(signsOnly.muxInput(url: dummyURL).title == "English (Signs Only)")
        #expect(jp.muxInput(url: dummyURL).languageCode == "jpn")
        #expect(jp.muxInput(url: dummyURL).title == "Japanese")
        #expect(romaji.muxInput(url: dummyURL).languageCode == "jpn")
        #expect(romaji.muxInput(url: dummyURL).title == "Japanese (Romaji)")
    }

    @Test("Manual per-cue include/exclude overrides win cleanly without mutating cue text or timing")
    func manualPerCueOverridesWinCleanly() throws {
        let dialogueID = UUID()
        let signID = UUID()
        let songID = UUID()

        let originalDialogue = ExportableSubtitleCue(
            index: 1, startMs: 1_200, endMs: 3_400, text: "Look at that sign!"
        )
        let inputs: [TrackBuilderCueInput] = [
            TrackBuilderCueInput(id: dialogueID, cue: originalDialogue),
            TrackBuilderCueInput(
                id: signID,
                cue: ExportableSubtitleCue(index: 2, startMs: 4_000, endMs: 6_000, text: "KEEP OUT", isTypeset: true)
            ),
            TrackBuilderCueInput(
                id: songID,
                cue: ExportableSubtitleCue(index: 3, startMs: 7_000, endMs: 10_000, text: "♪ Fly away ♪")
            ),
        ]

        let overrides = [
            TrackCueInclusionOverride(cueID: dialogueID, trackKind: .englishSignsOnly, included: true),
            TrackCueInclusionOverride(cueID: signID, trackKind: .englishSignsOnly, included: false),
            TrackCueInclusionOverride(cueID: songID, trackKind: .englishSignsAndSongs, included: false),
        ]

        let signsOnly = try SubtitleTrackBuilderEngine.buildTrack(
            .englishSignsOnly,
            from: inputs,
            overrides: overrides
        )
        #expect(signsOnly.matchedCueIDs == [dialogueID])
        #expect(signsOnly.cues.count == 1)
        #expect(signsOnly.cues[0].text == originalDialogue.text)
        #expect(signsOnly.cues[0].startMs == originalDialogue.startMs)
        #expect(signsOnly.cues[0].endMs == originalDialogue.endMs)

        let signsAndSongs = try SubtitleTrackBuilderEngine.buildTrack(
            .englishSignsAndSongs,
            from: inputs,
            overrides: overrides
        )
        #expect(signsAndSongs.matchedCueIDs == [signID])

        let counts = SubtitleTrackBuilderEngine.availableCueCounts(for: inputs, overrides: overrides)
        #expect(counts[.englishSignsOnly] == 1)
        #expect(counts[.englishSignsAndSongs] == 1)
        #expect(counts[.japaneseOriginal] == 0)
        #expect(counts[.romaji] == 0)
    }

    @Test("Sidecar filenames use ExportFilenameTemplate safely without collisions across shared languages")
    func sidecarFilenamesNoCollisionsAndSafePaths() {
        let context = ExportFilenameContext(
            show: "Starlight Show",
            episodeNumber: 4,
            group: "MLS",
            stem: "Starlight_04"
        )

        // Default naming preserves enm and disambiguates eng/jpn variants
        let defaultNames = SubtitleOutputTrackKind.allCases.map {
            SubtitleTrackBuilderEngine.sidecarFilename(
                for: $0, stem: "Starlight_04", fileExtension: "ass", template: nil, context: context, isMultiTrack: true
            )
        }
        #expect(defaultNames == [
            "Starlight_04.eng.ass",
            "Starlight_04.enm.ass",
            "Starlight_04.eng.signs_songs.ass",
            "Starlight_04.eng.signs.ass",
            "Starlight_04.jpn.ass",
            "Starlight_04.jpn.romaji.ass",
        ])

        // Template omitting {track} still disambiguates eng/jpn multi-tracks cleanly
        let langOnlyTemplate = ExportFilenameTemplate(pattern: "[{group}] {show} - {ep:02}.{lang}.{ext}")
        let langOnlyNames = SubtitleOutputTrackKind.allCases.map {
            SubtitleTrackBuilderEngine.sidecarFilename(
                for: $0, stem: "Starlight_04", fileExtension: "ass",
                template: langOnlyTemplate, context: context, isMultiTrack: true
            )
        }
        #expect(Set(langOnlyNames.map { $0.lowercased() }).count == 6)
        #expect(langOnlyNames[1] == "[MLS] Starlight Show - 04.enm.ass")
        #expect(langOnlyNames[2] == "[MLS] Starlight Show - 04.eng.signs_songs.ass")
        #expect(langOnlyNames[3] == "[MLS] Starlight Show - 04.eng.signs.ass")
        #expect(langOnlyNames[5] == "[MLS] Starlight Show - 04.jpn.romaji.ass")

        // Template containing {track} substitutes track tokens directly
        let trackTemplate = ExportFilenameTemplate(pattern: "[{group}] {show} - {ep:02}.{lang}.{track}.{ext}")
        let signsTrackName = SubtitleTrackBuilderEngine.sidecarFilename(
            for: .englishSignsAndSongs, stem: "Starlight_04", fileExtension: "vtt",
            template: trackTemplate, context: context, isMultiTrack: true
        )
        #expect(signsTrackName == "[MLS] Starlight Show - 04.eng.Signs_Songs.vtt")
    }

    @Test("Signs Only renderASS strips song/karaoke extraASSBundles while Signs & Songs preserves them")
    func signsOnlyExcludesKaraokeBundles() throws {
        let signCue = ExportableSubtitleCue(
            index: 1, startMs: 1_000, endMs: 3_000, text: "SCHOOL GATE", isTypeset: true, typesetCategory: "sign"
        )
        let karaokePackage = ASSNonDialoguePackage(
            rawStyleLines: ["Style: KaraokeOP,Arial,48,&H00FFFFFF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,2,1,8,64,64,36,1"],
            events: [
                ASSNonDialogueEvent(
                    layer: 0, startMs: 10_000, endMs: 14_000,
                    style: "KaraokeOP", name: "OP", marginL: "0", marginR: "0", marginV: "0", effect: "",
                    rawText: "{\\kf50}Shining star"
                )
            ]
        )
        var options = SubtitleExportOptions()
        options.extraASSBundles = [karaokePackage]

        let signsOnlyTrack = BuiltSubtitleTrack(kind: .englishSignsOnly, cues: [signCue])
        let signsSongsTrack = BuiltSubtitleTrack(kind: .englishSignsAndSongs, cues: [signCue])

        let signsOnlyASS = try signsOnlyTrack.renderASS(options: options)
        let signsSongsASS = try signsSongsTrack.renderASS(options: options)

        #expect(!signsOnlyASS.contains("KaraokeOP"))
        #expect(!signsOnlyASS.contains("Shining star"))
        #expect(signsOnlyASS.contains("SCHOOL GATE"))

        #expect(signsSongsASS.contains("KaraokeOP"))
        #expect(signsSongsASS.contains("Shining star"))
        #expect(signsSongsASS.contains("SCHOOL GATE"))
    }

    // MARK: - Speaker-Aware Subtitle Styling

    @Test("Golden zero-regression: nil or empty speaker overrides remain byte-identical at 1080p and 720p")
    func goldenZeroRegressionWhenNoSpeakerOverrides() {
        let cues = [
            ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 3_200, text: "Hello there.", speakerLabel: "Haru"),
            ExportableSubtitleCue(index: 2, startMs: 4_000, endMs: 6_500, zone: .top, text: "Top note.", speakerLabel: "Haru"),
            ExportableSubtitleCue(
                index: 3, startMs: 7_000, endMs: 9_000, text: "EXIT",
                isTypeset: true, typesetCategory: "sign", textColorHex: "#FFCC00",
                typesetBounds: NormalizedRect(x: 0.4, y: 0.2, width: 0.2, height: 0.08)
            ),
        ]

        for (w, h) in [(1920, 1080), (1280, 720)] {
            let baselineOptions = SubtitleExportOptions(videoWidth: w, videoHeight: h, title: "Episode 01")
            let baseline = ASSExporter.render(cues, options: baselineOptions)

            var nilOverrideOptions = baselineOptions
            nilOverrideOptions.speakerStyleOverrides = nil
            #expect(ASSExporter.render(cues, options: nilOverrideOptions) == baseline)

            var emptyDictOptions = baselineOptions
            emptyDictOptions.speakerStyleOverrides = [:]
            #expect(ASSExporter.render(cues, options: emptyDictOptions) == baseline)

            var blankOverrideOptions = baselineOptions
            blankOverrideOptions.speakerStyleOverrides = ["Haru": CharacterDialogueStyleOverride()]
            #expect(ASSExporter.render(cues, options: blankOverrideOptions) == baseline)

            var unusedSpeakerOptions = baselineOptions
            unusedSpeakerOptions.speakerStyleOverrides = [
                "UnusedCharacter": CharacterDialogueStyleOverride(primaryColorHex: "#FFE066", isBold: true)
            ]
            #expect(ASSExporter.render(cues, options: unusedSpeakerOptions) == baseline)
        }
    }

    @Test("Speaker overrides emit styles only for matched dialogue cues and leave Signs, Top, and Karaoke untouched")
    func speakerOverridesTargetMatchedDialogueOnly() {
        let cues = [
            ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 3_000, text: "Let's go!", speakerLabel: "Haru, Jr.\n"),
            ExportableSubtitleCue(index: 2, startMs: 3_500, endMs: 5_000, zone: .top, text: "Top line by Haru", speakerLabel: "Haru, Jr.\n"),
            ExportableSubtitleCue(index: 3, startMs: 5_500, endMs: 7_500, text: "STATION SIGN", isTypeset: true, typesetCategory: "sign", speakerLabel: "Haru, Jr.\n"),
            ExportableSubtitleCue(index: 4, startMs: 8_000, endMs: 10_000, text: "Plain narrator line", speakerLabel: "Narrator"),
        ]

        let haruOverride = CharacterDialogueStyleOverride(
            primaryColorHex: "#FFE066",
            outlineColorHex: "#112233",
            fontName: "Georgia",
            isItalic: true,
            isBold: true
        )
        let unusedOverride = CharacterDialogueStyleOverride(primaryColorHex: "#FF0000")

        var options = SubtitleExportOptions(videoWidth: 1920, videoHeight: 1080, title: "Speaker Style Test")
        options.speakerStyleOverrides = [
            "Haru, Jr.\n": haruOverride,
            "Aki": unusedOverride,
        ]
        options.extraASSBundles = [
            ASSNonDialoguePackage(
                rawStyleLines: ["Style: KaraokeRomaji,Arial,44,&H00FFFFFF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,2,1,8,64,64,36,1"],
                events: [
                    ASSNonDialogueEvent(
                        layer: 0, startMs: 12_000, endMs: 15_000,
                        style: "KaraokeRomaji", name: "Haru, Jr.", marginL: "0", marginR: "0", marginV: "0", effect: "",
                        rawText: "{\\kf40}Kimi to"
                    )
                ]
            )
        ]

        let ass = ASSExporter.render(cues, options: options)
        let sanitizedName = CharacterDialogueStyleOverride.sanitizedASSStyleName(forCharacterName: "Haru, Jr.\n")
        #expect(sanitizedName == "Speaker_Haru_Jr")
        #expect(!sanitizedName.contains(","))
        #expect(!sanitizedName.contains("\n"))

        // Emits Speaker_Haru_Jr style with BGR colors (&H0066E0FF primary, &H00332211 outline), Georgia, Bold -1, Italic -1
        #expect(ass.contains("Style: Speaker_Haru_Jr,Georgia,48,&H0066E0FF,&H000000FF,&H00332211,"))
        #expect(ass.contains(",-1,-1,0,0,100,100,0,0,1,"))
        // Unused character Aki must NOT emit a style line
        #expect(!ass.contains("Style: Speaker_Aki"))

        // Matched bottom dialogue cue gets Speaker_Haru_Jr
        #expect(ass.contains("Dialogue: 0,0:00:01.00,0:00:03.00,Speaker_Haru_Jr,Haru_ Jr.,0,0,0,,Let's go!"))
        // Top cue keeps Top style untouched
        #expect(ass.contains("Dialogue: 0,0:00:03.50,0:00:05.00,Top,Haru_ Jr.,0,0,0,,{\\an8}Top line by Haru"))
        // Sign cue keeps Typeset style untouched
        #expect(ass.contains("Dialogue: 1,0:00:05.50,0:00:07.50,Typeset,sign,0,0,0,,STATION SIGN"))
        // Unmatched speaker keeps Default
        #expect(ass.contains("Dialogue: 0,0:00:08.00,0:00:10.00,Default,Narrator,0,0,0,,Plain narrator line"))
        // Karaoke bundle keeps KaraokeRomaji untouched
        #expect(ass.contains("Dialogue: 0,0:00:12.00,0:00:15.00,KaraokeRomaji,Haru, Jr.,0,0,0,,{\\kf40}Kimi to"))
    }

    @Test("CharacterDialogueStyleOverride round-trips in ZGMFXBundle, ShowPresetBundle, and backward-compatible legacy JSON")
    func persistenceAndBundleRoundTrips() async throws {
        // 1. Legacy 12-14b CharacterSheetEntry JSON without dialogueStyleOverride decodes cleanly with nil
        let legacyJSON = """
        {
            "id": "\(UUID().uuidString)",
            "canonicalName": "Legacy Hero",
            "aliases": ["Hero"],
            "speechRegisterAndMannerisms": "Polite",
            "voiceProfiles": []
        }
        """
        let decodedLegacy = try JSONDecoder().decode(CharacterSheetEntry.self, from: Data(legacyJSON.utf8))
        #expect(decodedLegacy.canonicalName == "Legacy Hero")
        #expect(decodedLegacy.dialogueStyleOverride == nil)

        // 2. Round-trip in ShowCharacterSheet + .zgmfx bundle + carryover merge
        let styleOverride = CharacterDialogueStyleOverride(
            primaryColorHex: "#A8E6CF",
            outlineColorHex: "#1B262C",
            fontName: "Helvetica Neue",
            isItalic: false,
            isBold: true
        )
        let character = CharacterSheetEntry(
            canonicalName: "Aki",
            aliases: ["Aki-chan"],
            speechRegisterAndMannerisms: "Energetic",
            dialogueStyleOverride: styleOverride
        )
        let sheet = ShowCharacterSheet(characters: [character])
        #expect(sheet.speakerDialogueStyleOverrides["Aki"] == styleOverride)
        #expect(sheet.speakerDialogueStyleOverrides["Aki-chan"] == styleOverride)

        let tempRoot = FileManager.default.temporaryDirectory
            .appending(path: "mls-12-20b-1-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let snapshot = ShowPresetSnapshot(
            sourceLanguage: "jpn",
            bottomZone: .defaultBottomZone,
            hasTopZone: false,
            topZone: .defaultTopZone,
            exclusionMasks: [],
            styleSampleFilenames: [],
            timingRules: .default,
            glossaryEntries: [],
            characterSheet: sheet
        )
        let zgmfxURL = tempRoot.appending(path: "ep01.zgmfx", directoryHint: .isDirectory)
        let bundle = ZGMFXBundle(
            manifest: ZGMFXManifest(
                episodeID: UUID(),
                showID: UUID(),
                createdAt: .now,
                updatedAt: .now,
                sourceMediaFingerprint: nil,
                appVersion: "1.2.0"
            ),
            preset: ZGMFXPreset(name: "Test Show", honorificsPolicy: .keep, snapshot: snapshot),
            cueSheet: ZGMFXCueSheet()
        )
        try bundle.write(to: zgmfxURL)
        let reloadedZGMFX = try ZGMFXBundle.read(from: zgmfxURL)
        #expect(reloadedZGMFX.preset?.characterSheet?.characters.first?.dialogueStyleOverride == styleOverride)

        // Carryover merges speaker style onto a local character without one
        let localSheet = ShowCharacterSheet(characters: [CharacterSheetEntry(canonicalName: "Aki")])
        let carried = localSheet.mergingCarryover(from: sheet)
        #expect(carried.characters.first?.dialogueStyleOverride == styleOverride)

        // 3. Round-trip in ShowPresetBundle JSON
        let presetBundleURL = tempRoot.appending(path: "show_preset.json", directoryHint: .notDirectory)
        let presetBundle = ShowPresetBundle(
            name: "Test Show",
            sourceLanguage: "jpn",
            hasTopZone: false,
            bottomZone: .defaultBottomZone,
            topZone: .defaultTopZone,
            exclusionMasks: [],
            timingRules: .default,
            assStyle: .default,
            glossaryEntries: [],
            honorificsPolicy: .keep,
            skipOPEDChaptersInOCR: false,
            ignoredSignStyles: [],
            openingStyles: [],
            endingStyles: [],
            characterSheet: sheet
        )
        try await presetBundle.write(to: presetBundleURL, openingPath: nil, endingPath: nil)
        let readBundle = try await ShowPresetBundle.read(from: presetBundleURL)
        #expect(readBundle.characterSheet?.characters.first?.dialogueStyleOverride == styleOverride)
    }

    @Test("Speaker style & output track edits update MasteringFingerprint while keeping ShowPresetFingerprint and Stage 1–3.5 caches unchanged")
    func fingerprintIsolationBetweenMasteringAndStageCache() {
        let baseSheet = ShowCharacterSheet(characters: [
            CharacterSheetEntry(canonicalName: "Haru", speechRegisterAndMannerisms: "Calm")
        ])
        let styledSheet = ShowCharacterSheet(characters: [
            CharacterSheetEntry(
                canonicalName: "Haru",
                speechRegisterAndMannerisms: "Calm",
                dialogueStyleOverride: CharacterDialogueStyleOverride(primaryColorHex: "#FFE066", isBold: true)
            )
        ])

        let baseSnapshot = ShowPresetSnapshot(
            sourceLanguage: "jpn",
            bottomZone: .defaultBottomZone,
            hasTopZone: false,
            topZone: .defaultTopZone,
            exclusionMasks: [],
            styleSampleFilenames: [],
            timingRules: .default,
            glossaryEntries: [],
            characterSheet: baseSheet
        )
        let styledSnapshot = ShowPresetSnapshot(
            sourceLanguage: "jpn",
            bottomZone: .defaultBottomZone,
            hasTopZone: false,
            topZone: .defaultTopZone,
            exclusionMasks: [],
            styleSampleFilenames: [],
            timingRules: .default,
            glossaryEntries: [],
            characterSheet: styledSheet
        )

        // Stage 1–3.5 extraction fingerprints MUST remain identical
        #expect(ShowPresetFingerprint.presetHash(snapshot: baseSnapshot) == ShowPresetFingerprint.presetHash(snapshot: styledSnapshot))
        #expect(ShowPresetFingerprint.stagesInvalidatedByCharacterSheetChange().isEmpty)

        // MasteringFingerprint MUST change when speaker styles or output tracks change,
        // and MUST stay identical when empty/default.
        let baseFP = MasteringOperationsEngine.computeMasteringFingerprint(
            MasteringFingerprintInput(subtitleRevision: 42)
        )
        let emptyOverridesFP = MasteringOperationsEngine.computeMasteringFingerprint(
            MasteringFingerprintInput(
                subtitleRevision: 42,
                speakerStyleOverrides: [:],
                outputTracks: .defaultSingleTrack
            )
        )
        #expect(baseFP == emptyOverridesFP)

        let speakerStyledFP = MasteringOperationsEngine.computeMasteringFingerprint(
            MasteringFingerprintInput(
                subtitleRevision: 42,
                speakerStyleOverrides: styledSheet.speakerDialogueStyleOverrides
            )
        )
        #expect(speakerStyledFP != baseFP)

        let multiTrackFP = MasteringOperationsEngine.computeMasteringFingerprint(
            MasteringFingerprintInput(
                subtitleRevision: 42,
                outputTracks: MasteringOutputTracksInput(
                    selectedTracks: [.englishFullDialogue, .englishSignsAndSongs],
                    overrides: [TrackCueInclusionOverride(cueID: UUID(), trackKind: .englishSignsAndSongs, included: true)]
                )
            )
        )
        #expect(multiTrackFP != baseFP)
    }
}
