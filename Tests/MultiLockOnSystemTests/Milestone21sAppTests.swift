import Foundation
import MultiLockOnSystemKit
import os
import SwiftData
import Testing
@testable import MultiLockOnSystem

@Suite("Milestone 21s (S-183) Foreign Reference Guided OCR & Relay Rescue (App)", .serialized)
struct Milestone21sAppTests {
    // MARK: - Helpers

    @MainActor
    private static func makeModel(in root: URL) throws -> (AppModel, UndoManager) {
        let container = try ModelContainer(
            for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self,
            configurations: ModelConfiguration(url: root.appending(path: "test.store"))
        )
        let model = AppModel(
            container: container,
            audioOutputEnabled: false,
            assetsRootOverride: root.appending(path: "assets")
        )
        let undo = UndoManager()
        undo.groupsByEvent = false
        model.mainUndoManager = undo
        return (model, undo)
    }

    private nonisolated struct MockRelayProvider: SubtitleTranslationProviderProtocol {
        let backend: SubtitleTranslationBackend = .mlsAIProvider
        let translationsByCueID: [UUID: String]

        func translateBatch(_ request: SubtitleTranslationBatchRequest) async throws -> SubtitleTranslationBatchResponse {
            let mapped = request.items.map { item in
                SubtitleTranslationBatchItemResult(
                    cueID: item.cueID,
                    translatedTokenizedText: translationsByCueID[item.cueID] ?? "Translated: \(item.tokenizedText)"
                )
            }
            return SubtitleTranslationBatchResponse(items: mapped, providerLabel: "Mock Relay")
        }
    }

    // MARK: - 1. Exact Timing Overlay End-to-End (Real FFmpeg + Vision)

    @Test(
        "Exact Timing Overlay samples foreign dialogue cues via batched compositeCrop, deduplicates split cues, transfers metadata, imports signs, harvests Romaji \\k karaoke, and flags empty OCR",
        .enabled(if: HardsubFixture.ffmpeg != nil && HardsubFixture.ffprobe != nil)
    )
    func exactTimingOverlayEndToEnd() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "mls-21s-exact-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let videoURL = root.appending(path: "episode.mkv")
        let frames = 220
        let lines: [HardsubFixture.Line] = [
            .init("Good morning everyone", 15..<75),
            .init("Top warning line", 90..<135, midY: 0.09),
            // 145..<180 intentionally blank on video -> tests empty-OCR flagging!
            .init("Ready to depart", 185..<215),
        ]

        let times = try await Task.detached(executorPreference: MediaScanExecutor.shared) {
            try HardsubFixture.write(to: videoURL, frames: frames, lines: lines, pan: 1, codec: HardsubFixture.h264MKV)
        }.value

        func ts(_ frame: Int) -> String {
            ASSExporter.formatTimestamp(times[min(max(0, frame), times.count - 1)])
        }

        // Foreign .ass with:
        // - 2 split foreign cues covering the SAME first English hardsub (15..<75) -> must deduplicate!
        // - 1 top + italic cue matching "Top warning line" with Actor="Commander"
        // - 1 cue over a blank video interval (145..<175) -> must stay flagged empty OCR, never dropped!
        // - 1 cue matching "Ready to depart" with Actor="Pilot"
        // - 1 positioned \pos Sign -> must import with coordinates/style/timing
        // - 2 Romaji \k Karaoke lines -> must harvest into Karaoke state
        let foreignASS = """
        [Script Info]
        ScriptType: v4.00+
        PlayResX: \(Int(HardsubFixture.size.width))
        PlayResY: \(Int(HardsubFixture.size.height))

        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: Default,Arial,44,&H00FFFFFF,&H000000FF,&H00000000,&H64000000,0,0,0,0,100,100,0,0,1,2,1,2,20,20,24,1
        Style: Sign_Gate,Arial,36,&H00FFFFFF,&H000000FF,&H00000000,&H64000000,0,0,0,0,100,100,0,0,1,2,1,5,20,20,24,1
        Style: OP_Romaji,Arial,38,&H00FFFFFF,&H0000FFFF,&H00000000,&H64000000,0,0,0,0,100,100,0,0,1,2,1,8,20,20,20,1

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,\(ts(18)),\(ts(42)),Default,Haruka,0,0,0,,Buenos días a todos.
        Dialogue: 0,\(ts(44)),\(ts(72)),Default,Haruka,0,0,0,,Espero que estén listos.
        Dialogue: 0,\(ts(92)),\(ts(132)),Default,Commander,0,0,0,,{\\i1\\an8}Alerta en la torre norte.
        Dialogue: 0,\(ts(148)),\(ts(174)),Default,Scout,0,0,0,,No se ve nada en pantalla.
        Dialogue: 0,\(ts(188)),\(ts(212)),Default,Pilot,0,0,0,,Listos para despegar.
        Dialogue: 0,\(ts(20)),\(ts(60)),Sign_Gate,,0,0,0,,{\\pos(420,120)}Puerta 04
        Dialogue: 0,0:00:01.00,0:00:03.50,OP_Romaji,,0,0,0,,{\\kf40}ka{\\kf40}ze {\\kf50}no {\\kf60}u{\\kf60}ta
        Dialogue: 0,0:00:04.00,0:00:06.50,OP_Romaji,,0,0,0,,{\\kf40}so{\\kf50}ra {\\kf50}he {\\kf50}to{\\kf60}bu
        """
        let foreignURL = root.appending(path: "foreign_es.ass")
        try foreignASS.write(to: foreignURL, atomically: true, encoding: .utf8)

