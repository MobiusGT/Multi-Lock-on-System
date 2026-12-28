import Foundation
import MultiLockOnSystemKit
import PsychoFrame
import SwiftData

/// One chosen DVD title + subtitle stream + audio track pairing returned by `DVDTitlePickerSheet`.
struct DVDTitleSelectionChoice: Equatable, Sendable {
    let title: WorkerDVDTitleInfo
    let subtitleStream: WorkerDVDSubtitleStream
    let audioTrackIndex: Int
    let audioTrackLabel: String
}

/// S-028 DVD VOB+IFO, `VIDEO_TS`, and VobSub (`.idx`/`.sub`) companion media pairing,
/// off-main DVD title/stream inspection, and bitmap pipeline routing helpers.
extension AppModel {
    /// Evaluates which pipeline stages apply to `job` under `BitmapRoutingPolicy`.
    func bitmapPipelinePlan(for job: ExtractionJob) -> BitmapPipelinePlan {
        BitmapRoutingPolicy.plan(
            sourceKind: job.inputSourceKind,
            hasCompanionAudioMedia: !job.companionVideoPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            enableStage2VLM: job.enableStage2VLM,
            enableAudioCrossCheck: job.enableAudioCrossCheck,
            enableTranslationQA: job.enableTranslationQA,
            engines: engines.configuration
        )
    }

