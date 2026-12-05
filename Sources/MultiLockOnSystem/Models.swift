import CoreGraphics
import Foundation
import MultiLockOnSystemKit
import SwiftData

/// Job lifecycle status persisted as raw string in SwiftData.
enum JobStatus: String, CaseIterable, Codable, Sendable {
    case queued
    case extracting
    case completed
    case failed

    var title: String {
        switch self {
        case .queued: "Queued"
        case .extracting: "Extracting"
        case .completed: "Completed"
        case .failed: "Failed"
        }
    }

    var symbol: String {
        switch self {
        case .queued: "clock"
        case .extracting: "arrow.trianglehead.2.clockwise"
        case .completed: "checkmark.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        }
    }
}

@Model
final class ExtractionJob {
    var uid: UUID = UUID()
    var title: String = ""
    var sourcePath: String = ""
    var statusRaw: String = JobStatus.queued.rawValue
    var selectedAudioTrackIndex: Int = 0
    var selectedAudioTrackLabel: String = "Track 1 — Japanese (jpn), AAC 2.0"
    var isAudioTrackManuallyPinned: Bool = false
    var probedAudioTracksJSON: String = "[]"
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
    var createdAt: Date = Date.now

    var status: JobStatus {
        get { JobStatus(rawValue: statusRaw) ?? .queued }
        set { statusRaw = newValue.rawValue }
    }

    var staleStages: Set<PipelineStage> {
        get {
            Set(
                staleStagesRaw
                    .split(separator: "|")
                    .compactMap { PipelineStage(rawValue: String($0)) }
            )
        }
        set {
            let ordered = PipelineStage.allCases.filter { newValue.contains($0) }.map(\.rawValue)
            staleStagesRaw = ordered.joined(separator: "|")
        }
    }

    func markStagesStale(_ stages: [PipelineStage]) {
        var next = staleStages
        for stage in stages {
            next.insert(stage)
        }
        staleStages = next
    }

    var staleStagesSummary: String? {
        let active = PipelineStage.allCases.filter { staleStages.contains($0) }
        guard !active.isEmpty else { return nil }
        let labels = active.map { stage -> String in
            switch stage {
            case .stage1CueDetection: "1"
            case .stage15AudioSTT: "1.5"
            case .stage2VisionOCR: "2"
            case .stage25Enrichment: "2.5"
            case .stage35TranslationQA: "3.5"
            }
        }
        return "Stale cache: Stage \(labels.joined(separator: ", "))"
    }

    var probedAudioTracks: [AudioTrackInfo] {
        get {
            guard let data = probedAudioTracksJSON.data(using: .utf8),
                  let tracks = try? JSONDecoder().decode([AudioTrackInfo].self, from: data)
            else { return [] }
            return tracks
        }
        set {
            if let data = try? JSONEncoder().encode(newValue),
               let json = String(data: data, encoding: .utf8)
            {
                probedAudioTracksJSON = json
            }
        }
    }

    var probedMediaInfo: ProbedMediaInfo {
        ProbedMediaInfo(
            videoCodec: videoCodec,
            width: videoWidth,
            height: videoHeight,
            sampleAspectRatio: sampleAspectRatio,
            displayAspectRatio: displayAspectRatio,
            frameRate: frameRate,
            durationSeconds: durationSeconds,
            audioTracks: probedAudioTracks
        )
    }

    func applyProbedInfo(_ info: ProbedMediaInfo, preferredLanguage: String?) {
        videoCodec = info.videoCodec
        videoWidth = info.width
        videoHeight = info.height
        sampleAspectRatio = info.sampleAspectRatio
        displayAspectRatio = info.displayAspectRatio
        videoResolution = info.resolutionSummary
        frameRate = info.frameRate
        durationSeconds = info.durationSeconds
        probedAudioTracks = info.audioTracks

        if !isAudioTrackManuallyPinned {
            let bestIndex = FFprobeParser.recommendedAudioTrackIndex(
                in: info.audioTracks,
                preferredLanguage: preferredLanguage
            )
            selectedAudioTrackIndex = bestIndex
        }
        if let selected = info.audioTracks.first(where: { $0.audioIndex == selectedAudioTrackIndex }) {
            selectedAudioTrackLabel = selected.displayLabel
        } else if let first = info.audioTracks.first {
            selectedAudioTrackIndex = first.audioIndex
            selectedAudioTrackLabel = first.displayLabel
        } else {
            selectedAudioTrackIndex = 0
            selectedAudioTrackLabel = "No Audio Track"
        }
    }

    init(
        uid: UUID = UUID(),
        title: String,
        sourcePath: String,
        status: JobStatus = .queued,
        selectedAudioTrackIndex: Int = 0,
        selectedAudioTrackLabel: String = "Track 1 — Japanese (jpn), AAC 2.0",
        isAudioTrackManuallyPinned: Bool = false,
        probedAudioTracks: [AudioTrackInfo] = [],
        presetUID: UUID? = nil,
        presetName: String = "Default",
        cueCount: Int = 0,
        flaggedCount: Int = 0,
        durationSeconds: Double = 0,
        videoCodec: String = "hevc",
        videoWidth: Int = 1920,
        videoHeight: Int = 1080,
        sampleAspectRatio: String = "1:1",
        displayAspectRatio: String = "16:9",
        frameRate: Double = 23.976
    ) {
        self.uid = uid
        self.title = title
        self.sourcePath = sourcePath
        self.statusRaw = status.rawValue
        self.selectedAudioTrackIndex = selectedAudioTrackIndex
        self.selectedAudioTrackLabel = selectedAudioTrackLabel
        self.isAudioTrackManuallyPinned = isAudioTrackManuallyPinned
        self.presetUID = presetUID
        self.presetName = presetName
        self.cueCount = cueCount
        self.flaggedCount = flaggedCount
        self.durationSeconds = durationSeconds
        self.videoCodec = videoCodec
        self.videoWidth = videoWidth
        self.videoHeight = videoHeight
        self.sampleAspectRatio = sampleAspectRatio
        self.displayAspectRatio = displayAspectRatio
        self.videoResolution = "\(videoWidth)×\(videoHeight)"
        self.frameRate = frameRate
        if let data = try? JSONEncoder().encode(probedAudioTracks),
           let json = String(data: data, encoding: .utf8)
        {
            self.probedAudioTracksJSON = json
        }
    }
}

@Model
final class SubtitleCue {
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
    var isMissingLineProbe: Bool = false
    var isVerified: Bool = false
    var flagReasonsRaw: String = ""
    var sttOriginal: String = ""
    var sttRomanized: String = ""
    var sttEnglish: String = ""
    var qaNote: String = ""

