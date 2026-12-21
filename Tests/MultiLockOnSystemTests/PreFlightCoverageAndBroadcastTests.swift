import Foundation
@testable import MultiLockOnSystem
import MultiLockOnSystemKit
import PsychoFrame
import SwiftData
import Testing

@Suite("12-21a Source Pre-Flight, Broadcast Captions, SoundAnalysis SDH & Coverage Inspector", .serialized)
struct PreFlightCoverageAndBroadcastTests {

    // MARK: - Synthetic Frame & Model Helpers

    private func makeLumaFrame(
        width: Int,
        height: Int,
        topBar: Int = 0,
        bottomBar: Int = 0,
        leftBar: Int = 0,
        rightBar: Int = 0,
        activeLuma: UInt8 = 160,
        barLuma: UInt8 = 16,
        timestampMs: Int = 0
    ) -> LumaFrameSample {
        var pixels = [UInt8](repeating: barLuma, count: width * height)
        let yStart = max(0, min(height, topBar))
        let yEnd = max(yStart, height - max(0, bottomBar))
        let xStart = max(0, min(width, leftBar))
        let xEnd = max(xStart, width - max(0, rightBar))
        for y in yStart..<yEnd {
            let row = y * width
            for x in xStart..<xEnd {
                pixels[row + x] = activeLuma
            }
        }
        return LumaFrameSample(width: width, height: height, luma: pixels, timestampMs: timestampMs)
    }

    @MainActor
    private static func makeInMemoryModel() throws -> AppModel {
        let schema = Schema([ExtractionJob.self, SubtitleCue.self, ShowPreset.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let root = FileManager.default.temporaryDirectory.appending(path: "MLS-Tests-\(UUID().uuidString)")
        return AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root)
    }

    // MARK: - 1. CropBlockDetector (Letterbox, Pillarbox, Flash Resilience, Even-Pixel Alignment)

    @Test("CropBlockDetector handles 16:9 clean frames, 2.39:1 letterbox, 4:3 pillarbox, flash resilience, and even-pixel crop zones")
    func cropBlockDetectionMatrix() throws {
        // 1. Clean 16:9 full frame (320x180 sampled -> 1920x1080 coded)
        let cleanFrames = (0..<5).map { idx in
            makeLumaFrame(width: 320, height: 180, timestampMs: idx * 10_000)
        }
        let clean = try #require(
            CropBlockDetector.detect(frames: cleanFrames, codedWidth: 1920, codedHeight: 1080)
        )
        #expect(clean.framingKind == .fullFrame)
        #expect(!clean.hasMatteBars)
        #expect(clean.topBarPixels == 0 && clean.bottomBarPixels == 0)
        #expect(clean.leftBarPixels == 0 && clean.rightBarPixels == 0)
        #expect(clean.activePixelRect == PixelRect(x: 0, y: 0, width: 1920, height: 1080))
        #expect(clean.aspectRatioLabel == "16:9")

        // 2. 2.39:1 scope letterboxed inside 1920x1080 (bars ~138 px top/bottom -> 23 px at 180p)
        // Mix in 1 full-frame white flash AND 1 pure-black fade frame to verify consensus resilience.
        var scopeFrames = (0..<5).map { idx in
            makeLumaFrame(width: 320, height: 180, topBar: 23, bottomBar: 23, timestampMs: idx * 10_000)
        }
        scopeFrames.append(makeLumaFrame(width: 320, height: 180, activeLuma: 250, barLuma: 250, timestampMs: 55_000)) // flash
        scopeFrames.append(makeLumaFrame(width: 320, height: 180, activeLuma: 0, barLuma: 0, timestampMs: 65_000)) // fade to black

        let scope = try #require(
            CropBlockDetector.detect(frames: scopeFrames, codedWidth: 1920, codedHeight: 1080)
        )
        #expect(scope.framingKind == .letterboxed)
        #expect(scope.hasMatteBars)
        #expect(scope.ignoredBlackFrameCount == 1)
        #expect(scope.topBarPixels % 2 == 0 && scope.bottomBarPixels % 2 == 0)
        #expect(scope.activePixelRect.height % 2 == 0)
        #expect(scope.topBarPixels >= 130 && scope.topBarPixels <= 146)
        #expect(scope.bottomBarPixels >= 130 && scope.bottomBarPixels <= 146)
        #expect(scope.aspectRatioLabel.contains("2.39:1"))

