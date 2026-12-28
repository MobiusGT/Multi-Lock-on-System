import Foundation
import MultiLockOnSystemKit
import SwiftData
import Testing
@testable import MultiLockOnSystem

/// Frozen stored properties from the 1.2.0 release (de67de9). Build a real SQLite file
/// at runtime so this test never ships a store or opens a user's Application Support.
private enum Legacy120 {
    @Model final class ExtractionJob {
        var uid: UUID = UUID()
        var title: String = ""
        var sourcePath: String = ""
        var statusRaw: String = "queued"
        var selectedAudioTrackIndex: Int = 0
        var sttLanguageOverrideRaw: String? = nil
        var sttExtraVocabularyRaw: String? = nil
        var selectedAudioTrackLabel: String = "Track 1 — Japanese (jpn), AAC 2.0"
        var isAudioTrackManuallyPinned: Bool = false
        var probedAudioTracksJSON: String = "[]"
        var probedSubtitleTracksJSON: String = "[]"
        var probedChaptersJSON: String = "[]"
        var hasOrderedChapters: Bool = false
        var selectedSubtitleTrackIndex: Int = 0
        var selectedSubtitleCodec: String = ""
        var forcedSubtitlesOnly: Bool = false
        var presetUID: UUID? = nil
        var presetName: String = "Default"
        var cueCount: Int = 0
        var flaggedCount: Int = 0
        var durationSeconds: Double = 0
        var videoCodec: String = "hevc"
        var videoWidth: Int = 1920
        var videoHeight: Int = 1080
        var sampleAspectRatio: String = "1:1"
        var displayAspectRatio: String = "16:9"
        var videoResolution: String = "1920×1080"
        var frameRate: Double = 23.976
        var activeStageSummary: String = "Ready"
        var staleStagesRaw: String = ""
        var enableTranslationQA: Bool = false
        var isAIDraft: Bool = false
        var draftWarningDismissed: Bool = false
        var translationRevisionsJSON: String = ""
        var queueOrder: Int = 0
        var autoExportOnCompletion: Bool = false
        var lastErrorMessage: String = ""
        var inputSourceKindRaw: String = "burned_in_video"
        var companionVideoPath: String = ""
        var companionIFOPath: String = ""
        var companionSubPath: String = ""
        var dvdTitleNumber: Int = 1
        var dvdSubtitleStreamID: Int = 0x20
        var dvdSubtitleTrackLabel: String = ""
        var enableStage2VLM: Bool = true
        var enableAudioCrossCheck: Bool = true
        var mediaSourceDescriptorJSON: String? = nil
        var speakerCentroidsJSON: String? = nil
        var trackCueInclusionOverridesJSON: String? = nil
        var vocalIsolationModeRawValue: String? = nil
        var isSpotlightIndexingEnabled: Bool = false
        var createdAt: Date = Date.now
        init() {}
    }
    @Model final class SubtitleCue {
        var uid: UUID = UUID()
        var jobUID: UUID = UUID()
        var index: Int = 1
        var startMs: Int = 0
        var endMs: Int = 2000
        var zoneRaw: String = "bottom"
        var engineAText: String = ""
        var engineBText: String = ""
        var editedText: String = ""
        var isItalic: Bool = false
        var isDualSpeaker: Bool = false
        var secondaryText: String = ""
        var isNoise: Bool = false
        var noiseReason: String = ""
        var isMissingLineProbe: Bool = false
        var isVerified: Bool = false
        var flagReasonsRaw: String = ""
        var sttOriginal: String = ""
        var sttRomanized: String = ""
        var sttEnglish: String = ""
        var sttSpeakerLabel: String = ""
        var sttPrimaryDialogueText: String = ""
        var sttMossDialogueText: String = ""
        var sttReconciliationSource: String = ""
        var sttReconciliationNote: String = ""
        var sttHonorificsJSON: String = ""
        var qaNote: String = ""
        var qaFlagReason: String = ""
        var qaSuggestion: String = ""
        var qaSuggestionIsAI: Bool = false
        var cropFilename: String = ""
        var effectiveCropRectJSON: String = ""
        var wasAutoExpanded: Bool = false
        var clippedEdgesRaw: String = ""
        var isTextClipped: Bool = false
        var isTypeset: Bool = false
        var isForced: Bool = false
        var typesetCategory: String = ""
        var textColorHex: String = ""
        var isTypesetSweepProbe: Bool = false
        var typesetBoundsJSON: String = ""
        var stage2Confidence: Double = 1.0
        var hasLowTimingConfidence: Bool = false
        var timingWarningReason: String? = nil
        var userModifiedText: Bool = false
        var userModifiedTiming: Bool = false
        var userApprovedText: Bool = false
        var userApprovedTiming: Bool = false
        var isBookmarked: Bool = false
        var cueLocksRawValue: Int = 0
        var wasEscalated: Bool = false
        var escalatedByModel: String? = nil
        init() {}
    }
    @Model final class ShowPreset {
        var uid: UUID = UUID()
        var name: String = ""
        var sourceLanguage: String = "jpn"
        var hasTopZone: Bool = false
        var bottomZoneJSON: String = ""
        var topZoneJSON: String = ""
        var exclusionMasksJSON: String = "[]"
        var exclusionMaskCount: Int = 0
        var styleSamplesJSON: String = "[]"
        var styleSampleCount: Int = 0
        var timingRulesJSON: String = ""
        var glossaryEntriesJSON: String = ""
        var glossaryTermsRaw: String = ""
        var honorificsPolicyRaw: String = "flag_mismatches"
        var customHonorificsJSON: String = "[]"
        var skipOPEDChaptersInOCR: Bool = false
        var openingTemplateASSPath: String? = nil
        var endingTemplateASSPath: String? = nil
        var assFontName: String = "Arial"
        var assFontSize: Int = 48
        var assOutlineWidth: Double = 2.0
        var assShadowDepth: Double = 1.0
        var assMarginV: Int = 36
        var globalTimingOffsetMs: Int = 0
        var assStyleProfileJSON: String? = nil
        var characterSheetJSON: String? = nil
        var staffCreditsJSON: String? = nil
        var exportFilenameTemplate: String? = nil
        var translationMemoryJSON: String? = nil
        var ocrCorrectionMemoryJSON: String? = nil
        var createdAt: Date = Date.now
        init() {}
    }
}

