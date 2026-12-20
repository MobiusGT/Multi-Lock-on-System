import CoreGraphics
import Darwin
import Foundation
import MultiLockOnSystemKit
import PsychoFrame
import Testing
@testable import MultiLockOnSystem

// Note: Imports both Foundation and PsychoFrame; always use `TimelineAlignmentOptions` (never unqualified `AlignmentOptions`).

@Suite("12-15b-2 Verified Master, Rendered QC, Font Portability, Auto-Master & Release Reports", .serialized)
struct VerifiedMasterAndRenderedQCTests {

    // MARK: - Helpers

    /// Isolates `REEL_HOME` to a fresh per-test empty temp directory so PsychoFrame never touches user state.
    private static func withIsolatedReelHome<T>(
        _ label: String,
        body: (URL) async throws -> T
    ) async throws -> T {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "mls-12-15b-2-\(label)-\(UUID().uuidString)", directoryHint: .isDirectory)
        let reelHome = root.appending(path: "reel_home", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: reelHome, withIntermediateDirectories: true)

        let priorReelHome = ProcessInfo.processInfo.environment["REEL_HOME"]
        setenv("REEL_HOME", reelHome.path, 1)
        defer {
            if let priorReelHome {
                setenv("REEL_HOME", priorReelHome, 1)
            } else {
                unsetenv("REEL_HOME")
            }
            try? FileManager.default.removeItem(at: root)
        }
        return try await body(root)
    }

    private static func makeTempDir(_ label: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "mls-12-15b-2-\(label)-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func makeASS(
        playResX: Int = 1920,
        playResY: Int = 1080,
        styles: [(name: String, font: String, size: Int, alignment: Int)] = [("Default", "Arial", 64, 2)],
        events: [(layer: Int, start: String, end: String, style: String, text: String)]
    ) -> String {
        var lines = [
            "[Script Info]",
            "ScriptType: v4.00+",
            "PlayResX: \(playResX)",
            "PlayResY: \(playResY)",
            "LayoutResX: \(playResX)",
            "LayoutResY: \(playResY)",
            "ScaledBorderAndShadow: yes",
            "",
            "[V4+ Styles]",
            "Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding",
        ]
        for s in styles {
            lines.append("Style: \(s.name),\(s.font),\(s.size),&H00FFFFFF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,3,1,\(s.alignment),40,40,40,1")
        }
        lines.append("")
        lines.append("[Events]")
        lines.append("Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text")
        for ev in events {
            lines.append("Dialogue: \(ev.layer),\(ev.start),\(ev.end),\(ev.style),,0,0,0,,\(ev.text)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - 1. Mastering Fingerprint & Invalidation Matrix (Zero Stage 1–3.5 Churn)

    @Test("Every output-affecting mastering input flips MasteringFingerprint & Verified → Outdated without invalidating Stage 1–3.5 caches or reacting to UI appearance")
    @MainActor
    func masteringFingerprintInvalidationMatrixAndZeroCacheChurn() throws {
        let tempDir = try Self.makeTempDir("fp-matrix")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fontA = tempDir.appending(path: "CustomA.ttf")
        let fontB = tempDir.appending(path: "CustomA.ttf")
        try Data("FONT-CONTENT-V1".utf8).write(to: fontA)

        let cue1 = CheckpointCueSnapshot(index: 1, startMs: 1_000, endMs: 3_000, text: "Target locked.")
        let cue1EditedText = CheckpointCueSnapshot(index: 1, startMs: 1_000, endMs: 3_000, text: "Target acquired.")
        let cue1EditedTiming = CheckpointCueSnapshot(index: 1, startMs: 1_150, endMs: 3_000, text: "Target locked.")

        let revBase = EpisodeExportRecord.computeSubtitleRevision(cues: [cue1])
        let revText = EpisodeExportRecord.computeSubtitleRevision(cues: [cue1EditedText])
        let revTiming = EpisodeExportRecord.computeSubtitleRevision(cues: [cue1EditedTiming])
        #expect(revBase != revText)
        #expect(revBase != revTiming)

        let baseProfile = ASSStyleStarterPreset.classicFansub.profile
        let altProfile = ASSStyleStarterPreset.cleanStreaming.profile
        let baseCredits = ShowStaffCredits(translation: "Setsuna", editing: "Lockon", groupName: "Celestial")
        let altCredits = ShowStaffCredits(translation: "Setsuna", editing: "Tieria", groupName: "Celestial")
        let baseChapters = [MasteringChapterInput(title: "Opening", startMs: 0, endMs: 90_000, kind: .opening)]
        let altChapters = [MasteringChapterInput(title: "Opening", startMs: 0, endMs: 95_000, kind: .opening)]
        let baseFontInput = [MasteringFontAttachmentInput.from(filePath: fontA.path)]
        let baseHonorifics = MasteringHonorificsInput(
            dualTracksEnabled: true,
            policy: .keep,
            defaultTrackLanguage: "enm",
            customHonorifics: []
        )

        let baseInput = MasteringFingerprintInput(
            subtitleRevision: revBase,
            assStyleOptions: .default,
            assStyleProfile: baseProfile,
            staffCredits: baseCredits,
            chapters: baseChapters,
            fontAttachments: baseFontInput,
            honorifics: baseHonorifics,
            sourceMediaFingerprint: "media-hash-v1"
        )
        let baseFP = MasteringOperationsEngine.computeMasteringFingerprint(baseInput)
        #expect(baseFP.hex.count == 64)
        #expect(baseFP == MasteringOperationsEngine.computeMasteringFingerprint(baseInput))

        // Build Stage 1–3.5 cache inputs and confirm mastering-only changes cause ZERO Stage 1–3.5 churn.
        let basePreset = ShowPresetSnapshot(
            sourceLanguage: "jpn",
            bottomZone: .defaultBottomZone,
            hasTopZone: false,
            topZone: .defaultTopZone,
            exclusionMasks: [],
            styleSampleFilenames: [],
            timingRules: .default,
            glossaryEntries: [ShowGlossaryEntry(term: "Lockon", category: "Name")],
            assStyleProfile: baseProfile,
            staffCredits: baseCredits
        )
        let stageInputsBase = StageCacheInputs(
            sourcePath: "/Videos/Ep01.mkv",
            videoWidth: 1920,
            videoHeight: 1080,
            durationSeconds: 1420,
            selectedAudioTrackIndex: 0,
            preset: basePreset,
            engines: EngineConfiguration()
        )
        let stageFPBase = StageCacheManager.computeFingerprints(inputs: stageInputsBase)

        // (a) Dialogue text & timing edits change MasteringFingerprint
        var editedText = baseInput; editedText.subtitleRevision = revText
        var editedTiming = baseInput; editedTiming.subtitleRevision = revTiming
        #expect(MasteringOperationsEngine.computeMasteringFingerprint(editedText) != baseFP)
        #expect(MasteringOperationsEngine.computeMasteringFingerprint(editedTiming) != baseFP)

        // (b) ASS Style Profile change flips MasteringFingerprint, leaves Stage 1–3.5 identical
        var editedProfile = baseInput; editedProfile.assStyleProfile = altProfile
        #expect(MasteringOperationsEngine.computeMasteringFingerprint(editedProfile) != baseFP)
        var presetAltProfile = basePreset; presetAltProfile.assStyleProfile = altProfile
        var stageAltProfile = stageInputsBase; stageAltProfile.preset = presetAltProfile
        #expect(StageCacheManager.computeFingerprints(inputs: stageAltProfile) == stageFPBase)

        // (c) Show Staff Credits change flips MasteringFingerprint, leaves Stage 1–3.5 identical
        var editedCredits = baseInput; editedCredits.staffCredits = altCredits
        #expect(MasteringOperationsEngine.computeMasteringFingerprint(editedCredits) != baseFP)
        var presetAltCredits = basePreset; presetAltCredits.staffCredits = altCredits
        var stageAltCredits = stageInputsBase; stageAltCredits.preset = presetAltCredits
        #expect(StageCacheManager.computeFingerprints(inputs: stageAltCredits) == stageFPBase)

        // (d) Chapters change flips MasteringFingerprint
        var editedChapters = baseInput; editedChapters.chapters = altChapters
        #expect(MasteringOperationsEngine.computeMasteringFingerprint(editedChapters) != baseFP)

        // (e) Font attachment content hash change flips MasteringFingerprint
        try Data("FONT-CONTENT-V2-MODIFIED".utf8).write(to: fontB)
        var editedFont = baseInput
        editedFont.fontAttachments = [MasteringFontAttachmentInput.from(filePath: fontB.path)]
        #expect(MasteringOperationsEngine.computeMasteringFingerprint(editedFont) != baseFP)

        // (f) Honorifics export mode & default track selection (`enm` vs `eng`) flips MasteringFingerprint
        var editedHonDefault = baseInput
        editedHonDefault.honorifics.defaultTrackLanguage = "eng"
        #expect(MasteringOperationsEngine.computeMasteringFingerprint(editedHonDefault) != baseFP)
        var editedHonDual = baseInput
        editedHonDual.honorifics.dualTracksEnabled = false
        #expect(MasteringOperationsEngine.computeMasteringFingerprint(editedHonDual) != baseFP)

        // (g) Source media fingerprint change flips MasteringFingerprint
        var editedMedia = baseInput; editedMedia.sourceMediaFingerprint = "media-hash-v2"
        #expect(MasteringOperationsEngine.computeMasteringFingerprint(editedMedia) != baseFP)

        // (h) UI appearance preferences (HDR output / Title-safe guide) affect NEITHER MasteringFingerprint NOR Stage 1–3.5
        let suiteName = "MLS-FP-UIPrefs-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        var prefs = ViewerPreferences(defaults: defaults)
        prefs.setHDROutputEnabled(false, for: [])
        prefs.setTitleSafeGuideEnabled(true)
        #expect(MasteringOperationsEngine.computeMasteringFingerprint(baseInput) == baseFP)
        #expect(StageCacheManager.computeFingerprints(inputs: stageInputsBase) == stageFPBase)

        // (i) Verified master transitions cleanly to Outdated in SeasonProgressMatrixEngine when MasteringFingerprint drifts
        let allCached: [PipelineStage: StageCacheState] = [
            .stage1CueDetection: .cached, .stage15AudioSTT: .cached,
            .stage2VisionOCR: .cached, .stage25Enrichment: .cached,
        ]
        let masterPath = tempDir.appending(path: "Ep01.muxed.mkv")
        try Data("mkv".utf8).write(to: masterPath)
        let verifiedRecord = EpisodeExportRecord(
            format: .mkv,
            destinationPaths: [masterPath.path],
            subtitleRevision: revBase,
            verificationStatus: .verified,
            masteringFingerprint: baseFP.hex
        )
        let stillVerified = SeasonProgressMatrixEngine.evaluate(EpisodeProgressInput(
            episodeTitle: "Ep 01",
            phase: .completed,
            stageStates: allCached,
            cueCount: 10,
            latestExportRecord: verifiedRecord,
            currentSubtitleRevision: revBase,
            currentMasteringFingerprint: baseFP.hex,
            recordedOutputExistsOnDisk: true
        ))
        #expect(stillVerified.exportReadiness == .verified)

        let outdatedAfterStyleEdit = SeasonProgressMatrixEngine.evaluate(EpisodeProgressInput(
            episodeTitle: "Ep 01",
            phase: .completed,
            stageStates: allCached,
            cueCount: 10,
            latestExportRecord: verifiedRecord,
            currentSubtitleRevision: revBase, // Cues didn't change — only typography changed!
            currentMasteringFingerprint: MasteringOperationsEngine.computeMasteringFingerprint(editedProfile).hex,
            recordedOutputExistsOnDisk: true
        ))
        #expect(outdatedAfterStyleEdit.exportReadiness == .outdated)
        #expect(outdatedAfterStyleEdit.nextAction == .exportMaster)
    }

    // MARK: - 2. Staged Pre-Promotion MKV Verification, AudioQC & Persistence Hardening

    @Test(
        "Staged MKV muxAndVerify promotes verified dual eng+enm master with optional read-only AudioQC, and deletes staged temp while preserving prior master byte-for-byte on failure or cancel",
        .enabled(if: DependencyResolver.resolve(tool: .ffmpeg).executablePath != nil && DependencyResolver.resolve(tool: .ffprobe).executablePath != nil)
    )
    func stagedMKVVerificationPromotionFailureAndCancellationSafety() async throws {
        try await Self.withIsolatedReelHome("staged-mkv") { root in
            let ffmpeg = try #require(DependencyResolver.resolve(tool: .ffmpeg).executablePath)
            let ffprobe = try #require(DependencyResolver.resolve(tool: .ffprobe).executablePath)
            let mkvmerge = DependencyResolver.resolve(tool: .mkvmerge).executablePath

            let sourceMKV = root.appending(path: "Source_Ep01.mkv")
            let gen = try await LocalProcessBox().run(executable: ffmpeg, arguments: [
                "-nostdin", "-v", "error", "-y",
                "-f", "lavfi", "-i", "color=c=black:s=320x180:r=24:d=2",
                "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000:duration=2",
                "-ac", "2",
                "-c:v", "libx264", "-pix_fmt", "yuv420p", "-t", "2",
                "-c:a", "aac", "-b:a", "128k",
                sourceMKV.path,
            ])
            try #require(gen.status == 0, "ffmpeg failed: \(gen.detail)")

            let sourceProbe = try await MediaProbeService.probe(videoURL: sourceMKV, ffprobePath: ffprobe)

            let assEng = Self.makeASS(events: [
                (0, "0:00:00.20", "0:00:01.60", "Default", "Target acquired, Setsuna."),
            ])
            let assEnm = Self.makeASS(events: [
                (0, "0:00:00.20", "0:00:01.60", "Default", "Target acquired, Setsuna-san."),
            ])
            let engURL = root.appending(path: "Ep01.eng.ass")
            let enmURL = root.appending(path: "Ep01.enm.ass")
            try Data(assEng.utf8).write(to: engURL)
            try Data(assEnm.utf8).write(to: enmURL)

            let subtitleInputs = [
                MKVSubtitleTrackInput(url: engURL, title: "English (No Honorifics)", languageCode: "eng", isDefault: true, isForced: false),
                MKVSubtitleTrackInput(url: enmURL, title: "English (Honorifics)", languageCode: "enm", isDefault: false, isForced: false),
            ]

            let destDir = root.appending(path: "Out", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
            let finalMKV = destDir.appending(path: "Ep01.muxed.mkv")

            let muxOptions = MKVMuxOptions(
                trackTitle: subtitleInputs[0].title,
                languageCode: subtitleInputs[0].languageCode,
                isDefaultTrack: true,
                isForcedTrack: false,
                fontAttachmentPaths: [],
                chapters: nil,
                allowOrderedChapterOverwrite: false,
                outputURL: finalMKV
            )

            // (A) Passing verification with dual eng + intentional enm tracks AND optional read-only AudioQC
            let passingExpectation = MasterVerificationExpectation(
                outputFilename: finalMKV.lastPathComponent,
                sourceVideoInfo: sourceProbe,
                expectedSubtitleTracks: subtitleInputs.map(ExpectedMKVSubtitleTrack.init),
                expectedFontAttachmentFilenames: [],
                expectedChapters: [],
                maxCueEndMs: 1_600,
                assRenderChecks: [
                    ExpectedASSRenderCheck(label: "Ep01.eng.ass", script: assEng, sampleTimestampsMs: [900]),
                    ExpectedASSRenderCheck(label: "Ep01.enm.ass", script: assEnm, sampleTimestampsMs: [900]),
                ],
                canvasWidth: 320,
                canvasHeight: 180,
                fontAttachmentPaths: [],
                runAudioQC: true
            )

            let (muxed, report) = try await MKVMuxer.muxAndVerify(
                sourceVideoURL: sourceMKV,
                subtitleTracks: subtitleInputs,
                options: muxOptions,
                mkvmergePath: mkvmerge,
                ffmpegPath: ffmpeg,
                ffprobePath: ffprobe
            ) { stagedURL, _ in
                try await VerifiedMasterEngine.verifyStagedMKVWithPsychoFrame(
                    at: stagedURL,
                    expectation: passingExpectation,
                    ffprobePath: ffprobe
                )
            }

            #expect(muxed.outputURL == finalMKV)
            #expect(FileManager.default.fileExists(atPath: finalMKV.path))
            #expect(report.passed)
            #expect(report.failedCheckCount == 0)
            // Intentional `enm` track preserved in MKV verification
            let subCheck = try #require(report.checks.first(where: { $0.kind == .subtitleTracks }))
            #expect(subCheck.outcome == .passed)
            #expect(subCheck.details.contains(where: { $0.contains("enm") }))
            // Optional read-only AudioQC recorded with finite JSON-safe values
            let audioQC = try #require(report.audioQC)
            #expect(audioQC.integratedLUFS != nil)
            #expect(audioQC.maxTruePeakDBTP != nil)
            let encodedReport = try JSONEncoder().encode(report)
            let decodedReport = try JSONDecoder().decode(MasterVerificationReport.self, from: encodedReport)
            #expect(decodedReport == report)

            // Confirm no leftover staged temp files in destination directory
            let filesAfterPass = try FileManager.default.contentsOfDirectory(atPath: destDir.path)
            #expect(filesAfterPass.filter { $0.contains(".partial") }.isEmpty)

            // (B) Failing verification deletes staged temp and preserves existing prior master byte-for-byte
            let sentinelBytes = Data("PRIOR-VERIFIED-MASTER-SENTINEL-DO-NOT-CORRUPT".utf8)
            try sentinelBytes.write(to: finalMKV, options: .atomic)

            var failingExpectation = passingExpectation
            failingExpectation.maxCueEndMs = 45_000 // Exceeds 2 s duration -> fails cue_timing_bounds!
            failingExpectation.runAudioQC = false
            let expectedToFail = failingExpectation

            var capturedFailureReport: MasterVerificationReport?
            do {
                _ = try await MKVMuxer.muxAndVerify(
                    sourceVideoURL: sourceMKV,
                    subtitleTracks: subtitleInputs,
                    options: muxOptions,
                    mkvmergePath: mkvmerge,
                    ffmpegPath: ffmpeg,
                    ffprobePath: ffprobe
                ) { stagedURL, _ in
                    try await VerifiedMasterEngine.verifyStagedMKVWithPsychoFrame(
                        at: stagedURL,
                        expectation: expectedToFail,
                        ffprobePath: ffprobe
                    )
                }
                Issue.record("Expected failing verification to throw VerifiedMasterError.verificationFailed")
            } catch let error as VerifiedMasterError {
                capturedFailureReport = error.report
            }

            let failedReport = try #require(capturedFailureReport)
            #expect(!failedReport.passed)
            #expect(failedReport.checks.first(where: { $0.kind == .cueTimingBounds })?.outcome == .failed)
            #expect(try Data(contentsOf: finalMKV) == sentinelBytes)
            let filesAfterFail = try FileManager.default.contentsOfDirectory(atPath: destDir.path)
            #expect(filesAfterFail.filter { $0.contains(".partial") }.isEmpty)

            // (C) Cancelled verification deletes staged temp and preserves prior master byte-for-byte
            var sawCancellation = false
            do {
                _ = try await MKVMuxer.muxAndVerify(
                    sourceVideoURL: sourceMKV,
                    subtitleTracks: subtitleInputs,
                    options: muxOptions,
                    mkvmergePath: mkvmerge,
                    ffmpegPath: ffmpeg,
                    ffprobePath: ffprobe
                ) { stagedURL, _ in
                    #expect(FileManager.default.fileExists(atPath: stagedURL.path))
                    throw CancellationError()
                }
            } catch is CancellationError {
                sawCancellation = true
            } catch MKVMuxError.cancelled {
                sawCancellation = true
            }
            #expect(sawCancellation)
            #expect(try Data(contentsOf: finalMKV) == sentinelBytes)
            let filesAfterCancel = try FileManager.default.contentsOfDirectory(atPath: destDir.path)
            #expect(filesAfterCancel.filter { $0.contains(".partial") }.isEmpty)
        }
    }

    @Test("EpisodeExportRecordStore surfaces save errors, decodes legacy 12-15b-1 records, detects missingOutput & verificationFailed, and protects Verified MKV baseline against subsequent sidecar exports")
    func exportRecordPersistenceErrorsBaselineProtectionAndSixMatrixStates() throws {
        let root = try Self.makeTempDir("export-persistence")
        defer { try? FileManager.default.removeItem(at: root) }

        // 1. ExportContext.recordExportHistory throws & surfaces store failure (never silently swallowed)
        let blockerFile = root.appending(path: "not_a_directory")
        try Data("file".utf8).write(to: blockerFile)
        let brokenStore = EpisodeExportRecordStore(directory: blockerFile)
        var ctx = ExportContext(
            id: UUID(),
            isComparison: false,
            sourcePath: "/Videos/Ep01.mkv",
            mediaPath: "/Videos/Ep01.mkv",
            trackPath: nil,
            revisions: [],
            chapters: [],
            hasOrderedChapters: false,
            durationMs: 120_000,
            honorificsPolicy: HonorificsPolicy.flagMismatches.rawValue,
            glossary: [],
            presetUID: nil,
            glossaryEntries: [],
            sceneBoundaries: [],
            sceneCutsCacheDirectory: nil,
            opening: nil,
            ending: nil,
            options: SubtitleExportOptions(title: "Ep01", presetName: "Show"),
            table: ExportCueTable([])
        )
        ctx.exportRecordStore = brokenStore
        #expect(throws: EpisodeExportRecordStoreError.self) {
            _ = try ctx.recordExportHistory(
                format: .ass,
                destinationPaths: ["/Out/Ep01.ass"],
                fontDependencies: [],
                masteringPolicy: .standard,
                verificationStatus: .unverifiedExported
            )
        }

        // 2. Backward-compatible Codable decode of pre-12-15b-2 (12-15b-1) record JSON
        let legacyID = UUID()
        let legacyJSON = """
        {
          "schemaVersion": 1,
          "id": "\(legacyID.uuidString)",
          "exportedAtMs": 1700000000000,
          "format": "mkv",
          "destinationPaths": ["/Exports/Ep01.muxed.mkv"],
          "subtitleRevision": 777,
          "cuesSnapshot": [],
          "fontDependencies": ["Arial"],
          "masteringPolicy": "standard",
          "verificationStatus": { "state": "unverifiedExported" }
        }
        """
        let decodedLegacy = try JSONDecoder().decode(EpisodeExportRecord.self, from: Data(legacyJSON.utf8))
        #expect(decodedLegacy.id == legacyID)
        #expect(decodedLegacy.masteringFingerprint == nil)
        #expect(decodedLegacy.verificationReport == nil)
        #expect(decodedLegacy.verificationStatus == .unverifiedExported)

        // 3. Sidecar-vs-MKV Verified Baseline Protection
        let mkvURL = root.appending(path: "Ep01.muxed.mkv")
        let assURL = root.appending(path: "Ep01.ass")
        try Data("mkv-bytes".utf8).write(to: mkvURL)
        try Data("ass-bytes".utf8).write(to: assURL)

        let fpV1 = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
        let fpV2 = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

        let verifiedMKV = EpisodeExportRecord(
            exportedAtMs: 1_700_000_001_000,
            format: .mkv,
            destinationPaths: [mkvURL.path, assURL.path],
            subtitleRevision: 100,
            verificationStatus: .verified,
            masteringFingerprint: fpV1
        )
        let laterSidecarSameFP = EpisodeExportRecord(
            exportedAtMs: 1_700_000_009_000,
            format: .ass,
            destinationPaths: [assURL.path],
            subtitleRevision: 100,
            verificationStatus: .unverifiedExported,
            masteringFingerprint: fpV1
        )

        // Subsequent sidecar-only export with matching fingerprint must NOT downgrade Verified MKV baseline!
        let resolvedSameFP = EpisodeExportRecordStore.resolveEffectiveRecord(
            from: [laterSidecarSameFP, verifiedMKV],
            currentMasteringFingerprint: fpV1,
            currentSubtitleRevision: 100
        )
        #expect(resolvedSameFP?.id == verifiedMKV.id)
        #expect(resolvedSameFP?.verificationStatus == .verified)

        let allCached: [PipelineStage: StageCacheState] = [
            .stage1CueDetection: .cached, .stage15AudioSTT: .cached,
            .stage2VisionOCR: .cached, .stage25Enrichment: .cached,
        ]
        let matrixRowProtected = SeasonProgressMatrixEngine.evaluate(EpisodeProgressInput(
            episodeTitle: "Ep 01",
            phase: .completed,
            stageStates: allCached,
            cueCount: 20,
            exportRecords: [laterSidecarSameFP, verifiedMKV],
            currentSubtitleRevision: 100,
            currentMasteringFingerprint: fpV1
        ))
        #expect(matrixRowProtected.exportReadiness == .verified)

        // If Mastering Fingerprint changed, the later sidecar/change is NOT masked as Verified
        let matrixRowOutdated = SeasonProgressMatrixEngine.evaluate(EpisodeProgressInput(
            episodeTitle: "Ep 01",
            phase: .completed,
            stageStates: allCached,
            cueCount: 20,
            exportRecords: [laterSidecarSameFP, verifiedMKV],
            currentSubtitleRevision: 100,
            currentMasteringFingerprint: fpV2
        ))
        #expect(matrixRowOutdated.exportReadiness == .outdated)

        // 4. Missing Output detection when recorded MKV master is removed from disk
        #expect(verifiedMKV.recordedOutputExistsOnDisk())
        try FileManager.default.removeItem(at: mkvURL)
        #expect(!verifiedMKV.recordedOutputExistsOnDisk())
        let matrixRowMissing = SeasonProgressMatrixEngine.evaluate(EpisodeProgressInput(
            episodeTitle: "Ep 01",
            phase: .completed,
            stageStates: allCached,
            cueCount: 20,
            exportRecords: [verifiedMKV],
            currentSubtitleRevision: 100,
            currentMasteringFingerprint: fpV1,
            recordedOutputExistsOnDisk: verifiedMKV.recordedOutputExistsOnDisk()
        ))
        #expect(matrixRowMissing.exportReadiness == .missingOutput)
        #expect(matrixRowMissing.nextAction == .exportMaster)

        // 5. Verification Failed state
        let failedRecord = EpisodeExportRecord(
            exportedAtMs: 1_700_000_015_000,
            format: .mkv,
            destinationPaths: [assURL.path],
            subtitleRevision: 100,
            verificationStatus: .verificationFailed("Duration mismatch"),
            masteringFingerprint: fpV1
        )
        let matrixRowFailed = SeasonProgressMatrixEngine.evaluate(EpisodeProgressInput(
            episodeTitle: "Ep 01",
            phase: .completed,
            stageStates: allCached,
            cueCount: 20,
            exportRecords: [failedRecord],
            currentSubtitleRevision: 100,
            currentMasteringFingerprint: fpV1
        ))
        #expect(matrixRowFailed.exportReadiness == .verificationFailed)
        #expect(matrixRowFailed.nextAction == .exportMaster)
    }

    // MARK: - 3. Rendered Subtitle QC & 3-State Font Portability (REEL_HOME Isolated)

    @Test("Headless inspectASS catches distinct-event collisions without false-positiving on multi-line single events, enforces .ambiguous & complex-shaping guards, and detects clipped ink")
    func renderedSubtitleQCCollisionsGuardsAndClipping() async throws {
        try await Self.withIsolatedReelHome("rendered-qc") { _ in
            // (a) Single multi-line wrapped event -> ZERO collisions
            let singleMultiLineASS = Self.makeASS(events: [
                (0, "0:00:01.00", "0:00:04.00", "Default", "First line of dialogue\\NSecond line of the same event"),
            ])
            let cleanReport = try await RenderedSubtitleQCEngine.inspectWithPsychoFrame(
                script: singleMultiLineASS,
                canvasWidth: 1280,
                canvasHeight: 720,
                times: .midpoints,
                allowSystemFontFallback: true
            )
            #expect(cleanReport.collisionCount == 0)
            #expect(cleanReport.clippedCount == 0)

            // (b) Two distinct overlapping events (`eventIndex` 0 dialogue + `eventIndex` 1 `\pos` sign on same spot) -> collision!
            let overlappingASS = Self.makeASS(
                playResX: 1280,
                playResY: 720,
                events: [
                    (0, "0:00:01.00", "0:00:04.00", "Default", "{\\an5\\pos(640,360)}Dialogue Line"),
                    (1, "0:00:01.00", "0:00:04.00", "Default", "{\\an5\\pos(640,360)}Overlapping Sign"),
                ]
            )
            let overlapReport = try await RenderedSubtitleQCEngine.inspectWithPsychoFrame(
                script: overlappingASS,
                canvasWidth: 1280,
                canvasHeight: 720,
                times: .midpoints,
                allowSystemFontFallback: true
            )
            let collisions = overlapReport.findings(in: .collision)
            #expect(!collisions.isEmpty)
            #expect(collisions.allSatisfy { Set($0.eventIndices).count == 2 })

            // (c) Clipped / out-of-frame subtitle touches canvas edge -> `.clipped` finding with non-empty clippedEdges
            let clippedASS = Self.makeASS(
                playResX: 1280,
                playResY: 720,
                events: [
                    (0, "0:00:01.00", "0:00:04.00", "Default", "{\\an5\\pos(10,360)\\fs120}CLIPPED AT LEFT EDGE"),
                ]
            )
            let clippedReport = try await RenderedSubtitleQCEngine.inspectWithPsychoFrame(
                script: clippedASS,
                canvasWidth: 1280,
                canvasHeight: 720,
                times: .midpoints,
                allowSystemFontFallback: true
            )
            let clipped = clippedReport.findings(in: .clipped)
            #expect(!clipped.isEmpty)
            #expect(clipped.contains(where: { $0.clippedEdges.contains(.left) }))

            // (d) Pure-Swift Confidence Guard: `.ambiguous` attribution -> advisory `.warning` ONLY (zero hard `.error`s)
            let ambiguousSample = RenderedInspectionSampleInput(
                timestampMs: 2_000,
                events: [
                    RenderedEventObservation(
                        eventIndex: 0,
                        isolatedBounds: RenderedPixelRect(x: 400, y: 600, width: 300, height: 60),
                        composedBounds: nil,
                        visibleContributionBounds: nil,
                        visiblePixelCount: 0,
                        occludedFraction: 0,
                        clippedEdges: [],
                        attributionConfidence: .ambiguous
                    ),
                    RenderedEventObservation(
                        eventIndex: 1,
                        isolatedBounds: RenderedPixelRect(x: 450, y: 610, width: 250, height: 55),
                        composedBounds: nil,
                        visibleContributionBounds: nil,
                        visiblePixelCount: 0,
                        occludedFraction: 0,
                        clippedEdges: [],
                        attributionConfidence: .ambiguous
                    ),
                ]
            )
            let ambiguousReport = RenderedSubtitleQCEngine.analyze(samples: [ambiguousSample])
            #expect(ambiguousReport.errorCount == 0)
            #expect(ambiguousReport.warningCount == 1)
            #expect(ambiguousReport.findings.first?.category == .collision)
            #expect(ambiguousReport.findings.first?.attributionConfidence == .ambiguous)

            // (e) Complex-shaping guard: `.complexShapingQualified` ligatures/combining marks never false-positive as missing glyphs
            let complexSample = RenderedInspectionSampleInput(
                timestampMs: 1_500,
                events: [
                    RenderedEventObservation(
                        eventIndex: 0,
                        isolatedBounds: RenderedPixelRect(x: 100, y: 600, width: 200, height: 40),
                        composedBounds: RenderedPixelRect(x: 100, y: 600, width: 200, height: 40),
                        visibleContributionBounds: RenderedPixelRect(x: 100, y: 600, width: 200, height: 40),
                        visiblePixelCount: 1500,
                        attributionConfidence: .exact
                    ),
                ],
                fontDiagnostics: [
                    RenderedFontDiagnosticObservation(
                        requestedFont: "Arial",
                        resolvedFont: "Arial",
                        isFallback: false,
                        missingCharacters: ["f", "i"],
                        confidence: .complexShapingQualified,
                        notes: "Shaped system line with fi ligature."
                    ),
                ]
            )
            let complexReport = RenderedSubtitleQCEngine.analyze(samples: [complexSample])
            #expect(complexReport.errorCount == 0)
            #expect(complexReport.fontIssueCount == 0)
        }
    }

    @Test(
        "3-State Font Portability Simulator (allowSystemFontFallback: false vs true) classifies Self-contained, System-dependent, and Missing or substituted",
        .enabled(if: FileManager.default.fileExists(atPath: "/System/Library/Fonts/Supplemental/Arial.ttf")
                 && FileManager.default.fileExists(atPath: "/System/Library/Fonts/Supplemental/Georgia.ttf"))
    )
    func threeStateFontPortabilitySimulator() async throws {
        try await Self.withIsolatedReelHome("font-portability") { _ in
            let arialURL = URL(fileURLWithPath: "/System/Library/Fonts/Supplemental/Arial.ttf")
            let arialData = try Data(contentsOf: arialURL)
            let attachedSources: [ASSFontSource] = [.data(name: "Arial.ttf", data: arialData)]

            // 1. Mixed 3-state script:
            //    - Arial is attached -> Self-contained
            //    - Georgia is installed locally on macOS but NOT attached -> System-dependent
            //    - MLS_NonExistentFont_9999 is neither attached nor installed -> Missing or substituted
            let mixedScript = Self.makeASS(
                playResX: 1280,
                playResY: 720,
                styles: [
                    ("AttachedStyle", "Arial", 54, 2),
                    ("SystemOnlyStyle", "Georgia", 54, 8),
                    ("MissingStyle", "MLS_NonExistentFont_9999", 54, 5),
                ],
                events: [
                    (0, "0:00:00.50", "0:00:02.00", "AttachedStyle", "Attached Arial line"),
                    (0, "0:00:02.50", "0:00:04.00", "SystemOnlyStyle", "Local Georgia system line"),
                    (0, "0:00:04.50", "0:00:06.00", "MissingStyle", "Missing face line"),
                ]
            )

            let report = try await FontPortabilitySimulator.simulateWithPsychoFrame(
                script: mixedScript,
                canvasWidth: 1280,
                canvasHeight: 720,
                fontSources: attachedSources,
                attachedFontNames: ["Arial.ttf"],
                times: .midpoints
            )

            let byFamily = Dictionary(uniqueKeysWithValues: report.entries.map { ($0.fontFamily, $0.state) })
            #expect(byFamily["Arial"] == .selfContained)
            #expect(byFamily["Georgia"] == .systemDependent)
            #expect(byFamily["MLS_NonExistentFont_9999"] == .missingOrSubstituted)
            #expect(report.selfContainedCount == 1)
            #expect(report.systemDependentCount == 1)
            #expect(report.missingOrSubstitutedCount == 1)
            #expect(report.overallState == .missingOrSubstituted)

            // 2. Fully self-contained script using only the attached font
            let portableScript = Self.makeASS(
                playResX: 1280,
                playResY: 720,
                styles: [("AttachedStyle", "Arial", 54, 2)],
                events: [(0, "0:00:00.50", "0:00:02.00", "AttachedStyle", "Fully portable subtitle")]
            )
            let portableReport = try await FontPortabilitySimulator.simulateWithPsychoFrame(
                script: portableScript,
                canvasWidth: 1280,
                canvasHeight: 720,
                fontSources: attachedSources,
                attachedFontNames: ["Arial.ttf"],
                times: .midpoints
            )
            #expect(portableReport.overallState == .selfContained)
            #expect(portableReport.selfContainedCount == 1)
            #expect(portableReport.systemDependentCount == 0)
            #expect(portableReport.missingOrSubstitutedCount == 0)
        }
    }

    // MARK: - 4. Subtitle Variant Comparison (REEL_HOME Isolated)

    @Test("Headless compareASSVisuals & diffASSVisuals distinguish identical vs. changed eng/enm & shifted subtitle variants and produce RGBA highlight images")
    func subtitleVisualVariantComparison() async throws {
        try await Self.withIsolatedReelHome("visual-diff") { _ in
            let baselineASS = Self.makeASS(
                playResX: 1280,
                playResY: 720,
                events: [
                    (0, "0:00:01.00", "0:00:03.00", "Default", "Hello, Setsuna."),
                    (0, "0:00:04.00", "0:00:06.00", "Default", "{\\an8}Opening Sign"),
                ]
            )
            let changedASS = Self.makeASS(
                playResX: 1280,
                playResY: 720,
                events: [
                    (0, "0:00:01.00", "0:00:03.00", "Default", "Hello, Setsuna-san."),
                    (0, "0:00:04.00", "0:00:06.00", "Default", "{\\an8\\pos(640,180)}Opening Sign"),
                ]
            )

            // Identical scripts
            let identicalSummary = try await SubtitleVisualDiffEngine.compareSummary(
                baselineScript: baselineASS,
                candidateScript: baselineASS,
                baselineLabel: "Base",
                candidateLabel: "Copy",
                canvasWidth: 1280,
                canvasHeight: 720,
                times: .midpoints
            )
            #expect(identicalSummary.isIdentical)
            #expect(identicalSummary.differingCount == 0)

            // Changed variant (`eng` vs `enm` + layout shift)
            let diffSummary = try await SubtitleVisualDiffEngine.compareSummary(
                baselineScript: baselineASS,
                candidateScript: changedASS,
                baselineLabel: "English (eng)",
                candidateLabel: "Honorifics (enm)",
                canvasWidth: 1280,
                canvasHeight: 720,
                times: .midpoints
            )
            #expect(!diffSummary.isIdentical)
            #expect(diffSummary.differingCount >= 1)

            let detailed = try await SubtitleVisualDiffEngine.compareDetailed(
                baselineScript: baselineASS,
                candidateScript: changedASS,
                baselineLabel: "English (eng)",
                candidateLabel: "Honorifics (enm)",
                canvasWidth: 1280,
                canvasHeight: 720,
                times: .midpoints
            )
            #expect(!detailed.isIdentical)
            #expect(!detailed.changedSamples.isEmpty)
            let firstDiff = try #require(detailed.changedSamples.first)
            #expect(firstDiff.kind != .identical)
            #expect(!firstDiff.changedRegions.isEmpty)

            // On-demand RGBA highlight image for the first differing timestamp
            let highlightImage = try await SubtitleVisualDiffEngine.renderHighlightImage(
                baselineScript: baselineASS,
                candidateScript: changedASS,
                timestampMs: firstDiff.timestampMs,
                canvasWidth: 1280,
                canvasHeight: 720
            )
            let image = try #require(highlightImage)
            #expect(image.width == 1280)
            #expect(image.height == 720)
        }
    }

    // MARK: - 5. Season Auto-Master Dry Run, 3 Policies, Collisions, Revalidation & Thermal Pacing

    @Test("Season Dry Run writes zero files/history, catches duplicate & source-media collisions, enforces .draft/.standard/.strict (including corrupt stores & stale stages), and checks thermal pacing")
    func seasonAutoMasterDryRunPoliciesCollisionsAndThermalPacing() throws {
        let root = try Self.makeTempDir("auto-master-dryrun")
        defer { try? FileManager.default.removeItem(at: root) }

        let outDir = root.appending(path: "SeasonOutput", directoryHint: .isDirectory)
        let sourceDir = root.appending(path: "Sources", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)

        let src1 = sourceDir.appending(path: "Ep01.mkv")
        let src2 = sourceDir.appending(path: "Ep02.mkv")
        try Data("video1".utf8).write(to: src1)
        try Data("video2".utf8).write(to: src2)

        func makePlanReq(
            dir: URL = outDir,
            source: URL? = src1,
            stem: String = "Ep01",
            template: ExportFilenameTemplate? = nil,
            includeMKV: Bool = true
        ) -> MasteringExportPlanRequest {
            MasteringExportPlanRequest(
                directory: dir,
                sourceVideoURL: source,
                format: includeMKV ? .mkv : .combined,
                includeASS: true,
                includeMKVMux: includeMKV,
                stem: stem,
                showName: "Gundam 00",
                episodeTitle: stem,
                filenameTemplate: template
            )
        }

        // 1. Policy matrix (.draft vs .standard vs .strict)
        let advisoryAndCorruptInput = AutoMasterEpisodeInput(
            episodeTitle: "Ep 01",
            planRequest: makePlanReq(),
            readiness: MasteringReadinessSnapshot(
                exportableCueCount: 120,
                flaggedCueCount: 0,
                openTheaterQCNotes: 0,
                preExportQCErrors: 0,
                preExportQCWarnings: 2,
                missingFontCount: 0,
                hasSourceVideo: true
            ),
            sourceVideoReadable: true,
            sourceVideoByteSize: 10_000_000,
            theaterQCStoreUnreadable: true,
            checkpointsStoreUnreadable: true,
            staleRequiredStages: [.stage2VisionOCR],
            unapprovedTextCueCount: 3,
            requireAllTextApprovedInStrict: true,
            masteringFingerprint: "fp-ep01"
        )
        let draftEval = MasteringOperationsEngine.evaluateAutoMasterReadiness(advisoryAndCorruptInput, policy: .draft)
        #expect(draftEval.isReady) // Draft allows advisory/warnings for quick WIP output

        let standardEval = MasteringOperationsEngine.evaluateAutoMasterReadiness(advisoryAndCorruptInput, policy: .standard)
        #expect(!standardEval.isReady) // Standard rejects unreadable Theater QC JSON store

        let strictEval = MasteringOperationsEngine.evaluateAutoMasterReadiness(advisoryAndCorruptInput, policy: .strict)
        #expect(!strictEval.isReady)
        #expect(strictEval.blockingReasons.contains(where: { $0.localizedCaseInsensitiveContains("Theater QC") }))
        #expect(strictEval.blockingReasons.contains(where: { $0.localizedCaseInsensitiveContains("checkpoints") }))
        #expect(strictEval.blockingReasons.contains(where: { $0.localizedCaseInsensitiveContains("stale") }))
        #expect(strictEval.blockingReasons.contains(where: { $0.localizedCaseInsensitiveContains("Text Approval") }))

        // 2. Season Dry Run: zero side effects + duplicate output filename collision across episodes
        let collidingTemplate = ExportFilenameTemplate(pattern: "{show}.{ext}") // Missing {ep} -> Ep01 and Ep02 collide!
        let epA = AutoMasterEpisodeInput(
            episodeTitle: "Ep 01",
            planRequest: makePlanReq(source: src1, stem: "Ep01", template: collidingTemplate),
            readiness: MasteringReadinessSnapshot(exportableCueCount: 50, hasSourceVideo: true),
            sourceVideoReadable: true,
            sourceVideoByteSize: 5_000_000,
            masteringFingerprint: "fp-a"
        )
        let epB = AutoMasterEpisodeInput(
            episodeTitle: "Ep 02",
            planRequest: makePlanReq(source: src2, stem: "Ep02", template: collidingTemplate),
            readiness: MasteringReadinessSnapshot(exportableCueCount: 50, hasSourceVideo: true),
            sourceVideoReadable: true,
            sourceVideoByteSize: 5_000_000,
            masteringFingerprint: "fp-b"
        )
        let dryRunDup = MasteringOperationsEngine.buildSeasonDryRunPlan(
            episodes: [epA, epB],
            policy: .standard,
            availableVolumeBytes: { _ in 100_000_000_000 }
        )
        #expect(dryRunDup.hasBlockingCollisions)
        #expect(dryRunDup.collisions.contains(where: { $0.kind == .duplicateOutputFilename }))
        #expect(dryRunDup.willMasterCount == 0)
        #expect(dryRunDup.willSkipCount == 2)
        // Verify zero files written anywhere during Dry Run
        #expect(try FileManager.default.contentsOfDirectory(atPath: outDir.path).isEmpty)

        // 3. Season-wide cross-episode source-media collision (Ep 02 target path equals Ep 01's source MKV!)
        let ep1Owner = AutoMasterEpisodeInput(
            episodeTitle: "Ep 01",
            planRequest: makePlanReq(dir: sourceDir, source: src1, stem: "Ep01", includeMKV: true),
            readiness: MasteringReadinessSnapshot(exportableCueCount: 50, hasSourceVideo: true),
            sourceVideoReadable: true,
            sourceVideoByteSize: 5_000_000,
            masteringFingerprint: "fp-1"
        )
        // Ep 02 targets sourceDir with template "{stem}.{ext}" and stem "Ep01" -> collides directly with Ep 01's source file!
        let ep2CollidesEp1Source = AutoMasterEpisodeInput(
            episodeTitle: "Ep 02",
            planRequest: makePlanReq(dir: sourceDir, source: src2, stem: "Ep01", template: ExportFilenameTemplate(pattern: "{stem}.{ext}"), includeMKV: true),
            readiness: MasteringReadinessSnapshot(exportableCueCount: 50, hasSourceVideo: true),
            sourceVideoReadable: true,
            sourceVideoByteSize: 5_000_000,
            masteringFingerprint: "fp-2"
        )
        let dryRunSrcCollision = MasteringOperationsEngine.buildSeasonDryRunPlan(
            episodes: [ep1Owner, ep2CollidesEp1Source],
            policy: .standard,
            availableVolumeBytes: { _ in 100_000_000_000 }
        )
        #expect(dryRunSrcCollision.collisions.contains(where: { $0.kind == .collidesWithSourceMedia }))
        let ep2Plan = try #require(dryRunSrcCollision.episodes.first(where: { $0.episodeTitle == "Ep 02" }))
        #expect(!ep2Plan.action.isWillMaster)

        // 4. Insufficient disk space flag
        let dryRunLowDisk = MasteringOperationsEngine.buildSeasonDryRunPlan(
            episodes: [ep1Owner],
            policy: .standard,
            availableVolumeBytes: { _ in 1_024 } // Way smaller than estimated output
        )
        #expect(dryRunLowDisk.hasInsufficientDiskSpace)

        // 5. Distinct 4-way reporting in SeasonAutoMasterRunSummary
        let failedID = UUID()
        let summary = SeasonAutoMasterRunSummary(
            policy: .standard,
            wasCancelled: false,
            results: [
                SeasonAutoMasterEpisodeResult(jobID: UUID(), episodeTitle: "Ep 01", presetName: "Show", outcome: .verified, outputFilenames: ["Ep01.muxed.mkv"]),
                SeasonAutoMasterEpisodeResult(jobID: UUID(), episodeTitle: "Ep 02", presetName: "Show", outcome: .exportedUnverified, outputFilenames: ["Ep02.ass"]),
                SeasonAutoMasterEpisodeResult(jobID: UUID(), episodeTitle: "Ep 03", presetName: "Show", outcome: .skipped(reasons: ["Changed since Dry Run."])),
                SeasonAutoMasterEpisodeResult(jobID: failedID, episodeTitle: "Ep 04", presetName: "Show", outcome: .failed(reason: "Verification failed")),
            ]
        )
        #expect(summary.verifiedCount == 1)
        #expect(summary.exportedUnverifiedCount == 1)
        #expect(summary.skippedCount == 1)
        #expect(summary.failedCount == 1)
        #expect(summary.failedJobIDs == [failedID])

        // 6. Thermal & Low Power Mode pacing decisions
        #expect(MasteringOperationsEngine.thermalBatchDecision(thermalState: .nominal, isLowPowerMode: false, pauseOnLowPowerMode: true) == .proceed)
        if case .cooldown(let seconds, _) = MasteringOperationsEngine.thermalBatchDecision(thermalState: .serious, isLowPowerMode: false, pauseOnLowPowerMode: true) {
            #expect(seconds > 0)
        } else {
            Issue.record("Expected .cooldown for .serious thermal state")
        }
        if case .pauseForThermalCritical = MasteringOperationsEngine.thermalBatchDecision(thermalState: .critical, isLowPowerMode: false, pauseOnLowPowerMode: false) {
            // expected
        } else {
            Issue.record("Expected .pauseForThermalCritical for .critical thermal state")
        }
        if case .pauseForLowPowerMode = MasteringOperationsEngine.thermalBatchDecision(thermalState: .nominal, isLowPowerMode: true, pauseOnLowPowerMode: true) {
            // expected
        } else {
            Issue.record("Expected .pauseForLowPowerMode when Low Power Mode is active and pause toggle is enabled")
        }
        #expect(MasteringOperationsEngine.thermalBatchDecision(thermalState: .nominal, isLowPowerMode: true, pauseOnLowPowerMode: false) == .proceed)
    }

    // MARK: - 6. Markdown + Deterministic Versioned JSON Multi-Episode Release Reports

    @Test("SeasonReleaseReportGenerator produces schemaVersion 1 deterministic JSON round-trip, escaped Markdown table, AudioQC metrics, Font Portability, and exact tallies")
    func markdownAndJSONReleaseReportGeneration() throws {
        let verifiedReport = MasterVerificationReport(
            verifiedAtMs: 1_700_000_000_000,
            outputFilename: "Gundam00_01.muxed.mkv",
            passed: true,
            checks: [
                MasterVerificationCheckResult(kind: .streamsIntact, outcome: .passed, summary: "Video & 1 audio stream intact."),
                MasterVerificationCheckResult(kind: .subtitleTracks, outcome: .passed, summary: "2 tracks (eng + enm) verified."),
                MasterVerificationCheckResult(kind: .audioQC, outcome: .passed, summary: "-23.4 LUFS · TP -1.2 dBTP"),
            ],
            audioQC: AudioQCSummary(
                integratedLUFS: -23.4,
                loudnessRangeLU: 6.8,
                maxTruePeakDBTP: -1.2
            ),
            summary: "Verified (3/3 checks passed)."
        )

        let runSummary = SeasonAutoMasterRunSummary(
            startedAtMs: 1_700_000_000_000,
            finishedAtMs: 1_700_000_060_000,
            policy: .strict,
            wasCancelled: false,
            results: [
                SeasonAutoMasterEpisodeResult(
                    jobID: UUID(),
                    episodeTitle: "Ep 01 | Celestial `Being`",
                    presetName: "Gundam 00",
                    outcome: .verified,
                    outputFilenames: ["Gundam00_01.muxed.mkv", "Gundam00_01.eng.ass", "Gundam00_01.enm.ass"],
                    masteringFingerprint: "abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890",
                    verificationReport: verifiedReport,
                    fontPortabilityState: .selfContained,
                    completedAtMs: 1_700_000_020_000
                ),
                SeasonAutoMasterEpisodeResult(
                    jobID: UUID(),
                    episodeTitle: "Ep 02",
                    presetName: "Gundam 00",
                    outcome: .exportedUnverified,
                    outputFilenames: ["Gundam00_02.ass"],
                    masteringFingerprint: "1111222233334444555566667777888899990000aaaabbbbccccddddeeeeffff",
                    fontPortabilityState: .systemDependent,
                    completedAtMs: 1_700_000_030_000
                ),
                SeasonAutoMasterEpisodeResult(
                    jobID: UUID(),
                    episodeTitle: "Ep 03",
                    presetName: "Gundam 00",
                    outcome: .skipped(reasons: ["Line 1\nPipe | warning"]),
                    masteringFingerprint: "9999888877776666",
                    completedAtMs: 1_700_000_040_000
                ),
                SeasonAutoMasterEpisodeResult(
                    jobID: UUID(),
                    episodeTitle: "Ep 04",
                    presetName: "Gundam 00",
                    outcome: .failed(reason: "Missing font attachment"),
                    masteringFingerprint: "deadbeef12345678",
                    fontPortabilityState: .missingOrSubstituted,
                    completedAtMs: 1_700_000_050_000
                ),
            ]
        )

        let report = SeasonReleaseReportGenerator.buildReport(
            seasonTitle: "Gundam 00 S1",
            from: runSummary,
            generatedAtMs: 1_700_000_060_000
        )
        #expect(report.schemaVersion == 1)
        #expect(report.totals.totalEpisodes == 4)
        #expect(report.totals.verifiedCount == 1)
        #expect(report.totals.exportedUnverifiedCount == 1)
        #expect(report.totals.skippedCount == 1)
        #expect(report.totals.failedCount == 1)

        // Deterministic sorted-key JSON round-trip
        let json1 = try SeasonReleaseReportGenerator.renderJSONData(report)
        let json2 = try SeasonReleaseReportGenerator.renderJSONData(report)
        #expect(json1 == json2)
        let decoded = try JSONDecoder().decode(SeasonReleaseReport.self, from: json1)
        #expect(decoded == report)

        // Markdown rendering & escaping
        let md = SeasonReleaseReportGenerator.renderMarkdown(report)
        #expect(md.contains("# Gundam 00 S1 — Season Release Report"))
        #expect(md.contains("Policy: **Strict**"))
        #expect(md.contains("`abcdef123456`")) // 12-char Mastering FP prefix
        #expect(md.contains("Self-contained"))
        #expect(md.contains("System-dependent"))
        #expect(md.contains("Missing or substituted"))
        #expect(md.contains("-23.4 LUFS / -1.2 dBTP"))
        #expect(md.contains(#"Ep 01 \| Celestial \`Being\`"#))
        #expect(md.contains(#"Line 1 Pipe \| warning"#))

        // Verify suggested filename safety
        #expect(SeasonReleaseReportGenerator.suggestedFilename(seasonTitle: "Gundam 00 / S1", fileExtension: "md").hasSuffix("_release_report.md"))
        #expect(SeasonReleaseReportGenerator.suggestedFilename(seasonTitle: "Gundam 00", fileExtension: ".JSON").hasSuffix("_release_report.json"))
    }
}
