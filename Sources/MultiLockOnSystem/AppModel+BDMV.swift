import Observation
import Foundation
import MultiLockOnSystemKit
import PsychoFrame
import SwiftData

/// Launch request opening `BDMVPlaylistPickerSheet` for a decrypted Blu-ray folder or `.mpls`.
struct BDMVPickerRequest: Identifiable, Equatable, Sendable {
    let id: UUID
    let sourceURL: URL
    let initialPlaylistID: Int?

    init(id: UUID = UUID(), sourceURL: URL, initialPlaylistID: Int? = nil) {
        self.id = id
        self.sourceURL = sourceURL
        self.initialPlaylistID = initialPlaylistID
    }
}

/// One queued playlist (or contiguous chapter range) targeted for lossless `.mkv` remuxing.
nonisolated struct BDMVRemuxEpisodeTarget: Identifiable, Equatable, Sendable {
    let id: Int
    let playlistID: Int
    let fileName: String
    let angle: Int
    let chapterRange: ClosedRange<Int>?
    let destinationURL: URL
    let discLabel: String
    let bdmvRootURL: URL

    func completionRecord() throws -> BDMVCompletionRecord {
        try BDMVCompletionRecord(output: destinationURL, source: bdmvRootURL, playlist: playlistID,
                                 angle: angle, chapters: chapterRange)
    }

    func verifiedSize() -> Int64? {
        guard let record = try? completionRecord(), record.matches(destinationURL) else { return nil }
        return record.size
    }

    var displayTitle: String {
        var parts = [fileName]
        if angle > 1 {
            parts.append("Angle \(angle)")
        }
        if let range = chapterRange {
            parts.append(MediaSourceDescriptor.ChapterRange(range).displayLabel)
        }
        return parts.joined(separator: " · ")
    }
}

/// Concise post-remux telemetry captured from `PsychoFrame.BDMVRemuxReport`.
struct BDMVRemuxEpisodeSummary: Identifiable, Equatable, Sendable {
    let id: Int
    let playlistID: Int
    let destinationURL: URL
    let actualOutputBytes: UInt64
    let appliedKeyframeLeadInSeconds: Double
    let includedStreamCount: Int
    let omittedStreamSummaries: [String]
    let sharedPIDAudioStatus: BDMVSharedPIDAudioStatus
    let dolbyVisionELStatus: BDMVDolbyVisionELStatus
    let chapterCount: Int
    let skippedExisting: Bool
    let queuedJobUID: UUID?

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: Int64(min(actualOutputBytes, UInt64(Int64.max))), countStyle: .file)
    }

    var conciseLine: String {
        var parts: [String] = [destinationURL.lastPathComponent, formattedSize]
        if skippedExisting {
            parts.append("reused existing remux")
        } else {
            if chapterCount > 0 {
                parts.append("\(chapterCount) \(chapterCount == 1 ? "ch" : "chs")")
            }
            if appliedKeyframeLeadInSeconds > 0.01 {
                parts.append(String(format: "+%.2fs keyframe lead-in", appliedKeyframeLeadInSeconds))
            }
            if !omittedStreamSummaries.isEmpty {
                parts.append("\(omittedStreamSummaries.count) omitted")
            }
            if let sharedNote = AppModel.sharedPIDWarningText(for: sharedPIDAudioStatus, compact: true) {
                parts.append(sharedNote)
            }
            if let doviNote = AppModel.dolbyVisionWarningText(for: dolbyVisionELStatus, compact: true) {
                parts.append(doviNote)
            }
        }
        return parts.joined(separator: " · ")
    }
}

/// Decrypted Blu-ray `BDMV/` playlist picker coordination, live preview lifecycle,
/// cancellable pre-flight inspection, lossless `.mkv` remux + auto-queue, and direct preview.
extension AppModel {
    func requestOpenBDMVPanel() {
        sidebar = .captureQueue
        openBDMVTriggerCount += 1
    }

