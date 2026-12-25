import CoreMedia
import Foundation
import MultiLockOnSystemKit
import Observation
import PsychoFrame

/// Audio track reported by an active embedded `PsychoFrame` playback session.
nonisolated struct PlayerAudioTrack: Identifiable, Equatable, Sendable {
    /// Container stream index used with `PsychoFrameController.selectAudioTrack(_:)`.
    let id: Int
    /// Zero-based audio-stream ordinal (`0`, `1`, ...) for FFmpeg / Stage 1.5 mapping.
    let orderIndex: Int
    let title: String
    let language: String
    let codec: String
    let channels: Int?
    let channelLayout: String?
    let isSelected: Bool

    init(
        id: Int,
        orderIndex: Int,
        title: String,
        language: String,
        codec: String,
        channels: Int? = nil,
        channelLayout: String? = nil,
        isSelected: Bool
    ) {
        self.id = id
        self.orderIndex = orderIndex
        self.title = title
        self.language = language
        self.codec = codec
        self.channels = channels
        self.channelLayout = channelLayout
        self.isSelected = isSelected
    }

    private var languageLabel: String? {
        let trimmed = language.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.lowercased() != "und" else { return nil }
        return ISO639Language.displayName(for: trimmed)
    }

    /// `Track 1 · Japanese`, for a closed menu that has no room for the full label.
    var shortLabel: String {
        ["Track \(orderIndex + 1)", languageLabel].compactMap(\.self).joined(separator: " · ")
    }

    var displayLabel: String {

        let channelBadge: String? = {
            if let rawLayout = channelLayout?.trimmingCharacters(in: .whitespacesAndNewlines), !rawLayout.isEmpty {
                let lower = rawLayout.lowercased()
                if lower.contains("mono") || lower == "1.0" { return "Mono" }
                if lower.contains("stereo") || lower == "2.0" { return "Stereo" }
                if lower.contains("5.1") { return "5.1" }
                if lower.contains("7.1") { return "7.1" }
                return rawLayout
            }
            if let channels, channels > 0 {
                switch channels {
                case 1: return "Mono"
                case 2: return "Stereo"
                case 6: return "5.1"
                case 8: return "7.1"
                default: return "\(channels)ch"
                }
            }
            return codec.isEmpty ? nil : codec.uppercased()
        }()

        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var headParts: [String] = ["Track \(orderIndex + 1)"]
        if let languageLabel {
            headParts.append(languageLabel)
        }
        if !trimmedTitle.isEmpty {
            let redundantWithLang = languageLabel.map {
                trimmedTitle.caseInsensitiveCompare($0) == .orderedSame
            } ?? false
            if !redundantWithLang {
                headParts.append(trimmedTitle)
            }
        }
        let head = headParts.joined(separator: " · ")
        if let channelBadge {
            return "\(head) (\(channelBadge))"
        }
        return head
    }

    var isLikelyCommentary: Bool {
        let lower = title.lowercased()
        return lower.contains("commentary") || lower.contains("director") || lower.contains("cast")
    }
}

/// Detected mismatch between the loaded `.ass` script's `YCbCr Matrix` header and the video stream's color metadata.
nonisolated struct ASSMatrixMismatch: Equatable, Sendable {
    let scriptMatrix: String
    let videoMatrix: String

    var shortLabel: String {
        "Matrix \(scriptMatrix) ≠ \(videoMatrix)"
    }

    var detailMessage: String {
        "ASS header specifies YCbCr Matrix \(scriptMatrix), while the video stream reports \(videoMatrix). Toggle BT.601 Preview to check color alignment."
    }
}

/// PTS-offset-aware waveform window slicing bridging `PsychoFrame` `AudioWaveformPeaks`
/// onto MLS's normalized zero-based video timeline and `.ass` cue timestamps.
enum PsychoFrameWaveformSlicer {
    /// Converts a `RationalTime` (`rawPTS` * `timebase.num` / `timebase.den`) to seconds.
    nonisolated static func seconds(from time: RationalTime) -> Double {
        let den = Double(time.timebase.den)
        guard den > 0 else { return 0 }
        return (Double(time.rawPTS) * Double(time.timebase.num)) / den
    }

    /// Computes audio lead/lag offset in milliseconds relative to `probe.startTime`.
    /// Positive means audio starts after normalized video t=0; negative means audio leads video t=0.
    nonisolated static func audioOffsetMs(
        peaksStartTime: RationalTime,
        probeStartTime: RationalTime?
    ) -> Int {
        let audioStartSec = seconds(from: peaksStartTime)
        let videoStartSec = probeStartTime.map { seconds(from: $0) } ?? 0
        guard audioStartSec.isFinite, videoStartSec.isFinite else { return 0 }
        return Int(((audioStartSec - videoStartSec) * 1000.0).rounded())
    }

    /// Slices `[windowStartMs, windowEndMs]` (normalized zero-based video timeline) out of
    /// `AudioWaveformPeaks`, honoring non-zero `peaks.startTime` vs. `probeStartTime`.
    nonisolated static func sliceWindow(
        from peaks: AudioWaveformPeaks,
        probeStartTime: RationalTime?,
        mediaDurationMs: Int?,
        windowStartMs: Int,
        windowEndMs: Int,
        bucketCount: Int = AudioWaveformExtractor.defaultBucketCount
    ) -> AudioWaveformWindow {
        let safeStart = max(0, windowStartMs)
        let safeEnd = max(safeStart + 1, windowEndMs)
        let outCount = max(16, bucketCount)
        let winDurMs = Double(safeEnd - safeStart)

        let sourceBuckets = peaks.buckets
        guard !sourceBuckets.isEmpty else {
            return AudioWaveformWindow(
                windowStartMs: safeStart,
                windowEndMs: safeEnd,
                peaks: Array(repeating: 0, count: outCount),
                bucketDurationMs: winDurMs / Double(outCount),
                sourceKind: .psychoFramePeaks
            )
        }

        let offsetMs = Double(audioOffsetMs(peaksStartTime: peaks.startTime, probeStartTime: probeStartTime))
        let totalPeaksDurationMs: Double
        if let bucketMs = bucketDurationMs(for: peaks, fallbackMediaDurationMs: mediaDurationMs) {
            totalPeaksDurationMs = bucketMs * Double(sourceBuckets.count)
        } else {
            totalPeaksDurationMs = max(winDurMs, Double(mediaDurationMs ?? safeEnd))
        }
        guard totalPeaksDurationMs > 0 else {
            return AudioWaveformWindow(
                windowStartMs: safeStart,
                windowEndMs: safeEnd,
                peaks: Array(repeating: 0, count: outCount),
                bucketDurationMs: winDurMs / Double(outCount),
                sourceKind: .psychoFramePeaks
            )
        }

        let msPerSourceBucket = totalPeaksDurationMs / Double(sourceBuckets.count)
        var outPeaks = Array(repeating: Float(0), count: outCount)

        for i in 0..<outCount {
            let t0Norm = Double(safeStart) + (Double(i) / Double(outCount)) * winDurMs
            let t1Norm = Double(safeStart) + (Double(i + 1) / Double(outCount)) * winDurMs
            // Convert normalized video timeline into audio peaks timeline (relative to peaks.startTime).
            let p0 = t0Norm - offsetMs
            let p1 = t1Norm - offsetMs
            if p1 <= 0 || p0 >= totalPeaksDurationMs {
                outPeaks[i] = 0
                continue
            }
            let idx0 = max(0, Int((p0 / msPerSourceBucket).rounded(.down)))
            let idx1 = min(sourceBuckets.count, max(idx0 + 1, Int((p1 / msPerSourceBucket).rounded(.up))))
            var peakVal: Float = 0
            for srcIdx in idx0..<idx1 {
                let bucket = sourceBuckets[srcIdx]
                let amplitude = max(abs(bucket.max), abs(bucket.min), bucket.rms)
                if amplitude > peakVal {
                    peakVal = amplitude
                }
            }
            outPeaks[i] = min(1.0, max(0.0, peakVal))
        }

        // Gently normalize quiet dialogue envelopes while keeping pure silence flat.
        let globalMax = outPeaks.max() ?? 0
        if globalMax > 0.025 && globalMax < 0.85 {
            let gain = min(4.0, 0.92 / globalMax)
            for idx in outPeaks.indices {
                outPeaks[idx] = min(1.0, outPeaks[idx] * gain)
            }
        }

        return AudioWaveformWindow(
            windowStartMs: safeStart,
            windowEndMs: safeEnd,
            peaks: outPeaks,
            bucketDurationMs: winDurMs / Double(outCount),
            sourceKind: .psychoFramePeaks
        )
    }