@MainActor
@Suite(.serialized)
struct Milestone21uAppTests {
    @Test func v120StoreMigratesAllElevenDefaultsWithoutRecovery() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "v120.sqlite")
        let ids = [UUID(), UUID(), UUID()]
        try autoreleasepool {
            let container = try ModelContainer(
                for: Legacy120.ExtractionJob.self, Legacy120.SubtitleCue.self, Legacy120.ShowPreset.self,
                configurations: ModelConfiguration(url: url)
            )
            let context = container.mainContext
            for (i, id) in ids.enumerated() {
                let preset = Legacy120.ShowPreset()
                preset.name = "Show \(i)"
                let job = Legacy120.ExtractionJob()
                job.uid = id
                job.title = "Episode \(i)"
                job.presetUID = preset.uid
                job.cueCount = 1
                let cue = Legacy120.SubtitleCue()
                cue.jobUID = id
                cue.editedText = "Line \(i)"
                cue.userApprovedTiming = true
                context.insert(preset)
                context.insert(job)
                context.insert(cue)
            }
            try context.save()
        }
        for _ in 0..<2 {
            try autoreleasepool {
                let container = Store.makeContainer(at: url, backupsDirectory: root.appending(path: "backups"))
                #expect(Store.lastRecoveryOutcome == nil)
                let context = container.mainContext
                let jobs = try context.fetch(FetchDescriptor<ExtractionJob>())
                let cues = try context.fetch(FetchDescriptor<SubtitleCue>())
                let presets = try context.fetch(FetchDescriptor<ShowPreset>())
                #expect(jobs.count == ids.count && cues.count == ids.count && presets.count == ids.count)
                for (i, id) in ids.enumerated() {
                    let job = try #require(jobs.first { $0.uid == id })
                    let cue = try #require(cues.first { $0.jobUID == id })
                    let preset = try #require(presets.first { $0.uid == job.presetUID })
                    #expect(job.title == "Episode \(i)" && job.cueCount == 1 && preset.name == "Show \(i)")
                    #expect(cue.editedText == "Line \(i)" && cue.userApprovedTiming)
                    #expect(cue.sttRawSpeakerTag == "" && !cue.visionDraft && !cue.isSignMarked)
                    #expect(cue.signComment == "" && cue.songSectionRaw == "" && !cue.isKaraoke)
                    #expect(cue.listOrder == 0 && cue.dismissedHygieneRaw == "" && cue.frameTimingRaw == "" && cue.karaokeRaw == "")
                    #expect(!preset.cleanCopy)
                    #expect(job.importedSubtitleDocumentJSON == nil && job.foreignReferenceConfigJSON == nil)
                    #expect(cue.importedASSStateJSON == nil && cue.foreignReferenceText == nil)
                }
            }
        }
    }

    private func scratch() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: "mlos-21u-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func fixture(_ root: URL) throws -> (AppModel, ExtractionJob, SubtitleCue) {
        let container = try ModelContainer(for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root)
        let job = ExtractionJob(title: "One", sourcePath: "")
        let cue = SubtitleCue(jobUID: job.uid, index: 1, startMs: 0, endMs: 800,
                              engineAText: "hikari", engineBText: "", editedText: "hikari")
        container.mainContext.insert(job)
        container.mainContext.insert(cue)
        job.cueCount = 1
        try container.mainContext.save()
        model.selectedJobUID = job.uid
        return (model, job, cue)
    }

    private func track() throws -> ForeignReferenceTrack {
        try ForeignReferenceGuideEngine.parseAndClassify(content: #"""
        [Events]
        Dialogue: 0,0:00:01.00,0:00:03.00,OP_Romaji,,0,0,0,,{\k60}hi{\k70}ka{\k70}ri
        """#, fileName: "song.ass", formatHint: .ass)
    }

    @Test func archiveCopyRemapsEveryCueReferenceAndCannotMutateOriginal() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let (model, job, original) = try fixture(root)
        let preset = UUID(), old = original.uid, deleted = UUID(), slot = ThemeSlot(.op, 1)
        let event = KaraokeScriptEvent(isComment: false, layer: 0, startMs: 1000, endMs: 3000, style: "OP", text: "hikari")
        let block = ImportedKaraokeBlock(name: "OP", section: .op, scriptInfo: ["Video File: /Users/private/a.mkv"], styles: [],
            lines: [.init(event: event, sourceCueID: old), .init(event: event, sourceCueID: deleted)])
        let checkpoint = EpisodeCheckpoint(name: "Start", sourceKind: .extractionJob, episodeTitle: "One", cues: [], karaokeBlocks: [block])
        try model.projectStorage.project(job.uid).checkpoints.save(checkpoint)
        let link = KaraokeCueLink(cues: [old], startMs: 0, endMs: 800, lyric: "hikari", lane: .romaji)
        let song = try #require(ForeignReferenceGuideEngine.buildHarvestedKaraokeDocument(from: track().romajiKaraoke))
        let karaoke = ZGMFXKaraokeState(rawLyrics: "hikari", songStartMs: 0, songEndMs: 3000, document: song.document,
                                        importedBlocks: [block], cueLinks: [link])
        let series = ShowSeries(templates: [.init(slot: slot, episodeID: job.uid, episodeTitle: "One", lines: [])],
            karaokeBundles: [.init(slot: slot, sourceEpisodeID: job.uid, songBlock: block)])
        let mark = try #require(SeasonSongMark(kind: .opening, episodeID: job.uid, episodeTitle: "One", startMs: 0, endMs: 3000))
        let snapshot = ProjectArchiveStateSnapshot(
            job: .init(uid: job.uid, title: "One", sourcePath: "/tmp/episode.mkv", presetUID: preset),
            cues: [ArchivedSubtitleCue(record: original)],
            showPreset: .init(uid: preset, name: "Series", seasonSongMarks: SeasonSongMarks([mark]), series: series),
            karaokeState: karaoke)
        let url = root.appending(path: "test.stts")
        _ = try ProjectArchiveEngine.createArchive(projectID: job.uid, projectTitle: "One", episodeTitle: "One",
            appVersion: "1.2.0", stateSnapshot: snapshot, storageLayout: model.projectStorage, to: url)
        let restored = try await model.restoreProjectArchive(from: url)
        let copy = try #require(restored)
        let copiedCue = try #require(model.fetchCues(for: copy.uid).first)
        let state = try #require(model.zgmfxStore.loadKaraokeState(jobUID: copy.uid))
        let copied = try #require(state.importedBlocks?.first)
        #expect(copy.uid != job.uid && copiedCue.uid != old && state.cueLinks?.first?.cues == [copiedCue.uid])
        #expect(copied.id == block.id && copied.lines.map(\.id) == block.lines.map(\.id))
        #expect(copied.lines[0].sourceCueID == copiedCue.uid && copied.lines[1].sourceCueID != deleted)
        let saved = try model.projectStorage.project(copy.uid).checkpoints.load(id: checkpoint.id)
        #expect(saved.karaokeBlocks == [copied])
        let show = try #require(model.fetchPresets().first { $0.uid == copy.presetUID })
        #expect(show.series.karaokeBundle(slot)?.songBlock == copied)
        #expect(show.series.karaokeBundle(slot)?.sourceEpisodeID == copy.uid)
        #expect(show.series.template(slot)?.episodeID == copy.uid && show.seasonSongMarks.marks.first?.episodeID == copy.uid)

        model.karaokeJobUID = copy.uid
        model.applyKaraokeState(state)
        #expect(model.currentKaraokeCueLinks()?.first?.cues == [copiedCue.uid])
        model.restoreKaraokeCueLinks(from: karaoke)
        #expect(model.currentKaraokeCueLinks() == nil)
        _ = model.writeKaraokeTimingsToCues(undoManager: nil)
        _ = model.fitKaraokeLineToVocals(0, undoManager: nil)
        #expect(original.startMs == 0 && original.endMs == 800 && original.karaokeRaw.isEmpty)
        await model.teardownAllPlaybackControllers()
    }

    @Test func stage1PreservesLockedEditedAndChangedCuesAcrossAllCompletionPaths() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let (model, job, cue) = try fixture(root)
        let scan = [CachedStage1Cue(index: 1, startMs: 100, endMs: 500, zone: .bottom, rawText: "Scan")]
        let undo = UndoManager()
        model.mainUndoManager = undo
        func baseline() -> Stage1Baseline { Stage1Baseline(model: model, job: job, replaceImported: false) }
        let guide = try track()
        for (i, kind) in [InputSourceKind.burnedInVideo, .pgsSup, .burnedInVideo, .burnedInVideo].enumerated() {
            job.inputSourceKind = kind
            job.foreignReferenceConfig = i >= 2 ? guide.defaultConfig(filePath: "/tmp/guide.ass", mode: .exactTimingOverlay) : nil
            var saved = baseline()
            saved.fingerprint = StageCacheManager.computeFingerprints(inputs: model.stageCacheInputs(for: job)).stage1
            model.capturePipeline.stage1Baselines[job.uid] = saved
            if i == 3 { model.capturePipeline.pause(.stage1CueDetection, jobUID: job.uid) }
            cue.sttRawSpeakerTag = "Intervening edit \(i)"
            let outcome = Stage1RunOutcome(cues: scan, scannedFrames: 20, usedCache: false, wasCancelled: false)
            model.finishStage1Extraction(jobUID: job.uid, outcome: outcome, error: nil, foreignTrack: i >= 2 ? guide : nil)
            #expect(job.status == .failed && job.staleStages.contains(.stage1CueDetection))
            #expect(model.fetchCues(for: job.uid).first?.sttRawSpeakerTag == "Intervening edit \(i)")
            #expect(model.zgmfxStore.loadKaraokeState(jobUID: job.uid) == nil)
        }
        job.foreignReferenceConfig = nil
        for lock in [CueLockFlags.text, .startTime, .endTime] {
            cue.cueLocks = lock
            #expect(!model.syncSubtitleCues(from: scan, for: job, baseline: baseline()))
        }
        cue.cueLocks = []
        cue.userModifiedText = true
        #expect(!model.syncSubtitleCues(from: scan, for: job, baseline: baseline()))
        cue.userModifiedText = false
        let before = baseline()
        cue.editedText = "During preparation"
        #expect(!model.syncSubtitleCues(from: scan, for: job, baseline: before))
        let resumed = baseline()
        job.importedSubtitleDocument = .init(format: .srt, sourceFileName: "changed.srt")
        #expect(!model.syncSubtitleCues(from: scan, for: job, baseline: resumed))
        let authorized = Stage1Baseline(model: model, job: job, replaceImported: true)
        #expect(!model.syncSubtitleCues(from: [], for: job, baseline: authorized))
        #expect(job.staleStages.contains(.stage1CueDetection) && !undo.canUndo)
        #expect(model.fetchCues(for: job.uid).first?.editedText == "During preparation")
        model.beforeModelSave = { throw CocoaError(.fileWriteUnknown) }
        #expect(!model.syncSubtitleCues(from: scan, for: job, baseline: authorized))
        model.beforeModelSave = nil
        #expect(!undo.canUndo && model.fetchCues(for: job.uid).first?.uid == cue.uid)
        #expect(model.syncSubtitleCues(from: scan, for: job, baseline: authorized))
        #expect(model.fetchCues(for: job.uid).first?.editedText == "Scan")
        undo.undo()
        #expect(model.fetchCues(for: job.uid).first?.editedText == "During preparation" && job.hasImportedSubtitleSource)
        undo.redo()
        #expect(model.fetchCues(for: job.uid).first?.editedText == "Scan" && !job.hasImportedSubtitleSource)
    }

    @Test func guidedStage1ReplacesLinesAndHarvestsInOneUndoStep() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let (model, job, _) = try fixture(root)
        let guide = try track()
        job.foreignReferenceConfig = guide.defaultConfig(filePath: "/tmp/ref.ass")
        let undo = UndoManager()
        undo.groupsByEvent = false
        model.mainUndoManager = undo
        let baseline = Stage1Baseline(model: model, job: job, replaceImported: false)
        let scan = [CachedStage1Cue(index: 1, startMs: 100, endMs: 500, zone: .bottom, rawText: "Scan")]
        let saved = model.syncSubtitleCues(from: scan, for: job, baseline: baseline, foreignTrack: guide)
        try #require(saved && undo.canUndo)
        #expect(model.zgmfxStore.loadKaraokeState(jobUID: job.uid)?.document != nil)
        undo.undo()
        #expect(!undo.canUndo && model.fetchCues(for: job.uid).first?.editedText == "hikari")
        #expect(model.zgmfxStore.loadKaraokeState(jobUID: job.uid) == nil)
        undo.redo()
        #expect(model.fetchCues(for: job.uid).first?.editedText == "Scan")
        #expect(model.zgmfxStore.loadKaraokeState(jobUID: job.uid)?.document != nil)
    }

    @Test func romajiHarvestPreservesDraftTimingAndUndoAcrossActiveAndInactiveJobs() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let (model, job, _) = try fixture(root)
        let track = try track()
        let undo = UndoManager()
        undo.groupsByEvent = false
        model.karaokeJobUID = job.uid
        model.karaokeLyricsText = "Unsynthesized"
        #expect(model.harvestForeignRomajiKaraoke(from: track, for: job, undoManager: undo) == nil)
        model.karaokeLyricsText = ""
        let result = try #require(model.harvestForeignRomajiKaraoke(from: track, for: job, undoManager: undo))
        #expect(model.karaokeDocument == result.document)
        undo.undo()
        #expect(model.karaokeDocument == nil && !undo.canUndo)
        undo.redo()
        #expect(model.karaokeDocument == result.document)
        var changed = result.document
        changed.lines[0].timingSource = .estimated
        changed.lines[0].translation = "My translation"
        #expect(ForeignReferenceGuideEngine.buildHarvestedKaraokeDocument(from: track.romajiKaraoke, existingDocument: changed) == nil)
        changed.lines[0].translation = ""
        changed.lines[0].text = "Different"
        #expect(ForeignReferenceGuideEngine.buildHarvestedKaraokeDocument(from: track.romajiKaraoke, existingDocument: changed) == nil)
        changed.lines.append(changed.lines[0])
        #expect(ForeignReferenceGuideEngine.buildHarvestedKaraokeDocument(from: track.romajiKaraoke, existingDocument: changed) == nil)
        var line = result.document.lines[0]
        line.syllables = [.init(text: "hikari", romaji: "hikari", moraCount: 3, durationCs: 200)]
        #expect(ForeignReferenceGuideEngine.hasEarlierTiming(line))
        line.timingSource = .estimated
        line.leadCs = 10
        #expect(ForeignReferenceGuideEngine.hasEarlierTiming(line))
        line.leadCs = nil
        line.syllables.append(.init(text: "a", romaji: "a", moraCount: 1, durationCs: 10))
        #expect(ForeignReferenceGuideEngine.hasEarlierTiming(line))
        model.karaokeTranslationText = "Edited"
        #expect(model.harvestForeignRomajiKaraoke(from: track, for: job, undoManager: undo) == nil)
        let other = ExtractionJob(title: "Two", sourcePath: "")
        model.container.mainContext.insert(other)
        try model.container.mainContext.save()
        let store = model.zgmfxStore
        #expect(model.harvestForeignRomajiKaraoke(from: track, for: other, undoManager: undo) != nil)
        #expect(store.loadKaraokeState(jobUID: other.uid)?.document == result.document)
        #expect(store.lastActiveKaraokeJobUID() == job.uid)
        undo.undo()
        #expect(store.loadKaraokeState(jobUID: other.uid) == nil)
        undo.redo()
        #expect(store.loadKaraokeState(jobUID: other.uid)?.document == result.document)
        #expect(model.karaokeTranslationText == "Edited" && store.lastActiveKaraokeJobUID() == job.uid)
    }

    @Test func subtitleReplacementUndoRestoresDimensionsDurationAndAttachedMedia() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let (model, job, _) = try fixture(root)
        job.videoWidth = 640
        job.videoHeight = 360
        job.videoResolution = "640×360"
        job.durationSeconds = 9
        let before = CueBatchState.AttachedMedia(job)
        let parsed = try SubtitleImportEngine.parse(content: "1\n00:00:00,100 --> 00:00:04,200\nNew\n", fileName: "new.srt")
        let file = root.appending(path: "video.mkv")
        try Data([1, 2, 3]).write(to: file)
        let undo = UndoManager()
        let replaced = await model.replaceLinesWithImportedSubtitles(in: job.uid, parsed: parsed, companionVideoURL: file, undoManager: undo)
        #expect(replaced && job.sourcePath == file.path)
        let after = CueBatchState.AttachedMedia(job)
        undo.undo()
        #expect(CueBatchState.AttachedMedia(job) == before && !job.hasImportedSubtitleSource)
        #expect(model.fetchCues(for: job.uid).first?.editedText == "hikari" && !undo.canUndo)
        undo.redo()
        #expect(CueBatchState.AttachedMedia(job) == after && job.hasImportedSubtitleSource)
        #expect(model.fetchCues(for: job.uid).first?.editedText == "New")
        await model.teardownAllPlaybackControllers()
    }

    @Test func fullZGMFXImportRetainsFineAlignment() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let (model, job, _) = try fixture(root)
        let show = ShowPreset(name: "Show")
        let slot = ThemeSlot(.op, 1)
        let coarse = AcousticThemeSignature(label: "OP1", sampleRate: 16000, frameLength: 10, hopLength: 5,
            bandCount: 1, frameCount: 1, durationMs: 10, scale: 1, quantizedFrames: Data([1]))
        let fine = ShowSongFineAudioReference(durationMs: 10, anchors: [
            .init(sectionIndex: 0, sectionStartMs: 0, sectionEndMs: 10, offsetSamples: 0, sampleCount: 1, scale: 1, quantizedSamples: Data([1]))
        ])
        let entry = ShowSongAudioSignature(slot: slot, signature: coarse, fineReference: fine, lyricOriginOffsetMs: 37)
        show.series = ShowSeries(audioSignatures: [entry])
        let bundle = ZGMFXBundle(manifest: .init(episodeID: job.uid, showID: show.uid, createdAt: .now, updatedAt: .now,
            sourceMediaFingerprint: nil, appVersion: "1.2.0"),
            preset: .init(name: show.name, honorificsPolicy: show.honorificsPolicy, snapshot: show.snapshot), signatures: [coarse])
        try await model.applyZGMFXBundle(bundle, mode: .sameEpisodeFullImport, to: job)
        #expect(model.fetchPresets().first(where: { $0.uid == job.presetUID })?.series.audioSignatureRecord(slot) == entry)
        await model.teardownAllPlaybackControllers()
    }
}