    var flagReasons: [String] {
        flagReasonsRaw.split(separator: "|").map(String.init).filter { !$0.isEmpty }
    }

    var isFlagged: Bool {
        !isVerified && !isNoise && (!flagReasons.isEmpty || isMissingLineProbe || !qaNote.isEmpty)
    }

    var formattedTimeRange: String {
        "\(Self.formatMs(startMs)) → \(Self.formatMs(endMs))"
    }

    static func formatMs(_ ms: Int) -> String {
        let clamped = max(0, ms)
        let hours = clamped / 3_600_000
        let minutes = (clamped % 3_600_000) / 60_000
        let seconds = (clamped % 60_000) / 1_000
        let millis = clamped % 1_000
        return String(format: "%02d:%02d:%02d.%03d", hours, minutes, seconds, millis)
    }

    init(
        uid: UUID = UUID(),
        jobUID: UUID,
        index: Int,
        startMs: Int,
        endMs: Int,
        zoneRaw: String = "bottom",
        engineAText: String,
        engineBText: String,
        editedText: String,
        isItalic: Bool = false,
        isDualSpeaker: Bool = false,
        secondaryText: String = "",
        isNoise: Bool = false,
        isMissingLineProbe: Bool = false,
        isVerified: Bool = false,
        flagReasons: [String] = [],
        sttOriginal: String = "",
        sttRomanized: String = "",
        sttEnglish: String = "",
        qaNote: String = ""
    ) {
        self.uid = uid
        self.jobUID = jobUID
        self.index = index
        self.startMs = startMs
        self.endMs = endMs
        self.zoneRaw = zoneRaw
        self.engineAText = engineAText
        self.engineBText = engineBText
        self.editedText = editedText
        self.isItalic = isItalic
        self.isDualSpeaker = isDualSpeaker
        self.secondaryText = secondaryText
        self.isNoise = isNoise
        self.isMissingLineProbe = isMissingLineProbe
        self.isVerified = isVerified
        self.flagReasonsRaw = flagReasons.joined(separator: "|")
        self.sttOriginal = sttOriginal
        self.sttRomanized = sttRomanized
        self.sttEnglish = sttEnglish
        self.qaNote = qaNote
    }
}

@Model
final class ShowPreset {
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
    var createdAt: Date = Date.now

    var bottomZone: NormalizedRect {
        get {
            guard !bottomZoneJSON.isEmpty,
                  let data = bottomZoneJSON.data(using: .utf8),
                  let rect = try? JSONDecoder().decode(NormalizedRect.self, from: data)
            else { return .defaultBottomZone }
            return rect.clamped()
        }
        set {
            let clamped = newValue.clamped()
            if let data = try? JSONEncoder().encode(clamped),
               let json = String(data: data, encoding: .utf8)
            {
                bottomZoneJSON = json
            }
        }
    }

    var topZone: NormalizedRect {
        get {
            guard !topZoneJSON.isEmpty,
                  let data = topZoneJSON.data(using: .utf8),
                  let rect = try? JSONDecoder().decode(NormalizedRect.self, from: data)
            else { return .defaultTopZone }
            return rect.clamped()
        }
        set {
            let clamped = newValue.clamped()
            if let data = try? JSONEncoder().encode(clamped),
               let json = String(data: data, encoding: .utf8)
            {
                topZoneJSON = json
            }
        }
    }

    var exclusionMasks: [ExclusionMask] {
        get {
            guard let data = exclusionMasksJSON.data(using: .utf8),
                  let masks = try? JSONDecoder().decode([ExclusionMask].self, from: data)
            else { return [] }
            return masks
        }
        set {
            exclusionMaskCount = newValue.count
            if let data = try? JSONEncoder().encode(newValue),
               let json = String(data: data, encoding: .utf8)
            {
                exclusionMasksJSON = json
            }
        }
    }

    var styleSamples: [StyleSampleReference] {
        get {
            guard let data = styleSamplesJSON.data(using: .utf8),
                  let samples = try? JSONDecoder().decode([StyleSampleReference].self, from: data)
            else { return [] }
            return samples
        }
        set {
            styleSampleCount = newValue.count
            if let data = try? JSONEncoder().encode(newValue),
               let json = String(data: data, encoding: .utf8)
            {
                styleSamplesJSON = json
            }
        }
    }

    var timingRules: TimingCleanupRules {
        get {
            guard !timingRulesJSON.isEmpty,
                  let data = timingRulesJSON.data(using: .utf8),
                  let rules = try? JSONDecoder().decode(TimingCleanupRules.self, from: data)
            else { return .default }
            return rules
        }
        set {
            if let data = try? JSONEncoder().encode(newValue),
               let json = String(data: data, encoding: .utf8)
            {
                timingRulesJSON = json
            }
        }
    }

