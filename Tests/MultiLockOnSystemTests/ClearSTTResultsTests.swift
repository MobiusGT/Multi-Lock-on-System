import Foundation
import MultiLockOnSystemKit
import SwiftData
import Testing
@testable import MultiLockOnSystem

@Suite("17b Clear STT Results", .serialized)
@MainActor
final class ClearSTTResultsTests {
    private let root = FileManager.default.temporaryDirectory
        .appending(path: "mls-17b-clear-stt-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let storeURL: URL
    private let model: AppModel
    private let job: ExtractionJob

    init() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        storeURL = root.appending(path: "test.store")
        let container = try Self.container(at: storeURL)
        model = AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root.appending(path: "assets"))
        job = ExtractionJob(title: "Episode", sourcePath: "/tmp/offline-episode.mkv")
        job.speakerCentroids = [EpisodeSpeakerCentroid(speakerID: "SPEAKER_00", segmentCount: 1, totalDurationMs: 900)]
        container.mainContext.insert(job)
        for index in 1...3 {
            let cue = SubtitleCue(
                jobUID: job.uid, index: index, startMs: index * 2_000, endMs: index * 2_000 + 1_500,
                engineAText: "Raw \(index)", engineBText: "", editedText: "Akari-san, line \(index)"
            )
            cue.sttOriginal = "待って"
            cue.sttRomanized = "matte"
            cue.sttEnglish = "Wait"
            cue.sttPrimaryDialogueText = "待って"
            cue.sttMossDialogueText = "待って"
            cue.sttReconciliationSource = "primary"
            cue.sttReconciliationNote = "Agreed"
            cue.sttSpeakerLabel = index == 1 ? "SPEAKER_00" : "Akari"
            cue.flagReasonsRaw = "\(CueFlagReason.sttMeaningDivergence.rawValue)|other-flag"
            cue.cueLocks = [.text, .timing]
            container.mainContext.insert(cue)
        }
        try container.mainContext.save()
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private static func container(at url: URL) throws -> ModelContainer {
        try ModelContainer(
            for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self, configurations: ModelConfiguration(url: url)
        )
    }

    /// Everything the reset must not touch.
    private func subtitles(_ cues: [SubtitleCue]) -> [String] {
        cues.sorted { $0.index < $1.index }.map {
            "\($0.index)|\($0.startMs)|\($0.endMs)|\($0.editedText)|\($0.engineAText)|\($0.cueLocksRawValue)|\($0.isVerified)|\($0.sttHonorificsJSON)"
        }
    }

    @Test("Clearing empties the transcript and keeps text, timing and locks, also after a reload")
    func clearsAndSurvivesReload() throws {
        let before = subtitles(model.fetchCues(for: job.uid))
        #expect(model.clearSTTResults(for: job.uid))

        let reloaded = ModelContext(try Self.container(at: storeURL))
        let stored = try reloaded.fetch(FetchDescriptor<SubtitleCue>())
        for cues in [model.fetchCues(for: job.uid), stored] {
            #expect(cues.count == 3)
            #expect(subtitles(cues) == before)
            for cue in cues {
                #expect(!cue.hasSTTResults)
                #expect(cue.sttPrimaryDialogueText.isEmpty && cue.sttMossDialogueText.isEmpty)
                #expect(cue.sttReconciliationSource.isEmpty && cue.sttReconciliationNote.isEmpty)
                #expect(cue.flagReasons == ["other-flag"])
                let speaker = cue.index == 1 ? "" : "Akari"
                #expect(cue.sttSpeakerLabel == speaker)
            }
        }
        #expect(job.speakerCentroids.isEmpty)
    }

    @Test("One undo brings every row back")
    func undoesInOneStep() throws {
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        #expect(model.clearSTTResults(for: job.uid, undoManager: undo))
        undo.endUndoGrouping()
        undo.undo()
        for cue in model.fetchCues(for: job.uid) {
            #expect(cue.sttOriginal == "待って" && cue.sttEnglish == "Wait")
            #expect(cue.flagReasons.contains(CueFlagReason.sttMeaningDivergence.rawValue))
        }
        #expect(!undo.canUndo)
    }

    @Test("Clearing removes only the audio stages from the cache")
    func clearsOnlyAudioCache() async throws {
        let cache = model.stageCache, id = job.uid
        #expect(!cache.hasSTTResults(for: id))
        let removed = [
            cache.stage15AudioURL(for: id), cache.stage15STTURL(for: id), cache.stage15SpeakerCentroidsURL(for: id),
            cache.stage15VocalIsolatedDirectory(for: id).appending(path: "clip.wav"), cache.stage25EnrichURL(for: id),
        ]
        let kept = [cache.stage1CropsDirectory(for: id).appending(path: "a.png"), cache.stage2OCRURL(for: id)]
        for url in removed + kept {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
        }
        var manifest = cache.loadManifest(for: id)
        for stage in [PipelineStage.stage1CueDetection, .stage15AudioSTT, .stage2VisionOCR, .stage25Enrichment] {
            manifest.setRecord(StageCacheRecord(stage: stage, fingerprint: "f", itemCount: 1, relativeArtifactPath: "a"))
        }
        try cache.saveManifest(manifest)
        #expect(cache.hasSTTResults(for: id))

        #expect(model.clearSTTResults(for: id))
        await model.waitForCacheWrites()

        let fm = FileManager.default
        #expect(!cache.hasSTTResults(for: id))
        for url in removed { #expect(!fm.fileExists(atPath: url.path), "\(url.lastPathComponent) is left") }
        for url in kept { #expect(fm.fileExists(atPath: url.path)) }
        let after = cache.loadManifest(for: id)
        #expect(after.record(for: .stage1CueDetection) != nil && after.record(for: .stage2VisionOCR) != nil)
        #expect(after.record(for: .stage15AudioSTT) == nil && after.record(for: .stage25Enrichment) == nil)
        // A second run finds nothing to do and does no harm.
        #expect(model.clearSTTResults(for: id))
    }

    @Test("A running extraction blocks the reset")
    func refusesWhileExtracting() {
        model.extractionJobUID = job.uid
        #expect(!model.clearSTTResults(for: job.uid))
        #expect(model.fetchCues(for: job.uid).allSatisfy { $0.hasSTTResults })
    }
}
