import Foundation
import MultiLockOnSystemKit
import SwiftData
import Testing
@testable import MultiLockOnSystem

@MainActor
@Suite("AppModel Character Sheet, Bundle & Atomic Speaker Assignment (12-14b)")
struct CharacterVoiceBankAppTests {
    private func makeTestModel() throws -> AppModel {
        let schema = Schema([ExtractionJob.self, SubtitleCue.self, ShowPreset.self])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: config)
        return AppModel(container: container)
    }

    @Test("Atomic speaker assignment updates ASS Actor names, enforces confirmation gate, and supports single ⌘Z undo/redo")
    func atomicSpeakerAssignmentUndoRedo() throws {
        let model = try makeTestModel()
        let undoManager = UndoManager()
        undoManager.groupsByEvent = false

        let preset = ShowPreset(name: "Attack on Titan", sourceLanguage: "jpn")
        let existingChar = CharacterSheetEntry(
            canonicalName: "Mikasa",
            voiceProfiles: [
                CharacterVoiceProfile(
                    label: "Primary VA",
                    centroid: [1, 0, 0, 0],
                    enrolledSampleCount: 1,
                    isUserConfirmed: true
                ),
            ]
        )
        let unsureChar = CharacterSheetEntry(
            canonicalName: "Historia",
            voiceProfiles: [
                CharacterVoiceProfile(
                    label: "Primary VA",
                    centroid: [0, 1, 0, 0],
                    enrolledSampleCount: 2,
                    isUserConfirmed: true
                ),
            ]
        )
        preset.characterSheet = ShowCharacterSheet(characters: [existingChar, unsureChar])
        model.container.mainContext.insert(preset)

        let job = ExtractionJob(title: "EP01", sourcePath: "/nonexistent/ep01.mkv", presetUID: preset.uid, presetName: preset.name)
        model.container.mainContext.insert(job)

        let cue1 = SubtitleCue(jobUID: job.uid, index: 1, startMs: 1_000, endMs: 3_000, engineAText: "Watch out!", engineBText: "Watch out!", editedText: "Watch out!")
        cue1.sttSpeakerLabel = "S01"
        let cue2 = SubtitleCue(jobUID: job.uid, index: 2, startMs: 4_000, endMs: 6_000, engineAText: "Stay back.", engineBText: "Stay back.", editedText: "Stay back.")
        cue2.sttSpeakerLabel = "S01"
        let cue3 = SubtitleCue(jobUID: job.uid, index: 3, startMs: 7_000, endMs: 9_000, engineAText: "Are you okay?", engineBText: "Are you okay?", editedText: "Are you okay?")
        cue3.sttSpeakerLabel = "S02"
        let signCue = SubtitleCue(jobUID: job.uid, index: 4, startMs: 9_500, endMs: 11_000, engineAText: "HQ", engineBText: "HQ", editedText: "HQ")
        signCue.isTypeset = true
        signCue.typesetCategory = "Sign"
        signCue.sttSpeakerLabel = "S01"

        for cue in [cue1, cue2, cue3, signCue] {
            model.container.mainContext.insert(cue)
        }
        try model.container.mainContext.save()

        undoManager.beginUndoGrouping()
        let outcome = model.applyEpisodeSpeakerBindings(
            [
                // Confirmed confident match -> binds cues + enrolls centroid into Mikasa
                EpisodeSpeakerBindingDecision(
                    speakerID: "S01",
                    targetCharacterID: existingChar.id,
                    targetProfileID: existingChar.voiceProfiles[0].id,
                    enrollVoiceProfile: true,
                    isUserConfirmed: true,
                    embedding: [0.8, 0.6, 0, 0],
                    representativeClip: RepresentativeVoiceClip(startMs: 1_000, endMs: 3_000)
                ),
                // Unsure match with enrollment UNCHECKED -> binds cue label only, NEVER contaminates Historia's centroid!
                EpisodeSpeakerBindingDecision(
                    speakerID: "S02",
                    targetCharacterID: unsureChar.id,
                    targetProfileID: unsureChar.voiceProfiles[0].id,
                    enrollVoiceProfile: false,
                    isUserConfirmed: true,
                    embedding: [0, 0, 1, 0],
                    representativeClip: RepresentativeVoiceClip(startMs: 7_000, endMs: 9_000)
                ),
            ],
            forJobUID: job.uid,
            presetUID: preset.uid,
            undoManager: undoManager
        )
        undoManager.endUndoGrouping()

        #expect(outcome.updatedCueCount == 3)
        #expect(outcome.enrolledProfileCount == 1)
        #expect(cue1.sttSpeakerLabel == "Mikasa")
        #expect(cue2.sttSpeakerLabel == "Mikasa")
        #expect(cue3.sttSpeakerLabel == "Historia")
        // Typeset sign cue must remain untouched.
        #expect(signCue.sttSpeakerLabel == "S01")

        // Verify Mikasa enrolled (sample count 1 -> 2) while Historia's centroid was untouched!
        let mikasaAfter = try #require(preset.characterSheet.character(byID: existingChar.id))
        let historiaAfter = try #require(preset.characterSheet.character(byID: unsureChar.id))
        #expect(mikasaAfter.voiceProfiles[0].enrolledSampleCount == 2)
        #expect(historiaAfter.voiceProfiles[0].enrolledSampleCount == 2)
        #expect(historiaAfter.voiceProfiles[0].centroid == [0, 1, 0, 0])

        // Verify ASS export carries canonical character names in Name (Actor) column.
        let exportedCues = [cue1, cue2, cue3, signCue].map(ExportableSubtitleCue.init(record:))
        let assText = ASSExporter.render(exportedCues, options: SubtitleExportOptions(title: "EP01"))
        #expect(assText.contains(",Default,Mikasa,0,0,0,,Watch out!"))
        #expect(assText.contains(",Default,Historia,0,0,0,,Are you okay?"))

        // ONE atomic ⌘Z undo step restores BOTH all cue labels AND the ShowCharacterSheet!
        undoManager.undo()
        #expect(cue1.sttSpeakerLabel == "S01")
        #expect(cue2.sttSpeakerLabel == "S01")
        #expect(cue3.sttSpeakerLabel == "S02")
        #expect(preset.characterSheet.character(byID: existingChar.id)?.voiceProfiles[0].enrolledSampleCount == 1)

        // Redo restores both cleanly.
        undoManager.redo()
        #expect(cue1.sttSpeakerLabel == "Mikasa")
        #expect(cue3.sttSpeakerLabel == "Historia")
        #expect(preset.characterSheet.character(byID: existingChar.id)?.voiceProfiles[0].enrolledSampleCount == 2)

        // Clean up any UserDefaults mirror written by this test preset UID.
        UserDefaults.standard.removeObject(forKey: "preset.voiceNotes.\(preset.uid)")
    }

    @Test("ShowPreset lifts legacy S-059 UserDefaults voice notes and ShowPresetBundle round-trips Character Sheet")
    func legacyUserDefaultsMigrationAndPresetBundleRoundTrip() async throws {
        let preset = ShowPreset(name: "Test Show", sourceLanguage: "jpn")
        let key = "preset.voiceNotes.\(preset.uid)"
        defer { UserDefaults.standard.removeObject(forKey: key) }

        // Seed legacy S-059 UserDefaults storage (pre-12-14b).
        UserDefaults.standard.set(["Spike": "Laid-back, dry humor"], forKey: key)
        #expect(preset.characterSheetJSON == nil)

        // Reading characterSheet transparently lifts Spike with zero data loss.
        let lifted = preset.characterSheet
        #expect(lifted.characters.count == 1)
        #expect(lifted.character(matchingName: "Spike")?.speechRegisterAndMannerisms == "Laid-back, dry humor")

        // Round-trip via ShowPresetBundle JSON strips local thumbnail filenames and rejects private paths.
        var enriched = lifted
        enriched.characters[0].faceThumbnailFilename = "local-thumb.png"
        enriched.characters[0].firstPersonPronoun = "ore"
        preset.characterSheet = enriched

        let bundle = preset.shareableBundle
        #expect(bundle.characterSheet?.characters.first?.faceThumbnailFilename == nil)

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PresetBundleCharSheet-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileURL = dir.appendingPathComponent("Show.json")
        try await bundle.write(to: fileURL, openingPath: nil, endingPath: nil)
        let decoded = try await ShowPresetBundle.read(from: fileURL)
        #expect(decoded.characterSheet?.character(matchingName: "Spike")?.firstPersonPronoun == "ore")

        // Reject private local paths inside Character Sheet strings before sharing.
        var badBundle = bundle
        badBundle.characterSheet?.characters[0].speechRegisterAndMannerisms = "/Users/secret/notes.txt"
        let badURL = dir.appendingPathComponent("Bad.json")
        await #expect(throws: ShowPresetBundle.BundleError.self) {
            try await badBundle.write(to: badURL, openingPath: nil, endingPath: nil)
        }
    }

    @Test("VoiceClipAuditionService encodes valid PCM16 WAV and handles offline media gracefully")
    func voiceClipAuditionWAVAndOfflineSafety() {
        let wav = VoiceClipAuditionService.encodeMonoFloat32AsPCM16WAV(
            samples: [0.0, 0.5, -0.5, 1.5, -1.5, Float.nan],
            sampleRate: 48_000
        )
        #expect(wav.count == 44 + 6 * 2)
        #expect(String(data: wav.prefix(4), encoding: .ascii) == "RIFF")
        #expect(String(data: wav.subdata(in: 8..<12), encoding: .ascii) == "WAVE")

        // Offline media descriptor cleanly returns nil instead of throwing or crashing.
        let offline = MediaSourceDescriptor.file(path: "/nonexistent/path/offline-ep.mkv")
        #expect(VoiceClipAuditionService.mediaSource(from: offline) == nil)
    }
}