    nonisolated static func resolveTitleVOBPath(inVideoTS folder: URL, titleNumber: Int) -> String? {
        let children = (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
        let titleVOBs = children
            .filter {
                let upper = $0.lastPathComponent.uppercased()
                return upper.hasPrefix("VTS_") && upper.hasSuffix(".VOB") && !upper.hasSuffix("_0.VOB")
            }
            .sorted { BatchFolderScanner.naturalCompare($0.lastPathComponent, $1.lastPathComponent) }

        let padded = String(format: "VTS_%02d_", max(1, titleNumber))
        if let exact = titleVOBs.first(where: { $0.lastPathComponent.uppercased().hasPrefix(padded) }) {
            return exact.path
        }
        return titleVOBs.first?.path
    }

    /// Attaches a companion video or audio file to a VobSub (`.idx`/`.sub`) job, probes its audio
    /// streams via `ffprobe` off-main, auto-matches the Show Preset source language, and enables
    /// Stage 1.5 + 2.5 Audio STT cross-checking.
    func attachCompanionMedia(
        url: URL,
        to jobUID: UUID,
        undoManager: UndoManager? = nil
    ) async {
        guard !Task.isCancelled, let original = fetchJob(uid: jobUID)?.companionVideoPath else { return }
        var info: ProbedMediaInfo?
        var failure: String?
        if let ffprobePath = dependencies.probes[.ffprobe]?.executablePath {
            do {
                info = try await MediaProbeService.probe(videoURL: url, ffprobePath: ffprobePath)
            } catch {
                failure = "Attached \(url.lastPathComponent), but ffprobe could not inspect audio tracks: \(error.localizedDescription)"
            }
        }
        guard !Task.isCancelled, let job = fetchJob(uid: jobUID), job.companionVideoPath == original else { return }
        let prevPath = job.companionVideoPath
        let prevLabel = job.selectedAudioTrackLabel
        let prevTracksJSON = job.probedAudioTracksJSON
        let prevEnableAudio = job.enableAudioCrossCheck

        job.companionVideoPath = url.path
        job.enableAudioCrossCheck = true
        job.isAudioTrackManuallyPinned = false
        probeErrorMessage = failure
        job.selectedAudioTrackLabel = url.lastPathComponent
        if let info {
            job.probedAudioTracks = info.audioTracks
            let recommended = FFprobeParser.recommendedAudioTrackIndex(
                in: info.audioTracks, preferredLanguage: resolvedPreset(for: job)?.sourceLanguage
            )
            job.selectedAudioTrackIndex = recommended
            if let track = info.audioTracks.first(where: { $0.audioIndex == recommended }) {
                job.selectedAudioTrackLabel = track.displayLabel
            }
            if job.durationSeconds <= 0, info.durationSeconds > 0 { job.durationSeconds = info.durationSeconds }
        }

        // Invalidate stale audio-derived stages when switching companion media.
        enqueueCacheWrite { cache in _ = try? cache.invalidateFrom(.stage15AudioSTT, jobUID: jobUID) }
        try? container.mainContext.save()
        cacheRevision &+= 1
        syncMenuState()

        undoManager?.registerUndo(withTarget: self) { model in
            guard let target = model.fetchJob(uid: jobUID) else { return }
            target.companionVideoPath = prevPath
            target.selectedAudioTrackLabel = prevLabel
            target.probedAudioTracksJSON = prevTracksJSON
            target.enableAudioCrossCheck = prevEnableAudio
            try? model.container.mainContext.save()
            model.cacheRevision &+= 1
        }
        undoManager?.setActionName("Attach Companion Media")
    }

    /// Detaches any companion video/audio file from a VobSub job, returning it cleanly to
    /// Standalone Bitmap Mode (Stage 1.5 / 2.5 / 3.5 auto-skipped with zero errors).
    func detachCompanionMedia(from jobUID: UUID, undoManager: UndoManager? = nil) {
        guard let job = fetchJob(uid: jobUID) else { return }
        let prevPath = job.companionVideoPath
        let prevLabel = job.selectedAudioTrackLabel
        let prevTracksJSON = job.probedAudioTracksJSON
        let prevEnableAudio = job.enableAudioCrossCheck

        job.companionVideoPath = ""
        job.probedAudioTracks = []
        job.selectedAudioTrackIndex = 0
        job.selectedAudioTrackLabel = job.inputSourceKind == .pgsSup
            ? "Standalone Blu-ray PGS (No Companion Audio)"
            : "Standalone VobSub (No Companion Audio)"
        job.isAudioTrackManuallyPinned = false
        job.enableAudioCrossCheck = false
        try? container.mainContext.save()
        cacheRevision &+= 1
        syncMenuState()

        undoManager?.registerUndo(withTarget: self) { model in
            guard let target = model.fetchJob(uid: jobUID) else { return }
            target.companionVideoPath = prevPath
            target.selectedAudioTrackLabel = prevLabel
            target.probedAudioTracksJSON = prevTracksJSON
            target.enableAudioCrossCheck = prevEnableAudio
            try? model.container.mainContext.save()
            model.cacheRevision &+= 1
        }
        undoManager?.setActionName("Detach Companion Media")
    }

    /// Inspects a `.vob`+`.ifo`, `VIDEO_TS` folder, or VobSub `.idx`/`.sub` off the main actor
    /// using the pure-Python `dvd_bitmap` decoder to enumerate Titles/PGCs, subtitle streams,
    /// resolution, and audio streams.
    func inspectDVDSource(
        for jobUID: UUID,
        launchOverride: WorkerLaunchConfiguration? = nil
    ) async throws -> WorkerDVDInspectResult {
        if let mock = dvdPickerMockResult {
            return mock
        }
        guard let job = fetchJob(uid: jobUID) else {
            throw Stage1BitmapRunnerError.missingDecodeResult
        }

        if launchOverride == nil {
            workerSync.syncSourcesOnLaunch()
        }
        let uvPath = dependencies.probes[.uv]?.executablePath
        guard let launch = launchOverride ?? workerSync.makeLaunchConfiguration(uvPath: uvPath) else {
            throw Stage1BitmapRunnerError.workerEnvironmentUnavailable
        }

        let payload = WorkerInspectDVDPayload(
            sourceKind: job.inputSourceKind.rawValue,
            sourcePath: job.sourcePath,
            companionIFOPath: job.companionIFOPath.isEmpty ? nil : job.companionIFOPath
        )

        let processBox = WorkerProcessBox()
        let execution = try await WorkerProcessClient.execute(
            request: .inspectDVD(payload), launch: launch, processBox: processBox
        ) { _ in }
        try Task.checkCancellation()
        guard let result = execution.terminalEvent.dvdInspectResult else {
            throw Stage1BitmapRunnerError.missingDecodeResult
        }
        return result
    }

    /// Applies one or more selected DVD titles/streams from `DVDTitlePickerSheet`.
    /// The first selection updates `jobUID`; any additional selected titles (e.g., episodes on a
    /// multi-episode `VIDEO_TS` disc) are enqueued immediately after it as separate jobs.
    @discardableResult
    func applyDVDTitleSelection(
        for jobUID: UUID,
        selections: [DVDTitleSelectionChoice],
        inspectResult: WorkerDVDInspectResult?,
        undoManager: UndoManager? = nil
    ) -> [UUID] {
        guard !selections.isEmpty,
              let primaryJob = fetchJob(uid: jobUID)
        else { return [] }

        let first = selections[0]
        let streamChanged = primaryJob.dvdTitleNumber != first.title.titleNumber
            || primaryJob.dvdSubtitleStreamID != first.subtitleStream.streamID

        applySelectionChoice(first, to: primaryJob, inspectResult: inspectResult, appendTitleSuffix: selections.count > 1)
        if streamChanged {
            enqueueCacheWrite { cache in _ = try? cache.invalidateFrom(.stage1CueDetection, jobUID: jobUID) }
        }

        var createdUIDs: [UUID] = []
        if selections.count > 1 {
            // Shift subsequent queueOrder values so additional disc titles land directly after primaryJob.
            let insertBaseOrder = primaryJob.queueOrder
            let extraCount = selections.count - 1
            for existing in fetchJobs() where existing.uid != primaryJob.uid && existing.queueOrder > insertBaseOrder {
                existing.queueOrder += extraCount
            }

            for (offset, choice) in selections.dropFirst().enumerated() {
                let sibling = ExtractionJob(
                    title: "\(baseTitleWithoutSuffix(primaryJob.title)) — Title \(choice.title.titleNumber)",
                    sourcePath: primaryJob.sourcePath,
                    status: .queued,
                    presetUID: primaryJob.presetUID,
                    presetName: primaryJob.presetName
                )
                sibling.queueOrder = insertBaseOrder + offset + 1
                sibling.inputSourceKind = primaryJob.inputSourceKind
                sibling.companionVideoPath = primaryJob.companionVideoPath
                sibling.companionIFOPath = primaryJob.companionIFOPath
                sibling.companionSubPath = primaryJob.companionSubPath
                sibling.autoExportOnCompletion = primaryJob.autoExportOnCompletion
                sibling.enableStage2VLM = primaryJob.enableStage2VLM
                sibling.enableAudioCrossCheck = primaryJob.enableAudioCrossCheck
                sibling.enableTranslationQA = primaryJob.enableTranslationQA
                applySelectionChoice(choice, to: sibling, inspectResult: inspectResult, appendTitleSuffix: false)
                container.mainContext.insert(sibling)
                createdUIDs.append(sibling.uid)
            }
        }

        try? container.mainContext.save()
        cacheRevision &+= 1
        syncMenuState()

        if !createdUIDs.isEmpty {
            undoManager?.registerUndo(withTarget: self) { model in
                for uid in createdUIDs {
                    model.deleteJob(uid: uid)
                }
            }
            undoManager?.setActionName("Select DVD Titles")
        }
        return createdUIDs
    }

    private func applySelectionChoice(
        _ choice: DVDTitleSelectionChoice,
        to job: ExtractionJob,
        inspectResult: WorkerDVDInspectResult?,
        appendTitleSuffix: Bool
    ) {
        job.dvdTitleNumber = choice.title.titleNumber
        job.dvdSubtitleStreamID = choice.subtitleStream.streamID
        job.dvdSubtitleTrackLabel = choice.subtitleStream.label
        let streamLang = choice.subtitleStream.language.trimmingCharacters(in: .whitespacesAndNewlines)
        job.selectedSubtitleLanguage = streamLang.isEmpty ? nil : streamLang
        job.selectedAudioTrackIndex = choice.audioTrackIndex
        if !choice.audioTrackLabel.isEmpty {
            job.selectedAudioTrackLabel = choice.audioTrackLabel
        }
        if choice.title.durationSeconds > 0 {
            job.durationSeconds = choice.title.durationSeconds
        }
        if let inspectResult {
            if inspectResult.frameWidth > 0 && inspectResult.frameHeight > 0 {
                job.videoWidth = inspectResult.frameWidth
                job.videoHeight = inspectResult.frameHeight
                job.videoResolution = "\(inspectResult.frameWidth)×\(inspectResult.frameHeight)"
            }
            if job.inputSourceKind != .vobSubPair, !choice.title.audioStreams.isEmpty {
                job.probedAudioTracks = choice.title.audioStreams.map { stream in
                    AudioTrackInfo(
                        streamIndex: stream.audioIndex + 1,
                        audioIndex: stream.audioIndex,
                        codecName: stream.codec ?? "ac3",
                        languageCode: stream.language,
                        title: stream.label,
                        channels: stream.channels ?? 2,
                        isDefault: stream.audioIndex == 0
                    )
                }
            }
        }
        if appendTitleSuffix {
            let cleanBase = baseTitleWithoutSuffix(job.title)
            job.title = "\(cleanBase) — Title \(choice.title.titleNumber)"
        }
    }

    private func baseTitleWithoutSuffix(_ title: String) -> String {
        if let range = title.range(of: " — Title ") {
            return String(title[..<range.lowerBound])
        }
        return title
    }

    // MARK: - M7 Part A.2 Bitmap Subs Tab Helpers

    /// Converts an MKV/M2TS video job carrying embedded bitmap tracks (PGS/VobSub) into an
    /// `.mkvEmbeddedBitmap` job and navigates directly to the dedicated `Bitmap Subs` (`⌘2`) tab.
    func openJobInBitmapSubs(_ jobUID: UUID, undoManager: UndoManager? = nil) {
        guard let job = fetchJob(uid: jobUID) else { return }
        if !job.inputSourceKind.isBitmapSubtitle, !job.bitmapSubtitleTracks.isEmpty {
            let prevKind = job.inputSourceKind
            let bestIdx = FFprobeParser.recommendedSubtitleTrackIndex(in: job.bitmapSubtitleTracks, preferredLanguage: "eng")
            let chosen = job.bitmapSubtitleTracks.first(where: { $0.subtitleIndex == bestIdx }) ?? job.bitmapSubtitleTracks[0]
            job.inputSourceKind = .mkvEmbeddedBitmap
            job.selectedSubtitleTrackIndex = chosen.subtitleIndex
            job.selectedSubtitleCodec = chosen.codecName
            job.selectedSubtitleLanguage = chosen.languageCode
            job.dvdSubtitleTrackLabel = chosen.displayLabel
            enqueueCacheWrite { cache in _ = try? cache.invalidateFrom(.stage1CueDetection, jobUID: jobUID) }
            try? container.mainContext.save()
            cacheRevision &+= 1

            undoManager?.registerUndo(withTarget: self) { model in
                guard let target = model.fetchJob(uid: jobUID) else { return }
                target.inputSourceKind = prevKind
                try? model.container.mainContext.save()
                model.cacheRevision &+= 1
            }
            undoManager?.setActionName("Switch to Bitmap Subs")
        }
        selectedJobUID = jobUID
        sidebar = .bitmapSubs
    }

    /// Selects an embedded bitmap subtitle stream (`0:s:<idx>`) on an MKV/M2TS bitmap job.
    func selectEmbeddedSubtitleTrack(
        _ subtitleIndex: Int,
        for jobUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        guard let job = fetchJob(uid: jobUID) else { return }
        let prevIndex = job.selectedSubtitleTrackIndex
        let prevCodec = job.selectedSubtitleCodec
        let prevLanguage = job.selectedSubtitleLanguage
        let prevLabel = job.dvdSubtitleTrackLabel
        guard prevIndex != subtitleIndex else { return }

        job.selectedSubtitleTrackIndex = subtitleIndex
        if let track = job.bitmapSubtitleTracks.first(where: { $0.subtitleIndex == subtitleIndex }) {
            job.selectedSubtitleCodec = track.codecName
            job.selectedSubtitleLanguage = track.languageCode
            job.dvdSubtitleTrackLabel = track.displayLabel
        }
        enqueueCacheWrite { cache in _ = try? cache.invalidateFrom(.stage1CueDetection, jobUID: jobUID) }
        try? container.mainContext.save()
        cacheRevision &+= 1

        undoManager?.registerUndo(withTarget: self) { model in
            guard let target = model.fetchJob(uid: jobUID) else { return }
            target.selectedSubtitleTrackIndex = prevIndex
            target.selectedSubtitleCodec = prevCodec
            target.selectedSubtitleLanguage = prevLanguage
            target.dvdSubtitleTrackLabel = prevLabel
            try? model.container.mainContext.save()
            model.cacheRevision &+= 1
        }
        undoManager?.setActionName("Select Embedded Subtitle Track")
    }

    /// Imports `.sup`, `.idx`/`.sub`, `.vob`/`.ifo`, `VIDEO_TS`, or `.mkv`/`.m2ts` containers directly from
    /// the `Bitmap Subs` tab. Containers carrying embedded PGS/VobSub tracks automatically become
    /// `.mkvEmbeddedBitmap` jobs ready for instant direct decode.
    @discardableResult
    func importBitmapSources(urls: [URL], undoManager: UndoManager? = nil) async -> [UUID] {
        let items = await Self.scanImportURLs(urls, queued: existingQueuedPaths())
        guard !Task.isCancelled else { return [] }
        let candidates = items.filter { !$0.isAlreadyQueued }
        let addedUIDs = await enqueueBatchItems(candidates, undoManager: undoManager)
        var bitmapCount = 0
        for uid in addedUIDs {
            guard let job = fetchJob(uid: uid) else { continue }
            if job.inputSourceKind == .burnedInVideo && !job.bitmapSubtitleTracks.isEmpty {
                let bestIdx = FFprobeParser.recommendedSubtitleTrackIndex(in: job.bitmapSubtitleTracks, preferredLanguage: "eng")
                let chosen = job.bitmapSubtitleTracks.first(where: { $0.subtitleIndex == bestIdx }) ?? job.bitmapSubtitleTracks[0]
                job.inputSourceKind = .mkvEmbeddedBitmap
                job.selectedSubtitleTrackIndex = chosen.subtitleIndex
                job.selectedSubtitleCodec = chosen.codecName
                job.selectedSubtitleLanguage = chosen.languageCode
                job.dvdSubtitleTrackLabel = chosen.displayLabel
                bitmapCount += 1
            } else if job.inputSourceKind.isBitmapSubtitle {
                bitmapCount += 1
            }
        }
        if bitmapCount > 0 {
            try? container.mainContext.save()
            cacheRevision &+= 1
        }
        if let firstBitmapUID = addedUIDs.first(where: { uid in
            fetchJob(uid: uid)?.inputSourceKind.isBitmapSubtitle == true
        }) {
            selectedJobUID = firstBitmapUID
        }
        return addedUIDs
    }

    // MARK: - M7 Part B.3 Embedded Softsub Extraction

    /// Extracts an embedded text softsub (`ass`, `ssa`, `subrip`, `webvtt`, `mov_text`) off-main via `ffmpeg`.
    @discardableResult
    func extractEmbeddedSoftsub(
        track: SubtitleTrackInfo,
        from jobUID: UUID,
        to destinationURL: URL
    ) async throws -> URL {
        guard let job = fetchJob(uid: jobUID) else {
            throw SoftsubExtractError.extractionFailed("Selected job no longer exists.")
        }
        guard let ffmpegPath = dependencies.probes[.ffmpeg]?.executablePath, !ffmpegPath.isEmpty else {
            throw SoftsubExtractError.ffmpegMissing
        }
        let sourcePath = job.sourcePath
        let extractedURL = try await Self.extractSoftsub(
            ffmpeg: ffmpegPath, source: sourcePath, track: track, destination: destinationURL
        )
        try Task.checkCancellation()
        lastExtractedSoftsubURL = extractedURL
        softsubStatusMessage = "Extracted \(extractedURL.lastPathComponent) cleanly."
        return extractedURL
    }

    @concurrent
    private nonisolated static func extractSoftsub(
        ffmpeg: String, source: String, track: SubtitleTrackInfo, destination: URL
    ) async throws -> URL {
        try Task.checkCancellation()
        let folder = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let input = URL(fileURLWithPath: source).resolvingSymlinksInPath().standardizedFileURL
        guard input != destination.resolvingSymlinksInPath().standardizedFileURL else {
            throw SoftsubExtractError.extractionFailed("Choose a file other than the source video.")
        }
        let temporary = folder.appendingPathComponent(".\(UUID().uuidString).\(destination.pathExtension)")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let args = SoftsubExtractor.ffmpegArguments(inputPath: source, track: track, outputPath: temporary.path)
        let result = try await LocalProcessBox().run(executable: ffmpeg, arguments: args, timeout: 600, stdoutLimit: 0)
        try Task.checkCancellation()
        guard result.status == 0 else { throw SoftsubExtractError.extractionFailed(result.detail) }
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: destination)
        }
        return destination
    }

    // MARK: - 12-11 Native PGS / Standalone `.sup` Bitmap Probing

    /// Probes a standalone `.sup` or embedded PGS/VobSub job via `PsychoFrame v0.4.0`'s native
    /// `extractBitmapSubtitles(_:)` adapter off `@MainActor` without modifying the Python worker fallback.
    func probeNativeBitmapTrack(for jobUID: UUID) {
        guard let job = fetchJob(uid: jobUID) else { return }
        let kind = job.inputSourceKind
        guard kind == .pgsSup || kind == .mkvEmbeddedBitmap else { return }
        let path = job.sourcePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { return }
        let fileURL = URL(fileURLWithPath: path)
        let streamIndex: Int? = kind == .mkvEmbeddedBitmap
            ? job.bitmapSubtitleTracks.first(where: { $0.subtitleIndex == job.selectedSubtitleTrackIndex })?.streamIndex
            : nil

        nativeBitmapProbeTask?.cancel()
        isProbingNativeBitmap = true
        nativeBitmapProbeTask = Task { [weak self] in
            defer {
                if !Task.isCancelled {
                    self?.isProbingNativeBitmap = false
                    self?.nativeBitmapProbeTask = nil
                }
            }
            do {
                let probe = try await NativeBitmapSubtitleAdapter.probeSource(
                    .file(fileURL),
                    streamIndex: streamIndex
                )
                guard let self, !Task.isCancelled else { return }
                self.nativeBitmapProbeByJobUID[jobUID] = probe
                if kind == .pgsSup, let canvas = probe.canvasSize, canvas.width > 0, canvas.height > 0,
                   let target = self.fetchJob(uid: jobUID)
                {
                    target.videoWidth = canvas.width
                    target.videoHeight = canvas.height
                    target.videoResolution = canvas.formattedResolution
                    try? self.container.mainContext.save()
                }
            } catch is CancellationError {
                return
            } catch {
                guard let self, !Task.isCancelled else { return }
                let mapped = NativeBitmapSubtitleAdapter.mapError(error)
                self.nativeBitmapProbeByJobUID[jobUID] = NativeBitmapSubtitleTrackProbe(
                    sourceLabel: fileURL.lastPathComponent,
                    codecName: kind == .pgsSup ? "hdmv_pgs_subtitle" : job.selectedSubtitleCodec,
                    canvasSize: nil,
                    cueCount: 0,
                    forcedCueCount: 0,
                    dvdCLUTProvenance: nil,
                    warningMessage: mapped.localizedDescription
                )
            }
        }
    }
}