    nonisolated private static func bucketDurationMs(
        for peaks: AudioWaveformPeaks,
        fallbackMediaDurationMs: Int?
    ) -> Double? {
        let durationSec = seconds(from: peaks.duration)
        if durationSec.isFinite, durationSec > 0, !peaks.buckets.isEmpty {
            return (durationSec * 1000.0) / Double(peaks.buckets.count)
        }
        if let fallbackMediaDurationMs, fallbackMediaDurationMs > 0, !peaks.buckets.isEmpty {
            return Double(fallbackMediaDurationMs) / Double(peaks.buckets.count)
        }
        return nil
    }
}

extension PlaybackClock {
    /// Times for a leaf view, for as long as the view exists. `times(every:)` ends for good when no media is open,
    /// so a view that appears before its video, or outlives it, would never move again.
    func ticks(every interval: Duration) -> AsyncStream<CMTime> {
        AsyncStream(unfolding: { [weak self] in
            while !Task.isCancelled {
                guard let isOpen = await self?.isOpen else { return nil }
                do { try await Task.sleep(for: isOpen ? interval : .milliseconds(200)) } catch { return nil }
                if await self?.isOpen == true { return await self?.currentTime }
            }
            return nil
        })
    }

    private var isOpen: Bool { mediaTime != nil }
}

@MainActor
protocol AudioTransport: AnyObject {
    func relinquishAudio() -> Task<Void, Never>?
}

/// Reserve synchronously, then wait for the previous decoder to become silent before starting.
/// A second switch while a pause is in flight must also wait for the first pause.
@MainActor
final class PlaybackAudioOwnership {
    private(set) weak var owner: (any AudioTransport)?
    private var handoff: Task<Void, Never>?

    @discardableResult
    func claim(_ next: any AudioTransport) -> Task<Void, Never>? {
        guard owner !== next else { return handoff }
        if let pause = owner?.relinquishAudio() {
            let prior = handoff
            handoff = Task {
                await prior?.value
                await pause.value
            }
        }
        owner = next
        return handoff
    }

    /// Call once `transport` is silent for good. A later owner keeps the audio.
    func release(_ transport: any AudioTransport) {
        if owner === transport { owner = nil }
    }
}

/// Manages a single embedded `PsychoFrame` playback session for Multi Lock-on System with
/// explicit MLS capability opt-in, `.off` embedded subtitle policy, dual-slot live `.ass` A/B swap,
/// in-memory font loading, leaf-isolated `PlaybackClock`, and deterministic `async teardown()`.
@MainActor
@Observable
final class PsychoFramePlayerController: AudioTransport {
    @ObservationIgnored weak var audioOwnership: PlaybackAudioOwnership?

    func relinquishAudio() -> Task<Void, Never>? {
        if isPreviewMode {
            previewIsPlaying = false
            abLoopEnabled = false
            return nil
        }
        let previous = transportTask
        previous?.cancel()
        engine.cancelActiveRange()
        abLoopEnabled = false
        // An in-flight engine.play() is not cancellable once it enters the audio engine.
        return Task { [engine] in
            await previous?.value
            await engine.pause()
        }
    }

    static let speedOptions: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
    private static let silentVolume: Float = 0.001
    @ObservationIgnored private var lastAudibleVolume: Float = 1

    /// 19c: `stepsWithSound` is off for the video of Sub Review, whose frame steps are silent.
    static func makeConfiguration(
        audioOutputEnabled: Bool, hdrOutputEnabled: Bool, stepsWithSound: Bool = true
    ) -> PsychoFrameConfiguration {
        var capabilities: Set<PsychoFrameCapability> = [
            .inMemoryLibassHotReload,
            .subtitleBoundingRects,
            .boundedRangePlayback,
            .packetIndex,
            .gopRingBuffer,
            .exactPTSAudioPeaks,
            .offClockFrameCapture,
            .bdmvCatalog,
            .assBatchInspection,
        ]
        if stepsWithSound { capabilities.insert(.frameStepAudioBurst) }
        return PsychoFrameConfiguration(
            enabledCapabilities: capabilities,
            decoderPolicy: .automatic,
            audioOutputEnabled: audioOutputEnabled,
            frameStepAudioBurstDuration: .milliseconds(60),
            viewportDisplayPolicy: .init(cropMode: .mkvPixelCrop, aspectMode: .displayDAR),
            hdrOutputEnabled: hdrOutputEnabled,
            embeddedSubtitlePolicy: .off
        )
    }

    /// Headless off-clock configuration enabling strictly `.assBatchInspection` for rendered subtitle QC,
    /// font portability simulation, visual diffing, and staged MKV verification.
    nonisolated static func makeBatchInspectionConfiguration(
        resourceBudget: ResourceBudgetConfiguration? = nil
    ) -> PsychoFrameConfiguration {
        PsychoFrameConfiguration(
            enabledCapabilities: [.assBatchInspection],
            decoderPolicy: .automatic,
            audioOutputEnabled: false,
            embeddedSubtitlePolicy: .off,
            resourceBudget: resourceBudget
        )
    }

    let engine: PsychoFrameController
    let audioOutputEnabled: Bool
    /// Optional persistent `Cache/packet_index/` actor shared across app players to avoid SMB re-indexing.
    let packetIndexCache: PacketIndexCache?

    /// Preserved for FFprobe / export inspection alongside `PsychoFrame`'s own `probeResult`.
    var videoInfo: ProbedMediaInfo?

    private(set) var loadedSource: MediaSource? = nil
    private(set) var loadedSourceLabel: String? = nil
    private(set) var cachedPacketIndex: VideoPacketIndex? = nil
    private(set) var loadedVideoURL: URL? = nil {
        didSet {
            if loadedVideoURL != oldValue {
                videoInfo = nil
            }
        }
    }
    private(set) var probeResult: MediaProbeResult? = nil
    private(set) var isFileLoaded: Bool = false
    private(set) var isLoadingMedia: Bool = false
    private(set) var abLoopEnabled: Bool = false
    private(set) var abLoopStartMs: Int? = nil
    private(set) var abLoopEndMs: Int? = nil
    private(set) var audioTracks: [PlayerAudioTrack] = []
    /// Container stream index selected in `PsychoFrameController` (`nil` when none loaded).
    private(set) var selectedAudioTrackID: Int? = nil
    /// Zero-based audio-track ordinal (`0`, `1`, ...) for FFmpeg / Stage 1.5.
    private(set) var selectedAudioTrackOrdinal: Int = 0
    /// Increments whenever the active audio track changes so waveform strips refresh cleanly.
    private(set) var audioTrackChangeRevision: Int = 0
    private(set) var statusNote: String? = nil
    private(set) var activeASSMatrixHeader: String? = nil
    private(set) var isPreviewMode: Bool = false

    @ObservationIgnored private var previewCurrentMs: Int = 0
    private(set) var previewDurationMs: Int = 0
    private(set) var previewIsPlaying: Bool = false
    private(set) var previewInterlaced: Bool = false
    private(set) var previewFieldOrderLabel: String? = nil
    private(set) var previewColorMismatch: ASSMatrixMismatch? = nil

