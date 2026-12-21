import CoreGraphics
import Darwin
import Foundation
@testable import MultiLockOnSystem
import MultiLockOnSystemKit
import PsychoFrame
import SwiftData
import Testing

// Note: Imports both Foundation and PsychoFrame; always use `TimelineAlignmentOptions` (never unqualified `AlignmentOptions`).

@Suite("12-20b-2 Raw Japanese Sign Translation & BT.2390 HDR-Aware Eyedropper", .serialized)
struct RawSignAndHDREyedropperTests {

    // MARK: - REEL_HOME Isolation & In-Memory Store Helpers

    private static func withIsolatedReelHome<T>(
        _ label: String,
        body: (URL) async throws -> T
    ) async throws -> T {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "mls-12-20b-2-\(label)-\(UUID().uuidString)", directoryHint: .isDirectory)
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

    @MainActor
    private static func makeInMemoryModel() throws -> AppModel {
        let schema = Schema([ExtractionJob.self, SubtitleCue.self, ShowPreset.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let root = FileManager.default.temporaryDirectory.appending(path: "MLS-Tests-\(UUID().uuidString)")
        return AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root)
    }

    // MARK: - 1. RawSignTranslationEngine

    @Test("Normalized bbox maps to PlayResX × PlayResY \\an5\\pos(x,y) with safe edge clamping")
    func bboxToPositionedCoordinatesAndEdgeClamping() {
        let centered = RawSignTranslationEngine.computePosition(
            for: NormalizedRect(x: 0.25, y: 0.40, width: 0.50, height: 0.20),
            playResX: 1920,
            playResY: 1080
        )
        #expect(centered.x == 960)
        #expect(centered.y == 540)
        #expect(centered.formattedTag == "\\an5\\pos(960,540)")

        // Extreme top-left corner clamps inside 4% safe margins (77, 43 on 1920x1080)
        let topLeft = RawSignTranslationEngine.computePosition(
            for: NormalizedRect(x: 0.0, y: 0.0, width: 0.01, height: 0.01),
            playResX: 1920,
            playResY: 1080
        )
        #expect(topLeft.x == 77)
        #expect(topLeft.y == 43)

        // Extreme bottom-right corner clamps inside safe margins on 1280x720 (51, 29)
        let bottomRight = RawSignTranslationEngine.computePosition(
            for: NormalizedRect(x: 0.99, y: 0.99, width: 0.01, height: 0.01),
            playResX: 1280,
            playResY: 720
        )
        #expect(bottomRight.x == 1280 - 51)
        #expect(bottomRight.y == 720 - 29)
    }

    @Test("Sign text sanitization escapes stray braces, normalizes newlines to \\N, and appends optional sampled \\c/\\3c tags")
    func signTextSanitizationAndSampledColorTags() {
        let rawText = "  {\\p1}NORTH EXIT\r\nPlatform {3}  "
        let sanitized = RawSignTranslationEngine.sanitizeSignText(rawText)
        #expect(sanitized == "\\{\\p1\\}NORTH EXIT\\NPlatform \\{3\\}")

        let position = RawSignCanvasPosition(x: 640, y: 220, playResX: 1920, playResY: 1080)
        let styling = RawSignColorStyling(
            primaryColorHex: "#F4D03F",   // ASS BGR: 3F D0 F4
            outlineColorHex: "&H00102030" // ASS BGR: 10 20 30
        )
        let formatted = RawSignTranslationEngine.formatPositionedASSText(
            translatedText: "KEEP OUT\nAuthorized Only",
            position: position,
            colorStyling: styling
        )
        #expect(formatted == "{\\an5\\pos(640,220)\\c&H3FD0F4&\\3c&H102030&}KEEP OUT\\NAuthorized Only")
        #expect(!formatted.contains("\\p1"))
        #expect(!formatted.contains("\\clip"))
        #expect(!formatted.contains("\\move"))
    }

    @Test("Deduplicates overlapping identical signs and flows applied isTypeset cues into Signs & Songs and Signs Only tracks")
    func deduplicationAndTrackBuilderIntegration() throws {
        let records: [WorkerRawSignRecord] = [
            WorkerRawSignRecord(
                signId: "s-1",
                sourceJapanese: "立入禁止",
                translatedText: "KEEP OUT",
                confidence: 0.88,
                bboxNormalized: NormalizedRect(x: 0.40, y: 0.20, width: 0.20, height: 0.10),
                startMs: 5_000,
                endMs: 7_000,
                suggestedKind: .sign
            ),
            WorkerRawSignRecord(
                signId: "s-2",
                sourceJapanese: "立入禁止",
                translatedText: "KEEP OUT",
                confidence: 0.96,
                bboxNormalized: NormalizedRect(x: 0.41, y: 0.20, width: 0.20, height: 0.10),
                startMs: 7_150,
                endMs: 9_000,
                suggestedKind: .sign
            ),
            WorkerRawSignRecord(
                signId: "s-3",
                sourceJapanese: "第1話 始まりの朝",
                translatedText: "Episode 1: First Morning",
                confidence: 0.97,
                bboxNormalized: NormalizedRect(x: 0.20, y: 0.45, width: 0.60, height: 0.12),
                startMs: 12_000,
                endMs: 16_000,
                suggestedKind: .titleCard
            ),
            WorkerRawSignRecord(
                signId: "s-skip",
                sourceJapanese: "",
                translatedText: "",
                confidence: 0.0,
                bboxNormalized: NormalizedRect(x: 0.10, y: 0.10, width: 0.10, height: 0.10),
                startMs: 18_000,
                endMs: 19_000,
                suggestedKind: .sign,
                skippedReason: "no_text"
            ),
        ]

        let built = RawSignTranslationEngine.buildDrafts(from: records, playResX: 1920, playResY: 1080)
        #expect(built.deduplicatedCount == 1)
        #expect(built.drafts.count == 3) // s-1+s-2 merged, s-3, s-skip (excluded)
        #expect(built.drafts[0].startMs == 5_000)
        #expect(built.drafts[0].endMs == 9_000)
        #expect(built.drafts[0].confidence == 0.96)
        #expect(built.drafts[2].isIncluded == false)

        let plan = RawSignTranslationEngine.buildApplyPlan(from: built.drafts, playResX: 1920, playResY: 1080)
        #expect(plan.cuesToInsert.count == 2)
        #expect(plan.skippedCount == 1)
        #expect(plan.cuesToInsert.allSatisfy { $0.isTypeset })

        // Verify applied sign cues flow into SubtitleTrackBuilderEngine's Signs & Songs and Signs Only tracks
        let dialogueCue = TrackBuilderCueInput(
            id: UUID(),
            cue: ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 3_000, text: "Let's head inside.")
        )
        let songCue = TrackBuilderCueInput(
            id: UUID(),
            cue: ExportableSubtitleCue(index: 2, startMs: 20_000, endMs: 24_000, text: "{\\kf50}Starlight", isTypeset: true, typesetCategory: "op"),
            isSongOrKaraoke: true
        )
        let trackInputs: [TrackBuilderCueInput] = [dialogueCue, songCue]
            + plan.cuesToInsert.enumerated().map { idx, gen in gen.trackBuilderInput(index: idx + 3) }

        let tracks = try SubtitleTrackBuilderEngine.buildTracks(
            [.englishFullDialogue, .englishSignsAndSongs, .englishSignsOnly],
            from: trackInputs
        )
        let byKind = Dictionary(uniqueKeysWithValues: tracks.map { ($0.kind, $0) })

        #expect(byKind[.englishFullDialogue]?.cues.count == 4)
        #expect(byKind[.englishSignsAndSongs]?.cues.count == 3) // 2 raw signs + 1 song
        #expect(byKind[.englishSignsOnly]?.cues.count == 2)     // strictly the 2 raw signs, song excluded
        #expect(byKind[.englishSignsOnly]?.cues.allSatisfy { $0.text.contains("\\an5\\pos(") } == true)
    }