// MARK: - 12-11 Direct PsychoFrame Native Bitmap Subtitle Bridge

extension NativeBitmapSubtitleAdapter {
    nonisolated static func mapCLUTProvenance(_ provenance: DVDCLUTProvenance?) -> NativeDVDCLUTProvenance? {
        guard let provenance else { return nil }
        switch provenance {
        case .ifoPalette: return .ifoPalette
        case .containerMetadata: return .containerMetadata
        case .defaultFallback: return .defaultFallback
        }
    }

    nonisolated static func mapError(_ error: any Error) -> NativeBitmapSubtitleError {
        if let native = error as? NativeBitmapSubtitleError {
            return native
        }
        if let bitmapError = error as? BitmapSubtitleError {
            switch bitmapError {
            case .trackNotFound: return .trackNotFound
            case .invalidBitmap: return .invalidBitmap
            case .allocationLimitExceeded: return .allocationLimitExceeded
            case .collectionLimitExceeded: return .collectionLimitExceeded
            }
        }
        return .extractionFailed(error.localizedDescription)
    }

    nonisolated static func mapCue(_ cue: BitmapSubtitleCue, index: Int) -> NativeBitmapSubtitleCue {
        let objects = cue.objects.map { obj in
            NativeBitmapSubtitleObject(
                isForced: obj.isForced,
                placementRect: NativeBitmapPlacementRect(
                    x: obj.placementRect.origin.x,
                    y: obj.placementRect.origin.y,
                    width: obj.placementRect.size.width,
                    height: obj.placementRect.size.height
                ),
                bytesPerRow: obj.bytesPerRow,
                rgba: obj.rgba
            )
        }
        return mapCue(
            index: index,
            startPTS: cue.startTime.rawPTS,
            startTimebaseNum: cue.startTime.timebase.num,
            startTimebaseDen: cue.startTime.timebase.den,
            endPTS: cue.endTime?.rawPTS,
            endTimebaseNum: cue.endTime?.timebase.num,
            endTimebaseDen: cue.endTime?.timebase.den,
            canvasWidth: cue.canvasSize.width,
            canvasHeight: cue.canvasSize.height,
            objects: objects,
            dvdCLUTProvenance: mapCLUTProvenance(cue.dvdCLUTProvenance),
            dvdPaletteRGBA: cue.dvdPaletteRGBA
        )
    }

