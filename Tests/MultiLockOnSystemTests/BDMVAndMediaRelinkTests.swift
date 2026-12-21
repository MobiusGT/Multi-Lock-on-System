import Foundation
import MultiLockOnSystemKit
import PsychoFrame
import SwiftData
import Testing
@testable import MultiLockOnSystem

@Suite("12-11 · BDMV Ingestion, Media Relinking & Native Bitmap Adapter")
struct BDMVAndMediaRelinkTests {
    private let fm = FileManager.default

    private func makeMockBDMVTree(
        discName: String = "GUNDAM_00_DISC_1",
        playlists: [String] = ["00001.mpls", "00002.mpls"],
        streams: [String] = ["00001.m2ts", "00002.m2ts"]
    ) throws -> (container: URL, discRoot: URL, bdmv: URL, playlistDir: URL, streamDir: URL) {
        let container = fm.temporaryDirectory
            .appending(component: "mls-bdmv-test-\(UUID().uuidString)", directoryHint: .isDirectory)
        let discRoot = container.appending(component: discName, directoryHint: .isDirectory)
        let bdmv = discRoot.appending(component: "BDMV", directoryHint: .isDirectory)
        let playlistDir = bdmv.appending(component: "PLAYLIST", directoryHint: .isDirectory)
        let streamDir = bdmv.appending(component: "STREAM", directoryHint: .isDirectory)
        try fm.createDirectory(at: playlistDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: streamDir, withIntermediateDirectories: true)
        for p in playlists {
            try Data("MPLS0200".utf8).write(to: playlistDir.appending(component: p))
        }
        for s in streams {
            try Data("m2ts-clip-bytes".utf8).write(to: streamDir.appending(component: s))
        }
        return (container, discRoot, bdmv, playlistDir, streamDir)
    }

    // MARK: - 1. BDMVLocationDetector

    @Test("BDMVLocationDetector recognizes disc root, direct BDMV/, and .mpls, and rejects unrelated folders and standalone .m2ts")
    func bdmvLocationDetector() throws {
        let tree = try makeMockBDMVTree()
        defer { try? fm.removeItem(at: tree.container) }

        let fromRoot = try #require(BDMVLocationDetector.detect(tree.discRoot))
        #expect(fromRoot.discRootURL.standardizedFileURL.path == tree.discRoot.resolvingSymlinksInPath().standardizedFileURL.path)
        #expect(fromRoot.bdmvURL.lastPathComponent == "BDMV")
        #expect(fromRoot.selectedPlaylistID == nil)
        #expect(fromRoot.discLabel == "GUNDAM_00_DISC_1")

        let fromBDMV = try #require(BDMVLocationDetector.detect(tree.bdmv))
        #expect(fromBDMV.discRootURL == fromRoot.discRootURL)
        #expect(fromBDMV.selectedPlaylistID == nil)

        let mplsURL = tree.playlistDir.appending(component: "00002.mpls")
        let fromMPLS = try #require(BDMVLocationDetector.detect(mplsURL))
        #expect(fromMPLS.discRootURL == fromRoot.discRootURL)
        #expect(fromMPLS.selectedPlaylistID == 2)
        #expect(fromMPLS.selectedPlaylistFileURL?.lastPathComponent == "00002.mpls")

        // Standalone .m2ts outside BDMV is NOT a Blu-ray disc.
        let standaloneM2TS = tree.container.appending(component: "StandaloneClip.m2ts")
        try Data("video".utf8).write(to: standaloneM2TS)
        #expect(BDMVLocationDetector.detect(standaloneM2TS) == nil)
        #expect(!BDMVLocationDetector.isInsideBDMVStreamDirectory(standaloneM2TS))

        // Loose .m2ts inside BDMV/STREAM/ IS flagged as inside BDMV stream tree.
        let innerM2TS = tree.streamDir.appending(component: "00001.m2ts")
        #expect(BDMVLocationDetector.detect(innerM2TS) == nil)
        #expect(BDMVLocationDetector.isInsideBDMVStreamDirectory(innerM2TS))

        // Unrelated folder and empty BDMV without playlists are rejected.
        let unrelated = tree.container.appending(component: "RandomFolder", directoryHint: .isDirectory)
        let emptyBDMV = tree.container.appending(component: "EmptyDisc/BDMV/PLAYLIST", directoryHint: .isDirectory)
        try fm.createDirectory(at: unrelated, withIntermediateDirectories: true)
        try fm.createDirectory(at: emptyBDMV, withIntermediateDirectories: true)
        #expect(BDMVLocationDetector.detect(unrelated) == nil)
        #expect(BDMVLocationDetector.detect(emptyBDMV.deletingLastPathComponent()) == nil)
    }

    // MARK: - 2. BatchFolderScanner BDMV Protection