    @ObservationIgnored private var loadTask: Task<Void, Never>? = nil
    @ObservationIgnored private var transportTask: Task<Void, Never>? = nil
    /// 18o: whether that is a frame step, and the one that has not started yet.
    @ObservationIgnored private var isStepping = false
    @ObservationIgnored private var waitingStep: WaitingStep? = nil
    @ObservationIgnored private var transportCount = 0
    @ObservationIgnored private(set) var isTransporting = false
    @ObservationIgnored private var subtitleTasks: [LiveASSSlot: Task<Void, Never>] = [:]
    @ObservationIgnored private var fontTask: Task<Void, Never>? = nil
    @ObservationIgnored private var packetIndexTask: Task<Void, Never>? = nil
    @ObservationIgnored private var pendingScripts: [LiveASSSlot: String] = [:]
    @ObservationIgnored private var pendingFontDirectories: [URL] = []
    @ObservationIgnored private var registeredFontURLs: Set<URL> = []
    @ObservationIgnored private var loadGeneration: UInt64 = 0

    init(
        audioOutputEnabled: Bool = !Store.isOverridden,
        hdrOutputEnabled: Bool = true,
        stepsWithSound: Bool = true,
        packetIndexCache: PacketIndexCache? = nil
    ) {
        self.audioOutputEnabled = audioOutputEnabled
        self.packetIndexCache = packetIndexCache
        self.engine = PsychoFrameController(
            configuration: Self.makeConfiguration(
                audioOutputEnabled: audioOutputEnabled, hdrOutputEnabled: hdrOutputEnabled, stepsWithSound: stepsWithSound
            )
        )
    }

    var effectivePacketIndex: VideoPacketIndex? {
        engine.packetIndex ?? cachedPacketIndex
    }

    // MARK: - Leaf-Isolated Playback Clock & Reactive State

    /// Observe ONLY inside tiny leaf SwiftUI views (timecode readout, scrubber, waveform playhead).
    var clock: PlaybackClock { engine.clock }

    var isPlaying: Bool {
        isPreviewMode ? previewIsPlaying : engine.playbackState == .playing
    }

    var durationSeconds: Double {
        if isPreviewMode {
            return Double(previewDurationMs) / 1000.0
        }
        return engine.durationSeconds ?? 0
    }

    var durationMs: Int {
        max(0, Int((durationSeconds * 1000.0).rounded()))
    }

    var playbackSpeed: Double {
        engine.rate
    }

    /// The offered speed closest to the current one.
    var selectedSpeed: Double {
        get { Self.speedOptions.min { abs($0 - playbackSpeed) < abs($1 - playbackSpeed) } ?? 1 }
        set { setSpeed(newValue) }
    }

    static func speedTitle(_ speed: Double) -> String {
        speed.formatted(.number.precision(.fractionLength(0...2))) + "×"
    }

    var volume: Float {
        get { engine.volume }
        set {
            let clamped = newValue.isFinite ? min(1, max(0, newValue)) : 0
            if clamped > Self.silentVolume { lastAudibleVolume = clamped }
            engine.volume = clamped
        }
    }

    /// Muted, or turned all the way down.
    var isSilent: Bool { isMuted || volume <= Self.silentVolume }

    /// Moves the volume slider. Turning it up also unmutes.
    func setVolume(_ value: Float) {
        volume = value
        if volume > Self.silentVolume { isMuted = false }
    }

    /// Unmuting brings back the last volume that could be heard, even after a drag to zero.
    func toggleMute() {
        if isSilent {
            if volume <= Self.silentVolume { volume = lastAudibleVolume }
            isMuted = false
        } else {
            isMuted = true
        }
    }

    var isMuted: Bool {
        get { engine.isMuted }
        set { engine.isMuted = newValue }
    }

    var deinterlaceMode: DeinterlaceMode {
        engine.deinterlaceMode
    }

    var isSourceInterlaced: Bool {
        if isPreviewMode { return previewInterlaced }
        if let fieldOrder = probeResult?.fieldOrder {
            if fieldOrder == .progressive { return false }
            let name = String(describing: fieldOrder).lowercased()
            if name == "unknown" || name == "unspecified" { return engine.isSourceInterlaced }
            return true
        }
        return engine.isSourceInterlaced
    }

    var sourceFieldOrderLabel: String? {
        if isPreviewMode { return previewFieldOrderLabel }
        guard let fieldOrder = probeResult?.fieldOrder, fieldOrder != .progressive else { return nil }
        let name = String(describing: fieldOrder)
        if name.lowercased() == "unknown" || name.lowercased() == "unspecified" { return nil }
        return name.uppercased()
    }

    var isBT601PreviewEnabled: Bool {
        engine.colorOverride?.matrix == .bt601
    }

    var colorMatrixMismatch: ASSMatrixMismatch? {
        if isPreviewMode { return previewColorMismatch }
        return Self.detectMatrixMismatch(
            assMatrixHeader: activeASSMatrixHeader,
            videoColor: probeResult?.color
        )
    }

    var audioPeaks: AudioWaveformPeaks? {
        engine.audioPeaks
    }

    var activeLiveASSSlot: LiveASSSlot {
        engine.activeLiveASSSlot
    }

    var embeddedSubtitlesVisible: Bool {
        engine.embeddedSubtitlesVisible
    }

    var liveASSOverrideVisible: Bool {
        engine.liveASSOverrideVisible
    }

    var selectedSubtitleTrackID: Int? {
        engine.selectedSubtitleTrackID
    }

    /// Synchronous, non-reactive playhead snapshot in milliseconds for one-shot actions
    /// ("Set Start" / "Set End") without subscribing parent views to 60 Hz clock ticks.
    func currentPlayheadMs() -> Int {
        if isPreviewMode { return previewCurrentMs }
        let seconds = engine.clock.currentTime.seconds
        guard seconds.isFinite, seconds >= 0 else { return 0 }
        return Int((seconds * 1000.0).rounded())
    }

    // MARK: - Preview / Snapshot State (Silent, Zero Media I/O)

    func setPreviewState(
        videoTitle: String? = nil,
        currentMs: Int = 72_400,
        durationMs: Int = 1_440_000,
        isPlaying: Bool = false,
        isInterlaced: Bool = false,
        colorMismatch: ASSMatrixMismatch? = nil
    ) {
        isPreviewMode = true
        previewCurrentMs = max(0, currentMs)
        previewDurationMs = max(0, durationMs)
        previewIsPlaying = isPlaying
        previewInterlaced = isInterlaced
        previewFieldOrderLabel = isInterlaced ? "TFF" : nil
        previewColorMismatch = colorMismatch
        loadedVideoURL = videoTitle.map { URL(fileURLWithPath: "/tmp/\($0)") }
        isFileLoaded = videoTitle != nil
        isLoadingMedia = false
        statusNote = nil
        audioTracks = videoTitle != nil
            ? [
                PlayerAudioTrack(id: 1, orderIndex: 0, title: "Original", language: "jpn", codec: "flac", channels: 2, channelLayout: "stereo", isSelected: true),
                PlayerAudioTrack(id: 2, orderIndex: 1, title: "English Dub", language: "eng", codec: "aac", channels: 2, channelLayout: "stereo", isSelected: false),
            ]
            : []
        selectedAudioTrackID = videoTitle != nil ? 1 : nil
        selectedAudioTrackOrdinal = 0
    }

    // MARK: - Media Loading & Deterministic Teardown

    func openVideo(
        url: URL,
        initialSeekMs: Int? = nil,
        projectFontDirectories: [URL] = []
    ) {
        openVideo(source: .file(url), initialSeekMs: initialSeekMs, projectFontDirectories: projectFontDirectories)
    }