        // Suggested bottom & top crop zones must lie strictly inside activeNormalizedRect (excluding matte bars).
        #expect(scope.suggestedBottomCropZone.y >= scope.activeNormalizedRect.y)
        #expect(scope.suggestedBottomCropZone.maxY <= scope.activeNormalizedRect.maxY + 0.0001)
        #expect(scope.suggestedTopCropZone.y >= scope.activeNormalizedRect.y - 0.0001)
        #expect(scope.suggestedTopCropZone.maxY <= scope.activeNormalizedRect.maxY)

        // 3. 4:3 pillarboxed inside 1920x1080 (240 px left/right -> 40 px at 320w)
        let pillarFrames = (0..<5).map { idx in
            makeLumaFrame(width: 320, height: 180, leftBar: 40, rightBar: 40, timestampMs: idx * 10_000)
        }
        let pillar = try #require(
            CropBlockDetector.detect(frames: pillarFrames, codedWidth: 1920, codedHeight: 1080)
        )
        #expect(pillar.framingKind == .pillarboxed)
        #expect(pillar.leftBarPixels == 240 && pillar.rightBarPixels == 240)
        #expect(pillar.activePixelRect == PixelRect(x: 240, y: 0, width: 1440, height: 1080))
        #expect(pillar.aspectRatioLabel.contains("4:3"))
        #expect(pillar.suggestedBottomCropZone.x >= pillar.activeNormalizedRect.x)
        #expect(pillar.suggestedBottomCropZone.maxX <= pillar.activeNormalizedRect.maxX + 0.0001)
    }

    // MARK: - 2. SourcePreFlightAnalyzer (Subtitle Guidance, Commentary, Episode 1 Drift, Cache Isolation)

    @Test("SourcePreFlightAnalyzer advises embedded vs bitmap vs hardsub, flags commentary audio, and detects Episode 1 drift")
    func preFlightAnalyzerGuidanceCommentaryAndDrift() throws {
        // Embedded text -> Use Embedded Text Track
        let assInfo = ProbedMediaInfo(
            videoCodec: "hevc",
            width: 1920,
            height: 1080,
            subtitleTracks: [
                SubtitleTrackInfo(streamIndex: 2, subtitleIndex: 0, codecName: "ass", languageCode: "eng", title: "Full", isDefault: true)
            ]
        )
        #expect(SourcePreFlightAnalyzer.analyzeSubtitleGuidance(for: assInfo).recommendation == .useEmbeddedTextTrack)

        // Embedded PGS bitmap -> Run Bitmap OCR
        let pgsInfo = ProbedMediaInfo(
            videoCodec: "h264",
            width: 1920,
            height: 1080,
            subtitleTracks: [
                SubtitleTrackInfo(streamIndex: 2, subtitleIndex: 0, codecName: "hdmv_pgs_subtitle", languageCode: "eng")
            ]
        )
        #expect(SourcePreFlightAnalyzer.analyzeSubtitleGuidance(for: pgsInfo).recommendation == .runBitmapOCR)

        // No subtitle tracks -> Run Hardsub OCR
        let hardsubInfo = ProbedMediaInfo(videoCodec: "h264", width: 1920, height: 1080)
        #expect(SourcePreFlightAnalyzer.analyzeSubtitleGuidance(for: hardsubInfo).recommendation == .runHardsubOCR)

        // Commentary detection: metadata flag + title keyword + secondary 2.0 alongside 5.1 main mix
        let tracks: [AudioTrackInfo] = [
            AudioTrackInfo(streamIndex: 1, audioIndex: 0, codecName: "flac", languageCode: "jpn", title: "Main 5.1", channels: 6, isDefault: true, isCommentary: false),
            AudioTrackInfo(streamIndex: 2, audioIndex: 1, codecName: "aac", languageCode: "jpn", title: "オーディオコメンタリー", channels: 2, isDefault: false, isCommentary: false),
            AudioTrackInfo(streamIndex: 3, audioIndex: 2, codecName: "ac3", languageCode: "eng", title: "Director's Commentary", channels: 2, isDefault: false, isCommentary: true),
        ]
        let commentary = SourcePreFlightAnalyzer.detectCommentaryTracks(in: tracks, preferredSourceLanguage: "jpn")
        #expect(commentary.count == 2)
        #expect(commentary.contains { $0.audioIndex == 1 })
        #expect(commentary.contains { $0.audioIndex == 2 })

        // Episode 1 Season-Baseline Drift
        let ep1Crop = try #require(
            CropBlockDetector.detect(
                frames: (0..<4).map { _ in makeLumaFrame(width: 320, height: 180) },
                codedWidth: 1920,
                codedHeight: 1080
            )
        )
        let ep7PillarCrop = try #require(
            CropBlockDetector.detect(
                frames: (0..<4).map { _ in makeLumaFrame(width: 320, height: 180, leftBar: 40, rightBar: 40) },
                codedWidth: 1920,
                codedHeight: 1080
            )
        )
        let ep1Info = ProbedMediaInfo(
            videoCodec: "hevc",
            width: 1920,
            height: 1080,
            frameRate: 23.976,
            audioTracks: [
                AudioTrackInfo(streamIndex: 1, audioIndex: 0, codecName: "flac", languageCode: "jpn", channels: 2, isDefault: true),
                AudioTrackInfo(streamIndex: 2, audioIndex: 1, codecName: "aac", languageCode: "eng", channels: 2, isDefault: false),
            ],
            subtitleTracks: [
                SubtitleTrackInfo(streamIndex: 3, subtitleIndex: 0, codecName: "ass", languageCode: "eng")
            ]
        )
        let ep9Info = ProbedMediaInfo(
            videoCodec: "hevc",
            width: 1920,
            height: 1080,
            frameRate: 29.970,
            audioTracks: [
                AudioTrackInfo(streamIndex: 1, audioIndex: 0, codecName: "aac", languageCode: "eng", channels: 2, isDefault: true),
            ],
            subtitleTracks: []
        )

        let snapshots = [
            SeasonBaselineEpisodeSnapshot(title: "Show - 01", episodeNumber: 1, probedInfo: ep1Info, cropDetection: ep1Crop),
            SeasonBaselineEpisodeSnapshot(title: "Show - 07", episodeNumber: 7, probedInfo: ep1Info, cropDetection: ep7PillarCrop),
            SeasonBaselineEpisodeSnapshot(title: "Show - 09", episodeNumber: 9, probedInfo: ep9Info, cropDetection: ep1Crop),
        ]
        let comparison = SourcePreFlightAnalyzer.compareAgainstSeasonBaseline(episodes: snapshots)
        #expect(comparison.baseline?.episodeNumber == 1)
        #expect(comparison.findings.contains { $0.category == .aspectOrCrop && $0.summary.contains("E07") && $0.summary.contains("4:3 pillarboxed") })
        #expect(comparison.findings.contains { $0.category == .audioTracks && $0.summary.contains("E09") && $0.summary.contains("Japanese 2.0") })
        #expect(comparison.findings.contains { $0.category == .frameRate && $0.summary.contains("E09") })
        #expect(comparison.findings.contains { $0.category == .subtitleTracks && $0.summary.contains("E09") })

        // Verify Cache/<id>/preflight/ isolation & backup exclusion (never inside Projects/)
        let tempBase = FileManager.default.temporaryDirectory.appending(path: "mls-preflight-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempBase) }
        let layout = ProjectStorageLayout(baseURL: tempBase)
        let episodeID = UUID()
        let preflightDir = try layout.preflightCacheDirectory(for: episodeID, create: true)
        #expect(preflightDir.path.contains("/Cache/\(episodeID.uuidString)/preflight"))
        #expect(!preflightDir.path.contains("/Projects/"))
        let values = try preflightDir.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }

    // MARK: - 3. EIA-608 (.scc) & ARIB STD-B24 Parsers + Safety

    @Test("EIA-608 .scc parser decodes Pop-On, Roll-Up, drop-frame ; timestamps, EDM end times, and stays safe on malformed input")
    func eia608SCCParsingAndSafety() {
        // Odd-parity encoded words:
        // RCL=9420, ENM=94ae, PAC row15=9470, "Hi"=c8e9, "!"=a180, EOC=942f, EDM=942c
        // Roll-Up 2: RU2=9425, "Go"=c7ef, CR=942d, EDM=942c
        let scc = """
        Scenarist_SCC V1.0

        00:00:01;00\t9420 9420 94ae 94ae 9470 9470 c8e9 a180 942f 942f

        00:00:03;15\t942c 942c

        00:00:05;00\t9425 9425 c7ef 942d 942d

        00:00:07;00\t942c 942c
        """

        let parsed = EIA608SCCParser.parse(scc)
        #expect(parsed.standard == .eia608)
        #expect(parsed.isDropFrame == true)
        #expect(parsed.cues.count == 2)
        #expect(parsed.cues[0].text == "Hi!")
        #expect(parsed.cues[0].presentationMode == "Pop-On")
        // EOC is at pair offset 8 (~267 ms after 1000 ms), EDM at 3.5 s (~3503 ms)
        #expect(parsed.cues[0].startMs >= 1_000 && parsed.cues[0].startMs < 1_500)
        #expect(parsed.cues[0].endMs >= 3_400 && parsed.cues[0].endMs <= 3_600)

        #expect(parsed.cues[1].text == "Go")
        #expect(parsed.cues[1].presentationMode == "Roll-Up")
        #expect(parsed.cues[1].startMs >= 5_000 && parsed.cues[1].endMs >= 6_900)

        // Relay conversion compatibility (12-20c Translate CC)
        let relayCue = parsed.cues[0].toRelaySourceCue()
        #expect(relayCue.rawText == "Hi!")

        // Malformed / truncated / garbage input safety
        let garbage = "NOT_A_HEADER\n99:99:99;99 ZZZZ 12\n\n00:00:01;00 9420"
        let safeResult = EIA608SCCParser.parse(garbage)
        #expect(safeResult.cues.isEmpty)
        #expect(!safeResult.warnings.isEmpty)
    }

    @Test("ARIB STD-B24 parser strips CSI/ESC/C1 codes, decodes Japanese text & gaiji, and survives truncated binary bytes")
    func aribSTDB24ParsingAndSafety() {
        // Build a binary ARIB timed payload with:
        // - CSI sequence: 0x9B 0x31 0x3B 0x32 0x53
        // - C1 color code: 0x87 (WHF) + 0x89 (MSZ)
        // - UTF-8 Japanese text: "おはようございます"
        // - ESC '$' 0x3B + gaiji 0x7D 0x21 ("♪") + ESC '(' 'B'
        var payload = Data([0x9B, 0x31, 0x3B, 0x32, 0x53, 0x87, 0x89])
        payload.append(Data("おはようございます".utf8))
        payload.append(Data([0x1B, 0x24, 0x3B, 0x7D, 0x21, 0x1B, 0x28, 0x42]))

        var container = Data([0x41, 0x52, 0x49, 0x42]) // "ARIB"
        func appendUInt32BE(_ value: UInt32, to data: inout Data) {
            data.append(UInt8((value >> 24) & 0xFF))
            data.append(UInt8((value >> 16) & 0xFF))
            data.append(UInt8((value >> 8) & 0xFF))
            data.append(UInt8(value & 0xFF))
        }
        appendUInt32BE(1_200, to: &container)
        appendUInt32BE(4_200, to: &container)
        appendUInt32BE(UInt32(payload.count), to: &container)
        container.append(payload)

        let parsed = ARIBCaptionParser.parse(data: container)
        #expect(parsed.standard == .aribSTDB24)
        #expect(parsed.cues.count == 1)
        #expect(parsed.cues[0].startMs == 1_200)
        #expect(parsed.cues[0].endMs == 4_200)
        #expect(parsed.cues[0].text == "おはようございます♪")
        #expect(parsed.cues[0].languageCode == "jpn")

        // Truncated CSI/ESC binary safety (must never crash or hang)
        let truncated = Data([0x41, 0x52, 0x49, 0x42, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x02, 0x00, 0x00, 0xFF, 0xFF, 0x9B, 0x31])
        let safeTruncated = ARIBCaptionParser.parse(data: truncated)
        #expect(safeTruncated.cues.isEmpty)
        #expect(!safeTruncated.warnings.isEmpty)

        // Direct payload decode of truncated CSI/ESC
        let partialControl = ARIBCaptionParser.decodeCaptionPayload(Data([0x1B, 0x24, 0x9B, 0x32]))
        #expect(partialControl.isEmpty)
    }

    // MARK: - 4. SoundEventPostProcessor & Atomic ⌘Z Opt-In SDH + Crop Application

    @Test("SoundEventPostProcessor filters confidence, merges <=750 ms, drops <350 ms blips, and suppresses overlapping existing SDH")
    func soundEventPostProcessing() {
        let observations: [RawSoundEventObservation] = [
            // Speech/silence must be ignored
            RawSoundEventObservation(startMs: 0, endMs: 2_000, identifier: "speech", confidence: 0.99),
            // Low-confidence (< 0.55) dropped
            RawSoundEventObservation(startMs: 1_000, endMs: 2_000, identifier: "applause", confidence: 0.42),
            // Adjacent laughter windows 600 ms apart -> merged into [2_000, 4_000]
            RawSoundEventObservation(startMs: 2_000, endMs: 2_800, identifier: "laughter", confidence: 0.72),
            RawSoundEventObservation(startMs: 3_400, endMs: 4_000, identifier: "giggle", confidence: 0.86),
            // Sub-350 ms blip -> dropped
            RawSoundEventObservation(startMs: 5_000, endMs: 5_250, identifier: "door_slam", confidence: 0.90),
            // Music overlapping existing "♪" cue -> suppressed
            RawSoundEventObservation(startMs: 6_000, endMs: 8_000, identifier: "music", confidence: 0.88),
            // Phone ring non-overlapping -> kept
            RawSoundEventObservation(startMs: 10_000, endMs: 11_200, identifier: "telephone_bell_ringing", confidence: 0.81),
        ]

        let existing = [
            ExistingCueTextWindow(startMs: 6_200, endMs: 7_800, text: "♪ Opening Theme ♪"),
        ]

        let events = SoundEventPostProcessor.process(observations: observations, existingCues: existing)
        #expect(events.count == 2)
        #expect(events[0].sdhLabel == "[laughter]")
        #expect(events[0].startMs == 2_000 && events[0].endMs == 4_000)
        #expect(events[0].confidence == 0.86)
        #expect(events[1].sdhLabel == "[phone ringing]")
        #expect(events[1].startMs == 10_000 && events[1].endMs == 11_200)
    }

    @Test("AppModel applies opt-in SDH cues and suggested Crop Zones as single atomic ⌘Z undo/redo steps")
    @MainActor
    func appModelAtomicUndoForSDHAndCropZones() async throws {
        let model = try Self.makeInMemoryModel()
        defer {
            Task { @MainActor in await model.teardownAllPlaybackControllers() }
        }

        let undo = UndoManager()
        let preset = ShowPreset(name: "Test Show", sourceLanguage: "jpn")
        model.container.mainContext.insert(preset)
        let job = ExtractionJob(title: "Test Show - 01", sourcePath: "/tmp/nonexistent.mkv", presetUID: preset.uid, presetName: preset.name)
        model.container.mainContext.insert(job)
        let existingCue = SubtitleCue(
            jobUID: job.uid,
            index: 1,
            startMs: 1_000,
            endMs: 2_500,
            engineAText: "Hello",
            engineBText: "Hello",
            editedText: "Hello"
        )
        model.container.mainContext.insert(existingCue)
        try model.container.mainContext.save()

        // 1. Atomic ⌘Z SDH cue insertion (opt-in only)
        let scope = CoverageInspectorScope.job(job.uid)
        model.soundEventsByScopeID[job.uid] = [
            SoundEventCue(startMs: 4_000, endMs: 5_200, identifier: "laughter", category: .laughter, sdhLabel: "[laughter]", confidence: 0.84, isIncluded: true),
            SoundEventCue(startMs: 8_000, endMs: 9_000, identifier: "applause", category: .applause, sdhLabel: "[applause]", confidence: 0.78, isIncluded: false),
        ]
        let insertedCount = model.applySelectedSDHCues(for: scope, undoManager: undo)
        #expect(insertedCount == 1)
        #expect(model.fetchCues(for: job.uid).count == 2)
        #expect(model.fetchCues(for: job.uid).contains { $0.editedText == "[laughter]" && $0.sttSpeakerLabel == "SDH" })

        undo.undo()
        #expect(model.fetchCues(for: job.uid).count == 1)

        undo.redo()
        #expect(model.fetchCues(for: job.uid).count == 2)

        // 2. Atomic ⌘Z Suggested Crop Zone application
        let originalBottom = preset.bottomZone
        let scopeFrames = (0..<4).map { _ in makeLumaFrame(width: 320, height: 180, topBar: 24, bottomBar: 24) }
        let detection = try #require(CropBlockDetector.detect(frames: scopeFrames, codedWidth: 1920, codedHeight: 1080))
        let applied = model.applySuggestedCropZones(detection, toPresetUID: preset.uid, includeTopZone: false, undoManager: undo)
        #expect(applied == true)
        #expect(preset.bottomZone == detection.suggestedBottomCropZone.clamped())
        #expect(preset.bottomZone != originalBottom)

        undo.undo()
        #expect(preset.bottomZone == originalBottom)

        undo.redo()
        #expect(preset.bottomZone == detection.suggestedBottomCropZone.clamped())

        // 3. Broadcast CC handoff into 12-20c AI Drafts Translate CC
        model.broadcastCCCuesByScopeID[job.uid] = [
            BroadcastCaptionCue(index: 1, startMs: 1_000, endMs: 3_000, text: "テスト字幕", languageCode: "jpn", standard: .aribSTDB24),
        ]
        model.broadcastCCSourceLabelByScopeID[job.uid] = "ep01.arib"
        model.handoffBroadcastCaptionsToTranslateCC(for: scope)
        #expect(model.sidebar == .aiDrafts)
        #expect(model.aiDraftsWorkspaceMode == .translateCC)
        #expect(model.relayPrimaryCues.count == 1)
        #expect(model.relayPrimaryCues[0].rawText == "テスト字幕")
        #expect(model.relaySourceLanguageCode == "jpn")

        await model.teardownAllPlaybackControllers()
    }

    // MARK: - 5. SubtitleCoverageInspectorEngine & SubtitleTimingHeatmapEngine

    @Test("SubtitleCoverageInspectorEngine aligns all 7 lanes and flags speech gaps masked by signs")
    func coverageInspectorSevenLanesAndSignMasking() {
        let speech = [
            CachedSTTSegment(startMs: 1_000, endMs: 3_000, language: "jpn", text: "おはよう"),
            CachedSTTSegment(startMs: 5_000, endMs: 7_000, language: "jpn", text: "急いで！"),
        ]
        let cues = [
            // Covers first speech segment
            CoverageCueInput(startMs: 1_000, endMs: 3_000, text: "Good morning.", isTypeset: false),
            // Sign overlapping the second (uncovered) speech segment!
            CoverageCueInput(startMs: 5_200, endMs: 6_800, text: "{\\an8}SCHOOL GATE", zone: .top, isTypeset: true),
        ]
        let embedded = [
            CoverageCueInput(startMs: 1_000, endMs: 3_000, text: "Good morning."),
        ]
        let cc = [
            BroadcastCaptionCue(index: 1, startMs: 5_000, endMs: 7_000, text: "急いで！", languageCode: "jpn", standard: .aribSTDB24),
        ]
        let sounds = [
            SoundEventCue(startMs: 8_000, endMs: 9_200, identifier: "bell", category: .bell, sdhLabel: "[bell rings]", confidence: 0.9),
        ]

        let report = SubtitleCoverageInspectorEngine.analyze(
            SubtitleCoverageInput(
                durationMs: 10_000,
                speechSegments: speech,
                dialogueCues: cues,
                embeddedCues: embedded,
                broadcastCCCues: cc,
                soundEvents: sounds
            )
        )

        #expect(report.segments(for: .speech).count == 2)
        #expect(report.segments(for: .dialogueOCR).count == 1)
        #expect(report.segments(for: .embeddedSubtitles).count == 1)
        #expect(report.segments(for: .broadcastCC).count == 1)
        #expect(report.segments(for: .signsAndTypesets).count == 1)
        #expect(report.segments(for: .soundEvents).count == 1)
        #expect(report.segments(for: .uncoveredGaps).count == 1)
        #expect(report.uncoveredGaps[0].maskedBySignCount == 1)
        #expect(report.maskedBySignGapCount == 1)
        #expect(report.segments(for: .uncoveredGaps)[0].severity == .critical)
    }

    @Test("SubtitleTimingHeatmapEngine scores CPS pressure, duration anomalies, overlaps, and severity tiers deterministically")
    func timingHeatmapScoringAndTiers() {
        let cues = [
            // Calm cue: 10 chars in 2.5 s -> 4 CPS
            CoverageCueInput(startMs: 1_000, endMs: 3_500, text: "Calm line."),
            // Critical CPS + short flash (< 800 ms): 36 chars in 0.45 s -> 80 CPS
            CoverageCueInput(startMs: 5_000, endMs: 5_450, text: "Way too many characters for a flash!"),
            // Overlapping pair around 8_000..9_500
            CoverageCueInput(startMs: 8_000, endMs: 9_500, text: "First speaker."),
            CoverageCueInput(startMs: 8_300, endMs: 9_400, text: "Second speaker overlapping."),
            // Hanging cue > 7 s
            CoverageCueInput(startMs: 12_000, endMs: 21_500, text: "Hanging too long."),
        ]

        let combined = SubtitleTimingHeatmapEngine.compute(
            cues: cues,
            durationMs: 24_000,
            bucketCount: 24,
            cpsCeiling: 20.0,
            metricMode: .combined
        )
        #expect(combined.buckets.count == 24)
        #expect(combined.buckets[1].severity == .calm)
        #expect(combined.buckets[5].severity == .critical)
        #expect(combined.buckets[5].shortDurationCount >= 1)
        #expect(combined.buckets[5].peakCPS > 60.0)
        #expect(combined.buckets[8].overlapCount >= 1)
        #expect(combined.buckets[15].longDurationCount >= 1)

        // Overlap-only metric isolates bucket 8 while keeping calm bucket 1 at 0.0
        let overlapsOnly = SubtitleTimingHeatmapEngine.compute(
            cues: cues,
            durationMs: 24_000,
            bucketCount: 24,
            cpsCeiling: 20.0,
            metricMode: .overlapDensity
        )
        #expect(overlapsOnly.buckets[1].score == 0.0)
        #expect(overlapsOnly.buckets[8].score > 0.5)
    }

    // MARK: - 6. Architecture Invariants (9 Tabs, ⌘K Palette, Unused PsychoFrame Capabilities Off)

    @Test("Preserves 9 sidebar tabs, binds ⌘K to the palette, and keeps deferred PsychoFrame capabilities disabled")
    @MainActor
    func architectureInvariants() {
        #expect(SidebarItem.allCases.count == 9)
        #expect(KeyboardShortcutsCatalog.allEntries.filter { $0.keyComboText == "⌘K" }.map(\.id) == ["view.command-palette"])

        let config = PsychoFramePlayerController.makeConfiguration(audioOutputEnabled: false, hdrOutputEnabled: true)
        #expect(!config.enabledCapabilities.contains(.autoAlignment))
        #expect(!config.enabledCapabilities.contains(.hdrStillExport))
        #expect(!config.enabledCapabilities.contains(.videoScopes))
    }
    @Test("A2-17 malformed clocks, incomplete records and oversized files fail safely")
    func broadcastLimits() throws {
        for fps in [Double.greatestFiniteMagnitude, .infinity, .nan, 0, -1, .leastNonzeroMagnitude] {
            #expect(EIA608SCCParser.parseSMPTETimecode("99:59:59:01", nonDropFrameRate: fps) == nil)
        }
        for hours in ["\(Int.max)", "2562047788015215", "999999999999999999999"] {
            let clock = "\(hours):59:59.999"
            let parsed = ARIBCaptionParser.parse(data: Data("\(clock) --> \(clock)\nTest\n\n".utf8))
            #expect(parsed.cues.isEmpty && !parsed.warnings.isEmpty)
        }
        let truncated = ARIBCaptionParser.parse(data: Data("ARIB".utf8) + Data(repeating: 255, count: 13))
        #expect(truncated.cues.isEmpty && !truncated.warnings.isEmpty)
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".scc")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(count: 16 * 1024 * 1024 + 1).write(to: file)
        #expect(throws: CocoaError.self) { _ = try BroadcastCaptionParser.parseFile(at: file) }
    }

    @Test("A2-32 cancelled pre-flight and sound scans cannot finish the replacement")
    @MainActor func replacedScans() async throws {
        let model = try Self.makeInMemoryModel()
        let id = UUID()
        let first = TestSuspension(), second = TestSuspension()
        model.startPreFlightWork(jobUID: id) { progress in
            await first.suspend()
            progress(0.99, "stale")
            throw CancellationError()
        }
        await first.started()
        let old = model.preFlightTask
        model.startPreFlightWork(jobUID: id) { _ in await second.suspend(); throw CancellationError() }
        await second.started()
        await first.resume()
        await old?.value
        await Task.yield()
        #expect(model.preFlightProgressText != "stale" && model.isRunningPreFlight)
        let current = try #require(model.preFlightTask)
        model.cancelSourcePreFlight()
        #expect(current.isCancelled)
        await second.resume()
        await current.value

        let a = TestSuspension(), b = TestSuspension()
        model.startSoundScanWork(keyID: id) { progress in
            await a.suspend()
            progress(0.99)
            throw CancellationError()
        }
        await a.started()
        let stale = model.soundEventTask
        model.startSoundScanWork(keyID: id) { _ in await b.suspend(); return [] }
        await b.started()
        await a.resume()
        await stale?.value
        await Task.yield()
        #expect(model.soundEventScanProgress != 0.99 && model.isScanningSoundEvents)
        let replacement = try #require(model.soundEventTask)
        model.cancelSoundEventScan()
        #expect(replacement.isCancelled)
        await b.resume()
        await replacement.value
        #expect(model.soundEventsByScopeID[id] == nil)
    }

}
