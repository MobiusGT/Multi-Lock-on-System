import CoreGraphics
import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("Character Sheet, Relationships & Confirmed WavLM Voice Bank (12-14b)")
struct CharacterVoiceBankTests {
    // MARK: - Helpers

    private func unit(_ values: [Float]) -> [Float] {
        CharacterVoiceBankMatcher.l2Normalized(values) ?? values
    }

    private func makeSolidImage(width: Int = 64, height: Int = 48) throws -> CGImage {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let ctx = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(srgbRed: 0.25, green: 0.55, blue: 0.85, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try #require(ctx.makeImage())
    }

    private func tempDir(_ prefix: String = "CharacterVoiceBankTests") throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - 1. Matcher: Cosine + Optimal 1-to-1 Hungarian, Unsure, Multi-Profile, Shared-VA, Unconfirmed

    @Test("Matcher classifies high-confidence matches and uses optimal 1-to-1 Hungarian over greedy")
    func confidentOptimalHungarianMatch() {
        // Construct two characters with close vectors so greedy would strand speaker B,
        // while optimal Hungarian pairs A -> Char1 and B -> Char2 cleanly.
        let c1 = CharacterSheetEntry(
            canonicalName: "Mikasa",
            voiceProfiles: [
                CharacterVoiceProfile(label: "Primary VA", centroid: unit([1.0, 0.0, 0.0, 0.0]), isUserConfirmed: true),
            ]
        )
        let c2 = CharacterSheetEntry(
            canonicalName: "Armin",
            voiceProfiles: [
                CharacterVoiceProfile(label: "Primary VA", centroid: unit([0.0, 1.0, 0.0, 0.0]), isUserConfirmed: true),
            ]
        )
        let sheet = ShowCharacterSheet(characters: [c1, c2])

        let speakers = [
            EpisodeSpeakerCentroid(speakerID: "S01", embedding: unit([0.98, 0.15, 0.0, 0.0]), segmentCount: 8, totalDurationMs: 24_000),
            EpisodeSpeakerCentroid(speakerID: "S02", embedding: unit([0.10, 0.99, 0.0, 0.0]), segmentCount: 6, totalDurationMs: 18_000),
            EpisodeSpeakerCentroid(speakerID: "S03", embedding: unit([0.0, 0.0, 1.0, 0.0]), segmentCount: 2, totalDurationMs: 5_000),
        ]

        let results = CharacterVoiceBankMatcher.match(speakers: speakers, against: sheet)
        #expect(results.count == 3)

        if case .confident(let charID, let profID, let sim) = results[0].classification {
            #expect(charID == c1.id)
            #expect(profID == c1.voiceProfiles[0].id)
            #expect(sim > 0.95)
        } else {
            Issue.record("Expected S01 to match Mikasa confidently, got \(results[0].classification)")
        }

        if case .confident(let charID, let profID, let sim) = results[1].classification {
            #expect(charID == c2.id)
            #expect(profID == c2.voiceProfiles[0].id)
            #expect(sim > 0.95)
        } else {
            Issue.record("Expected S02 to match Armin confidently, got \(results[1].classification)")
        }

        #expect(results[2].classification == .unmatched)
    }

    @Test("Matcher flags weak similarity (0.55..<0.72) and shared-VA narrow margin as Unsure")
    func unsureWeakAndSharedVAAmbiguity() {
        // Two different characters sharing almost the exact same voice actor centroid.
        let twinA = CharacterSheetEntry(
            canonicalName: "Rem",
            voiceProfiles: [
                CharacterVoiceProfile(label: "Primary VA", centroid: unit([1.0, 0.0, 0.0, 0.0]), isUserConfirmed: true),
            ]
        )
        let twinB = CharacterSheetEntry(
            canonicalName: "Ram",
            voiceProfiles: [
                CharacterVoiceProfile(label: "Primary VA", centroid: unit([0.995, 0.10, 0.0, 0.0]), isUserConfirmed: true),
            ]
        )
        // Distinct character for weak-similarity test (~0.64 cosine).
        let weakChar = CharacterSheetEntry(
            canonicalName: "Subaru",
            voiceProfiles: [
                CharacterVoiceProfile(label: "Primary VA", centroid: unit([0.0, 0.0, 1.0, 0.0]), isUserConfirmed: true),
            ]
        )
        let sheet = ShowCharacterSheet(characters: [twinA, twinB, weakChar])

        let speakers = [
            // Shared-VA speaker: high similarity to both Rem and Ram -> narrow margin -> MUST be .unsure with runnerUpCharacterID!
            EpisodeSpeakerCentroid(speakerID: "S01", embedding: unit([0.999, 0.04, 0.0, 0.0])),
            // Weak match (~0.64) to Subaru -> MUST be .unsure!
            EpisodeSpeakerCentroid(speakerID: "S02", embedding: unit([0.0, 0.0, 0.64, 0.768])),
        ]

        let results = CharacterVoiceBankMatcher.match(speakers: speakers, against: sheet)
        if case .unsure(let charID, _, let sim, let runnerUp) = results[0].classification {
            #expect(charID == twinA.id || charID == twinB.id)
            #expect(sim >= 0.95)
            #expect(runnerUp == (charID == twinA.id ? twinB.id : twinA.id))
        } else {
            Issue.record("Expected shared-VA ambiguity to classify as .unsure with runnerUpCharacterID, got \(results[0].classification)")
        }

        if case .unsure(let charID, _, let sim, let runnerUp) = results[1].classification {
            #expect(charID == weakChar.id)
            #expect(sim >= 0.55 && sim < 0.72)
            #expect(runnerUp == nil)
        } else {
            Issue.record("Expected weak similarity to classify as .unsure, got \(results[1].classification)")
        }
    }

    @Test("Multi-profile single character matches distinct flashback & adult speakers cleanly without false self-ambiguity")
    func multiProfileSingleCharacter() {
        let adultProfile = CharacterVoiceProfile(
            label: "Primary VA",
            centroid: unit([1.0, 0.0, 0.0, 0.0]),
            isUserConfirmed: true
        )
        let childProfile = CharacterVoiceProfile(
            label: "Young / Flashback",
            centroid: unit([0.0, 1.0, 0.0, 0.0]),
            isUserConfirmed: true
        )
        let protagonist = CharacterSheetEntry(
            canonicalName: "Eren",
            voiceProfiles: [adultProfile, childProfile]
        )
        let sheet = ShowCharacterSheet(characters: [protagonist])

        let speakers = [
            EpisodeSpeakerCentroid(speakerID: "S01", embedding: unit([0.99, 0.14, 0.0, 0.0])),
            EpisodeSpeakerCentroid(speakerID: "S02", embedding: unit([0.14, 0.99, 0.0, 0.0])),
        ]

        let results = CharacterVoiceBankMatcher.match(speakers: speakers, against: sheet)
        if case .confident(let cID, let pID, _) = results[0].classification {
            #expect(cID == protagonist.id)
            #expect(pID == adultProfile.id)
        } else {
            Issue.record("Expected adult speaker to match adult profile confidently, got \(results[0].classification)")
        }
        if case .confident(let cID, let pID, _) = results[1].classification {
            #expect(cID == protagonist.id)
            #expect(pID == childProfile.id)
        } else {
            Issue.record("Expected flashback speaker to match young profile confidently, got \(results[1].classification)")
        }
    }

    @Test("Unconfirmed voice profiles are strictly ignored by auto-matching")
    func ignoresUnconfirmedProfiles() {
        let unconfirmed = CharacterVoiceProfile(
            label: "Unconfirmed Draft",
            centroid: unit([1.0, 0.0, 0.0, 0.0]),
            isUserConfirmed: false
        )
        let character = CharacterSheetEntry(canonicalName: "Levi", voiceProfiles: [unconfirmed])
        let sheet = ShowCharacterSheet(characters: [character])

        let results = CharacterVoiceBankMatcher.match(
            speakers: [EpisodeSpeakerCentroid(speakerID: "S01", embedding: unit([1.0, 0.0, 0.0, 0.0]))],
            against: sheet
        )
        #expect(results.count == 1)
        #expect(results[0].classification == .unmatched)
    }

    // MARK: - 2. Anti-Contamination Confirmation Gate & Centroid Enrollment

    @Test("Anti-contamination invariant: unconfirmed/Unsure enrollment never mutates stored centroids; confirmed enrollment L2-normalizes")
    func confirmationGatePreventsContamination() throws {
        let initialVec = unit([1.0, 0.0, 0.0, 0.0])
        let profile = CharacterVoiceProfile(
            label: "Primary VA",
            centroid: initialVec,
            enrolledSampleCount: 2,
            isUserConfirmed: true
        )
        let character = CharacterSheetEntry(canonicalName: "Hange", voiceProfiles: [profile])
        var sheet = ShowCharacterSheet(characters: [character])

        // Attempt unconfirmed enrollment -> MUST return nil and leave centroid & sample count untouched!
        let rejectedScalar = CharacterVoiceBankMatcher.enrollConfirmedCentroid(
            existing: initialVec,
            existingSampleCount: 2,
            newEmbedding: [0.0, 1.0, 0.0, 0.0],
            isUserConfirmed: false
        )
        #expect(rejectedScalar == nil)

        let rejectedProfile = CharacterVoiceBankMatcher.enrollConfirmedSpeaker(
            into: &sheet,
            characterID: character.id,
            profileID: profile.id,
            embedding: [0.0, 1.0, 0.0, 0.0],
            isUserConfirmed: false
        )
        #expect(rejectedProfile == nil)
        #expect(sheet.characters[0].voiceProfiles[0].centroid == initialVec)
        #expect(sheet.characters[0].voiceProfiles[0].enrolledSampleCount == 2)

        // Now explicitly confirm enrollment -> MUST update weighted average, L2-normalize, and increment count!
        let enrolled = try #require(CharacterVoiceBankMatcher.enrollConfirmedSpeaker(
            into: &sheet,
            characterID: character.id,
            profileID: profile.id,
            embedding: [0.0, 2.0, 0.0, 0.0],
            isUserConfirmed: true,
            sampleEpisodeTitle: "EP04",
            representativeClip: RepresentativeVoiceClip(startMs: 12_000, endMs: 15_200)
        ))