    @Test("WorkerRawSignRecord decodes canonical snake_case NDJSON from worker")
    func workerRawSignRecordDecodesSnakeCaseJSON() throws {
        let json = """
        {
          "sign_id": "sign-42",
          "source_japanese": "生徒会室",
          "translated_text": "Student Council Room",
          "confidence": 0.94,
          "bbox_normalized": {"x": 0.3, "y": 0.15, "width": 0.4, "height": 0.1},
          "start_ms": 14000,
          "end_ms": 17500,
          "suggested_kind": "label",
          "skipped_reason": null
        }
        """
        let decoded = try JSONDecoder().decode(WorkerRawSignRecord.self, from: Data(json.utf8))
        #expect(decoded.signId == "sign-42")
        #expect(decoded.sourceJapanese == "生徒会室")
        #expect(decoded.translatedText == "Student Council Room")
        #expect(decoded.suggestedKind == .label)
        #expect(decoded.skippedReason == nil)
        #expect(decoded.startMs == 14_000)
        #expect(decoded.endMs == 17_500)
    }

    // MARK: - 2. HDRColorSamplingSupport & PsychoFrame v0.4.2 Headless Sampling

    @Test("#RRGGBB ↔ &H00BBGGRR conversion, coordinate mapping across letterbox/pillarbox, and warning badges")
    func colorFormattingCoordinateMappingAndBadges() {
        #expect(HDRColorSamplingSupport.assHex(fromSRGBHex: "#F4D03F") == "&H003FD0F4")
        #expect(HDRColorSamplingSupport.srgbHex(fromASSHex: "&H003FD0F4") == "#F4D03F")
        #expect(HDRColorSamplingSupport.assHex(fromSRGBHex: "not-a-color") == nil)
        #expect(HDRColorSamplingSupport.srgbHex(fromASSHex: "&HZZ0000") == nil)

        // Letterboxed 16:9 inside 400x400 square container -> video rect is (0, 87.5, 400, 225)
        let letterbox = HDRColorSamplingSupport.aspectFitVideoRect(
            containerSize: CGSize(width: 400, height: 400),
            videoSize: CGSize(width: 1920, height: 1080)
        )
        #expect(abs(letterbox.minX - 0) < 0.001)
        #expect(abs(letterbox.minY - 87.5) < 0.001)
        #expect(abs(letterbox.width - 400) < 0.001)
        #expect(abs(letterbox.height - 225) < 0.001)

        // Click inside top letterbox bar returns nil when clampOutside == false
        #expect(HDRColorSamplingSupport.normalizedVideoPoint(
            fromViewPoint: CGPoint(x: 200, y: 20),
            videoContentRect: letterbox
        ) == nil)

        // Click at exact center of letterboxed video maps to (0.5, 0.5)
        let center = HDRColorSamplingSupport.normalizedVideoPoint(
            fromViewPoint: CGPoint(x: 200, y: 200),
            videoContentRect: letterbox
        )
        #expect(center != nil)
        #expect(abs((center?.x ?? -1) - 0.5) < 0.001)
        #expect(abs((center?.y ?? -1) - 0.5) < 0.001)

        // Pillarbox 4:3 inside 640x360 container -> video rect is (80, 0, 480, 360)
        let pillarbox = HDRColorSamplingSupport.aspectFitVideoRect(
            containerSize: CGSize(width: 640, height: 360),
            videoSize: CGSize(width: 1440, height: 1080)
        )
        #expect(abs(pillarbox.minX - 80) < 0.001)
        #expect(abs(pillarbox.width - 480) < 0.001)
        #expect(HDRColorSamplingSupport.normalizedVideoPoint(
            fromViewPoint: CGPoint(x: 40, y: 180),
            videoContentRect: pillarbox
        ) == nil)

        let hdrSample = SampledSubtitleColor(
            srgbHex: "#FF2200",
            assHex: "&H000022FF",
            luminanceNits: 412.4,
            isClipped: true,
            isOutOfGamut: true,
            isHDRSource: true
        )
        #expect(hdrSample.warningBadges == [.clipped, .outOfGamut])
        #expect(hdrSample.formattedLuminanceNits == "412 nits")
        #expect(hdrSample.colorProvenanceSummary.contains("BT.2390 SDR ref"))
        #expect(hdrSample.colorProvenanceSummary.contains("412 nits"))
    }

    @Test("REEL_HOME-isolated headless PsychoFrameTools.sampleFrameColor over synthetic HDR SoftwareVideoFrame")
    func headlessPsychoFrameToolsSampleFrameColorOnSyntheticSoftwareVideoFrame() async throws {
        try await Self.withIsolatedReelHome("hdr-sampler") { _ in
            // 4x4 packed 8-bit BT.2020 PQ frame filled with pure primary red (255, 0, 0)
            // -> wide gamut outside sRGB + high luminance -> triggers BT.2390 SDR ref, isOutOfGamut, isClipped.
            let width = 4
            let height = 4
            var bytes = Data(capacity: width * height * 3)
            for _ in 0..<(width * height) {
                bytes.append(contentsOf: [255, 0, 0])
            }
            let plane = try SoftwarePlaneDescriptor(
                width: width,
                height: height,
                bytesPerRow: width * 3,
                bitDepth: 8,
                components: 3
            )
            let identity = FrameIdentity(
                sourceID: UUID(),
                streamIndex: 0,
                normalizedTimelinePTS: RationalTime(rawPTS: 1_000, timebase: Rational(1, 1_000)),
                decodePath: .offClockSoftware,
                timestampProvenance: .synthesized,
                timingConfidence: .exact
            )
            let provenance = ColorMetadataProvenance(
                perFrame: ColorMetadata(
                    primaries: "bt2020",
                    transferFunction: "smpte2084",
                    yCbCrMatrix: "bt2020nc"
                )
            )
            let frame = try SoftwareVideoFrame(
                data: bytes,
                planes: [plane],
                chromaSubsampling: .rgb,
                codedSize: VideoSize(width: width, height: height),
                identity: identity,
                colorProvenance: provenance
            )

            let sampled = try HDRColorSamplingAdapter.sampleFrameColor(
                in: frame,
                at: CGPoint(x: 0.5, y: 0.5),
                radius: .average3x3,
                samplingSpace: .renderedOutput,
                averagingMode: .linearLight
            )

            #expect(sampled.srgbHex == "#FF0000")
            #expect(sampled.assHex == "&H000000FF")
            #expect(sampled.assOverrideTagHex == "&H0000FF&")
            #expect(sampled.isHDRSource == true)
            #expect(sampled.isClipped == true)
            #expect(sampled.isOutOfGamut == true)
            #expect((sampled.luminanceNits ?? 0) > 100.0)
            #expect(sampled.colorProvenanceSummary.contains("BT.2390 SDR ref"))
            #expect(sampled.sampleRadius == .average3x3)
        }
    }

    @Test("PsychoFrame configuration keeps unused v0.4.2 capabilities off and registers eyedropperPlayer")
    @MainActor
    func psychoFrameCapabilitiesAndEyedropperPlayerRegistration() throws {
        let cfg = PsychoFramePlayerController.makeConfiguration(audioOutputEnabled: false, hdrOutputEnabled: true)
        #expect(!cfg.enabledCapabilities.contains(.autoAlignment))
        #expect(!cfg.enabledCapabilities.contains(.hdrStillExport))
        #expect(!cfg.enabledCapabilities.contains(.videoScopes))
        #expect(cfg.embeddedSubtitlePolicy == .off)

        let model = try Self.makeInMemoryModel()
        #expect(model.playbackControllers.contains { $0 === model.eyedropperPlayer })
    }

    // MARK: - 3. App-Level Atomic ⌘Z Undo/Redo & Cache Isolation

    @Test("Applying translated raw signs is one atomic ⌘Z undo/redo step without mutating spoken dialogue")
    @MainActor
    func atomicUndoRedoForRawSignApplyInJobAndSubCompare() throws {
        let model = try Self.makeInMemoryModel()
        let undoManager = UndoManager()
        undoManager.groupsByEvent = false

        let job = ExtractionJob(title: "Episode 01", sourcePath: "/tmp/ep01.mkv", status: .completed)
        model.container.mainContext.insert(job)
        let spokenCue = SubtitleCue(
            jobUID: job.uid,
            index: 1,
            startMs: 1_000,
            endMs: 3_500,
            engineAText: "Good morning.",
            engineBText: "Good morning.",
            editedText: "Good morning."
        )
        model.container.mainContext.insert(spokenCue)
        job.cueCount = 1
        try model.container.mainContext.save()

        let drafts = [
            RawSignDraft(
                signID: "s1",
                sourceJapanese: "立入禁止",
                translatedText: "KEEP OUT",
                confidence: 0.95,
                bboxNormalized: NormalizedRect(x: 0.3, y: 0.2, width: 0.3, height: 0.1),
                position: RawSignCanvasPosition(x: 864, y: 270, playResX: 1920, playResY: 1080),
                startMs: 2_000,
                endMs: 5_000,
                suggestedKind: .sign,
                colorStyling: RawSignColorStyling(primaryColorHex: "#F4D03F")
            ),
            RawSignDraft(
                signID: "s2",
                sourceJapanese: "第1話",
                translatedText: "Episode 1",
                confidence: 0.98,
                bboxNormalized: NormalizedRect(x: 0.25, y: 0.45, width: 0.5, height: 0.1),
                position: RawSignCanvasPosition(x: 960, y: 540, playResX: 1920, playResY: 1080),
                startMs: 6_000,
                endMs: 9_000,
                suggestedKind: .titleCard
            ),
        ]
        let plan = RawSignTranslationEngine.buildApplyPlan(from: drafts, playResX: 1920, playResY: 1080)

        undoManager.beginUndoGrouping()
        let inserted = model.applyRawSignPlan(plan, scope: .job(job.uid), undoManager: undoManager)
        undoManager.endUndoGrouping()

        #expect(inserted == 2)
        let afterApply = model.fetchCues(for: job.uid)
        #expect(afterApply.count == 3)
        #expect(afterApply.first(where: { $0.uid == spokenCue.uid })?.editedText == "Good morning.")
        #expect(afterApply.first(where: { $0.uid == spokenCue.uid })?.isTypeset == false)
        let insertedSigns = afterApply.filter(\.isTypeset)
        #expect(insertedSigns.count == 2)
        #expect(insertedSigns.contains { $0.editedText == "{\\an5\\pos(864,270)\\c&H3FD0F4&}KEEP OUT" })

        // Single ⌘Z removes both inserted signs while keeping spoken dialogue untouched
        undoManager.undo()
        let afterUndo = model.fetchCues(for: job.uid)
        #expect(afterUndo.count == 1)
        #expect(afterUndo[0].uid == spokenCue.uid)
        #expect(afterUndo[0].editedText == "Good morning.")

        // Single ⇧⌘Z restores both signs identically
        undoManager.redo()
        let afterRedo = model.fetchCues(for: job.uid)
        #expect(afterRedo.count == 3)
        #expect(afterRedo.filter(\.isTypeset).count == 2)

        // Sub Compare atomic ⌘Z undo/redo
        let subUndo = UndoManager()
        subUndo.groupsByEvent = false
        let existingRow = SubCompareRow(
            rowIndex: 1,
            cells: [:],
            status: .identical,
            masterText: "Original line",
            masterStartMs: 500,
            masterEndMs: 1_500
        )
        model.subCompareRows = [existingRow]

        subUndo.beginUndoGrouping()
        let subInserted = model.applyRawSignPlan(
            plan,
            scope: .subCompare(sessionID: model.subCompareSessionID, linkedJobUID: nil),
            undoManager: subUndo
        )
        subUndo.endUndoGrouping()
        #expect(subInserted == 2)
        #expect(model.subCompareRows.count == 3)

        subUndo.undo()
        #expect(model.subCompareRows.count == 1)
        #expect(model.subCompareRows[0].masterText == "Original line")

        subUndo.redo()
        #expect(model.subCompareRows.count == 3)
    }

    @Test("Applying eyedropper color pick to ASSStyleProfile updates MasteringFingerprint with ⌘Z undo and zero Stage 1–3.5 cache churn")
    @MainActor
    func eyedropperColorPickUpdatesMasteringFingerprintWithoutStageCacheChurn() throws {
        let model = try Self.makeInMemoryModel()
        let undoManager = UndoManager()
        undoManager.groupsByEvent = false

        let preset = ShowPreset(name: "Test Show", sourceLanguage: "jpn")
        model.container.mainContext.insert(preset)
        try model.container.mainContext.save()

        let baseSnapshot = ShowPresetSnapshot(
            sourceLanguage: preset.sourceLanguage,
            bottomZone: preset.bottomZone,
            hasTopZone: preset.hasTopZone,
            topZone: preset.topZone,
            exclusionMasks: preset.exclusionMasks,
            styleSampleFilenames: [],
            timingRules: preset.timingRules,
            glossaryEntries: preset.glossaryEntries,
            assStyleProfile: preset.assStyleProfile
        )
        let basePresetHash = ShowPresetFingerprint.presetHash(snapshot: baseSnapshot)
        let baseMasteringFP = MasteringOperationsEngine.computeMasteringFingerprint(
            MasteringFingerprintInput(
                subtitleRevision: 1,
                assStyleProfile: preset.assStyleProfile
            )
        )

        // Apply a sampled BT.2390 eyedropper color to Default PrimaryColour
        let sampled = SampledSubtitleColor(
            srgbHex: "#F4D03F",
            assHex: "&H003FD0F4",
            luminanceNits: 310.0,
            isClipped: false,
            isOutOfGamut: false,
            isHDRSource: true
        )
        var updatedProfile = preset.effectiveASSStyleProfile
        updatedProfile.defaultStyle.primaryColor = sampled.assColor

        undoManager.beginUndoGrouping()
        model.updatePresetASSStyleProfile(
            updatedProfile,
            for: preset.uid,
            actionName: "Sample Primary Color (Default)",
            registersUndo: true,
            undoManager: undoManager
        )
        undoManager.endUndoGrouping()

        #expect(preset.effectiveASSStyleProfile.defaultStyle.primaryColor == sampled.assColor)

        let updatedSnapshot = ShowPresetSnapshot(
            sourceLanguage: preset.sourceLanguage,
            bottomZone: preset.bottomZone,
            hasTopZone: preset.hasTopZone,
            topZone: preset.topZone,
            exclusionMasks: preset.exclusionMasks,
            styleSampleFilenames: [],
            timingRules: preset.timingRules,
            glossaryEntries: preset.glossaryEntries,
            assStyleProfile: preset.assStyleProfile
        )
        let updatedPresetHash = ShowPresetFingerprint.presetHash(snapshot: updatedSnapshot)
        let updatedMasteringFP = MasteringOperationsEngine.computeMasteringFingerprint(
            MasteringFingerprintInput(
                subtitleRevision: 1,
                assStyleProfile: preset.assStyleProfile
            )
        )

        // MasteringFingerprint updates, while ShowPresetFingerprint and Stage 1–3.5 caches stay 100% unchanged!
        #expect(updatedMasteringFP != baseMasteringFP)
        #expect(updatedPresetHash == basePresetHash)
        #expect(ShowPresetFingerprint.stagesInvalidatedByASSStyleProfileChange().isEmpty)

        // ⌘Z restores original profile and MasteringFingerprint
        undoManager.undo()
        let undoneMasteringFP = MasteringOperationsEngine.computeMasteringFingerprint(
            MasteringFingerprintInput(
                subtitleRevision: 1,
                assStyleProfile: preset.assStyleProfile
            )
        )
        #expect(undoneMasteringFP == baseMasteringFP)

        // ⇧⌘Z reapplies sampled color
        undoManager.redo()
        #expect(preset.effectiveASSStyleProfile.defaultStyle.primaryColor == sampled.assColor)
    }
    @Test("A2-33 sheet and model cancellation reach detached capture and remove late output", arguments: [true, false])
    @MainActor func cancelCapture(_ cancelModel: Bool) async throws {
        let model = try Self.makeInMemoryModel()
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        let gate = TestSuspension()
        let task = Task {
            try await model.performRawCapture(destination: url) {
                await gate.suspend()
                #expect(Task.isCancelled)
                try Data([0]).write(to: url)
            }
        }
        await gate.started()
        if cancelModel { model.cancelRawSignTranslation() } else { task.cancel() }
        await gate.resume()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(model.rawCaptureTask == nil)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

}