    /// Opens a decrypted Blu-ray playlist (`BDMV/`) using `.bdmvCatalog`, reusing `catalog` when already loaded.
    func openBDMVPlaylist(
        folderURL: URL,
        playlistID: Int,
        angle: Int = 1,
        catalog: BDMVCatalog? = nil,
        initialSeekMs: Int? = nil,
        projectFontDirectories: [URL] = []
    ) {
        let source: MediaSource = .bdmvPlaylist(
            folderURL: folderURL,
            playlistID: playlistID,
            angle: max(1, angle)
        )
        openVideo(
            source: source,
            bdmvCatalog: catalog,
            initialSeekMs: initialSeekMs,
            projectFontDirectories: projectFontDirectories
        )
    }

    /// Opens a local file or decrypted Blu-ray `.bdmvPlaylist` source. Rejects unsupported raw disc folders
    /// and DVD titles before cancelling active playback. Standalone `.m2ts` files remain regular files.
    func openVideo(
        source: MediaSource,
        bdmvCatalog: BDMVCatalog? = nil,
        initialSeekMs: Int? = nil,
        projectFontDirectories: [URL] = []
    ) {
        let resolvedSource: MediaSource
        let displayURL: URL
        let sourceLabel: String?

        switch source {
        case .file(let file):
            if let detected = BDMVLocationDetector.detect(file) {
                if let playlistID = detected.selectedPlaylistID {
                    resolvedSource = .bdmvPlaylist(folderURL: detected.discRootURL, playlistID: playlistID, angle: 1)
                    displayURL = detected.selectedPlaylistFileURL ?? detected.discRootURL
                    sourceLabel = MediaSourceDescriptor.formatPlaylistLabel(playlistID: playlistID, angle: 1)
                } else {
                    statusNote = "Choose a Blu-ray playlist using Open Blu-ray Folder (BDMV)…"
                    return
                }
            } else if file.lastPathComponent.lowercased() == "bdmv" || file.pathExtension.lowercased() == "mpls" {
                statusNote = "Invalid Blu-ray folder or playlist. Choose a decrypted BDMV folder via Open Blu-ray Folder (BDMV)…"
                return
            } else {
                resolvedSource = .file(file)
                displayURL = file
                sourceLabel = file.lastPathComponent
            }
        case .bdmvPlaylist(let folderURL, let playlistID, let angle):
            resolvedSource = source
            displayURL = bdmvCatalog?.playlist(playlistID)?.fileURL ?? folderURL
            sourceLabel = MediaSourceDescriptor.formatPlaylistLabel(playlistID: playlistID, angle: angle)
        case .dvdTitle:
            statusNote = "DVD titles can’t be previewed directly. Attach a video file instead."
            return
        }

        isPreviewMode = false
        loadGeneration &+= 1
        let generation = loadGeneration
        cancelInFlightTasks()

        let previousURL = loadedVideoURL
        let previousSource = loadedSource
        loadedSource = resolvedSource
        loadedSourceLabel = sourceLabel
        loadedVideoURL = displayURL
        cachedPacketIndex = nil
        pendingFontDirectories = projectFontDirectories
        isFileLoaded = false
        isLoadingMedia = true
        statusNote = nil
        probeResult = nil
        audioTracks = []
        selectedAudioTrackID = nil
        selectedAudioTrackOrdinal = 0
        registeredFontURLs.removeAll()
        abLoopEnabled = false
        abLoopStartMs = nil
        abLoopEndMs = nil

        loadTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.loadGeneration == generation {
                    self.isLoadingMedia = false
                }
            }
            do {
                if previousURL != nil || previousSource != nil {
                    await self.engine.teardown()
                }
                try Task.checkCancellation()
                guard self.loadGeneration == generation else { return }

                switch resolvedSource {
                case .bdmvPlaylist(let folderURL, let playlistID, let angle):
                    if let bdmvCatalog {
                        try await self.engine.load(resolvedSource, bdmvCatalog: bdmvCatalog)
                    } else {
                        try await self.engine.openBDMVPlaylist(folderURL, playlistID: playlistID, angle: angle)
                    }
                case .file, .dvdTitle:
                    try await self.engine.open(resolvedSource)
                }
                try Task.checkCancellation()
                guard self.loadGeneration == generation else { return }

                let probed = try await PsychoFrameTools.probe(resolvedSource)
                try Task.checkCancellation()
                guard self.loadGeneration == generation else { return }

                self.probeResult = probed
                self.isFileLoaded = true
                self.syncAudioTracks(from: probed)

                // Default dual-audio anime MKVs / Blu-ray playlists to Japanese (`jpn`/`ja`) when track 0 is non-Japanese
                // so dialogue playback and `engine.audioPeaks` reflect Japanese audio automatically.
                if let jpnStreamID = Self.preferredJapaneseAudioStreamIndex(
                    in: self.audioTracks,
                    currentSelectedStreamID: self.selectedAudioTrackID
                ) {
                    try Task.checkCancellation()
                    guard self.loadGeneration == generation else { return }
                    try? await self.engine.selectAudioTrack(jpnStreamID)
                    try Task.checkCancellation()
                    guard self.loadGeneration == generation else { return }
                    self.applySelectedAudioTrackState(streamIndex: jpnStreamID)
                }

                // Keep embeddedSubtitlePolicy == .off explicit; MLS owns subtitle layer visibility.
                await self.engine.setSubtitleVisibility(
                    embedded: false,
                    liveOverride: !self.pendingScripts.isEmpty
                )

                // Register validated project fonts before loading live ASS scripts.
                let directoryFonts = await Self.discoverValidatedProjectFonts(
                    videoURL: displayURL,
                    extraDirectories: self.pendingFontDirectories
                )
                try Task.checkCancellation()
                guard self.loadGeneration == generation else { return }
                if !directoryFonts.isEmpty {
                    try? await self.registerFontsInternal(urls: directoryFonts)
                }

                // Reapply any pending live ASS slots without temp files.
                for (slot, script) in self.pendingScripts {
                    try Task.checkCancellation()
                    guard self.loadGeneration == generation else { return }
                    try? await self.engine.setLiveASSOverride(script, slot: slot)
                }
                if !self.pendingScripts.isEmpty {
                    await self.engine.setActiveLiveASSSlot(.primary)
                    await self.engine.setSubtitleVisibility(embedded: false, liveOverride: true)
                }

                if let initialSeekMs, initialSeekMs > 0 {
                    let target = CMTime(seconds: Double(initialSeekMs) / 1000.0, preferredTimescale: 1_000_000)
                    try? await self.engine.seek(target)
                }

                self.schedulePersistentPacketIndexLookup(for: resolvedSource, generation: generation)
                self.audioTrackChangeRevision &+= 1
            } catch is CancellationError {
                return
            } catch {
                guard self.loadGeneration == generation else { return }
                self.statusNote = Self.playbackMessage(for: error)
            }
        }
    }

    private func schedulePersistentPacketIndexLookup(for source: MediaSource, generation: UInt64) {
        packetIndexTask?.cancel()
        packetIndexTask = nil
        guard let cache = packetIndexCache else { return }
        packetIndexTask = Task(priority: .utility) { [weak self] in
            // Use `.metadataOnly` so SMB/NAS shares avoid redundant payload reads on cache hits.
            guard let cached = try? await PsychoFrameTools.indexVideoPacketsCached(
                for: source,
                cache: cache,
                options: PacketIndexCacheOptions(fingerprintMode: .metadataOnly)
            ) else { return }
            guard !Task.isCancelled, let self, self.loadGeneration == generation else { return }
            self.cachedPacketIndex = cached.index
            self.packetIndexTask = nil
        }
    }

    /// Deterministically releases FFmpeg, `libass`, and `CVPixelBufferPool` resources.
    func teardown(keepVideoReference: Bool = false) async {
        loadGeneration &+= 1
        let transport = transportTask
        let loading = loadTask
        cancelInFlightTasks()
        engine.cancelActiveRange()
        await transport?.value
        await loading?.value
        await engine.teardown()
        audioOwnership?.release(self)
        previewIsPlaying = false
        isPreviewMode = false
        isFileLoaded = false
        isLoadingMedia = false
        abLoopEnabled = false
        abLoopStartMs = nil
        abLoopEndMs = nil
        registeredFontURLs.removeAll()
        cachedPacketIndex = nil
        if !keepVideoReference {
            loadedSource = nil
            loadedSourceLabel = nil
            loadedVideoURL = nil
            probeResult = nil
            audioTracks = []
            selectedAudioTrackID = nil
            selectedAudioTrackOrdinal = 0
            pendingScripts.removeAll()
            pendingFontDirectories.removeAll()
            activeASSMatrixHeader = nil
            statusNote = nil
        }
    }

    private func cancelInFlightTasks() {
        loadTask?.cancel()
        loadTask = nil
        transportTask?.cancel()
        transportTask = nil
        for task in subtitleTasks.values { task.cancel() }
        subtitleTasks.removeAll()
        fontTask?.cancel()
        fontTask = nil
        packetIndexTask?.cancel()
        packetIndexTask = nil
    }

    // MARK: - Transport, Scrubbing, Frame Step, Keyframe Jump & Bounded Pre-Roll

    func play() {
        guard isPreviewMode || isFileLoaded else { return }
        let handoff = audioOwnership?.claim(self)
        if isPreviewMode {
            previewIsPlaying = true
            return
        }
        runTransport { [engine] in
            await handoff?.value
            try Task.checkCancellation()
            await engine.play()
        }
    }

    func pause() {
        if isPreviewMode {
            previewIsPlaying = false
            return
        }
        engine.cancelActiveRange()
        abLoopEnabled = false
        runTransport { [engine] in
            await engine.pause()
        }
    }

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    /// Quick presses add up: a step never ends the one before, and those that come while it is under way are one step together.
    func stepFrame(by delta: Int) {
        guard !isPreviewMode, isFileLoaded, delta != 0 else { return }
        engine.cancelActiveRange()
        abLoopEnabled = false
        if let waitingStep, transportTask?.isCancelled == false { return waitingStep.delta += delta }
        let step = WaitingStep(delta)
        runTransport(isStep: true) { [weak self, engine] in
            if self?.waitingStep === step { self?.waitingStep = nil }
            await engine.pause()
            _ = try await engine.stepFrame(by: step.delta)
        }
        waitingStep = step
    }

    private final class WaitingStep {
        var delta: Int
        init(_ delta: Int) { self.delta = delta }
    }

    func seekToKeyframe(direction: KeyframeSearchDirection) {
        guard !isPreviewMode, isFileLoaded else { return }
        engine.cancelActiveRange()
        abLoopEnabled = false
        runTransport { [engine] in
            try await engine.seekToKeyframe(direction: direction)
        }
    }

    func seek(toMs ms: Int, exact: Bool = true) {
        let clamped = max(0, ms)
        if isPreviewMode {
            previewCurrentMs = clamped
            return
        }
        guard isFileLoaded else { return }
        seekCoalesced(toSeconds: Double(clamped) / 1000.0, exact: exact)
    }

    /// Shows the frame at a time and stays paused there, also when the video was playing. Of quick calls the last one counts.
    func hold(atMs ms: Int) {
        let clamped = max(0, ms)
        if isPreviewMode {
            previewIsPlaying = false
            previewCurrentMs = clamped
            return
        }
        guard isFileLoaded else { return }
        engine.cancelActiveRange()
        abLoopEnabled = false
        // Cues store whole milliseconds. Half of one more reaches the frame that starts there when its time was rounded down.
        let time = CMTime(seconds: (Double(clamped) + 0.5) / 1_000, preferredTimescale: 1_000_000)
        runTransport { [engine] in
            await engine.pause()
            try Task.checkCancellation()
            engine.seekCoalesced(to: time, exact: true)
        }
    }

    /// Moves inside the media, without pausing. Quick presses add up: each one starts from the seek still on its way,
    /// not from the clock, which moves only once that seek lands.
    func seek(byMs deltaMs: Int) {
        if isPreviewMode {
            previewCurrentMs = TheaterQCEngine.replayTargetMs(
                from: previewCurrentMs, deltaMs: deltaMs, durationMs: previewDurationMs
            )
            return
        }
        guard isFileLoaded else { return }
        transportTask?.cancel()
        // A later seek ends an earlier one with an error, as with every coalesced seek.
        Task { [engine] in try? await engine.seek(bySeconds: Double(deltaMs) / 1_000) }
    }

    func seekCoalesced(toSeconds seconds: Double, exact: Bool) {
        let clamped = max(0, seconds)
        if isPreviewMode {
            previewCurrentMs = Int((clamped * 1000.0).rounded())
            return
        }
        guard isFileLoaded else { return }
        transportTask?.cancel()
        // Keep the handle so a later audio handoff can drain an in-flight start.
        engine.seekCoalesced(
            to: CMTime(seconds: clamped, preferredTimescale: 1_000_000),
            exact: exact
        )
    }

    /// Plays `[startMs, endMs]` with a clamped `preRollMs` (typically 1.0–2.0 s) via `PsychoFrameController.playRange`.
    func playRange(
        startMs: Int,
        endMs: Int,
        preRollMs: Int = 1_500,
        loop: Bool = false
    ) {
        guard isPreviewMode || isFileLoaded else { return }
        let handoff = audioOwnership?.claim(self)
        let safeStart = max(0, startMs)
        let safeEnd = max(safeStart + 100, endMs)
        let clampedPreRoll = min(max(0, preRollMs), safeStart)
        if isPreviewMode {
            previewCurrentMs = max(0, safeStart - clampedPreRoll)
            previewIsPlaying = true
            abLoopEnabled = loop
            abLoopStartMs = loop ? safeStart : nil
            abLoopEndMs = loop ? safeEnd : nil
            return
        }
        abLoopEnabled = loop
        abLoopStartMs = loop ? safeStart : nil
        abLoopEndMs = loop ? safeEnd : nil
        runTransport { [engine] in
            await handoff?.value
            try Task.checkCancellation()
            engine.cancelActiveRange()
            try await engine.playRange(
                PlaybackRange(startMs: Double(safeStart), endMs: Double(safeEnd)),
                preRoll: .milliseconds(clampedPreRoll),
                loop: loop
            )
        }
    }

    func cancelActiveRange() {
        abLoopEnabled = false
        abLoopStartMs = nil
        abLoopEndMs = nil
        if !isPreviewMode {
            engine.cancelActiveRange()
        }
    }

    /// Configures or clears an A-B Cue Loop (`±250 ms` pre-roll/pad around the active cue).
    func setABLoop(startMs: Int?, endMs: Int?) {
        guard let startMs, let endMs, endMs > startMs else {
            clearABLoop()
            return
        }
        let safeStart = max(0, startMs)
        let paddedEnd = endMs + 250
        playRange(startMs: safeStart, endMs: paddedEnd, preRollMs: 250, loop: true)
    }

    func clearABLoop() {
        cancelActiveRange()
    }

    /// Changes the rate of whatever is playing. It stays out of the transport queue, whose next command
    /// cancels the one before it, so a cue loop keeps running and audio ownership never moves.
    @discardableResult
    func setSpeed(_ speed: Double) -> Task<Void, Never> {
        let clamped = speed.isFinite ? min(max(0.5, speed), 2.0) : 1
        return Task { [engine] in await engine.setRate(clamped) }
    }

    // MARK: - Audio & Subtitle Track Selection

    func selectAudioTrack(streamIndex: Int) {
        applySelectedAudioTrackState(streamIndex: streamIndex)
        if isPreviewMode {
            audioTrackChangeRevision &+= 1
            return
        }
        guard isFileLoaded else { return }
        runTransport { [weak self, engine] in
            try await engine.selectAudioTrack(streamIndex)
            self?.audioTrackChangeRevision &+= 1
        }
    }

    private func applySelectedAudioTrackState(streamIndex: Int) {
        if let idx = audioTracks.firstIndex(where: { $0.id == streamIndex }) {
            selectedAudioTrackID = streamIndex
            selectedAudioTrackOrdinal = audioTracks[idx].orderIndex
            audioTracks = audioTracks.map {
                PlayerAudioTrack(
                    id: $0.id,
                    orderIndex: $0.orderIndex,
                    title: $0.title,
                    language: $0.language,
                    codec: $0.codec,
                    channels: $0.channels,
                    channelLayout: $0.channelLayout,
                    isSelected: $0.id == streamIndex
                )
            }
        }
    }

    /// Snaps a normalized millisecond timestamp to the nearest presentation-order video frame when
    /// `PsychoFrameController.packetIndex` is ready, falling back cleanly to `ms` while indexing.
    func snapMsToNearestVideoFrame(_ ms: Int) -> Int {
        guard !isPreviewMode,
              let index = effectivePacketIndex,
              let entry = index.snapToNearestFrame(ms: Double(ms))
        else { return ms }
        let snappedMs = index.rationalTime(for: entry).milliseconds
        guard snappedMs.isFinite, snappedMs >= 0 else { return ms }
        return Int(snappedMs.rounded())
    }

    /// Returns the container stream index of the first Japanese (`jpn`/`ja`) audio track when
    /// multiple audio tracks exist and the currently selected (or first) track is not Japanese.
    nonisolated static func preferredJapaneseAudioStreamIndex(
        in tracks: [PlayerAudioTrack],
        currentSelectedStreamID: Int?
    ) -> Int? {
        guard tracks.count > 1 else { return nil }
        let activeTrack = currentSelectedStreamID.flatMap { id in tracks.first(where: { $0.id == id }) } ?? tracks.first
        if let activeTrack, ISO639Language.matches(activeTrack.language, "jpn") {
            return nil
        }
        let japaneseTracks = tracks.filter { ISO639Language.matches($0.language, "jpn") }
        guard let target = japaneseTracks.first(where: { !$0.isLikelyCommentary }) ?? japaneseTracks.first else {
            return nil
        }
        return target.id == currentSelectedStreamID ? nil : target.id
    }

    func selectSubtitleTrack(_ streamIndex: Int?) {
        guard !isPreviewMode, isFileLoaded else { return }
        runTransport { [engine] in
            try await engine.selectSubtitleTrack(streamIndex)
        }
    }

    func setSubtitleVisibility(embedded: Bool, liveOverride: Bool) {
        guard !isPreviewMode, isFileLoaded else { return }
        runTransport { [engine] in
            await engine.setSubtitleVisibility(embedded: embedded, liveOverride: liveOverride)
        }
    }

    // MARK: - QC Controls (Deinterlace & Color Matrix Preview)

    func setDeinterlaceEnabled(_ enabled: Bool) {
        guard !isPreviewMode, isFileLoaded else { return }
        runTransport { [engine] in
            await engine.setDeinterlaceMode(enabled ? .automatic : .off)
        }
    }

    func toggleBT601MatrixPreview() {
        if isBT601PreviewEnabled {
            engine.colorOverride = nil
        } else {
            engine.colorOverride = ColorOverride(matrix: .bt601)
        }
    }

    // MARK: - Dual-Slot Live .ass Override & In-Memory Font Registration

    func updateLiveMasterSubtitles(
        cues: [ExportableSubtitleCue],
        videoWidth: Int = 1920,
        videoHeight: Int = 1080,
        style: ASSStyleOptions = .default,
        slot: LiveASSSlot = .primary,
        activate: Bool = true,
        projectFontDirectories: [URL] = []
    ) {
        let assText = ASSExporter.render(
            cues,
            options: SubtitleExportOptions(
                exportSRT: false,
                exportASS: true,
                exportReleaseNotes: false,
                videoWidth: videoWidth,
                videoHeight: videoHeight,
                title: "Sub Compare Live Preview",
                assStyle: style
            )
        )
        setLiveASSScript(assText, slot: slot, activate: activate, projectFontDirectories: projectFontDirectories)
    }

    /// Installs a complete `.ass` script (for example a standalone S-057 karaoke script) into a live
    /// slot via `setLiveASSOverride`. Scripts set before media loads are applied once it opens.
    /// `findsFonts` is off for a script with the styles of the one before, whose fonts are there already.
    func setLiveASSScript(
        _ assText: String,
        slot: LiveASSSlot = .primary,
        activate: Bool = true,
        projectFontDirectories: [URL] = [],
        findsFonts: Bool = true
    ) {
        if slot == .primary {
            activeASSMatrixHeader = Self.parseASSYCbCrMatrix(from: assText)
        }
        pendingScripts[slot] = assText
        if !projectFontDirectories.isEmpty {
            pendingFontDirectories = projectFontDirectories
        }

        guard !isPreviewMode, isFileLoaded else { return }
        let generation = loadGeneration

        subtitleTasks[slot]?.cancel()
        subtitleTasks[slot] = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.engine.setLiveASSOverride(assText, slot: slot)
                try Task.checkCancellation()
                guard self.loadGeneration == generation else { return }
                if activate {
                    await self.engine.setActiveLiveASSSlot(slot)
                }
                await self.engine.setSubtitleVisibility(
                    embedded: self.engine.embeddedSubtitlesVisible,
                    liveOverride: true
                )
            } catch is CancellationError {
                return
            } catch {
                guard self.loadGeneration == generation else { return }
                self.statusNote = Self.playbackMessage(for: error)
            }
        }

        // Inspect ASS fonts and register validated local/project font URLs in-memory.
        if slot == .primary, findsFonts {
            scheduleFontRegistration(assText: assText, generation: generation)
        }
    }

    /// Removes a live slot's script (`setLiveASSOverride(nil, slot:)`) and hides the live layer when
    /// no slot remains.
    func clearLiveASSScript(slot: LiveASSSlot = .primary) {
        guard pendingScripts.removeValue(forKey: slot) != nil else { return }
        if slot == .primary { activeASSMatrixHeader = nil }
        subtitleTasks[slot]?.cancel()
        subtitleTasks[slot] = nil
        guard !isPreviewMode, isFileLoaded else { return }
        let generation = loadGeneration
        subtitleTasks[slot] = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.engine.setLiveASSOverride(nil, slot: slot)
                try Task.checkCancellation()
                guard self.loadGeneration == generation, self.pendingScripts.isEmpty else { return }
                await self.engine.setSubtitleVisibility(
                    embedded: self.engine.embeddedSubtitlesVisible,
                    liveOverride: false
                )
            } catch is CancellationError {
                return
            } catch {
                guard self.loadGeneration == generation else { return }
                self.statusNote = Self.playbackMessage(for: error)
            }
        }
    }

    /// Switches between `.primary` (Master) and `.secondary` (Suggested) slots with zero reparsing.
    func switchLiveASSSlot(_ slot: LiveASSSlot) {
        guard !isPreviewMode, isFileLoaded else { return }
        runTransport { [engine] in
            await engine.setActiveLiveASSSlot(slot)
            await engine.setSubtitleVisibility(
                embedded: engine.embeddedSubtitlesVisible,
                liveOverride: true
            )
        }
    }

    func registerFonts(urls: [URL]) {
        guard !isPreviewMode, isFileLoaded, !urls.isEmpty else { return }
        let generation = loadGeneration
        Task { [weak self] in
            guard let self, self.loadGeneration == generation else { return }
            try? await self.registerFontsInternal(urls: urls)
        }
    }

    /// Slices the requested normalized `[windowStartMs, windowEndMs]` window from `engine.audioPeaks`
    /// if peaks are already ready for the active audio stream, honoring non-zero `startTime` PTS offset.
    func sliceActiveAudioPeaks(
        windowStartMs: Int,
        windowEndMs: Int,
        bucketCount: Int = AudioWaveformExtractor.defaultBucketCount
    ) -> AudioWaveformWindow? {
        guard !isPreviewMode, let peaks = engine.audioPeaks, !peaks.buckets.isEmpty else { return nil }
        if let selectedID = selectedAudioTrackID, peaks.trackIndex != selectedID, peaks.trackIndex != selectedAudioTrackOrdinal {
            return nil
        }
        return PsychoFrameWaveformSlicer.sliceWindow(
            from: peaks,
            probeStartTime: probeResult?.startTime,
            mediaDurationMs: durationMs > 0 ? durationMs : nil,
            windowStartMs: windowStartMs,
            windowEndMs: windowEndMs,
            bucketCount: bucketCount
        )
    }

    // MARK: - 12-20b-2 BT.2390 HDR-Aware Frame Color Sampling

    /// Samples the currently shown video frame at normalized `[0.0, 1.0]` display coordinates using
    /// `PsychoFrameController.sampleCurrentFrameColor(at:options:)` on an independent decode cursor,
    /// without disrupting playback state.
    func sampleCurrentFrameColor(
        at normalizedPoint: CGPoint,
        radius: SubtitleColorSampleRadius = .average3x3,
        samplingSpace: SubtitleColorSamplingSpace = .renderedOutput,
        averagingMode: SubtitleColorAveragingMode = .linearLight
    ) async throws -> SampledSubtitleColor {
        let clamped = CGPoint(
            x: min(1.0, max(0.0, normalizedPoint.x.isFinite ? normalizedPoint.x : 0.5)),
            y: min(1.0, max(0.0, normalizedPoint.y.isFinite ? normalizedPoint.y : 0.5))
        )
        if isPreviewMode {
            // Deterministic synthetic sample in snapshot/preview mode (zero media I/O).
            return SampledSubtitleColor(
                srgbHex: "#F4D03F",
                assHex: "&H003FD0F4",
                luminanceNits: 245.0,
                isClipped: false,
                isOutOfGamut: false,
                isHDRSource: true,
                sampleRadius: radius,
                samplingSpace: samplingSpace,
                averagingMode: averagingMode,
                normalizedX: clamped.x,
                normalizedY: clamped.y
            )
        }
        let options = HDRColorSamplingAdapter.makeOptions(
            radius: radius,
            samplingSpace: samplingSpace,
            averagingMode: averagingMode,
            colorOverride: engine.colorOverride
        )
        let sampled = try await engine.sampleCurrentFrameColor(at: clamped, options: options)
        return HDRColorSamplingAdapter.convert(sampled)
    }

    /// Off-clock static frame color sampling via `PsychoFrameTools.sampleFrameColor(source:at:normalizedPoint:options:)`.
    nonisolated static func sampleFrameColor(
        source: MediaSource,
        atMs timestampMs: Int,
        normalizedPoint: CGPoint,
        radius: SubtitleColorSampleRadius = .average3x3,
        samplingSpace: SubtitleColorSamplingSpace = .renderedOutput,
        averagingMode: SubtitleColorAveragingMode = .linearLight,
        colorOverride: ColorOverride? = nil
    ) async throws -> SampledSubtitleColor {
        let clamped = CGPoint(
            x: min(1.0, max(0.0, normalizedPoint.x.isFinite ? normalizedPoint.x : 0.5)),
            y: min(1.0, max(0.0, normalizedPoint.y.isFinite ? normalizedPoint.y : 0.5))
        )
        let options = HDRColorSamplingAdapter.makeOptions(
            radius: radius,
            samplingSpace: samplingSpace,
            averagingMode: averagingMode,
            colorOverride: colorOverride
        )
        let target: FrameExtractionTarget = .pts(
            RationalTime(rawPTS: Int64(max(0, timestampMs)), timebase: Rational(1, 1_000))
        )
        let sampled = try await PsychoFrameTools.sampleFrameColor(
            source: source,
            at: target,
            normalizedPoint: clamped,
            options: options
        )
        return HDRColorSamplingAdapter.convert(sampled)
    }

    // MARK: - Internal Helpers

    static func playbackMessage(for error: any Error) -> String {
        guard let error = error as? PsychoFrameError else { return error.localizedDescription }
        switch error {
        case .invalidBDMVFolder:
            return "Invalid Blu-ray folder. Choose a decrypted disc root containing BDMV/, a BDMV folder, or a .mpls playlist."
        case .bdmvPlaylistNotFound(let id):
            return "Blu-ray playlist \(String(format: "%05d", id)).mpls (playlist \(id)) is missing or has no playable clips."
        case .encryptedBDMV:
            return "Encrypted Blu-ray disc or clip detected. Multi Lock-on System only opens decrypted BDMV folders."
        case .bdmvReadFailed:
            return "Couldn’t read the Blu-ray playlist or transport clips. Verify the BDMV folder is decrypted and readable."
        case .bdmvAngleOutOfRange(let requested, let available):
            return "Blu-ray angle \(requested) is out of range (playlist has \(available) \(available == 1 ? "angle" : "angles"))."
        case .bdmvChapterRangeInvalid(let requested, let available):
            return "Blu-ray chapter range \(requested.lowerBound)–\(requested.upperBound) is invalid (playlist has \(available) \(available == 1 ? "chapter" : "chapters"))."
        case .dvdUnsupportedInBuildFlavor, .invalidDVDFolder, .dvdEncryptedRequiresCSS,
             .dvdTitleOutOfRange, .dvdAngleOutOfRange, .dvdChapterRangeInvalid, .dvdReadFailed:
            return error.localizedDescription
        }
    }

    /// Waits until a frame step or a pause has happened. Only then does the clock know about it.
    func settle() async {
        // A step that comes after this is one of its own.
        waitingStep = nil
        await transportTask?.value
    }

    private func runTransport(isStep: Bool = false, _ action: @escaping @MainActor () async throws -> Void) {
        let previous = transportTask
        if !isStep || !isStepping { previous?.cancel() }
        isStepping = isStep
        waitingStep = nil
        transportCount += 1
        isTransporting = true
        transportTask = Task { [weak self, count = transportCount] in
            await previous?.value
            guard let self else { return }
            defer { if transportCount == count { isTransporting = false } }
            guard !Task.isCancelled else { return }
            do {
                try await action()
            } catch is CancellationError {
                return
            } catch {
                self.statusNote = Self.playbackMessage(for: error)
            }
        }
    }

    private func syncAudioTracks(from probe: MediaProbeResult) {
        let selectedStream = engine.tracks?.selectedAudio ?? probe.audioTracks.first?.streamIndex
        let controllerAudioByID = Dictionary(
            (engine.tracks?.audio ?? []).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let mapped: [PlayerAudioTrack] = probe.audioTracks.enumerated().map { ordinal, track in
            let liveTrack = controllerAudioByID[track.streamIndex]
            let resolvedLanguage = Self.nonEmptyTrimmed(liveTrack?.language)
                ?? Self.nonEmptyTrimmed(track.languageCode)
                ?? ""
            let resolvedTitle = Self.nonEmptyTrimmed(liveTrack?.title)
                ?? Self.nonEmptyTrimmed(track.title)
                ?? ""
            let resolvedChannels = liveTrack?.channels ?? track.channels
            let resolvedLayout = Self.nonEmptyTrimmed(liveTrack?.channelLayout)
                ?? Self.nonEmptyTrimmed(track.channelLayout)
            return PlayerAudioTrack(
                id: track.streamIndex,
                orderIndex: ordinal,
                title: resolvedTitle,
                language: resolvedLanguage,
                codec: track.codec,
                channels: resolvedChannels,
                channelLayout: resolvedLayout,
                isSelected: track.streamIndex == selectedStream
            )
        }
        audioTracks = mapped
        selectedAudioTrackID = selectedStream
        selectedAudioTrackOrdinal = mapped.first(where: { $0.id == selectedStream })?.orderIndex ?? 0
    }

    private nonisolated static func nonEmptyTrimmed(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private func scheduleFontRegistration(assText: String, generation: UInt64) {
        fontTask?.cancel()
        let videoURL = loadedVideoURL
        let extraDirs = pendingFontDirectories
        fontTask = Task { [weak self] in
            guard let self else { return }
            do {
                let inspected = try await ASSFontInspector.inspect(ass: assText)
                try Task.checkCancellation()
                var candidateURLs = inspected.compactMap(\.fileURL)
                if let videoURL {
                    let projectFonts = await Self.discoverValidatedProjectFonts(
                        videoURL: videoURL,
                        extraDirectories: extraDirs
                    )
                    candidateURLs.append(contentsOf: projectFonts)
                }
                try Task.checkCancellation()
                guard self.loadGeneration == generation else { return }
                try await self.registerFontsInternal(urls: candidateURLs)
            } catch is CancellationError {
                return
            } catch {
                // Non-fatal: playback still renders with fallback fonts.
            }
        }
    }

    private func registerFontsInternal(urls: [URL]) async throws {
        var newURLs: [URL] = []
        for url in urls {
            let standardized = url.standardizedFileURL
            guard !registeredFontURLs.contains(standardized),
                  MKVMuxer.validatedFont(standardized.path) != nil
            else { continue }
            registeredFontURLs.insert(standardized)
            newURLs.append(standardized)
        }
        guard !newURLs.isEmpty else { return }
        try await engine.registerFonts(newURLs.map { .fileURL($0) })
    }

    @concurrent
    private nonisolated static func discoverValidatedProjectFonts(
        videoURL: URL,
        extraDirectories: [URL]
    ) async -> [URL] {
        var searchDirs: [URL] = [videoURL.deletingLastPathComponent()]
        searchDirs.append(contentsOf: extraDirectories)

        var seenDirs: Set<String> = []
        var fontURLs: [URL] = []
        let fm = FileManager.default

        func scan(_ directory: URL) {
            let key = directory.standardizedFileURL.path
            guard seenDirs.insert(key).inserted else { return }
            guard let items = try? fm.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { return }
            for item in items {
                if Task.isCancelled { return }
                let ext = item.pathExtension.lowercased()
                if ["ttf", "otf", "ttc", "woff", "woff2"].contains(ext),
                   let validPath = MKVMuxer.validatedFont(item.path)
                {
                    fontURLs.append(URL(fileURLWithPath: validPath))
                }
            }
        }

        for dir in searchDirs {
            if Task.isCancelled { break }
            scan(dir)
            for sub in ["fonts", "Fonts"] {
                let candidate = dir.appending(path: sub, directoryHint: .isDirectory)
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: candidate.path, isDirectory: &isDir), isDir.boolValue {
                    scan(candidate)
                }
            }
        }
        return fontURLs
    }

    // MARK: - Color Matrix Analysis

    nonisolated static func parseASSYCbCrMatrix(from assText: String) -> String? {
        var inScriptInfo = false
        for rawLine in assText.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("[") {
                inScriptInfo = line.lowercased() == "[script info]"
                continue
            }
            guard inScriptInfo else { continue }
            if line.lowercased().hasPrefix("ycbcr matrix:") {
                let value = line.dropFirst("ycbcr matrix:".count).trimmingCharacters(in: .whitespaces)
                return value.isEmpty ? nil : value
            }
        }
        return nil
    }

    nonisolated static func detectMatrixMismatch(
        assMatrixHeader: String?,
        videoColor: ColorMetadata?
    ) -> ASSMatrixMismatch? {
        guard let assMatrixHeader, let videoColor else { return nil }
        let assNorm = normalizeMatrixFamily(assMatrixHeader)
        let videoNorm = normalizeMatrixFamily(videoColor.yCbCrMatrix ?? "")
        guard let assNorm, let videoNorm, assNorm != videoNorm else { return nil }
        return ASSMatrixMismatch(scriptMatrix: assNorm, videoMatrix: videoNorm)
    }

    private nonisolated static func normalizeMatrixFamily(_ raw: String) -> String? {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty, lower != "none", lower != "unknown", lower != "unspecified" else {
            return nil
        }
        if lower.contains("601") || lower.contains("170m") || lower.contains("470bg") {
            return "BT.601"
        }
        if lower.contains("709") {
            return "BT.709"
        }
        if lower.contains("2020") {
            return "BT.2020"
        }
        if lower.contains("240m") {
            return "SMPTE 240M"
        }
        return nil
    }
}