    var glossaryEntries: [ShowGlossaryEntry] {
        get {
            if !glossaryEntriesJSON.isEmpty,
               let data = glossaryEntriesJSON.data(using: .utf8),
               let decoded = try? JSONDecoder().decode([ShowGlossaryEntry].self, from: data)
            {
                return decoded
            }
            return glossaryTerms.map { ShowGlossaryEntry(term: $0, readingOrAlias: "", category: "Term") }
        }
        set {
            glossaryTermsRaw = newValue
                .map { $0.term.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
            if let data = try? JSONEncoder().encode(newValue),
               let json = String(data: data, encoding: .utf8)
            {
                glossaryEntriesJSON = json
            }
        }
    }

    var glossaryTerms: [String] {
        glossaryTermsRaw.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    var snapshot: ShowPresetSnapshot {
        ShowPresetSnapshot(
            sourceLanguage: sourceLanguage,
            bottomZone: bottomZone,
            hasTopZone: hasTopZone,
            topZone: topZone,
            exclusionMasks: exclusionMasks,
            styleSampleFilenames: styleSamples.map(\.filename),
            timingRules: timingRules,
            glossaryEntries: glossaryEntries
        )
    }

    var glossaryHash: String {
        ShowPresetFingerprint.glossaryHash(entries: glossaryEntries)
    }

    var presetHash: String {
        ShowPresetFingerprint.presetHash(snapshot: snapshot)
    }

    init(
        uid: UUID = UUID(),
        name: String,
        sourceLanguage: String = "jpn",
        hasTopZone: Bool = false,
        bottomZone: NormalizedRect = .defaultBottomZone,
        topZone: NormalizedRect = .defaultTopZone,
        exclusionMasks: [ExclusionMask] = [],
        exclusionMaskCount: Int? = nil,
        styleSamples: [StyleSampleReference] = [],
        styleSampleCount: Int? = nil,
        timingRules: TimingCleanupRules = .default,
        glossaryEntries: [ShowGlossaryEntry]? = nil,
        glossaryTerms: [String] = []
    ) {
        self.uid = uid
        self.name = name
        self.sourceLanguage = sourceLanguage
        self.hasTopZone = hasTopZone
        if let data = try? JSONEncoder().encode(bottomZone.clamped()),
           let json = String(data: data, encoding: .utf8)
        {
            self.bottomZoneJSON = json
        }
        if let data = try? JSONEncoder().encode(topZone.clamped()),
           let json = String(data: data, encoding: .utf8)
        {
            self.topZoneJSON = json
        }
        if let data = try? JSONEncoder().encode(exclusionMasks),
           let json = String(data: data, encoding: .utf8)
        {
            self.exclusionMasksJSON = json
        }
        if let data = try? JSONEncoder().encode(styleSamples),
           let json = String(data: data, encoding: .utf8)
        {
            self.styleSamplesJSON = json
        }
        if let data = try? JSONEncoder().encode(timingRules),
           let json = String(data: data, encoding: .utf8)
        {
            self.timingRulesJSON = json
        }
        let resolvedEntries = glossaryEntries ?? glossaryTerms.map {
            ShowGlossaryEntry(term: $0, readingOrAlias: "", category: "Term")
        }
        if let data = try? JSONEncoder().encode(resolvedEntries),
           let json = String(data: data, encoding: .utf8)
        {
            self.glossaryEntriesJSON = json
        }
        self.exclusionMaskCount = exclusionMaskCount ?? exclusionMasks.count
        self.styleSampleCount = styleSampleCount ?? styleSamples.count
        self.glossaryTermsRaw = resolvedEntries
            .map { $0.term.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}

/// Four top-level sidebar pages. Snapshot mode walks through every case.
enum SidebarItem: String, CaseIterable, Identifiable {
    case captureQueue = "capture-queue"
    case flaggedReview = "flagged-review"
    case sttCompare = "stt-compare"
    case presetsGlossary = "presets-glossary"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .captureQueue: "Capture & Queue"
        case .flaggedReview: "Flagged Review"
        case .sttCompare: "STT Compare"
        case .presetsGlossary: "Presets & Glossary"
        }
    }

    var symbol: String {
        switch self {
        case .captureQueue: "film.stack"
        case .flaggedReview: "checklist.checked"
        case .sttCompare: "captions.bubble"
        case .presetsGlossary: "slider.horizontal.3"
        }
    }
}

/// Settings window tabs (⌘,). Snapshot mode walks through every case.
enum SettingsTab: String, CaseIterable, Identifiable {
    case dependencies = "dependencies"
    case engines = "engines"
    case appearance = "appearance"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dependencies: "Dependencies"
        case .engines: "Engines & Pipeline"
        case .appearance: "Appearance"
        }
    }

    var symbol: String {
        switch self {
        case .dependencies: "shippingbox"
        case .engines: "cpu"
        case .appearance: "paintpalette"
        }
    }
}

/// Observable mirror for SwiftUI `Commands`, which do not reliably observe `@Observable` models.
@MainActor
final class MenuState: ObservableObject {
    static let shared = MenuState()

    @Published private(set) var hasSelectedJob: Bool = false
    @Published private(set) var hasSelectedCue: Bool = false
    @Published private(set) var hasAnyCues: Bool = false
    @Published private(set) var isExtracting: Bool = false
    @Published private(set) var textScale: Double = 1.0
    @Published private(set) var activePreset: PipelinePreset = .maxAccuracy

    func update(
        hasSelectedJob: Bool,
        hasSelectedCue: Bool,
        hasAnyCues: Bool,
        isExtracting: Bool,
        textScale: Double,
        activePreset: PipelinePreset
    ) {
        if self.hasSelectedJob != hasSelectedJob { self.hasSelectedJob = hasSelectedJob }
        if self.hasSelectedCue != hasSelectedCue { self.hasSelectedCue = hasSelectedCue }
        if self.hasAnyCues != hasAnyCues { self.hasAnyCues = hasAnyCues }
        if self.isExtracting != isExtracting { self.isExtracting = isExtracting }
        if self.textScale != textScale { self.textScale = textScale }
        if self.activePreset != activePreset { self.activePreset = activePreset }
    }
}

/// App-wide state shared across the main window, inspector, menus, and Settings.
@Observable
final class AppModel {
    let container: ModelContainer
    let dependencies = DependencyManager()
    let workerSync = WorkerSyncService()
    let modelCache = ModelCacheManager()
    let engines = EngineManager()
    let frameScrubber = FrameScrubberController()

    var sidebar: SidebarItem? = .captureQueue
    var showKitGallery: Bool = ProcessInfo.processInfo.environment["APP_KIT_GALLERY"] == "1"
    var selectedJobUID: UUID? { didSet { syncMenuState() } }
    var selectedCueUID: UUID? { didSet { syncMenuState() } }
    var selectedPresetUID: UUID?
    var selectedOverlayRegion: OverlayRegionSelection = .bottomZone
    var scrubTimestampByJob: [UUID: Double] = [:]
    var searchText: String = ""
    var showInspector: Bool = false
    var isProbingVideo: Bool = false
    var probeErrorMessage: String? = nil
    var addVideoTriggerCount: Int = 0
    var isExtracting: Bool = false {
        didSet {
            AppIconController.shared.isExtracting = isExtracting
            syncMenuState()
        }
    }
    var textScale: Double = 1.0 { didSet { syncMenuState() } }

    /// Remembers the last Settings tab outside test/snapshot runs.
    var settingsTab: SettingsTab = SettingsTab(
        rawValue: UserDefaults.standard.string(forKey: "settings.tab") ?? ""
    ) ?? .dependencies {
        didSet {
            if !Store.isOverridden {
                UserDefaults.standard.set(settingsTab.rawValue, forKey: "settings.tab")
            }
        }
    }
    var settingsScrollTarget: String? = nil