    func openBDMVPlaylistPicker(url: URL, initialPlaylistID: Int? = nil) {
        let detected = BDMVLocationDetector.detect(url)
        let targetURL = detected?.discRootURL ?? url
        let resolvedPlaylistID = initialPlaylistID ?? detected?.selectedPlaylistID
        sidebar = .captureQueue
        bdmvRemuxErrorMessage = nil
        bdmvPickerRequest = BDMVPickerRequest(
            sourceURL: targetURL,
            initialPlaylistID: resolvedPlaylistID
        )
    }

    func dismissBDMVPlaylistPicker() {
        bdmvRemuxTask?.cancel()
        bdmvRemuxTask = nil
        bdmvPickerRequest = nil
        let player = bdmvPreviewPlayer
        Task { await player.teardown() }
    }

    func cancelBDMVBackgroundWork() {
        bdmvRemuxTask?.cancel()
        bdmvRemuxTask = nil
    }

    /// Ensures only one embedded player makes sound at a time.
    func pauseOtherPlaybackControllers(except active: PsychoFramePlayerController) {
        audioClipPlayer.stop()
        voiceClipAudition.stop()
        _ = subCompareSection.stop(audioPlaying: false, videoPlaying: false)
        for player in playbackControllers where player !== active && player.isPlaying {
            player.pause()
        }
    }

    /// Starts live preview of a decrypted Blu-ray playlist in `bdmvPreviewPlayer` (registered in `playbackControllers`).
    func previewBDMVPlaylist(
        folderURL: URL,
        playlistID: Int,
        angle: Int = 1,
        catalog: BDMVCatalog? = nil
    ) {
        pauseOtherPlaybackControllers(except: bdmvPreviewPlayer)
        bdmvPreviewPlayer.openBDMVPlaylist(
            folderURL: folderURL,
            playlistID: playlistID,
            angle: max(1, angle),
            catalog: catalog
        )
    }

    /// Opens a decrypted Blu-ray playlist directly inside `Sub Compare` with its persistent
    /// `MediaSourceDescriptor` (works even when destination disk space is insufficient for remux).
    func openBDMVPlaylistDirectlyInSubCompare(
        folderURL: URL,
        playlistID: Int,
        angle: Int = 1,
        chapterRange: ClosedRange<Int>? = nil,
        catalog: BDMVCatalog? = nil,
        discLabel: String
    ) {
        let label = MediaSourceDescriptor.formatPlaylistLabel(
            playlistID: playlistID,
            angle: angle,
            chapterRange: chapterRange
        )
        let descriptor = MediaSourceDescriptor.bdmvPlaylist(
            bdmvRootPath: folderURL.standardizedFileURL.path,
            playlistID: playlistID,
            angle: angle,
            chapterRange: chapterRange,
            provenance: .init(
                discLabel: discLabel,
                playlistLabel: label,
                originalBDMVRootPath: folderURL.standardizedFileURL.path,
                originalPlaylistID: playlistID,
                originalAngle: angle,
                originalChapterRange: chapterRange.map(MediaSourceDescriptor.ChapterRange.init)
            )
        )
        dismissBDMVPlaylistPicker()
        sidebar = .subCompare
        attachBDMVPlaylistToSubCompare(descriptor: descriptor, catalog: catalog)
    }

    /// Runs `PsychoFrameTools.exportBDMVPlaylistLosslessWithReport` off `@MainActor`, enforcing
    /// `BDMVOutputSafetyGuard` and automatically deleting any partial file on cancellation.
    @concurrent
    nonisolated static func runBDMVLosslessRemux(
        target: BDMVRemuxEpisodeTarget,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> BDMVRemuxReport {
        try Task.checkCancellation()
        let safety = BDMVOutputSafetyGuard.validate(
            destinationURL: target.destinationURL,
            sourceBDMVRootURL: target.bdmvRootURL
        )
        if let blocking = safety.blockingIssues.first {
            throw NSError(
                domain: "MultiLockOnSystem.BDMVRemux",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: blocking.userMessage]
            )
        }
        let report = try await PsychoFrameTools.exportBDMVPlaylistLosslessWithReport(
            from: target.bdmvRootURL,
            playlistID: target.playlistID,
            angle: target.angle,
            chapterRange: target.chapterRange,
            to: target.destinationURL,
            progress: onProgress
        )
        let record = try target.completionRecord()
        guard UInt64(record.size) == report.actualOutputBytes else { throw CocoaError(.fileWriteUnknown) }
        try record.save(for: target.destinationURL)
        return report
    }