        #expect(enrolled.isUserConfirmed)
        #expect(enrolled.enrolledSampleCount == 3)
        #expect(enrolled.sampleEpisodeTitle == "EP04")
        #expect(enrolled.representativeClip == RepresentativeVoiceClip(startMs: 12_000, endMs: 15_200))

        let norm = enrolled.centroid.reduce(0.0) { $0 + Double($1) * Double($1) }.squareRoot()
        #expect(abs(norm - 1.0) < 1e-5)
        // Weighted 2:1 toward axis 0 vs axis 1 -> [2/sqrt(5), 1/sqrt(5), 0, 0]
        #expect(abs(Double(enrolled.centroid[0]) - (2.0 / 5.0.squareRoot())) < 1e-4)
        #expect(abs(Double(enrolled.centroid[1]) - (1.0 / 5.0.squareRoot())) < 1e-4)
    }

    // MARK: - 3. Legacy S-059 Voice-Note Migration & Relationship-Aware Prompt Formatting

    @Test("Legacy S-059 voice notes migrate seamlessly with zero data loss and feed relationship-aware prompt formatters")
    func legacyMigrationAndPromptFormatters() throws {
        let legacyNotes = [
            "Haru": "Energetic, informal slang, drops g's",
            "Aki": "Reserved, polite, concise phrasing",
        ]
        var migrated = ShowCharacterSheet.migratingLegacyVoiceNotes(legacyNotes)
        #expect(migrated.characters.count == 2)
        #expect(migrated.legacyVoiceNotesDictionary == legacyNotes)

        // Re-migrating must not overwrite richer Character Sheet edits.
        let haruID = try #require(migrated.character(matchingName: "Haru")?.id)
        let akiID = try #require(migrated.character(matchingName: "Aki")?.id)
        if let idx = migrated.characters.firstIndex(where: { $0.id == haruID }) {
            migrated.characters[idx].firstPersonPronoun = "ore"
            migrated.characters[idx].honorificPreference = "casual"
            migrated.characters[idx].japaneseName = "ハル"
            migrated.characters[idx].japaneseReading = "Haru"
        }
        migrated.relationships.append(
            CharacterRelationshipRule(
                speakerCharacterID: haruID,
                addresseeCharacterID: akiID,
                preferredAddressForm: "Aki-chan",
                honorificNote: "childhood friend"
            )
        )

        let polisherContext = try #require(
            CharacterSheetPromptFormatter.dialoguePolisherSpeakerDescription(for: "Haru", in: migrated)
        )
        #expect(polisherContext.contains("Energetic, informal slang"))
        #expect(polisherContext.contains("First-person pronoun: ore"))
        #expect(polisherContext.contains("Aki → \"Aki-chan\" (childhood friend)"))

        let qaContext = try #require(CharacterSheetPromptFormatter.translationQAContext(for: migrated))
        #expect(qaContext.contains("Characters:"))
        #expect(qaContext.contains("Relationship-Aware Honorifics:"))
        #expect(qaContext.contains("Haru → Aki: \"Aki-chan\" (childhood friend)"))
    }

    // MARK: - 4. ZGMFX Bundle Round-Trip, Backward Compatibility & Season Carryover

    @Test("ZGMFXBundle persists Character Sheet across Same Episode and Season Carryover while reading legacy bundles")
    func zgmfxBundleRoundTripAndLegacyCompatibility() throws {
        let dir = try tempDir("ZGMFXCharacterSheet")
        defer { try? FileManager.default.removeItem(at: dir) }

        let alice = CharacterSheetEntry(
            canonicalName: "Setsuna",
            aliases: ["Soran"],
            japaneseName: "刹那",
            japaneseReading: "Setsuna",
            honorificPreference: "No honorifics",
            firstPersonPronoun: "ore",
            speechRegisterAndMannerisms: "Terse, solemn",
            voiceProfiles: [
                CharacterVoiceProfile(label: "Primary VA", centroid: unit([0.6, 0.8, 0.0, 0.0]), enrolledSampleCount: 3, isUserConfirmed: true),
            ]
        )
        let bob = CharacterSheetEntry(canonicalName: "Lockon", speechRegisterAndMannerisms: "Warm, teasing")
        let sheet = ShowCharacterSheet(
            characters: [alice, bob],
            relationships: [
                CharacterRelationshipRule(speakerCharacterID: bob.id, addresseeCharacterID: alice.id, preferredAddressForm: "Setsuna"),
            ]
        )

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
        let bundle = ZGMFXBundle(
            manifest: ZGMFXManifest(
                episodeID: UUID(),
                showID: UUID(),
                createdAt: .now,
                updatedAt: .now,
                sourceMediaFingerprint: nil,
                appVersion: "1.2.0"
            ),
            preset: ZGMFXPreset(
                name: "Gundam 00",
                honorificsPolicy: .keep,
                snapshot: snapshot,
                characterVoiceNotes: sheet.legacyVoiceNotesDictionary
            )
        )

        let bundleURL = dir.appendingPathComponent("Episode01.zgmfx", isDirectory: true)
        try bundle.write(to: bundleURL)
        let reloaded = try ZGMFXBundle.read(from: bundleURL)

        #expect(ZGMFXPayload.seasonCarryover.contains(.characterSheet))
        #expect(ZGMFXPayload.all.contains(.characterSheet))
        #expect(reloaded.preset?.characterSheet(applying: .seasonCarryover) == sheet)
        #expect(reloaded.preset?.characterSheet(applying: .all) == sheet)

        // Legacy pre-12-14b ZGMFXPreset with nil snapshot.characterSheet still lifts legacy characterVoiceNotes!
        let legacyPreset = ZGMFXPreset(
            name: "Legacy Show",
            honorificsPolicy: .flagMismatches,
            snapshot: ShowPresetSnapshot(
                sourceLanguage: "jpn",
                bottomZone: .defaultBottomZone,
                hasTopZone: false,
                topZone: .defaultTopZone,
                exclusionMasks: [],
                styleSampleFilenames: [],
                timingRules: .default,
                glossaryEntries: [],
                characterSheet: nil
            ),
            characterVoiceNotes: ["Tieria": "Strict, formal"]
        )
        let lifted = try #require(legacyPreset.characterSheet(applying: .seasonCarryover))
        #expect(lifted.character(matchingName: "Tieria")?.speechRegisterAndMannerisms == "Strict, formal")

        // Season carryover merge keeps local thumbnails and ignores unconfirmed incoming profiles.
        let localAlice = CharacterSheetEntry(
            id: alice.id,
            canonicalName: "Setsuna",
            faceThumbnailFilename: "local-face.png",
            speechRegisterAndMannerisms: "Local richer note"
        )
        let localSheet = ShowCharacterSheet(characters: [localAlice])
        var incomingWithUnconfirmed = sheet
        incomingWithUnconfirmed.characters[0].faceThumbnailFilename = "evil.png"
        incomingWithUnconfirmed.characters[0].voiceProfiles.append(
            CharacterVoiceProfile(label: "Draft", centroid: unit([0, 0, 1, 0]), isUserConfirmed: false)
        )
        let merged = localSheet.mergingCarryover(from: incomingWithUnconfirmed)
        let mergedSetsuna = try #require(merged.character(byID: alice.id))
        #expect(mergedSetsuna.faceThumbnailFilename == "local-face.png")
        #expect(mergedSetsuna.speechRegisterAndMannerisms == "Local richer note")
        #expect(mergedSetsuna.voiceProfiles.count == 1)
        #expect(mergedSetsuna.voiceProfiles[0].isUserConfirmed)
        #expect(merged.character(matchingName: "Lockon") != nil)
        #expect(merged.relationships.count == 1)
    }

    // MARK: - 5. Confined Face Thumbnail Storage & Symlink/Traversal Rejection

    @Test("CharacterThumbnailStorage saves under presets/<uid>/characters/ and rejects traversal & symlinks")
    func thumbnailConfinementAndTraversalRejection() throws {
        let root = try tempDir("CharacterThumbnails")
        defer { try? FileManager.default.removeItem(at: root) }

        let presetUID = UUID()
        let image = try makeSolidImage()
        let saved = try CharacterThumbnailStorage.saveThumbnail(from: image, rootDirectory: root, presetUID: presetUID)

        let expectedDir = root
            .appending(path: "presets", directoryHint: .isDirectory)
            .appending(path: presetUID.uuidString, directoryHint: .isDirectory)
            .appending(path: "characters", directoryHint: .isDirectory)
        let savedURL = expectedDir.appending(path: saved.filename)
        #expect(FileManager.default.fileExists(atPath: savedURL.path))
        #expect(!savedURL.path.contains("/Cache/"))
        #expect(CharacterThumbnailStorage.readPNGData(filename: saved.filename, rootDirectory: root, presetUID: presetUID) == saved.data)

        // Reject path traversal, subdirectories, hidden files, and non-PNG filenames.
        for bad in ["../escape.png", "sub/face.png", "/etc/passwd.png", ".hidden.png", "face.jpg", "a..b.png"] {
            #expect(CharacterSheetEntry.validatedThumbnailFilename(bad) == nil)
            #expect(CharacterThumbnailStorage.thumbnailFileURL(rootDirectory: root, presetUID: presetUID, filename: bad) == nil)
            #expect(throws: CharacterThumbnailError.self) {
                try CharacterThumbnailStorage.writePNGData(saved.data, filename: bad, rootDirectory: root, presetUID: presetUID)
            }
        }

        // Reject symlinked PNG inside characters/ directory.
        let outsideFile = root.appending(path: "outside.png")
        try saved.data.write(to: outsideFile)
        let symlinkURL = expectedDir.appending(path: "symlinked.png")
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: outsideFile)
        #expect(CharacterThumbnailStorage.thumbnailFileURL(rootDirectory: root, presetUID: presetUID, filename: "symlinked.png") == nil)
        #expect(CharacterThumbnailStorage.readPNGData(filename: "symlinked.png", rootDirectory: root, presetUID: presetUID) == nil)
    }

    // MARK: - 6. Zero Stage-Cache Churn

    @Test("Editing Character Sheet, relationships, and voice profiles produces zero Stage 1–3.5 fingerprint churn")
    func zeroStageCacheChurn() {
        let basePreset = ShowPresetSnapshot(
            sourceLanguage: "jpn",
            bottomZone: .defaultBottomZone,
            hasTopZone: false,
            topZone: .defaultTopZone,
            exclusionMasks: [],
            styleSampleFilenames: ["sample.png"],
            timingRules: .default,
            glossaryEntries: [ShowGlossaryEntry(term: "Mikasa", category: "Name")],
            characterSheet: nil
        )

        let charA = CharacterSheetEntry(
            canonicalName: "Mikasa",
            voiceProfiles: [
                CharacterVoiceProfile(label: "Primary VA", centroid: unit([1, 0, 0, 0]), isUserConfirmed: true),
            ]
        )
        let charB = CharacterSheetEntry(canonicalName: "Eren")
        var editedPreset = basePreset
        editedPreset.characterSheet = ShowCharacterSheet(
            characters: [charA, charB],
            relationships: [
                CharacterRelationshipRule(speakerCharacterID: charA.id, addresseeCharacterID: charB.id, preferredAddressForm: "Eren"),
            ]
        )

        #expect(ShowPresetFingerprint.stagesInvalidatedByCharacterSheetChange().isEmpty)
        #expect(ShowPresetFingerprint.presetHash(snapshot: basePreset) == ShowPresetFingerprint.presetHash(snapshot: editedPreset))

        let engines = EngineConfiguration()
        let baseInputs = StageCacheInputs(
            sourcePath: "/media/ep01.mkv",
            videoWidth: 1920,
            videoHeight: 1080,
            durationSeconds: 1420,
            selectedAudioTrackIndex: 0,
            preset: basePreset,
            engines: engines
        )
        let editedInputs = StageCacheInputs(
            sourcePath: "/media/ep01.mkv",
            videoWidth: 1920,
            videoHeight: 1080,
            durationSeconds: 1420,
            selectedAudioTrackIndex: 0,
            preset: editedPreset,
            engines: engines
        )
        let fpBefore = StageCacheManager.computeFingerprints(inputs: baseInputs)
        let fpAfter = StageCacheManager.computeFingerprints(inputs: editedInputs)
        #expect(fpBefore == fpAfter)
    }

    // MARK: - 7. Backward-Compatible WorkerProtocol & StageCacheManager Centroid Persistence

    @Test("WorkerStage15STTResult decodes both pre-12-14b JSON and new speaker_centroids payload cleanly")
    func workerProtocolBackwardCompatibility() throws {
        let legacyJSON = """
        {
          "segments": [
            {"id": "seg-1", "startMs": 1000, "endMs": 3500, "language": "jpn", "text": "開始する。", "speakerLabel": "S01"}
          ],
          "provider": "mlxWhisper",
          "model": "kotoba",
          "language": "jpn",
          "chunksProcessed": 1,
          "memoryReleased": true
        }
        """
        let legacy = try JSONDecoder().decode(WorkerStage15STTResult.self, from: Data(legacyJSON.utf8))
        #expect(legacy.speakerCentroids == nil)
        #expect(legacy.resolvedSpeakerCentroids.isEmpty)

        let newJSON = """
        {
          "segments": [
            {"id": "seg-1", "startMs": 1000, "endMs": 3500, "language": "jpn", "text": "開始する。", "speakerLabel": "S01"}
          ],
          "provider": "mlxWhisper",
          "model": "kotoba",
          "language": "jpn",
          "chunksProcessed": 2,
          "memoryReleased": true,
          "speaker_centroids": [
            {
              "speaker_id": "S01",
              "embedding": [3.0, 4.0],
              "segment_count": 4,
              "total_duration_ms": 11200,
              "representative_clip": {"start_ms": 1000, "end_ms": 3500}
            }
          ]
        }
        """
        let decoded = try JSONDecoder().decode(WorkerStage15STTResult.self, from: Data(newJSON.utf8))
        #expect(decoded.resolvedSpeakerCentroids.count == 1)
        let c = decoded.resolvedSpeakerCentroids[0]
        #expect(c.speakerID == "S01")
        #expect(c.segmentCount == 4)
        #expect(c.totalDurationMs == 11_200)
        #expect(c.representativeClip == RepresentativeVoiceClip(startMs: 1_000, endMs: 3_500))
        let emb = try #require(c.embedding)
        #expect(abs(emb[0] - 0.6) < 1e-5)
        #expect(abs(emb[1] - 0.8) < 1e-5)

        // StageCacheManager round-trip without touching existing Stage 1.5 stt.json decoding.
        let cacheRoot = try tempDir("Stage15CentroidsCache")
        defer { try? FileManager.default.removeItem(at: cacheRoot) }
        let manager = StageCacheManager(rootDirectory: cacheRoot)
        let jobUID = UUID()
        try manager.saveStage15SpeakerCentroids(decoded.resolvedSpeakerCentroids, jobUID: jobUID)
        #expect(manager.loadStage15SpeakerCentroids(jobUID: jobUID) == decoded.resolvedSpeakerCentroids)
    }

    // MARK: - 8. End-to-End ASS `Name` (Actor) Field Verification

    @Test("Bound canonical character speakerLabel lands cleanly in ASSExporter Name (Actor) column")
    func assExporterActorNameColumn() {
        let cues = [
            ExportableSubtitleCue(
                index: 1,
                startMs: 1_000,
                endMs: 3_500,
                zone: .bottom,
                text: "I won't let anyone hurt you.",
                speakerLabel: "Mikasa Ackerman"
            ),
            ExportableSubtitleCue(
                index: 2,
                startMs: 4_000,
                endMs: 6_000,
                zone: .bottom,
                text: "Wait for me!",
                isDualSpeaker: true,
                secondaryText: "Hurry up!",
                speakerLabel: "Armin"
            ),
            ExportableSubtitleCue(
                index: 3,
                startMs: 7_000,
                endMs: 9_000,
                zone: .top,
                text: "WALL MARIA",
                isTypeset: true,
                typesetCategory: "Sign"
            ),
        ]

        let ass = ASSExporter.render(cues, options: SubtitleExportOptions(title: "EP01"))
        let dialogueLines = ass.components(separatedBy: .newlines).filter { $0.hasPrefix("Dialogue:") }
        #expect(dialogueLines.count == 4)

        // ASS Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        let fields0 = dialogueLines[0].split(separator: ",", maxSplits: 9, omittingEmptySubsequences: false)
        #expect(fields0[4] == "Mikasa Ackerman")
        #expect(fields0[9] == "I won't let anyone hurt you.")

        let fieldsDualPrimary = dialogueLines[1].split(separator: ",", maxSplits: 9, omittingEmptySubsequences: false)
        #expect(fieldsDualPrimary[4] == "Armin")

        let fieldsDualSecondary = dialogueLines[2].split(separator: ",", maxSplits: 9, omittingEmptySubsequences: false)
        #expect(fieldsDualSecondary[3] == "Secondary")
        #expect(fieldsDualSecondary[4] == "Speaker2")

        let fieldsSign = dialogueLines[3].split(separator: ",", maxSplits: 9, omittingEmptySubsequences: false)
        #expect(fieldsSign[3] == "Typeset")
        #expect(fieldsSign[4] == "Sign")
    }
}