    /// Streams decoded bitmap cues directly from `PsychoFrameTools.extractBitmapSubtitles(_:)` for
    /// standalone `.sup`, embedded `pgssub`/`dvdsub`, and `.bdmvPlaylist` streams, preserving exact
    /// 90 kHz timestamps, clear-screen `endTime`, `isForced`, placement bounds, and `DVDCLUTProvenance`.
    nonisolated static func extract(
        source: MediaSource,
        streamIndex: Int? = nil,
        forcedOnly: Bool = false,
        maximumCues: Int = 10_000,
        maximumBytes: Int = 256 * 1_024 * 1_024
    ) -> AsyncThrowingStream<NativeBitmapSubtitleCue, Error> {
        let request = BitmapSubtitleExtractionRequest(
            source: source,
            streamIndex: streamIndex,
            maximumCues: maximumCues,
            maximumBytes: maximumBytes
        )
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var nextIndex = 1
                    for try await rawCue in PsychoFrameTools.extractBitmapSubtitles(request) {
                        try Task.checkCancellation()
                        var mapped = mapCue(rawCue, index: nextIndex)
                        if forcedOnly {
                            let forcedObjects = mapped.objects.filter(\.isForced)
                            guard !forcedObjects.isEmpty else { continue }
                            mapped.objects = forcedObjects
                        }
                        continuation.yield(mapped)
                        nextIndex += 1
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: CancellationError())
                } catch {
                    continuation.finish(throwing: mapError(error))
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    /// Probes a standalone `.sup`, embedded bitmap track, or `.bdmvPlaylist` stream using `PsychoFrame v0.4.0`
    /// without retaining RGBA pixel buffers in memory, surfacing `allocationLimitExceeded` gracefully.
    @concurrent
    nonisolated static func probeSource(
        _ source: MediaSource,
        streamIndex: Int? = nil
    ) async throws -> NativeBitmapSubtitleTrackProbe {
        try Task.checkCancellation()
        let probeResult = try? await PsychoFrameTools.probe(source)
        let codecName: String = {
            if let probeResult {
                if let streamIndex, let track = probeResult.subtitleTracks.first(where: { $0.streamIndex == streamIndex }) {
                    return track.codec
                }
                if let firstSub = probeResult.subtitleTracks.first {
                    return firstSub.codec
                }
                return probeResult.codecName
            }
            return "hdmv_pgs_subtitle"
        }()

        let sourceLabel: String = switch source {
        case .file(let url): url.lastPathComponent
        case .dvdTitle(let url, let title, _): "\(url.lastPathComponent) · Title \(title)"
        case .bdmvPlaylist(_, let playlistID, let angle):
            MediaSourceDescriptor.formatPlaylistLabel(playlistID: playlistID, angle: angle)
        }

        var cueCount = 0
        var forcedCount = 0
        var canvasSize: NativeBitmapPixelSize? = nil
        var clutProvenance: NativeDVDCLUTProvenance? = nil

        do {
            for try await cue in extract(source: source, streamIndex: streamIndex, forcedOnly: false) {
                try Task.checkCancellation()
                cueCount += 1
                if cue.isForced { forcedCount += 1 }
                if canvasSize == nil, cue.canvasSize.width > 0, cue.canvasSize.height > 0 {
                    canvasSize = cue.canvasSize
                }
                if clutProvenance == nil, let prov = cue.dvdCLUTProvenance {
                    clutProvenance = prov
                }
            }
            return NativeBitmapSubtitleTrackProbe(
                sourceLabel: sourceLabel,
                codecName: codecName,
                canvasSize: canvasSize,
                cueCount: cueCount,
                forcedCueCount: forcedCount,
                dvdCLUTProvenance: clutProvenance,
                warningMessage: nil
            )
        } catch let err as NativeBitmapSubtitleError where err == .allocationLimitExceeded {
            return NativeBitmapSubtitleTrackProbe(
                sourceLabel: sourceLabel,
                codecName: codecName,
                canvasSize: canvasSize,
                cueCount: cueCount,
                forcedCueCount: forcedCount,
                dvdCLUTProvenance: clutProvenance,
                warningMessage: err.localizedDescription
            )
        }
    }
}