    /// Probes and enqueues one lossless `.mkv` produced from a Blu-ray playlist into `Capture & Queue`,
    /// attaching full `MediaSourceDescriptor` provenance and a media fingerprint for Media Relinking.
    @discardableResult
    func enqueueRemuxedBDMVTarget(
        _ target: BDMVRemuxEpisodeTarget,
        preset: ShowPreset? = nil,
        undoManager: UndoManager? = nil
    ) async -> UUID? {
        let verified = await BackgroundIO.run { target.verifiedSize() != nil }
        guard verified, !Task.isCancelled else { return nil }
        let stdPath = target.destinationURL.standardizedFileURL.path
        let existingJobs = fetchJobs()
        if let existing = existingJobs.first(where: {
            URL(fileURLWithPath: $0.sourcePath).standardizedFileURL.path == stdPath
        }) {
            selectedJobUID = existing.uid
            return existing.uid
        }

        let item = DiscoveredBatchItem(
            displayName: target.destinationURL.lastPathComponent,
            sourceKind: .burnedInVideo,
            primaryPath: stdPath
        )
        let addedUIDs = await enqueueBatchItems([item], preset: preset, undoManager: undoManager)
        guard let jobUID = addedUIDs.first, let job = fetchJob(uid: jobUID) else { return nil }

        let durationMs = Int((job.durationSeconds * 1000.0).rounded())
        let fingerprint = await BackgroundIO.run {
            try? ZGMFXMediaFingerprint.make(fileURL: target.destinationURL, durationMs: durationMs)
        }
        let stillVerified = await BackgroundIO.run { target.verifiedSize() != nil }
        guard stillVerified, !Task.isCancelled else { return nil }
        guard let refreshedJob = fetchJob(uid: jobUID) else { return nil }
        let playlistLabel = MediaSourceDescriptor.formatPlaylistLabel(
            playlistID: target.playlistID,
            angle: target.angle,
            chapterRange: target.chapterRange
        )
        refreshedJob.mediaSourceDescriptor = .file(
            path: stdPath,
            provenance: .init(
                discLabel: target.discLabel,
                playlistLabel: playlistLabel,
                fingerprintSummary: fingerprint.map(MediaSourceDescriptor.formatFingerprintSummary),
                mediaFingerprint: fingerprint,
                originalBDMVRootPath: target.bdmvRootURL.standardizedFileURL.path,
                originalPlaylistID: target.playlistID,
                originalAngle: target.angle,
                originalChapterRange: target.chapterRange.map(MediaSourceDescriptor.ChapterRange.init)
            )
        )
        try? container.mainContext.save()
        mediaStatusByJobUID[jobUID] = .available
        return jobUID
    }

    // MARK: - BDMV Catalog & Telemetry Formatting Helpers

    nonisolated static func makePlaylistSummaries(from catalog: BDMVCatalog) -> [BDMVPlaylistSummary] {
        catalog.playlists.map { pl in
            let video = pl.videoTracks.first.map { track in
                var parts: [String] = [track.codec.uppercased()]
                if let format = track.format, !format.isEmpty { parts.append(format) }
                if let fps = track.frameRate, !fps.isEmpty { parts.append("\(fps) fps") }
                return parts.joined(separator: " ")
            } ?? ""
            let audio = pl.audioTracks.map {
                BDMVTrackSummary(codec: $0.codec, languageCode: $0.languageCode, format: $0.format)
            }
            let subs = pl.subtitleTracks.map {
                BDMVTrackSummary(codec: $0.codec, languageCode: $0.languageCode, format: $0.format)
            }
            return BDMVPlaylistSummary(
                playlistID: pl.playlistID,
                fileName: pl.fileName,
                durationSeconds: max(0, PsychoFrameWaveformSlicer.seconds(from: pl.duration)),
                chapterCount: pl.chapters.count,
                angleCount: max(1, pl.angleCount),
                playItemCount: pl.playItems.count,
                videoSummary: video,
                audioTracks: audio,
                subtitleTracks: subs
            )
        }
    }