/// Pure adapter bridging `MultiLockOnSystemKit`'s HDR color sampling types to `PsychoFrame v0.4.2`.
enum HDRColorSamplingAdapter {
    nonisolated static func makeOptions(
        radius: SubtitleColorSampleRadius = .average3x3,
        samplingSpace: SubtitleColorSamplingSpace = .renderedOutput,
        averagingMode: SubtitleColorAveragingMode = .linearLight,
        colorOverride: ColorOverride? = nil
    ) -> ColorSampleOptions {
        let pfRadius: ColorSampleRadius = switch radius {
        case .point1x1: .point1x1
        case .average3x3: .average3x3
        case .average5x5: .average5x5
        }
        let pfSpace: ColorSamplingSpace = switch samplingSpace {
        case .renderedOutput: .renderedOutput
        case .sourceEncoded: .sourceEncoded
        }
        let pfMode: ColorAveragingMode = switch averagingMode {
        case .linearLight: .linearLight
        case .encodedValues: .encodedValues
        }
        return ColorSampleOptions(
            radius: pfRadius,
            samplingSpace: pfSpace,
            averagingMode: pfMode,
            colorOverride: colorOverride
        )
    }

    nonisolated static func convert(_ sampled: SampledFrameColor) -> SampledSubtitleColor {
        let radius: SubtitleColorSampleRadius = switch sampled.sampleRadius {
        case .point1x1: .point1x1
        case .average3x3: .average3x3
        case .average5x5: .average5x5
        }
        let space: SubtitleColorSamplingSpace = switch sampled.samplingSpace {
        case .renderedOutput: .renderedOutput
        case .sourceEncoded: .sourceEncoded
        }
        let mode: SubtitleColorAveragingMode = switch sampled.averagingMode {
        case .linearLight: .linearLight
        case .encodedValues: .encodedValues
        }
        let effective = sampled.colorProvenance.effective
        let isHDR = HDRColorSamplingSupport.isHDRTransferFunction(effective.transferFunction)
        let summary = HDRColorSamplingSupport.formatProvenanceSummary(
            isHDRSource: isHDR,
            luminanceNits: sampled.luminanceNits,
            primaries: effective.primaries,
            yCbCrMatrix: effective.yCbCrMatrix
        )
        return SampledSubtitleColor(
            srgbHex: sampled.sdrReferenceSRGB.hex,
            assHex: sampled.sdrReferenceSRGB.ass,
            luminanceNits: sampled.luminanceNits,
            isClipped: sampled.isClipped,
            isOutOfGamut: sampled.isOutOfGamut,
            isHDRSource: isHDR,
            colorProvenanceSummary: summary,
            sampleRadius: radius,
            samplingSpace: space,
            averagingMode: mode,
            normalizedX: sampled.normalizedPoint.x,
            normalizedY: sampled.normalizedPoint.y
        )
    }

    /// Headless off-clock adapter over an owned `SoftwareVideoFrame`.
    nonisolated static func sampleFrameColor(
        in frame: SoftwareVideoFrame,
        at normalizedPoint: CGPoint,
        radius: SubtitleColorSampleRadius = .average3x3,
        samplingSpace: SubtitleColorSamplingSpace = .renderedOutput,
        averagingMode: SubtitleColorAveragingMode = .linearLight,
        colorOverride: ColorOverride? = nil
    ) throws -> SampledSubtitleColor {
        let options = makeOptions(
            radius: radius,
            samplingSpace: samplingSpace,
            averagingMode: averagingMode,
            colorOverride: colorOverride
        )
        let sampled = try PsychoFrameTools.sampleFrameColor(in: frame, at: normalizedPoint, options: options)
        return convert(sampled)
    }
}
