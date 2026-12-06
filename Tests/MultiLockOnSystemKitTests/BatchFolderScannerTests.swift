import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("S-027 BatchFolderScanner (Natural Sort, VobSub Pairing, VIDEO_TS & Deduplication)")
struct BatchFolderScannerTests {
    @Test("Scans subfolders recursively with natural alphanumeric sort (Ep 2 before Ep 10) and deduplicates queued files")
    func naturalSortSubfoldersAndDedup() throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "mlos-batch-scan-\(UUID().uuidString)", directoryHint: .isDirectory)
        let extrasDir = root.appending(path: "Extras", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: extrasDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let ep10 = root.appending(path: "Show Ep 10.mkv")
        let ep2 = root.appending(path: "Show Ep 2.mkv")
        let ep1 = root.appending(path: "Show Ep 1.mkv")
        let ncop = extrasDir.appending(path: "Show NCOP.mkv")

        for f in [ep10, ep2, ep1, ncop] {
            try Data("video".utf8).write(to: f)
        }

        let scanAll = BatchFolderScanner.scan(
            folderURL: root,
            includeSubfolders: true,
            existingQueuedPaths: [ep1.path]
        )
        #expect(scanAll.items.count == 4)
        #expect(scanAll.items.map(\.displayName) == [
            "Show Ep 1.mkv",
            "Show Ep 2.mkv",
            "Show Ep 10.mkv",
            "Show NCOP.mkv",
        ])
        #expect(scanAll.items[0].isAlreadyQueued == true)
        #expect(scanAll.items[1].isAlreadyQueued == false)
        #expect(scanAll.items[3].isLikelyExtra == true)
        #expect(scanAll.alreadyQueuedCount == 1)

        // With includeSubfolders == false, Extras/ is skipped cleanly
        let topOnly = BatchFolderScanner.scan(folderURL: root, includeSubfolders: false)
        #expect(topOnly.items.count == 3)
    }

    @Test("Auto-pairs .idx/.sub with sibling .mkv into one VobSub job and discovers standalone VobSub, VOB+IFO, and VIDEO_TS")
    func vobSubAutoPairingAndDVDDetection() throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "mlos-batch-pair-\(UUID().uuidString)", directoryHint: .isDirectory)
        let dvdFolder = root.appending(path: "Disc1/VIDEO_TS", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dvdFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        // 1. Paired VobSub + sibling MKV -> MUST collapse into ONE VobSub job (not 2 separate jobs!)
        let ep1Mkv = root.appending(path: "Ep01.mkv")
        let ep1Idx = root.appending(path: "Ep01.idx")
        let ep1Sub = root.appending(path: "Ep01.sub")
        for f in [ep1Mkv, ep1Idx, ep1Sub] {
            try Data("data".utf8).write(to: f)
        }

        // 2. Standalone VobSub (no sibling video)
        let ep2Idx = root.appending(path: "Ep02.idx")
        let ep2Sub = root.appending(path: "Ep02.sub")
        for f in [ep2Idx, ep2Sub] {
            try Data("data".utf8).write(to: f)
        }

        // 3. Single demuxed VOB + matching IFO
        let ep3Vob = root.appending(path: "VTS_01_1.VOB")
        let ep3Ifo = root.appending(path: "VTS_01_0.IFO")
        let menuVob = root.appending(path: "VTS_01_0.VOB")
        for f in [ep3Vob, ep3Ifo, menuVob] {
            try Data("vob".utf8).write(to: f)
        }

        // 4. Full VIDEO_TS folder -> emits ONE .dvdVideoTS item without listing inner VOBs separately
        try Data("ifo".utf8).write(to: dvdFolder.appending(path: "VIDEO_TS.IFO"))
        try Data("ifo".utf8).write(to: dvdFolder.appending(path: "VTS_01_0.IFO"))
        try Data("vob".utf8).write(to: dvdFolder.appending(path: "VTS_01_1.VOB"))

        let result = BatchFolderScanner.scan(folderURL: root, includeSubfolders: true)
        #expect(result.videoCount == 0) // Ep01.mkv was consumed by Ep01.idx/.sub pair!
        #expect(result.vobSubPairCount == 2)
        #expect(result.vobIfoCount == 1)
        #expect(result.dvdVideoTSCount == 1)
        #expect(result.items.count == 4)

        let paired = try #require(result.items.first(where: { $0.primaryPath == ep1Idx.standardizedFileURL.path }))
        #expect(paired.sourceKind == .vobSubPair)
        #expect(paired.companionVideoPath == ep1Mkv.standardizedFileURL.path)
        #expect(paired.companionSubPath == ep1Sub.standardizedFileURL.path)
        #expect(paired.hasCompanionAudioOrVideo == true)

        let standalone = try #require(result.items.first(where: { $0.primaryPath == ep2Idx.standardizedFileURL.path }))
        #expect(standalone.sourceKind == .vobSubPair)
        #expect(standalone.companionVideoPath == nil)
        #expect(standalone.hasCompanionAudioOrVideo == false)

        let singleVob = try #require(result.items.first(where: { $0.sourceKind == .vobIfoSingle }))
        #expect(singleVob.primaryPath == ep3Vob.standardizedFileURL.path)
        #expect(singleVob.companionIFOPath == ep3Ifo.standardizedFileURL.path)

        let dvd = try #require(result.items.first(where: { $0.sourceKind == .dvdVideoTS }))
        #expect(dvd.primaryPath == dvdFolder.standardizedFileURL.path)
        #expect(dvd.displayName.contains("Disc1"))
    }
}