    nonisolated static func omittedStreamDescription(_ omitted: BDMVOmittedStream) -> String {
        let reasonText: String = switch omitted.reason {
        case .missingFromTransport: "missing from transport stream"
        case .unmappedStream: "not mapped across clips"
        case .secondaryVideo: "secondary video omitted"
        case .unsupportedCodec: "unsupported codec"
        case .unsupportedMediaType: "non-A/V data stream"
        }
        return "PID 0x\(String(omitted.stream.pid, radix: 16, uppercase: true)) (\(omitted.stream.codec)): \(reasonText)"
    }

    nonisolated static func sharedPIDWarningText(
        for status: BDMVSharedPIDAudioStatus,
        compact: Bool = false
    ) -> String? {
        switch status {
        case .notDetected:
            return nil
        case .bothIncluded:
            return compact
                ? "TrueHD + AC-3 included"
                : "TrueHD and its companion AC-3 core on the shared PID are both routed into separate Matroska tracks."
        case .coreNotExposed:
            return compact
                ? "TrueHD (AC-3 core not separately exposed)"
                : "TrueHD audio shares a transport PID with an AC-3 core that the demuxer does not expose separately; only the primary TrueHD track is copied."
        case .partiallyOmitted:
            return compact
                ? "TrueHD/AC-3 shared PID partially omitted"
                : "A shared-PID TrueHD / AC-3 pair could not be routed in full; verify audio tracks after remuxing."
        }
    }

    nonisolated static func dolbyVisionWarningText(
        for status: BDMVDolbyVisionELStatus,
        compact: Bool = false
    ) -> String? {
        switch status {
        case .notDetected:
            return nil
        case .preservedInPrimary:
            return compact
                ? "DoVi EL preserved"
                : "In-band Dolby Vision enhancement layer is preserved inside the primary video stream."
        case .separateLayerOmitted:
            return compact
                ? "Separate DoVi EL omitted"
                : "This disc carries a separate Dolby Vision enhancement-layer video PID; lossless single-video remux copies the base video stream and omits the separate EL track."
        }
    }
}

@Observable
final class BDMVSafetyCheck {
    nonisolated struct Selection: Equatable, Sendable {
        let targets: [BDMVRemuxEpisodeTarget]
        let root: URL
        let directory: URL
        let bytes: UInt64?

        @concurrent
        func inspect() async -> (BDMVOutputSafetyReport, UInt64?) {
            let free = BDMVOutputSafetyGuard.volumeAvailableBytes(for: directory)
            var records: [URL: BDMVCompletionRecord] = [:]
            for target in targets where !Task.isCancelled {
                records[target.destinationURL] = try? target.completionRecord()
            }
            return (BDMVOutputSafetyGuard.validateBatch(
                destinationURLs: targets.map(\.destinationURL), sourceBDMVRootURL: root, completed: records,
                totalRequiredBytes: bytes, availableFreeBytes: free
            ), free)
        }
    }

    private var generation = UUID()
    private(set) var selection: Selection?
    private(set) var report = BDMVOutputSafetyReport()
    private(set) var freeBytes: UInt64?

    func refresh(_ key: Selection, inspect: @Sendable (Selection) async -> (BDMVOutputSafetyReport, UInt64?) = {
        await $0.inspect()
    }) async {
        let id = UUID()
        generation = id
        selection = nil
        let result = await inspect(key)
        guard generation == id, !Task.isCancelled else { return }
        (report, freeBytes) = result
        selection = key
    }
}