    init(container: ModelContainer) {
        self.container = container
        self.engines.onConfigurationChanged = { [weak self] in
            self?.syncMenuState()
        }
        self.modelCache.onBudgetChanged = { [weak self] in
            guard let self else { return }
            self.engines.syncLocalOfflineDefaultForBudget(self.modelCache.effectiveBudgetGB)
        }
        syncMenuState()
    }

    /// Evaluates live workspace readiness for the active Pipeline Preset across external tools
    /// and required modular Python worker extras.
    func activeReadinessSummary() -> ReadinessSummary {
        let preset = engines.activePreset
        let requiredTools = EngineRegistry.requiredTools(for: engines.configuration)
        let requiredExtras = EngineRegistry.requiredExtras(for: engines.configuration)
        let missingExtras = requiredExtras
            .subtracting(workerSync.installedExtras)
            .sorted()
            .map { "\($0.shortName) extra" }

        return dependencies.readinessSummary(
            presetName: preset.title,
            requiredTools: requiredTools,
            missingExtras: missingExtras
        )
    }

    func fetchJobs() -> [ExtractionJob] {
        let descriptor = FetchDescriptor<ExtractionJob>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        return (try? container.mainContext.fetch(descriptor)) ?? []
    }

    func fetchCues() -> [SubtitleCue] {
        let descriptor = FetchDescriptor<SubtitleCue>(sortBy: [SortDescriptor(\.index, order: .forward)])
        return (try? container.mainContext.fetch(descriptor)) ?? []
    }

    func fetchPresets() -> [ShowPreset] {
        let descriptor = FetchDescriptor<ShowPreset>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        return (try? container.mainContext.fetch(descriptor)) ?? []
    }

    func requestAddVideoPanel() {
        sidebar = .captureQueue
        addVideoTriggerCount += 1
    }

    /// Returns the in-memory scrub timestamp for a job without mutating SwiftData during drags.
    func scrubTimestamp(for job: ExtractionJob) -> Double {
        if let stored = scrubTimestampByJob[job.uid] {
            return FFmpegFrameCommand.clampTimestamp(stored, duration: job.durationSeconds)
        }
        let defaultPos = job.durationSeconds > 10 ? min(15.0, job.durationSeconds * 0.1) : 0
        return FFmpegFrameCommand.clampTimestamp(defaultPos, duration: job.durationSeconds)
    }

    /// Scrubs `job` to `seconds`, cancelling any stale in-flight `ffmpeg` frame request immediately.
    func scrubJob(_ job: ExtractionJob, to seconds: Double, isDragging: Bool = false) {
        let clamped = FFmpegFrameCommand.clampTimestamp(seconds, duration: job.durationSeconds)
        scrubTimestampByJob[job.uid] = clamped
        frameScrubber.requestFrame(
            jobUID: job.uid,
            jobTitle: job.title,
            videoPath: job.sourcePath,
            timestamp: clamped,
            duration: job.durationSeconds,
            displayAspectRatio: job.probedMediaInfo.displayAspectRatioValue,
            ffmpegPath: dependencies.probes[.ffmpeg]?.executablePath,
            coalesceNanoseconds: isDragging ? 24_000_000 : 0
        )
    }

    /// Steps the given job forward or backward by `deltaFrames` using exact probed FPS math.
    func stepJob(_ job: ExtractionJob, deltaFrames: Int) {
        let current = scrubTimestamp(for: job)
        let target = FFmpegFrameCommand.stepFrame(
            from: current,
            deltaFrames: deltaFrames,
            fps: job.frameRate,
            duration: job.durationSeconds
        )
        scrubJob(job, to: target, isDragging: false)
    }

    /// Steps the given job forward or backward by `deltaSeconds`.
    func stepJob(_ job: ExtractionJob, deltaSeconds: Double) {
        let current = scrubTimestamp(for: job)
        let target = FFmpegFrameCommand.stepSeconds(
            from: current,
            deltaSeconds: deltaSeconds,
            duration: job.durationSeconds
        )
        scrubJob(job, to: target, isDragging: false)
    }

    /// Ensures the active frame preview is loaded for `job` if not already decoded for it.
    func ensureFrameLoaded(for job: ExtractionJob) {
        let timestamp = scrubTimestamp(for: job)
        if frameScrubber.currentJobUID == job.uid,
           frameScrubber.currentFrame != nil,
           abs(frameScrubber.renderedTimestamp - timestamp) < 0.001
        {
            return
        }
        scrubJob(job, to: timestamp, isDragging: false)
    }

    /// Adds one or more video files to the Queue, probes streams via `ffprobe` off the main actor,
    /// and auto-matches the Audio Track to the active Show Preset's `sourceLanguage`.
    @discardableResult
    func importVideos(urls: [URL], undoManager: UndoManager? = nil) async -> [UUID] {
        let supportedExts: Set<String> = ["mkv", "mp4", "mov", "m4v", "ts", "webm", "avi"]
        let validURLs = urls.filter { supportedExts.contains($0.pathExtension.lowercased()) }
        guard !validURLs.isEmpty else { return [] }

        probeErrorMessage = nil
        isProbingVideo = true
        defer { isProbingVideo = false }

        let presets = fetchPresets()
        let activePreset = presets.first(where: { $0.uid == selectedPresetUID }) ?? presets.first
        let ffprobePath = dependencies.probes[.ffprobe]?.executablePath

        var created: [ExtractionJob] = []
        for url in validURLs {
            let job = ExtractionJob(
                title: url.lastPathComponent,
                sourcePath: url.path,
                status: .queued,
                presetUID: activePreset?.uid,
                presetName: activePreset?.name ?? "Default"
            )

            if let ffprobePath {
                do {
                    let info = try await MediaProbeService.probe(videoURL: url, ffprobePath: ffprobePath)
                    job.applyProbedInfo(info, preferredLanguage: activePreset?.sourceLanguage)
                } catch {
                    probeErrorMessage = "Could not probe \(url.lastPathComponent): \(error.localizedDescription)"
                }
            } else {
                probeErrorMessage = "Install or locate ffprobe in Settings > Dependencies to inspect video and audio tracks."
            }

            container.mainContext.insert(job)
            created.append(job)
        }

        try? container.mainContext.save()
        if let last = created.last {
            selectedJobUID = last.uid
        }
        syncMenuState()

        let addedUIDs = created.map(\.uid)
        if !addedUIDs.isEmpty {
            undoManager?.registerUndo(withTarget: self) { model in
                for uid in addedUIDs {
                    model.deleteJob(uid: uid)
                }
            }
            undoManager?.setActionName(addedUIDs.count == 1 ? "Add Video" : "Add \(addedUIDs.count) Videos")
        }
        return addedUIDs
    }