    @Test("BatchFolderScanner emits one .bdmvDisc entry and never leaks loose BDMV/STREAM/*.m2ts clips")
    func batchFolderScannerProtectsBDMVStreams() throws {
        let tree = try makeMockBDMVTree(streams: ["00001.m2ts", "00002.m2ts", "00003.m2ts"])
        defer { try? fm.removeItem(at: tree.container) }

        // Put a regular standalone episode next to the disc folder to verify normal scanning still works.
        let standalone = tree.container.appending(component: "Episode_01.m2ts")
        try Data("standalone".utf8).write(to: standalone)

        // Scanning parent folder finds ONE .bdmvDisc + ONE standalone video, zero inner STREAM/*.m2ts.
        let scanParent = BatchFolderScanner.scan(folderURL: tree.container, includeSubfolders: true)
        #expect(scanParent.bdmvDiscCount == 1)
        #expect(scanParent.videoCount == 1)
        #expect(scanParent.items.count == 2)
        #expect(!scanParent.items.contains(where: { $0.primaryPath.contains("/STREAM/") }))

        // Scanning the disc root directly emits strictly ONE .bdmvDisc item.
        let scanDisc = BatchFolderScanner.scan(folderURL: tree.discRoot, includeSubfolders: true)
        #expect(scanDisc.items.count == 1)
        #expect(scanDisc.items[0].sourceKind == .bdmvDisc)

        // Scanning BDMV/ directly also emits strictly ONE .bdmvDisc item.
        let scanBDMV = BatchFolderScanner.scan(folderURL: tree.bdmv, includeSubfolders: true)
        #expect(scanBDMV.items.count == 1)
        #expect(scanBDMV.items[0].sourceKind == .bdmvDisc)

        // Passing loose BDMV/STREAM/*.m2ts to resolveIndividualURLs filters them out.
        let resolved = BatchFolderScanner.resolveIndividualURLs([
            tree.streamDir.appending(component: "00001.m2ts"),
            standalone,
        ])
        #expect(resolved.count == 1)
        #expect(resolved[0].primaryPath == standalone.standardizedFileURL.path)
    }

    // MARK: - 3. SmartDropRouter BDMV Routing

    @Test("SmartDropRouter routes disc root, direct BDMV/, and .mpls drops cleanly to .bdmvDisc")
    func smartDropRoutesBDMV() throws {
        let tree = try makeMockBDMVTree()
        defer { try? fm.removeItem(at: tree.container) }

        let expectedRoot = tree.discRoot.resolvingSymlinksInPath().standardizedFileURL

        let rootDrop = try #require(SmartDropRouter.classify(urls: [tree.discRoot]))
        #expect(rootDrop.destination == .bdmvDisc(rootURL: expectedRoot, selectedPlaylistID: nil))

        let bdmvDrop = try #require(SmartDropRouter.classify(urls: [tree.bdmv]))
        #expect(bdmvDrop.destination == .bdmvDisc(rootURL: expectedRoot, selectedPlaylistID: nil))

        let mplsDrop = try #require(SmartDropRouter.classify(urls: [tree.playlistDir.appending(component: "00002.mpls")]))
        #expect(mplsDrop.destination == .bdmvDisc(rootURL: expectedRoot, selectedPlaylistID: 2))
    }

    // MARK: - 4. BDMVOutputSafetyGuard