        let (model, _) = try await MainActor.run { try Self.makeModel(in: root) }
        let jobUID: UUID = try await MainActor.run {
            let preset = ShowPreset(name: "Overlay Show", sourceLanguage: "jpn")
            preset.hasTopZone = true
            preset.bottomZone = .defaultBottomZone
            preset.topZone = .defaultTopZone
            model.container.mainContext.insert(preset)

            let job = ExtractionJob(
                title: "Ep 01",
                sourcePath: videoURL.path,
                status: .queued,
                presetUID: preset.uid,
                presetName: preset.name,
                durationSeconds: Double(frames) / HardsubFixture.fps,
                videoWidth: Int(HardsubFixture.size.width),
                videoHeight: Int(HardsubFixture.size.height),
                frameRate: HardsubFixture.fps
            )
            job.enableStage2VLM = false
            job.enableAudioCrossCheck = false
            model.container.mainContext.insert(job)
            try model.container.mainContext.save()
            model.selectedJobUID = job.uid
            return job.uid
        }
        await model.dependencies.probeAll()

        // Attach foreign sub off-main and switch to Exact Timing Overlay.
        let attachTask = await MainActor.run { model.attachForeignReferenceSubtitle(url: foreignURL, to: jobUID) }
        await attachTask.value

        await MainActor.run {
            model.updateForeignReferenceMode(.exactTimingOverlay, for: jobUID)
        }

        // Verify Pre-OCR Sync Probe passes cleanly when aligned (4/5 = 80% visible -> 20% blank <= 30%).
        await MainActor.run {
            model.startStage1Extraction(for: jobUID, forceRerun: true)
        }
        await model.waitForExtraction()