    func deleteJob(uid: UUID) {
        guard let job = fetchJobs().first(where: { $0.uid == uid }) else { return }
        if frameScrubber.currentJobUID == uid {
            frameScrubber.cancelAll()
        }
        scrubTimestampByJob.removeValue(forKey: uid)
        container.mainContext.delete(job)
        try? container.mainContext.save()
        if selectedJobUID == uid {
            selectedJobUID = fetchJobs().first?.uid
        }
        syncMenuState()
    }

    func selectAudioTrack(
        _ audioIndex: Int,
        for jobUID: UUID,
        manualPin: Bool,
        undoManager: UndoManager? = nil
    ) {
        guard let job = fetchJobs().first(where: { $0.uid == jobUID }) else { return }
        let prevIndex = job.selectedAudioTrackIndex
        let prevPinned = job.isAudioTrackManuallyPinned
        guard prevIndex != audioIndex || prevPinned != manualPin else { return }

        job.selectedAudioTrackIndex = audioIndex
        job.isAudioTrackManuallyPinned = manualPin
        if let track = job.probedAudioTracks.first(where: { $0.audioIndex == audioIndex }) {
            job.selectedAudioTrackLabel = track.displayLabel
        }
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { model in
            model.selectAudioTrack(prevIndex, for: jobUID, manualPin: prevPinned, undoManager: undoManager)
        }
        undoManager?.setActionName(manualPin ? "Select Audio Track" : "Auto-Match Audio Track")
    }

    func assignPreset(_ preset: ShowPreset, to jobUID: UUID, undoManager: UndoManager? = nil) {
        guard let job = fetchJobs().first(where: { $0.uid == jobUID }) else { return }
        let prevPresetUID = job.presetUID
        let prevPresetName = job.presetName
        let prevTrackIndex = job.selectedAudioTrackIndex
        let prevTrackLabel = job.selectedAudioTrackLabel

        job.presetUID = preset.uid
        job.presetName = preset.name
        if !job.isAudioTrackManuallyPinned, !job.probedAudioTracks.isEmpty {
            let best = FFprobeParser.recommendedAudioTrackIndex(
                in: job.probedAudioTracks,
                preferredLanguage: preset.sourceLanguage
            )
            job.selectedAudioTrackIndex = best
            if let track = job.probedAudioTracks.first(where: { $0.audioIndex == best }) {
                job.selectedAudioTrackLabel = track.displayLabel
            }
        }
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { model in
            guard let target = model.fetchJobs().first(where: { $0.uid == jobUID }) else { return }
            target.presetUID = prevPresetUID
            target.presetName = prevPresetName
            target.selectedAudioTrackIndex = prevTrackIndex
            target.selectedAudioTrackLabel = prevTrackLabel
            try? model.container.mainContext.save()
        }
        undoManager?.setActionName("Assign Show Preset")
    }