    @Test("BDMVOutputSafetyGuard refuses writes inside source BDMV (including symlinks) and detects duplicates and existing remuxes")
    func bdmvOutputSafetyGuard() throws {
        let tree = try makeMockBDMVTree()
        defer { try? fm.removeItem(at: tree.container) }

        let safeOutDir = tree.container.appending(component: "RemuxOut", directoryHint: .isDirectory)
        try fm.createDirectory(at: safeOutDir, withIntermediateDirectories: true)

        // 1. Direct write inside source disc root / BDMV is strictly blocked.
        let insideBDMV = tree.streamDir.appending(component: "Ep01.mkv")
        let insideReport = BDMVOutputSafetyGuard.validate(destinationURL: insideBDMV, sourceBDMVRootURL: tree.discRoot)
        #expect(!insideReport.isSafeToWrite)
        #expect(insideReport.blockingIssues.contains(where: {
            if case .insideSourceBDMVTree = $0 { return true }
            return false
        }))

        // 2. Write through a symlinked directory pointing inside source BDMV is ALSO strictly blocked.
        let symlinkDir = tree.container.appending(component: "SymlinkToBDMV")
        try fm.createSymbolicLink(at: symlinkDir, withDestinationURL: tree.bdmv)
        let viaSymlink = symlinkDir.appending(component: "Ep01.mkv")
        let symlinkReport = BDMVOutputSafetyGuard.validate(destinationURL: viaSymlink, sourceBDMVRootURL: tree.discRoot)
        #expect(!symlinkReport.isSafeToWrite)
        #expect(symlinkReport.blockingIssues.contains(where: {
            if case .insideSourceBDMVTree = $0 { return true }
            return false
        }))

        // 3. Safe folder outside disc root passes.
        let goodA = safeOutDir.appending(component: "Episode_01.mkv")
        let goodReport = BDMVOutputSafetyGuard.validate(
            destinationURL: goodA,
            sourceBDMVRootURL: tree.discRoot,
            requiredBytes: 1_000_000,
            availableFreeBytes: 500_000_000
        )
        #expect(goodReport.isSafeToWrite)
        #expect(goodReport.issues.isEmpty)

        // 4. Duplicate output filenames (case-insensitive) are blocked.
        let dupReport = BDMVOutputSafetyGuard.validateBatch(
            destinationURLs: [
                safeOutDir.appending(component: "Episode_01.mkv"),
                safeOutDir.appending(component: "episode_01.mkv"),
            ],
            sourceBDMVRootURL: tree.discRoot
        )
        #expect(!dupReport.isSafeToWrite)
        #expect(dupReport.blockingIssues.contains(where: {
            if case .duplicateOutputFilename = $0 { return true }
            return false
        }))

        // 5. An existing file without a completion record blocks the batch.
        try Data("completed-mkv".utf8).write(to: goodA)
        let existingReport = BDMVOutputSafetyGuard.validate(destinationURL: goodA, sourceBDMVRootURL: tree.discRoot)
        #expect(!existingReport.isSafeToWrite)
        #expect(existingReport.existingRemuxIssues.isEmpty)
        let record = try BDMVCompletionRecord(output: goodA, source: tree.discRoot, playlist: 1, angle: 1, chapters: 1...3)
        try record.save(for: goodA)
        let matching = BDMVOutputSafetyGuard.validate(destinationURL: goodA, sourceBDMVRootURL: tree.discRoot, completed: record)
        #expect(matching.isSafeToWrite && matching.existingRemuxIssues.count == 1)
        for (playlist, angle, range) in [(1, 2, 1...3), (2, 1, 1...3), (1, 1, 1...2)] {
            let wrong = try BDMVCompletionRecord(output: goodA, source: tree.discRoot, playlist: playlist, angle: angle, chapters: range)
            #expect(!wrong.matches(goodA))
        }
        try Data("cut".utf8).write(to: goodA)
        let truncated = try BDMVCompletionRecord(output: goodA, source: tree.discRoot, playlist: 1, angle: 1, chapters: 1...3)
        #expect(!record.matches(goodA))
        #expect(!truncated.matches(goodA))
        #expect(try Data(contentsOf: goodA) == Data("cut".utf8))

        // 6. Insufficient free space blocks remux cleanly.
        let lowSpaceReport = BDMVOutputSafetyGuard.validate(
            destinationURL: safeOutDir.appending(component: "Episode_02.mkv"),
            sourceBDMVRootURL: tree.discRoot,
            requiredBytes: 5_000_000_000,
            availableFreeBytes: 100_000_000
        )
        #expect(!lowSpaceReport.isSafeToWrite)
        #expect(lowSpaceReport.blockingIssues.contains(where: {
            if case .insufficientDiskSpace = $0 { return true }
            return false
        }))
    }

    // MARK: - 5. BDMVPlaylistGrouping

    @Test("BDMVPlaylistGrouping clusters episode-length playlists, separates Play-All and extras, and isolates < 60 s stubs")
    func bdmvPlaylistGrouping() {
        let playlists: [BDMVPlaylistSummary] = [
            .init(playlistID: 10, durationSeconds: 14.0),       // stub < 60 s
            .init(playlistID: 1, durationSeconds: 1_440.0),     // Ep 1 (24m)
            .init(playlistID: 2, durationSeconds: 1_452.0),     // Ep 2 (24m12s)
            .init(playlistID: 3, durationSeconds: 1_435.0),     // Ep 3 (23m55s)
            .init(playlistID: 4, durationSeconds: 1_460.0),     // Ep 4 (24m20s)
            .init(playlistID: 800, durationSeconds: 5_780.0),   // Play-All (96m)
            .init(playlistID: 20, durationSeconds: 95.0),       // NCOP (1m35s extra)
            .init(playlistID: 21, durationSeconds: 92.0),       // NCED (1m32s extra)
            .init(playlistID: 99, durationSeconds: 59.5),       // stub < 60 s
        ]

        let grouped = BDMVPlaylistGrouping.group(playlists)
        #expect(grouped.episodes.map(\.playlistID) == [1, 2, 3, 4])
        #expect(grouped.mainFeature?.playlistID == 800)
        #expect(grouped.extras.map(\.playlistID) == [20, 21])
        #expect(grouped.shortStubs.map(\.playlistID) == [10, 99])
        #expect(grouped.defaultSelectedPlaylistIDs == [1, 2, 3, 4])

        // Feature film disc (single main feature + trailer + stub)
        let filmGrouped = BDMVPlaylistGrouping.group([
            .init(playlistID: 5, durationSeconds: 6_300.0),
            .init(playlistID: 12, durationSeconds: 130.0),
            .init(playlistID: 1, durationSeconds: 20.0),
        ])
        #expect(filmGrouped.episodes.isEmpty)
        #expect(filmGrouped.mainFeature?.playlistID == 5)
        #expect(filmGrouped.extras.map(\.playlistID) == [12])
        #expect(filmGrouped.shortStubs.map(\.playlistID) == [1])
        #expect(filmGrouped.defaultSelectedPlaylistIDs == [5])
    }

    // MARK: - 6. MediaSourceDescriptor Codable Round-Trip & Backward Compatibility

    @Test("MediaSourceDescriptor round-trips .file, .dvdTitle, and .bdmvPlaylist with chapter range and SubCompareSession compatibility")
    func mediaSourceDescriptorRoundTrip() throws {
        let fp = ZGMFXMediaFingerprint(filename: "Ep01.mkv", durationMs: 1_440_000, byteSize: 42_000, partialHash: "abcdef0123456789")
        let fileDesc = MediaSourceDescriptor.file(
            path: "/Volumes/NAS/Show/Ep01.mkv",
            provenance: .init(
                discLabel: "SHOW_BD_1",
                playlistLabel: "00001.mpls · Angle 1",
                fingerprintSummary: MediaSourceDescriptor.formatFingerprintSummary(fp),
                mediaFingerprint: fp
            )
        )
        let dvdDesc = MediaSourceDescriptor.dvdTitle(videoTSPath: "/Volumes/DVD/VIDEO_TS", titleIndex: 3)
        let bdmvDesc = MediaSourceDescriptor.bdmvPlaylist(
            bdmvRootPath: "/Volumes/BD/SHOW_DISC_1",
            playlistID: 4,
            angle: 2,
            chapterRange: 2...5,
            provenance: .init(discLabel: "SHOW_DISC_1", playlistLabel: "00004.mpls · Angle 2 · Ch 2–5")
        )

        for original in [fileDesc, dvdDesc, bdmvDesc] {
            let json = try #require(original.encodedJSON())
            let decoded = try #require(MediaSourceDescriptor.decodeJSON(json))
            #expect(decoded == original)
        }
        #expect(bdmvDesc.displayLabel == "SHOW_DISC_1 — 00004.mpls · Angle 2 · Ch 2–5")

        // SubCompareSession round-trip preserves mediaSourceDescriptor AND missing attachedVideoPath for relinking.
        let storeRoot = fm.temporaryDirectory.appending(component: "mls-sc-desc-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: storeRoot) }
        let store = SubCompareSessionStore(rootDirectory: storeRoot)

        let missingPath = "/tmp/definitely-moved-\(UUID().uuidString)/Ep01.mkv"
        let session = SubCompareSession(
            title: "BD Preview Session",
            attachedVideoPath: missingPath,
            mediaSourceDescriptor: bdmvDesc
        )
        try store.save(session)
        let loaded = try store.load(id: session.id)
        #expect(loaded.mediaSourceDescriptor == bdmvDesc)
        #expect(loaded.attachedVideoPath == missingPath)

        // Legacy SubCompareSession JSON without mediaSourceDescriptor decodes cleanly with nil descriptor.
        let legacyJSON = """
        {"id":"\(UUID().uuidString)","title":"Legacy Session","tracks":[],"rows":[]}
        """
        let legacyDecoded = try JSONDecoder().decode(SubCompareSession.self, from: Data(legacyJSON.utf8))
        #expect(legacyDecoded.title == "Legacy Session")
        #expect(legacyDecoded.mediaSourceDescriptor == nil)
    }

    // MARK: - 7. MediaRelinkEngine

    @Test("MediaRelinkEngine detects missing & changed media, warns on single relink mismatch, and previews deterministic season relinking")
    func mediaRelinkEngineFlows() throws {
        let root = fm.temporaryDirectory.appending(component: "mls-relink-\(UUID().uuidString)", directoryHint: .isDirectory)
        let oldDir = root.appending(component: "OldDrive", directoryHint: .isDirectory)
        let newDir = root.appending(component: "MovedSeason", directoryHint: .isDirectory)
        try fm.createDirectory(at: oldDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: newDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        // Existing file + fingerprint for changed-media test.
        let liveEp = oldDir.appending(component: "Show_01.mkv")
        try Data("original-episode-one-bytes".utf8).write(to: liveEp)
        let originalFP = try ZGMFXMediaFingerprint.make(fileURL: liveEp, durationMs: 1_440_000)

        let liveRecord = MediaRelinkJobRecord(
            id: UUID(),
            title: "Show 01",
            expectedPath: liveEp.path,
            expectedDurationMs: 1_440_000,
            expectedFingerprint: originalFP
        )
        #expect(MediaRelinkEngine.checkAvailability(for: liveRecord) == .available)

        // Mutate file contents/size -> detected as .changed without destroying offline data.
        try Data("reencoded-episode-one-different-size-bytes".utf8).write(to: liveEp)
        let changedStatus = MediaRelinkEngine.checkAvailability(for: liveRecord)
        #expect(changedStatus.isChanged)

        // Missing file -> detected as .missing.
        let missingPath = oldDir.appending(component: "Gundam_00_Ep02.mkv").path
        let missingEp2 = MediaRelinkJobRecord(
            id: UUID(),
            title: "Gundam 00 Ep 02",
            expectedPath: missingPath,
            expectedDurationMs: 1_440_000
        )
        #expect(MediaRelinkEngine.checkAvailability(for: missingEp2) == .missing(expectedPath: missingPath))

        // Build season folder with exact match, renamed episode-stem match, fingerprint match, and ambiguous match.
        let movedEp2 = newDir.appending(component: "Gundam_00_Ep02.mkv")
        try Data("ep2-bytes".utf8).write(to: movedEp2)

        let renamedEp3File = newDir.appending(component: "[Group] Gundam 00 - 03 (BD 1080p HEVC).mkv")
        try Data("ep3-bytes".utf8).write(to: renamedEp3File)

        let movedByFP = newDir.appending(component: "TotallyDifferentName.mkv")
        try Data("unique-ep4-fingerprint-payload-12345".utf8).write(to: movedByFP)
        let ep4FP = try ZGMFXMediaFingerprint.make(fileURL: movedByFP, durationMs: 1_445_000)

        let ambigA = newDir.appending(component: "Gundam 00 - 05 (v1).mkv")
        let ambigB = newDir.appending(component: "Gundam 00 - 05 (v2).mkv")
        try Data("ep5-v1".utf8).write(to: ambigA)
        try Data("ep5-v2".utf8).write(to: ambigB)

        let ep3Record = MediaRelinkJobRecord(
            id: UUID(),
            title: "Gundam 00 Ep 03",
            expectedPath: oldDir.appending(component: "Gundam.00.S01E03.1080p.mkv").path,
            expectedDurationMs: 1_440_000
        )
        let ep4Record = MediaRelinkJobRecord(
            id: UUID(),
            title: "Gundam 00 Ep 04",
            expectedPath: oldDir.appending(component: "Gundam_00_04.mkv").path,
            expectedDurationMs: 1_445_000,
            expectedFingerprint: ep4FP
        )
        let ep5Record = MediaRelinkJobRecord(
            id: UUID(),
            title: "Gundam 00 Ep 05",
            expectedPath: oldDir.appending(component: "Gundam_00_05.mkv").path
        )
        let ep6Record = MediaRelinkJobRecord(
            id: UUID(),
            title: "Gundam 00 Ep 06",
            expectedPath: oldDir.appending(component: "Gundam_00_06.mkv").path
        )

        let preview = MediaRelinkEngine.previewSeasonRelink(
            missingRecords: [missingEp2, ep3Record, ep4Record, ep5Record, ep6Record],
            in: newDir,
            includeSubfolders: true,
            candidateDurationsMs: [renamedEp3File.standardizedFileURL.path: 1_441_000]
        )

        #expect(preview.matched.count == 3)
        let m2 = try #require(preview.matched.first(where: { $0.id == missingEp2.id }))
        #expect(m2.matchKind == .exactFilename)
        #expect(m2.newURL.lastPathComponent == "Gundam_00_Ep02.mkv")

        let m3 = try #require(preview.matched.first(where: { $0.id == ep3Record.id }))
        #expect(m3.matchKind == .episodeStemAndDuration)
        #expect(m3.newURL.lastPathComponent == renamedEp3File.lastPathComponent)

        let m4 = try #require(preview.matched.first(where: { $0.id == ep4Record.id }))
        #expect(m4.matchKind == .fingerprintMatch)
        #expect(m4.newURL.lastPathComponent == "TotallyDifferentName.mkv")

        #expect(preview.ambiguous.count == 1)
        #expect(preview.ambiguous[0].id == ep5Record.id)
        #expect(preview.ambiguous[0].candidateURLs.count == 2)

        #expect(preview.unmatched.count == 1)
        #expect(preview.unmatched[0].id == ep6Record.id)

        // Single-episode relink warns when duration/fingerprint differs meaningfully.
        let verifyWarn = MediaRelinkEngine.verifySingleRelink(
            record: liveRecord,
            replacementURL: movedEp2,
            replacementDurationMs: 1_500_000
        )
        #expect(verifyWarn.hasMeaningfulDifference)
        #expect(verifyWarn.warnings.count >= 2)
    }

    // MARK: - 8. NativeBitmapSubtitleAdapter

    @Test("NativeBitmapSubtitleAdapter preserves isForced, exact 90 kHz startTime & clear-screen endTime, DVDCLUTProvenance, and allocationLimitExceeded")
    func nativeBitmapSubtitleAdapterMapping() throws {
        // 90 kHz exact start and clear-screen stop times: 1.500s -> 4.250s.
        let topForced = NativeBitmapSubtitleObject(
            isForced: true,
            placementRect: NativeBitmapPlacementRect(x: 480, y: 80, width: 960, height: 120),
            bytesPerRow: 960 * 4,
            rgba: Data(repeating: 0xFF, count: 16)
        )
        let cue = NativeBitmapSubtitleAdapter.mapCue(
            index: 1,
            startPTS: 135_000,
            startTimebaseNum: 1,
            startTimebaseDen: 90_000,
            endPTS: 382_500,
            endTimebaseNum: 1,
            endTimebaseDen: 90_000,
            canvasWidth: 1920,
            canvasHeight: 1080,
            objects: [topForced],
            dvdCLUTProvenance: NativeBitmapSubtitleAdapter.mapCLUTProvenance(DVDCLUTProvenance.ifoPalette),
            dvdPaletteRGBA: Array(repeating: 0xFFFFFFFF, count: 16)
        )

        #expect(cue.startPTS90k == 135_000)
        #expect(cue.endPTS90k == 382_500)
        #expect(cue.startMs == 1_500)
        #expect(cue.endMs == 4_250)
        #expect(cue.isForced)
        #expect(cue.isFullyForced)
        #expect(cue.canvasSize == NativeBitmapPixelSize(width: 1920, height: 1080))
        #expect(cue.inferredZone == .top)
        #expect(cue.dvdCLUTProvenance == .ifoPalette)

        // Verify all DVDCLUTProvenance cases map cleanly.
        #expect(NativeBitmapSubtitleAdapter.mapCLUTProvenance(.ifoPalette) == .ifoPalette)
        #expect(NativeBitmapSubtitleAdapter.mapCLUTProvenance(.containerMetadata) == .containerMetadata)
        #expect(NativeBitmapSubtitleAdapter.mapCLUTProvenance(.defaultFallback) == .defaultFallback)
        #expect(NativeBitmapSubtitleAdapter.mapCLUTProvenance(nil) == nil)

        // Verify BitmapSubtitleError.allocationLimitExceeded maps gracefully with fallback guidance.
        let allocErr = NativeBitmapSubtitleAdapter.mapError(BitmapSubtitleError.allocationLimitExceeded)
        #expect(allocErr == .allocationLimitExceeded)
        #expect(allocErr.localizedDescription.contains("3840×2160"))
        #expect(allocErr.localizedDescription.contains("fallback"))
        #expect(NativeBitmapSubtitleAdapter.mapError(BitmapSubtitleError.trackNotFound) == .trackNotFound)
        #expect(NativeBitmapSubtitleAdapter.mapError(BitmapSubtitleError.invalidBitmap) == .invalidBitmap)
        #expect(NativeBitmapSubtitleAdapter.mapError(BitmapSubtitleError.collectionLimitExceeded) == .collectionLimitExceeded)

        // Verify forcedOnly filtering drops non-forced objects and preserves forced cues.
        let normalCue = NativeBitmapSubtitleAdapter.mapCue(
            index: 2,
            startPTS: 450_000,
            startTimebaseNum: 1,
            startTimebaseDen: 90_000,
            endPTS: nil,
            endTimebaseNum: nil,
            endTimebaseDen: nil,
            canvasWidth: 1920,
            canvasHeight: 1080,
            objects: [
                NativeBitmapSubtitleObject(
                    isForced: false,
                    placementRect: NativeBitmapPlacementRect(x: 320, y: 900, width: 1280, height: 100),
                    bytesPerRow: 1280 * 4,
                    rgba: Data(repeating: 0xAA, count: 16)
                ),
            ]
        )
        #expect(normalCue.endMs == nil)
        #expect(normalCue.inferredZone == .bottom)
        let filtered = NativeBitmapSubtitleAdapter.filterForced([cue, normalCue], forcedOnly: true)
        #expect(filtered.count == 1)
        #expect(filtered[0].isForced)
    }

    @Test("NativeBitmapSubtitleAdapter streams a real standalone .sup PGS file through PsychoFrameTools.extractBitmapSubtitles")
    func nativeBitmapSubtitleLiveStandaloneSUP() async throws {
        let supURL = fm.temporaryDirectory.appending(component: "mls-test-\(UUID().uuidString).sup")
        defer { try? fm.removeItem(at: supURL) }
        try Self.makeMinimalForcedPGSSup(startPTS: 90_000, endPTS: 270_000).write(to: supURL)

        var extracted: [NativeBitmapSubtitleCue] = []
        for try await cue in NativeBitmapSubtitleAdapter.extract(source: .file(supURL)) {
            extracted.append(cue)
        }
        #expect(extracted.count == 1)
        let first = try #require(extracted.first)
        #expect(first.isForced)
        #expect(first.startPTS90k == 90_000)
        #expect(first.endPTS90k == 270_000)
        #expect(first.startMs == 1_000)
        #expect(first.endMs == 3_000)
        #expect(first.canvasSize == NativeBitmapPixelSize(width: 1920, height: 1080))
        #expect(first.dvdCLUTProvenance == nil)
        #expect(first.objects.count == 1)
        #expect(first.objects[0].placementRect.x == 100)
        #expect(first.objects[0].placementRect.y == 900)
    }

    /// Synthesizes a valid minimal 2-display-set Blu-ray PGS `.sup` binary:
    /// Display Set 1 (PTS = `startPTS`): 1 forced 4×2 white rectangle at (100, 900) on 1920×1080 canvas.
    /// Display Set 2 (PTS = `endPTS`): empty clear-screen PCS closing Display Set 1 at exact `endPTS`.
    private static func makeMinimalForcedPGSSup(startPTS: UInt32, endPTS: UInt32) -> Data {
        func segment(pts: UInt32, type: UInt8, payload: [UInt8]) -> Data {
            var out = Data()
            out.append(contentsOf: [0x50, 0x47]) // "PG"
            var ptsBE = pts.bigEndian
            withUnsafeBytes(of: &ptsBE) { out.append(contentsOf: $0) }
            out.append(contentsOf: [0, 0, 0, 0]) // DTS
            out.append(type)
            let len = UInt16(payload.count).bigEndian
            withUnsafeBytes(of: len) { out.append(contentsOf: $0) }
            out.append(contentsOf: payload)
            return out
        }

        var data = Data()
        // PCS (0x16): 1920x1080, frameRate 0x10, compNum 0, Epoch Start (0x80), paletteUpdate 0, paletteID 0, 1 object (forced=0x40 at 100,900)
        let pcs1: [UInt8] = [
            0x07, 0x80, 0x04, 0x38, // 1920 x 1080
            0x10,                   // 23.976 fps
            0x00, 0x00,             // composition number 0
            0x80,                   // Epoch Start
            0x00,                   // palette update false
            0x00,                   // palette ID 0
            0x01,                   // 1 composition object
            0x00, 0x00,             // object ID 0
            0x00,                   // window ID 0
            0x40,                   // forced flag ON
            0x00, 0x64,             // x = 100
            0x03, 0x84,             // y = 900
        ]
        // WDS (0x17): 1 window at (100, 900) size 4x2
        let wds1: [UInt8] = [
            0x01,
            0x00,
            0x00, 0x64, 0x03, 0x84, // x=100, y=900
            0x00, 0x04, 0x00, 0x02, // w=4, h=2
        ]
        // PDS (0x14): palette 0, version 0, entry 1 = opaque white (Y=235, Cr=128, Cb=128, A=255)
        let pds1: [UInt8] = [
            0x00, 0x00,
            0x01, 0xEB, 0x80, 0x80, 0xFF,
        ]
        // ODS (0x15): object 0, version 0, first+last (0xC0), dataLen = 4+10 = 14, width=4, height=2, 2 rows of 4 px color 1
        let rle: [UInt8] = [
            0x01, 0x01, 0x01, 0x01, 0x00, 0x00, // row 0 + EOL
            0x01, 0x01, 0x01, 0x01, 0x00, 0x00, // row 1 + EOL
        ]
        let odsDataLen = 4 + rle.count
        var ods1: [UInt8] = [
            0x00, 0x00, // object ID 0
            0x00,       // version 0
            0xC0,       // first & last in sequence
            UInt8((odsDataLen >> 16) & 0xFF),
            UInt8((odsDataLen >> 8) & 0xFF),
            UInt8(odsDataLen & 0xFF),
            0x00, 0x04, // width = 4
            0x00, 0x02, // height = 2
        ]
        ods1.append(contentsOf: rle)

        data.append(segment(pts: startPTS, type: 0x16, payload: pcs1))
        data.append(segment(pts: startPTS, type: 0x17, payload: wds1))
        data.append(segment(pts: startPTS, type: 0x14, payload: pds1))
        data.append(segment(pts: startPTS, type: 0x15, payload: ods1))
        data.append(segment(pts: startPTS, type: 0x80, payload: []))

        // Clear-screen display set at endPTS (0 composition objects).
        let pcsClear: [UInt8] = [
            0x07, 0x80, 0x04, 0x38,
            0x10,
            0x00, 0x01,
            0x00, // Normal
            0x00,
            0x00,
            0x00, // 0 objects -> clear screen
        ]
        data.append(segment(pts: endPTS, type: 0x16, payload: pcsClear))
        data.append(segment(pts: endPTS, type: 0x80, payload: []))
        return data
    }

    /// A 100 ms 16 kHz mono PCM Matroska file, generated without invoking a media tool.
    private func silentMatroska() -> Data {
        func element(_ id: [UInt8], _ body: Data) -> Data {
            // Two-byte EBML size for these small, fixed fixture elements.
            Data(id + [0x40 | UInt8(body.count >> 8), UInt8(truncatingIfNeeded: body.count)]) + body
        }
        func float(_ value: Float) -> Data { withUnsafeBytes(of: value.bitPattern.bigEndian) { Data($0) } }
        let header = element([0x1A, 0x45, 0xDF, 0xA3], element([0x42, 0x82], Data("matroska".utf8)))
        var info = element([0x2A, 0xD7, 0xB1], Data([0x0F, 0x42, 0x40]))
        info += element([0x44, 0x89], float(100))
        info += element([0x4D, 0x80], Data("MLS".utf8))
        info += element([0x57, 0x41], Data("MLS".utf8))
        var audio = element([0xB5], float(16_000))
        audio += element([0x9F], Data([1]))
        audio += element([0x62, 0x64], Data([16]))
        var track = element([0xD7], Data([1]))
        track += element([0x73, 0xC5], Data([1]))
        track += element([0x83], Data([2]))
        track += element([0x86], Data("A_PCM/INT/LIT".utf8))
        track += element([0xE1], audio)
        let block = element([0xA3], Data([0x81, 0, 0, 0x80]) + Data(count: 3200))
        var segment = element([0x15, 0x49, 0xA9, 0x66], info)
        segment += element([0x16, 0x54, 0xAE, 0x6B], element([0xAE], track))
        segment += element([0x1F, 0x43, 0xB6, 0x75], element([0xE7], Data([0])) + block)
        return header + element([0x18, 0x53, 0x80, 0x67], segment)
    }

    @Test("A2-35 only completed media with matching disc selection can acquire queue provenance")
    @MainActor func queueProvenance() async throws {
        let tree = try makeMockBDMVTree()
        defer { try? fm.removeItem(at: tree.container) }
        let schema = Schema([ExtractionJob.self, SubtitleCue.self, ShowPreset.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let model = AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: tree.container)
        let output = tree.container.appending(path: "Test.mkv")
        let target = BDMVRemuxEpisodeTarget(id: 1, playlistID: 1, fileName: "Test.mkv", angle: 1,
            chapterRange: 1...2, destinationURL: output, discLabel: "Test disc", bdmvRootURL: tree.discRoot)
        let playable = silentMatroska()
        try playable.write(to: output)
        let probe = try await PsychoFrameTools.probe(.file(output))
        #expect(probe.audioTracks.count == 1)
        let unrelated = await model.enqueueRemuxedBDMVTarget(target)
        #expect(unrelated == nil && model.fetchJobs().isEmpty)
        #expect(try Data(contentsOf: output) == playable)
        try target.completionRecord().save(for: output)
        try playable.prefix(8).write(to: output)
        let truncated = await model.enqueueRemuxedBDMVTarget(target)
        #expect(truncated == nil && model.fetchJobs().isEmpty)
        #expect(try Data(contentsOf: output) == playable.prefix(8))
        try fm.removeItem(at: BDMVCompletionRecord.url(for: output))
        try playable.write(to: output)
        try target.completionRecord().save(for: output)
        let queued = await model.enqueueRemuxedBDMVTarget(target)
        let id = try #require(queued)
        let provenance = try #require(model.fetchJob(uid: id)?.mediaSourceDescriptor?.provenance)
        #expect(provenance.originalBDMVRootPath == tree.discRoot.standardizedFileURL.path)
        #expect(provenance.originalPlaylistID == 1 && provenance.originalAngle == 1)
        #expect(provenance.originalChapterRange?.closedRange == 1...2)
        #expect(try Data(contentsOf: output) == playable)
    }

    @Test("A2-40 suspended BDMV inspection cannot publish over a new selection")
    @MainActor func staleInspection() async {
        let check = BDMVSafetyCheck()
        let url = fm.temporaryDirectory
        let a = BDMVSafetyCheck.Selection(targets: [], root: url, directory: url, bytes: 1)
        let b = BDMVSafetyCheck.Selection(targets: [], root: url, directory: url, bytes: 2)
        for cancel in [false, true] {
            let gate = TestSuspension()
            let first = Task {
                await check.refresh(a) { _ in
                    await gate.suspend()
                    return (.init(issues: [.nonLocalDestination]), 1)
                }
            }
            await gate.started()
            if cancel { first.cancel() }
            await check.refresh(b) { _ in (.init(), 2) }
            await gate.resume()
            await first.value
            #expect(check.selection == b && check.freeBytes == 2 && check.report.isSafeToWrite)
        }
    }

}

/// Deliberately ignores cancellation until released, like a noncooperative framework callback.
actor TestSuspension {
    private var continuation: CheckedContinuation<Void, Never>?
    private var waiter: CheckedContinuation<Void, Never>?

    func suspend() async {
        await withCheckedContinuation {
            continuation = $0
            waiter?.resume()
            waiter = nil
        }
    }

    func started() async {
        if continuation == nil { await withCheckedContinuation { waiter = $0 } }
    }

    func resume() {
        continuation?.resume()
        continuation = nil
    }
}