        try await MainActor.run {
            #expect(model.capturePipeline.foreignReference.pendingSyncProbeWarning == nil)
            let job = try #require(model.fetchJob(uid: jobUID))
            #expect(job.status == .completed, "Error: \(model.extractionErrorMessage ?? "none")")

            let cues = model.fetchCues(for: jobUID)
            let dialogueCues = cues.filter { !$0.isSign }
            let signCues = cues.filter { $0.isSign }

            // 5 foreign dialogue cues deduplicated to 4 (first 2 merged because both read "Good morning everyone").
            try #require(dialogueCues.count == 4, "Dialogue cues: \(dialogueCues.map { "\($0.editedText) | ref=\($0.foreignReferenceText ?? "")" })")
            #expect(CueClusterer.textSimilarity(dialogueCues[0].editedText, "Good morning everyone") >= 0.80)
            #expect(dialogueCues[0].sttSpeakerLabel == "Haruka")
            #expect(dialogueCues[0].foreignReferenceText?.contains("Buenos días a todos.") == true)
            #expect(dialogueCues[0].foreignReferenceText?.contains("Espero que estén listos.") == true)

            // Top + italic + actor transfer verified.
            #expect(CueClusterer.textSimilarity(dialogueCues[1].editedText, "Top warning line") >= 0.80)
            #expect(dialogueCues[1].sttSpeakerLabel == "Commander")
            #expect(dialogueCues[1].isItalic == true)
            #expect(dialogueCues[1].zoneRaw == ZoneKind.top.rawValue)

            // Empty-OCR cue kept and flagged (never dropped!).
            #expect(dialogueCues[2].editedText.isEmpty)
            #expect(dialogueCues[2].foreignReferenceText == "No se ve nada en pantalla.")
            #expect(dialogueCues[2].flagReasons.contains(CueFlagReason.missingOCRFromForeign.rawValue))
            #expect(dialogueCues[2].isFlagged == true)

            // Positioned sign imported with coordinates & lossless importedASSState.
            #expect(signCues.count == 1)
            if let sign = signCues.first {
                #expect(sign.editedText == "Puerta 04")
                #expect(sign.typesetBounds != nil)
                #expect(sign.importedASSState != nil)
            }

            // Romaji \k karaoke harvested directly into job karaoke state.
            let kState = try #require(model.zgmfxStore.loadKaraokeState(jobUID: jobUID))
            #expect(kState.document?.lines.count == 2)
            #expect(kState.songStartMs == 1_000 && kState.songEndMs == 6_500)
        }
    }

    // MARK: - 2. Pre-OCR Sync Probe Triggers Warning on Misaligned Track

    @Test(
        "Pre-OCR Sync Probe pauses with warning when > 30% of probed cues are blank and succeeds after offset fix",
        .enabled(if: HardsubFixture.ffmpeg != nil && HardsubFixture.ffprobe != nil)
    )
    func preOCRSyncProbeWarnsWhenMisaligned() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "mls-21s-probe-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let videoURL = root.appending(path: "shifted.mkv")
        let frames = 180
        // Hardsubs appear late (frames 110..<170); foreign cues placed early (frames 10..<65) -> 100% blank!
        let lines: [HardsubFixture.Line] = [
            .init("Shifted line one", 110..<138),
            .init("Shifted line two", 142..<170),
        ]
        let times = try await Task.detached(executorPreference: MediaScanExecutor.shared) {
            try HardsubFixture.write(to: videoURL, frames: frames, lines: lines, pan: 0, codec: HardsubFixture.h264MKV)
        }.value

        let shiftMs = times[110] - times[10]
        let misalignedSRT = """
        1
        \(SRTExporter.formatTimestamp(times[10])) --> \(SRTExporter.formatTimestamp(times[35]))
        Línea uno desplazada.

        2
        \(SRTExporter.formatTimestamp(times[42])) --> \(SRTExporter.formatTimestamp(times[68]))
        Línea dos desplazada.
        """
        let foreignURL = root.appending(path: "misaligned.srt")
        try misalignedSRT.write(to: foreignURL, atomically: true, encoding: .utf8)

        let (model, _) = try await MainActor.run { try Self.makeModel(in: root) }
        let jobUID: UUID = try await MainActor.run {
            let preset = ShowPreset(name: "Probe Show", sourceLanguage: "jpn")
            model.container.mainContext.insert(preset)
            let job = ExtractionJob(
                title: "Probe Ep",
                sourcePath: videoURL.path,
                status: .queued,
                presetUID: preset.uid,
                presetName: preset.name,
                durationSeconds: Double(frames) / HardsubFixture.fps,
                videoWidth: Int(HardsubFixture.size.width),
                videoHeight: Int(HardsubFixture.size.height),
                frameRate: HardsubFixture.fps
            )
            job.enableStage2VLM = false
            job.enableAudioCrossCheck = false
            model.container.mainContext.insert(job)
            try model.container.mainContext.save()
            model.selectedJobUID = job.uid
            return job.uid
        }
        await model.dependencies.probeAll()

        let attachTask = await MainActor.run { model.attachForeignReferenceSubtitle(url: foreignURL, to: jobUID) }
        await attachTask.value
        await MainActor.run {
            model.updateForeignReferenceMode(.exactTimingOverlay, for: jobUID)
            model.startStage1Extraction(for: jobUID, forceRerun: true)
        }
        await model.waitForExtraction()

        // Must pause with Sync Probe warning (> 30% blank).
        try await MainActor.run {
            let warning = try #require(model.capturePipeline.foreignReference.pendingSyncProbeWarning)
            #expect(warning.jobUID == jobUID)
            #expect(warning.probeResult.shouldWarn == true)
            #expect(warning.probeResult.visibleTextCount == 0)
            #expect(warning.probeResult.probedCount == 2)
            #expect(warning.probeResult.summaryText == "0 of 2 cues had visible text")
        }

        // Resolving via Adjust Offset shifts the foreign cues onto the actual hardsubs and completes cleanly!
        await MainActor.run {
            model.resolveSyncProbeAdjustOffset(shiftMs)
        }
        await model.waitForExtraction()

        try await MainActor.run {
            #expect(model.capturePipeline.foreignReference.pendingSyncProbeWarning == nil)
            let job = try #require(model.fetchJob(uid: jobUID))
            #expect(job.status == .completed)
            let cues = model.fetchCues(for: jobUID)
            try #require(cues.count == 2)
            #expect(CueClusterer.textSimilarity(cues[0].editedText, "Shifted line one") >= 0.80)
            #expect(CueClusterer.textSimilarity(cues[1].editedText, "Shifted line two") >= 0.80)
        }
    }

    // MARK: - 3. Windowed Scan & Bitmap OCR Metadata Transfer

    @Test(
        "Windowed Scan passes merged ±1.0 s ranges into Stage 1 and aligns foreign metadata onto discovered hardsub cues",
        .enabled(if: HardsubFixture.ffmpeg != nil && HardsubFixture.ffprobe != nil)
    )
    func windowedScanAndBitmapMetadataTransfer() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "mls-21s-win-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let videoURL = root.appending(path: "windowed.mkv")
        let frames = 200
        let lines: [HardsubFixture.Line] = [
            .init("Opening dialogue", 18..<52),
            // Empty action stretch between frames 52..145 (skipped by Windowed Scan ranges!)
            .init("Final confirmation", 148..<182),
        ]
        let times = try await Task.detached(executorPreference: MediaScanExecutor.shared) {
            try HardsubFixture.write(to: videoURL, frames: frames, lines: lines, pan: 1, codec: HardsubFixture.h264MKV)
        }.value

        func ts(_ frame: Int) -> String {
            ASSExporter.formatTimestamp(times[min(max(0, frame), times.count - 1)])
        }
        let foreignASS = """
        [Script Info]
        ScriptType: v4.00+
        PlayResX: 1280
        PlayResY: 720

        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: Default,Arial,44,&H00FFFFFF,&H000000FF,&H00000000,&H64000000,0,0,0,0,100,100,0,0,1,2,1,2,20,20,24,1

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,\(ts(20)),\(ts(50)),Default,Nadia,0,0,0,,{\\i1}Diálogo inicial de prueba.
        Dialogue: 0,\(ts(150)),\(ts(180)),Default,Taro,0,0,0,,Confirmación final de la misión.
        """
        let foreignURL = root.appending(path: "win_es.ass")
        try foreignASS.write(to: foreignURL, atomically: true, encoding: .utf8)

        let (model, _) = try await MainActor.run { try Self.makeModel(in: root) }
        let jobUID: UUID = try await MainActor.run {
            let preset = ShowPreset(name: "Window Show", sourceLanguage: "jpn")
            model.container.mainContext.insert(preset)
            let job = ExtractionJob(
                title: "Window Ep",
                sourcePath: videoURL.path,
                status: .queued,
                presetUID: preset.uid,
                presetName: preset.name,
                durationSeconds: Double(frames) / HardsubFixture.fps,
                videoWidth: Int(HardsubFixture.size.width),
                videoHeight: Int(HardsubFixture.size.height),
                frameRate: HardsubFixture.fps
            )
            job.enableStage2VLM = false
            job.enableAudioCrossCheck = false
            model.container.mainContext.insert(job)
            try model.container.mainContext.save()
            model.selectedJobUID = job.uid
            return job.uid
        }
        await model.dependencies.probeAll()

        let attachTask = await MainActor.run { model.attachForeignReferenceSubtitle(url: foreignURL, to: jobUID) }
        await attachTask.value
        await MainActor.run {
            #expect(model.fetchJob(uid: jobUID)?.foreignReferenceConfig?.mode == .windowedScan)
            model.startStage1Extraction(for: jobUID, forceRerun: true)
        }
        await model.waitForExtraction()

        try await MainActor.run {
            let cues = model.fetchCues(for: jobUID)
            try #require(cues.count == 2, "Error: \(model.extractionErrorMessage ?? "none") | cues=\(cues.map(\.editedText))")
            #expect(CueClusterer.textSimilarity(cues[0].editedText, "Opening dialogue") >= 0.80)
            #expect(cues[0].sttSpeakerLabel == "Nadia")
            #expect(cues[0].isItalic == true)
            #expect(cues[0].foreignReferenceText == "Diálogo inicial de prueba.")
            #expect(CueClusterer.textSimilarity(cues[1].editedText, "Final confirmation") >= 0.80)
            #expect(cues[1].sttSpeakerLabel == "Taro")
            #expect(cues[1].foreignReferenceText == "Confirmación final de la misión.")
        }

        // Also verify Bitmap OCR path transfers metadata onto PGS/VobSub bitmap cues cleanly.
        let track = try ForeignReferenceGuideEngine.loadAndClassify(url: foreignURL)
        let cfg = track.defaultConfig(filePath: foreignURL.path, mode: .offMetadataOnly)
        let bitmapCues: [CachedStage1Cue] = [
            CachedStage1Cue(index: 1, startMs: times[18], endMs: times[52], zone: .bottom, rawText: "Bitmap line 1"),
            CachedStage1Cue(index: 2, startMs: times[148], endMs: times[182], zone: .bottom, rawText: "Bitmap line 2"),
        ]
        let transferred = Stage1Runner.applyForeignMetadataAndSigns(to: bitmapCues, track: track, config: cfg)
        #expect(transferred.count == 2)
        #expect(transferred[0].speakerLabel == "Nadia" && transferred[0].isItalic == true)
        #expect(transferred[0].foreignReferenceText == "Diálogo inicial de prueba.")
        #expect(transferred[1].speakerLabel == "Taro")
    }

    // MARK: - 4. Fill from Foreign Sub (S-081 Single-Cue Rescue + Atomic ⌘Z + Lock Respect)

    @MainActor
    @Test("Fill from Foreign Sub translates one empty/truncated cue in one atomic ⌘Z step and respects CueLockFlags.text")
    func fillFromForeignSubAtomicUndoAndLockRespect() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "mls-21s-fill-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let (model, undo) = try Self.makeModel(in: root)
        let job = ExtractionJob(title: "Fill Ep", sourcePath: "/tmp/fill.mkv", status: .completed)
        model.container.mainContext.insert(job)

        let emptyCue = SubtitleCue(
            jobUID: job.uid, index: 1, startMs: 1_000, endMs: 3_000,
            engineAText: "", engineBText: "", editedText: ""
        )
        emptyCue.foreignReferenceText = "Necesitamos encontrar la salida."
        emptyCue.refreshForeignOCRCoverageFlags()

        let lockedCue = SubtitleCue(
            jobUID: job.uid, index: 2, startMs: 4_000, endMs: 6_000,
            engineAText: "Wait", engineBText: "", editedText: "Wait"
        )
        lockedCue.foreignReferenceText = "Espera a que todos lleguen al puente principal."
        lockedCue.cueLocks = [.text]

        model.container.mainContext.insert(emptyCue)
        model.container.mainContext.insert(lockedCue)
        try model.container.mainContext.save()

        #expect(emptyCue.flagReasons.contains(CueFlagReason.missingOCRFromForeign.rawValue))

        let provider = MockRelayProvider(translationsByCueID: [
            emptyCue.uid: "We need to find the exit.",
            lockedCue.uid: "Wait for everyone to reach the main bridge.",
        ])

        // Unlocked empty cue fills via S-081 in one atomic ⌘Z step.
        undo.beginUndoGrouping()
        let fillTask = model.fillCueFromForeignReference(
            cueUID: emptyCue.uid,
            providerOverride: provider,
            undoManager: undo
        )
        let didFill = await fillTask.value
        undo.endUndoGrouping()

        #expect(didFill == true)
        #expect(emptyCue.editedText == "We need to find the exit.")
        #expect(emptyCue.userModifiedText == true)
        #expect(!emptyCue.flagReasons.contains(CueFlagReason.missingOCRFromForeign.rawValue))

        // Single ⌘Z restores empty text and re-enables the flag.
        undo.undo()
        #expect(emptyCue.editedText.isEmpty)
        #expect(emptyCue.flagReasons.contains(CueFlagReason.missingOCRFromForeign.rawValue))

        // Redo restores the filled translation.
        undo.redo()
        #expect(emptyCue.editedText == "We need to find the exit.")

        // Text-locked cue is strictly untouched.
        let lockedTask = model.fillCueFromForeignReference(
            cueUID: lockedCue.uid,
            providerOverride: provider,
            undoManager: undo
        )
        let didFillLocked = await lockedTask.value
        #expect(didFillLocked == false)
        #expect(lockedCue.editedText == "Wait")
    }

    // MARK: - 5. Legacy SwiftData & .stts Archive Migration + Zero Glossary Mutation

    @MainActor
    @Test("Legacy SwiftData models and .stts archives decode cleanly with nil defaults and round-trip foreign reference fields")
    func legacyMigrationArchiveRoundTripAndGlossaryIsolation() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "mls-21s-mig-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let (model, _) = try Self.makeModel(in: root)
        let preset = ShowPreset(name: "Migration Show", sourceLanguage: "jpn")
        preset.glossaryEntries = [ShowGlossaryEntry(term: "ExistingTerm")]
        model.container.mainContext.insert(preset)

        let job = ExtractionJob(
            title: "Mig Ep",
            sourcePath: "/tmp/mig.mkv",
            status: .completed,
            presetUID: preset.uid,
            presetName: preset.name
        )
        #expect(job.foreignReferenceConfigJSON == nil)
        #expect(job.foreignReferenceConfig == nil)

        let cue = SubtitleCue(
            jobUID: job.uid, index: 1, startMs: 1_000, endMs: 3_000,
            engineAText: "Hello", engineBText: "", editedText: "Hello"
        )
        #expect(cue.foreignReferenceText == nil)
        model.container.mainContext.insert(job)
        model.container.mainContext.insert(cue)
        try model.container.mainContext.save()

        // Verify legacy archived JSON without new 21s keys decodes cleanly with nil defaults.
        let archivedJobBefore = ArchivedExtractionJob(record: job)
        let archivedCueBefore = ArchivedSubtitleCue(record: cue)
        var jobDict = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(archivedJobBefore)) as? [String: Any])
        var cueDict = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(archivedCueBefore)) as? [String: Any])
        jobDict.removeValue(forKey: "foreignReferenceConfig")
        cueDict.removeValue(forKey: "foreignReferenceText")

        let legacyJob = try JSONDecoder().decode(ArchivedExtractionJob.self, from: JSONSerialization.data(withJSONObject: jobDict))
        let legacyCue = try JSONDecoder().decode(ArchivedSubtitleCue.self, from: JSONSerialization.data(withJSONObject: cueDict))
        #expect(legacyJob.foreignReferenceConfig == nil)
        #expect(legacyCue.foreignReferenceText == nil)

        // Attach foreign config + foreignReferenceText and verify .stts archive snapshot round-trip.
        job.foreignReferenceConfig = ForeignReferenceConfig(
            filePath: "/tmp/ref_es.ass",
            fileName: "ref_es.ass",
            format: .ass,
            offsetMs: 250,
            mode: .exactTimingOverlay,
            importPositionedSigns: true,
            harvestRomajiKaraoke: true,
            hintProperNouns: true,
            dialogueCount: 40,
            signCount: 3,
            romajiKaraokeCount: 8,
            isLatinScript: true,
            contentDigest: "abc123"
        )
        cue.foreignReferenceText = "Hola mundo."
        try model.container.mainContext.save()

        let snapshot = try model.makeProjectArchiveSnapshot(for: job)
        #expect(snapshot.job?.foreignReferenceConfig == job.foreignReferenceConfig)
        #expect(snapshot.cues.first?.foreignReferenceText == "Hola mundo.")

        let restoredJob = ExtractionJob(archived: try #require(snapshot.job))
        let restoredCue = SubtitleCue(archived: try #require(snapshot.cues.first))
        #expect(restoredJob.foreignReferenceConfig == job.foreignReferenceConfig)
        #expect(restoredCue.foreignReferenceText == "Hola mundo.")

        // Glossary edits still never invalidate Stage 1 fingerprint (21r rule preserved!).
        let fpBefore = StageCacheManager.computeFingerprints(inputs: model.stageCacheInputs(for: job)).stage1
        preset.glossaryEntries.append(ShowGlossaryEntry(term: "NewTermAfterStage1"))
        try model.container.mainContext.save()
        let fpAfter = StageCacheManager.computeFingerprints(inputs: model.stageCacheInputs(for: job)).stage1
        #expect(fpBefore == fpAfter)
        #expect(preset.glossaryEntries.count == 2)
    }
}