    /// Re-evaluates auto-matched audio tracks on every unpinned job using a Show Preset
    /// whenever that preset's `sourceLanguage` changes.
    func updatePresetSourceLanguage(
        _ newLanguage: String,
        for presetUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let previous = preset.sourceLanguage
        guard previous != newLanguage else { return }
        preset.sourceLanguage = newLanguage

        for job in fetchJobs() where (job.presetUID == presetUID || job.presetName == preset.name) && !job.isAudioTrackManuallyPinned {
            guard !job.probedAudioTracks.isEmpty else { continue }
            let best = FFprobeParser.recommendedAudioTrackIndex(
                in: job.probedAudioTracks,
                preferredLanguage: newLanguage
            )
            job.selectedAudioTrackIndex = best
            if let track = job.probedAudioTracks.first(where: { $0.audioIndex == best }) {
                job.selectedAudioTrackLabel = track.displayLabel
            }
        }
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { model in
            model.updatePresetSourceLanguage(previous, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Change Source Language")
    }

    func addPreset(name: String = "New Show Preset", undoManager: UndoManager? = nil) {
        let preset = ShowPreset(name: name, sourceLanguage: "jpn")
        container.mainContext.insert(preset)
        try? container.mainContext.save()
        selectedPresetUID = preset.uid

        let uid = preset.uid
        undoManager?.registerUndo(withTarget: self) { model in
            model.deletePreset(uid: uid, undoManager: undoManager)
        }
        undoManager?.setActionName("New Show Preset")
    }

    func deletePreset(uid: UUID, undoManager: UndoManager? = nil) {
        guard let preset = fetchPresets().first(where: { $0.uid == uid }) else { return }
        let snapshotName = preset.name
        let snapshotLang = preset.sourceLanguage
        let snapshotTop = preset.hasTopZone
        let snapshotBottomZone = preset.bottomZone
        let snapshotTopZone = preset.topZone
        let snapshotMasks = preset.exclusionMasks
        let snapshotSamples = preset.styleSamples
        let snapshotTiming = preset.timingRules
        let snapshotGlossaryEntries = preset.glossaryEntries

        container.mainContext.delete(preset)
        try? container.mainContext.save()
        if selectedPresetUID == uid { selectedPresetUID = nil }

        undoManager?.registerUndo(withTarget: self) { model in
            let restored = ShowPreset(
                uid: uid,
                name: snapshotName,
                sourceLanguage: snapshotLang,
                hasTopZone: snapshotTop,
                bottomZone: snapshotBottomZone,
                topZone: snapshotTopZone,
                exclusionMasks: snapshotMasks,
                styleSamples: snapshotSamples,
                timingRules: snapshotTiming,
                glossaryEntries: snapshotGlossaryEntries
            )
            model.container.mainContext.insert(restored)
            try? model.container.mainContext.save()
            model.selectedPresetUID = uid
        }
        undoManager?.setActionName("Delete Show Preset")
    }

    // MARK: - S-012 Show Preset CRUD, Glossary & Cache Invalidation

    func markDownstreamCachesStale(for presetUID: UUID, stages: [PipelineStage]) {
        guard !stages.isEmpty else { return }
        let presetName = fetchPresets().first(where: { $0.uid == presetUID })?.name
        let matchingJobs = fetchJobs().filter { job in
            job.presetUID == presetUID || (presetName != nil && job.presetName == presetName)
        }
        guard !matchingJobs.isEmpty else { return }
        for job in matchingJobs {
            job.markStagesStale(stages)
        }
        try? container.mainContext.save()
    }

    @discardableResult
    func duplicatePreset(uid: UUID, undoManager: UndoManager? = nil) -> UUID? {
        guard let source = fetchPresets().first(where: { $0.uid == uid }) else { return nil }
        let copyUID = UUID()

        // Copy lossless Style Sample PNGs into the duplicate preset's dedicated samples/ folder.
        var copiedSamples: [StyleSampleReference] = []
        for sample in source.styleSamples {
            let newSample = StyleSampleReference(
                id: UUID(),
                filename: sample.filename,
                label: sample.label,
                zone: sample.zone,
                timestampSeconds: sample.timestampSeconds,
                pixelWidth: sample.pixelWidth,
                pixelHeight: sample.pixelHeight
            )
            if let data = styleSampleData(filename: sample.filename, presetUID: source.uid) {
                _ = try? StyleSampleStorage.writePNGData(
                    data,
                    filename: newSample.filename,
                    rootDirectory: presetAssetsRootDirectory,
                    presetUID: copyUID
                )
            }
            copiedSamples.append(newSample)
        }

        let duplicate = ShowPreset(
            uid: copyUID,
            name: "\(source.name) Copy",
            sourceLanguage: source.sourceLanguage,
            hasTopZone: source.hasTopZone,
            bottomZone: source.bottomZone,
            topZone: source.topZone,
            exclusionMasks: source.exclusionMasks.map {
                ExclusionMask(id: UUID(), label: $0.label, rect: $0.rect)
            },
            styleSamples: copiedSamples,
            timingRules: source.timingRules,
            glossaryEntries: source.glossaryEntries.map {
                ShowGlossaryEntry(id: UUID(), term: $0.term, readingOrAlias: $0.readingOrAlias, category: $0.category)
            }
        )
        container.mainContext.insert(duplicate)
        try? container.mainContext.save()
        selectedPresetUID = copyUID

        undoManager?.registerUndo(withTarget: self) { model in
            model.deletePreset(uid: copyUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Duplicate Show Preset")
        return copyUID
    }

    func renamePreset(_ newName: String, for presetUID: UUID, undoManager: UndoManager? = nil) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let preset = fetchPresets().first(where: { $0.uid == presetUID }),
              preset.name != trimmed
        else { return }
        let previous = preset.name
        preset.name = trimmed
        for job in fetchJobs() where job.presetUID == presetUID {
            job.presetName = trimmed
        }
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { model in
            model.renamePreset(previous, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Rename Show Preset")
    }

    func updatePresetTimingRules(
        _ newRules: TimingCleanupRules,
        for presetUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let previous = preset.timingRules
        guard previous != newRules else { return }
        preset.timingRules = newRules
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { model in
            model.updatePresetTimingRules(previous, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Update Timing & Cleanup Defaults")
    }

    func replaceGlossaryEntries(
        _ newEntries: [ShowGlossaryEntry],
        for presetUID: UUID,
        actionName: String = "Edit Show Glossary",
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let previous = preset.glossaryEntries
        guard previous != newEntries else { return }
        preset.glossaryEntries = newEntries
        try? container.mainContext.save()

        markDownstreamCachesStale(
            for: presetUID,
            stages: ShowPresetFingerprint.stagesInvalidatedByGlossaryChange()
        )

        undoManager?.registerUndo(withTarget: self) { model in
            model.replaceGlossaryEntries(previous, for: presetUID, actionName: actionName, undoManager: undoManager)
        }
        undoManager?.setActionName(actionName)
    }

    @discardableResult
    func addGlossaryEntry(
        term: String,
        readingOrAlias: String = "",
        category: String = "Name",
        to presetUID: UUID,
        undoManager: UndoManager? = nil
    ) -> UUID? {
        let trimmedTerm = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTerm.isEmpty,
              let preset = fetchPresets().first(where: { $0.uid == presetUID })
        else { return nil }

        let entry = ShowGlossaryEntry(
            term: trimmedTerm,
            readingOrAlias: readingOrAlias.trimmingCharacters(in: .whitespacesAndNewlines),
            category: category
        )
        var updated = preset.glossaryEntries
        updated.append(entry)
        replaceGlossaryEntries(updated, for: presetUID, actionName: "Add Glossary Term", undoManager: undoManager)
        return entry.id
    }

    func updateGlossaryEntry(
        _ edited: ShowGlossaryEntry,
        in presetUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        var updated = preset.glossaryEntries
        guard let index = updated.firstIndex(where: { $0.id == edited.id }) else { return }
        updated[index] = edited
        replaceGlossaryEntries(updated, for: presetUID, actionName: "Edit Glossary Term", undoManager: undoManager)
    }

    func removeGlossaryEntry(
        id: UUID,
        from presetUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let updated = preset.glossaryEntries.filter { $0.id != id }
        replaceGlossaryEntries(updated, for: presetUID, actionName: "Delete Glossary Term", undoManager: undoManager)
    }

    func applyPresetToSelectedJob(_ preset: ShowPreset, undoManager: UndoManager? = nil) {
        guard let jobUID = selectedJobUID ?? fetchJobs().first?.uid else { return }
        assignPreset(preset, to: jobUID, undoManager: undoManager)
    }

    // MARK: - S-010 Crop Zones & Exclusion Masks (Undoable)

    func updateBottomZone(_ rect: NormalizedRect, for presetUID: UUID, undoManager: UndoManager? = nil) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let previous = preset.bottomZone
        let clamped = rect.clamped()
        guard previous != clamped else { return }
        preset.bottomZone = clamped
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { model in
            model.updateBottomZone(previous, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Adjust Bottom Zone")
    }

    func updateTopZone(_ rect: NormalizedRect, for presetUID: UUID, undoManager: UndoManager? = nil) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let previous = preset.topZone
        let clamped = rect.clamped()
        guard previous != clamped else { return }
        preset.topZone = clamped
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { model in
            model.updateTopZone(previous, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Adjust Top Zone")
    }

    func setTopZoneEnabled(_ enabled: Bool, for presetUID: UUID, undoManager: UndoManager? = nil) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let previous = preset.hasTopZone
        guard previous != enabled else { return }
        preset.hasTopZone = enabled
        if enabled {
            selectedOverlayRegion = .topZone
        } else if selectedOverlayRegion == .topZone {
            selectedOverlayRegion = .bottomZone
        }
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { model in
            model.setTopZoneEnabled(previous, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName(enabled ? "Enable Top Zone" : "Disable Top Zone")
    }

    func toggleTopZone(for presetUID: UUID, undoManager: UndoManager? = nil) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        setTopZoneEnabled(!preset.hasTopZone, for: presetUID, undoManager: undoManager)
    }

    @discardableResult
    func addExclusionMask(for presetUID: UUID, rect: NormalizedRect? = nil, undoManager: UndoManager? = nil) -> UUID? {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return nil }
        let previousMasks = preset.exclusionMasks
        let nextNumber = previousMasks.count + 1
        // Offset each additional mask slightly so multiple masks never stack blindly on top of each other.
        let offset = Double((previousMasks.count % 4)) * 0.05
        let baseRect = rect ?? NormalizedRect(
            x: max(0.02, NormalizedRect.defaultExclusionMask.x - offset),
            y: min(0.85, NormalizedRect.defaultExclusionMask.y + offset),
            width: NormalizedRect.defaultExclusionMask.width,
            height: NormalizedRect.defaultExclusionMask.height
        )
        let created = ExclusionMask(label: "Mask \(nextNumber)", rect: baseRect)
        var updated = previousMasks
        updated.append(created)
        preset.exclusionMasks = updated
        selectedOverlayRegion = .exclusionMask(created.id)
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { model in
            model.restoreExclusionMasks(previousMasks, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Add Exclusion Mask")
        return created.id
    }

    func updateExclusionMask(
        _ maskID: UUID,
        rect: NormalizedRect,
        for presetUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let previousMasks = preset.exclusionMasks
        guard let index = previousMasks.firstIndex(where: { $0.id == maskID }) else { return }
        let clamped = rect.clamped()
        guard previousMasks[index].rect != clamped else { return }
        var updated = previousMasks
        updated[index].rect = clamped
        preset.exclusionMasks = updated
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { model in
            model.restoreExclusionMasks(previousMasks, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Adjust Exclusion Mask")
    }

    func removeExclusionMask(_ maskID: UUID, for presetUID: UUID, undoManager: UndoManager? = nil) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let previousMasks = preset.exclusionMasks
        let updated = previousMasks.filter { $0.id != maskID }
        guard updated.count != previousMasks.count else { return }
        preset.exclusionMasks = updated
        if selectedOverlayRegion == .exclusionMask(maskID) {
            selectedOverlayRegion = .bottomZone
        }
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { model in
            model.restoreExclusionMasks(previousMasks, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Remove Exclusion Mask")
    }

    func restoreExclusionMasks(_ masks: [ExclusionMask], for presetUID: UUID, undoManager: UndoManager? = nil) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let previousMasks = preset.exclusionMasks
        preset.exclusionMasks = masks
        if case .exclusionMask(let id) = selectedOverlayRegion, !masks.contains(where: { $0.id == id }) {
            selectedOverlayRegion = .bottomZone
        }
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { model in
            model.restoreExclusionMasks(previousMasks, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Update Exclusion Masks")
    }

    func resetZones(for presetUID: UUID, undoManager: UndoManager? = nil) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let prevBottom = preset.bottomZone
        let prevTop = preset.topZone
        let prevHasTop = preset.hasTopZone
        preset.bottomZone = .defaultBottomZone
        preset.topZone = .defaultTopZone
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { model in
            guard let target = model.fetchPresets().first(where: { $0.uid == presetUID }) else { return }
            target.bottomZone = prevBottom
            target.topZone = prevTop
            target.hasTopZone = prevHasTop
            try? model.container.mainContext.save()
        }
        undoManager?.setActionName("Reset Crop Zones")
    }

    /// Keyboard / accessibility helper to nudge any overlay region by coded pixels (undoable).
    func nudgeOverlayRegion(
        _ region: OverlayRegionSelection,
        dxPixels: Int,
        dyPixels: Int,
        codedWidth: Int,
        codedHeight: Int,
        for presetUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let dx = Double(dxPixels) / Double(max(1, codedWidth))
        let dy = Double(dyPixels) / Double(max(1, codedHeight))
        switch region {
        case .bottomZone:
            updateBottomZone(preset.bottomZone.moved(dx: dx, dy: dy), for: presetUID, undoManager: undoManager)
        case .topZone:
            updateTopZone(preset.topZone.moved(dx: dx, dy: dy), for: presetUID, undoManager: undoManager)
        case .exclusionMask(let id):
            if let mask = preset.exclusionMasks.first(where: { $0.id == id }) {
                updateExclusionMask(id, rect: mask.rect.moved(dx: dx, dy: dy), for: presetUID, undoManager: undoManager)
            }
        }
    }

    /// Keyboard / accessibility helper to resize any overlay region by coded pixels (undoable).
    func resizeOverlayRegion(
        _ region: OverlayRegionSelection,
        dwPixels: Int,
        dhPixels: Int,
        codedWidth: Int,
        codedHeight: Int,
        for presetUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let dw = Double(dwPixels) / Double(max(1, codedWidth))
        let dh = Double(dhPixels) / Double(max(1, codedHeight))
        switch region {
        case .bottomZone:
            updateBottomZone(preset.bottomZone.resized(dw: dw, dh: dh), for: presetUID, undoManager: undoManager)
        case .topZone:
            updateTopZone(preset.topZone.resized(dw: dw, dh: dh), for: presetUID, undoManager: undoManager)
        case .exclusionMask(let id):
            if let mask = preset.exclusionMasks.first(where: { $0.id == id }) {
                updateExclusionMask(id, rect: mask.rect.resized(dw: dw, dh: dh), for: presetUID, undoManager: undoManager)
            }
        }
    }

    // MARK: - S-011 Target Style Samples (Lossless PNG + Undoable Delete)

    /// Root folder for persisted preset assets (`presets/<uid>/samples/`), isolated to `/tmp`
    /// whenever `APP_STORE` is overridden for tests or snapshots.
    var presetAssetsRootDirectory: URL {
        if Store.isOverridden {
            return FileManager.default.temporaryDirectory
                .appending(path: "MultiLockOnSystem-test-assets", directoryHint: .isDirectory)
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support", directoryHint: .isDirectory)
        return appSupport.appending(path: "Multi Lock-on System", directoryHint: .isDirectory)
    }

    func styleSampleData(filename: String, presetUID: UUID) -> Data? {
        StyleSampleStorage.readPNGData(
            filename: filename,
            rootDirectory: presetAssetsRootDirectory,
            presetUID: presetUID
        )
    }

    @discardableResult
    func captureStyleSample(
        from frame: CGImage,
        zoneKind: ZoneKind,
        timestampSeconds: Double,
        label: String? = nil,
        for presetUID: UUID,
        undoManager: UndoManager? = nil
    ) -> StyleSampleReference? {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return nil }
        let zoneRect = (zoneKind == .top && preset.hasTopZone) ? preset.topZone : preset.bottomZone
        let masks = preset.exclusionMasks.map(\.rect)

        guard let ref = try? StyleSampleStorage.saveSample(
            from: frame,
            normalizedZone: zoneRect,
            exclusionMasks: masks,
            zoneKind: zoneKind,
            timestampSeconds: timestampSeconds,
            label: label,
            rootDirectory: presetAssetsRootDirectory,
            presetUID: presetUID
        ) else {
            return nil
        }

        var updated = preset.styleSamples
        updated.append(ref)
        preset.styleSamples = updated
        try? container.mainContext.save()

        undoManager?.registerUndo(withTarget: self) { model in
            model.removeStyleSample(id: ref.id, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Capture Style Sample")
        return ref
    }

    func removeStyleSample(
        id: UUID,
        for presetUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        let current = preset.styleSamples
        guard let index = current.firstIndex(where: { $0.id == id }) else { return }
        let removed = current[index]
        let backupPNG = StyleSampleStorage.readPNGData(
            filename: removed.filename,
            rootDirectory: presetAssetsRootDirectory,
            presetUID: presetUID
        )

        var updated = current
        updated.remove(at: index)
        preset.styleSamples = updated
        try? container.mainContext.save()
        StyleSampleStorage.deleteSample(
            filename: removed.filename,
            rootDirectory: presetAssetsRootDirectory,
            presetUID: presetUID
        )

        undoManager?.registerUndo(withTarget: self) { model in
            model.restoreStyleSample(
                removed,
                pngData: backupPNG,
                at: index,
                for: presetUID,
                undoManager: undoManager
            )
        }
        undoManager?.setActionName("Remove Style Sample")
    }

    func restoreStyleSample(
        _ reference: StyleSampleReference,
        pngData: Data?,
        at index: Int,
        for presetUID: UUID,
        undoManager: UndoManager? = nil
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        if let pngData {
            _ = try? StyleSampleStorage.writePNGData(
                pngData,
                filename: reference.filename,
                rootDirectory: presetAssetsRootDirectory,
                presetUID: presetUID
            )
        }
        var updated = preset.styleSamples
        if !updated.contains(where: { $0.id == reference.id }) {
            let clampedIdx = min(max(0, index), updated.count)
            updated.insert(reference, at: clampedIdx)
            preset.styleSamples = updated
            try? container.mainContext.save()
        }

        undoManager?.registerUndo(withTarget: self) { model in
            model.removeStyleSample(id: reference.id, for: presetUID, undoManager: undoManager)
        }
        undoManager?.setActionName("Restore Style Sample")
    }

    func verifySelectedCue(undoManager: UndoManager? = nil) {
        guard let uid = selectedCueUID,
              let cue = fetchCues().first(where: { $0.uid == uid }) else { return }
        let previous = cue.isVerified
        cue.isVerified = true
        try? container.mainContext.save()
        undoManager?.registerUndo(withTarget: self) { model in
            if let restored = model.fetchCues().first(where: { $0.uid == uid }) {
                restored.isVerified = previous
                try? model.container.mainContext.save()
            }
        }
        undoManager?.setActionName("Verify Cue")
    }

    func toggleSelectedCueItalic(undoManager: UndoManager? = nil) {
        guard let uid = selectedCueUID,
              let cue = fetchCues().first(where: { $0.uid == uid }) else { return }
        cue.isItalic.toggle()
        try? container.mainContext.save()
        undoManager?.registerUndo(withTarget: self) { model in
            if let target = model.fetchCues().first(where: { $0.uid == uid }) {
                target.isItalic.toggle()
                try? model.container.mainContext.save()
            }
        }
        undoManager?.setActionName("Toggle Italic")
    }

    func toggleSelectedCueTopZone(undoManager: UndoManager? = nil) {
        guard let uid = selectedCueUID,
              let cue = fetchCues().first(where: { $0.uid == uid }) else { return }
        let previous = cue.zoneRaw
        cue.zoneRaw = previous == "top" ? "bottom" : "top"
        try? container.mainContext.save()
        undoManager?.registerUndo(withTarget: self) { model in
            if let target = model.fetchCues().first(where: { $0.uid == uid }) {
                target.zoneRaw = previous
                try? model.container.mainContext.save()
            }
        }
        undoManager?.setActionName("Toggle Top Zone")
    }

    func toggleSelectedCueDualSpeaker(undoManager: UndoManager? = nil) {
        guard let uid = selectedCueUID,
              let cue = fetchCues().first(where: { $0.uid == uid }) else { return }
        cue.isDualSpeaker.toggle()
        try? container.mainContext.save()
        undoManager?.registerUndo(withTarget: self) { model in
            if let target = model.fetchCues().first(where: { $0.uid == uid }) {
                target.isDualSpeaker.toggle()
                try? model.container.mainContext.save()
            }
        }
        undoManager?.setActionName("Toggle Dual Speaker")
    }

    func markSelectedCueAsNoise(undoManager: UndoManager? = nil) {
        guard let uid = selectedCueUID,
              let cue = fetchCues().first(where: { $0.uid == uid }) else { return }
        let previous = cue.isNoise
        cue.isNoise.toggle()
        try? container.mainContext.save()
        undoManager?.registerUndo(withTarget: self) { model in
            if let target = model.fetchCues().first(where: { $0.uid == uid }) {
                target.isNoise = previous
                try? model.container.mainContext.save()
            }
        }
        undoManager?.setActionName("Mark as Noise")
    }

    func increaseTextScale() {
        textScale = min(2.0, (textScale + 0.1).roundedToTenth)
    }

    func decreaseTextScale() {
        textScale = max(0.8, (textScale - 0.1).roundedToTenth)
    }

    func resetTextScale() {
        textScale = 1.0
    }

    func syncMenuState() {
        let cues = fetchCues()
        MenuState.shared.update(
            hasSelectedJob: selectedJobUID != nil,
            hasSelectedCue: selectedCueUID != nil,
            hasAnyCues: !cues.isEmpty,
            isExtracting: isExtracting,
            textScale: textScale,
            activePreset: engines.activePreset
        )
    }
}

private extension Double {
    var roundedToTenth: Double {
        (self * 10).rounded() / 10
    }
}
