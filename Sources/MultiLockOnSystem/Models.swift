import Foundation
import MultiLockOnSystemKit
import SwiftData

/// App-wide state shared across the main window, inspector, menus, and Settings.
/// Job mutations live in `AppModel+Jobs.swift`; preset/overlay/sample/glossary mutations live
/// in `AppModel+Presets.swift`; SwiftData models live in `DataModels.swift`.
@Observable
final class AppModel {
    let container: ModelContainer
    let dependencies = DependencyManager()
    let workerSync = WorkerSyncService()
    let modelCache = ModelCacheManager()
    let engines = EngineManager()
    let frameScrubber = FrameScrubberController()
    let audioClipPlayer = AudioClipPlayerService()
    let subComparePlayer = MPVPlayerController()

    var sidebar: SidebarItem? = .captureQueue { didSet { syncMenuState() } }
    var showKitGallery: Bool = ProcessInfo.processInfo.environment["APP_KIT_GALLERY"] == "1"
    var reviewFilter: ReviewFilter = .flaggedOnly
    var sttCompareLayout: STTCompareLayoutMode = .cards
    var showSTTOriginal: Bool = true
    var showSTTRomanized: Bool = true
    var showSTTEnglish: Bool = true

    @ObservationIgnored var fullFrameGeneration: UInt64 = 0
    @ObservationIgnored var fullFrameProcess: LocalProcessBox?

    @ObservationIgnored var subCompareUndoEpoch: UInt64 = 0
    @ObservationIgnored var subCompareAttachTask: Task<Void, Never>?
    @ObservationIgnored var subCompareSTTTask: Task<Void, Never>?
    @ObservationIgnored var subCompareEnrichTask: Task<Void, Never>?
    @ObservationIgnored var subCompareJudgeProcessBox = WorkerProcessBox()
    var subCompareJudgeTask: Task<Void, Never>?
    var subCompareVerdicts: [UUID: WorkerConflictVerdict] = [:]
    @ObservationIgnored var subComparePolishTask: Task<Void, Never>?
    @ObservationIgnored var subCompareAttachProcessBox = LocalProcessBox()
    @ObservationIgnored var subCompareSTTProcessBox = WorkerProcessBox()
    @ObservationIgnored var subCompareAudioProcessBox = ActiveProcessBox()
    @ObservationIgnored var subCompareEnrichProcessBox = WorkerProcessBox()

    // MARK: - Sub Compare State (S-035 / S-036)
    var subCompareSessionID: UUID = UUID()
    var subCompareSessionTitle: String = "Untitled Comparison"
    var subCompareTracks: [SubCompareTrack] = []
    var subCompareAnchorSlot: Int = 0
    var subCompareAlignmentMode: SubCompareAlignmentMode = .autoHybrid
    var subCompareTimingMode: SubCompareMasterTimingMode = .recommendedTrack
    var subComparePinnedTimingSlot: Int? = nil
    var subCompareMergeNonDialogueSlot: Int? = nil
    var subCompareFilter: SubCompareFilterMode = .all
    var subCompareRows: [SubCompareRow] = [] { didSet { syncMenuState() } }
    var subCompareSelectedRowID: UUID? = nil
    var subCompareTrackScores: [TrackTimingScore] = []
    var subCompareRecommendedSlot: Int = 0
    var subCompareVideoURL: URL? = nil
    var subCompareAudioTracks: [AudioTrackInfo] = []
    var subCompareSTTLanguageOverride: String?
    var subCompareVideoWidth: Int = 1920
    var subCompareVideoHeight: Int = 1080
    var subCompareOriginalCCSourceLabel: String? = nil
    var subCompareOriginalCCCues: [SubCompareCue] = []
    var subCompareSceneCutMs: [Int] = []
    var subCompareChapters: [MediaChapter] = []
    var subCompareShowOriginalCC: Bool = true
    var subCompareShowRomaji: Bool = true
    var subCompareShowAITranslation: Bool = true
    var subCompareShowVideoPane: Bool = true
    var subCompareShowWaveformStrip: Bool = true
    var subCompareAutoPlayOnSelect: Bool = false
    var subCompareWaveformWindow: AudioWaveformWindow? = nil
    var isLoadingSubCompareWaveform: Bool = false
    var subCompareWaveformError: String? = nil
    var subComparePolishSuggestions: [UUID: [LinePolishSuggestion]] = [:]
    var subComparePolishingRowID: UUID? = nil
    var subComparePolishToneHint: SubComparePolishToneHint = .naturalSpoken
    var subCompareStatusMessage: String? = nil
    var subCompareErrorMessage: String? = nil
    var isSubCompareBusy: Bool = false
    var subCompareSavedSessions: [SubCompareSessionSummary] = []

    var subCompareSessionStore: SubCompareSessionStore {
        SubCompareSessionStore(rootDirectory: presetAssetsRootDirectory)
    }

    @ObservationIgnored
    var subCompareWaveformCache = AudioWaveformWindowCache(capacity: 24)

    @ObservationIgnored
    var subCompareWaveformTask: Task<Void, Never>? = nil

    @ObservationIgnored
    var subComparePolishProcessBox = WorkerProcessBox()

    @ObservationIgnored
    var subCompareOnSessionMutated: (() -> Void)? = nil

    var exportTriggerCount: Int = 0
    var selectedJobUID: UUID? { didSet { syncMenuState() } }
    var selectedCueUID: UUID? { didSet { syncMenuState() } }
    var selectedPresetUID: UUID?
    var selectedOverlayRegion: OverlayRegionSelection = .bottomZone
    var scrubTimestampByJob: [UUID: Double] = [:]
    var searchText: String = ""
    var showFindReplaceBar: Bool = false
    var findQuery: String = ""
    var replaceQuery: String = ""
    var findCaseSensitive: Bool = false
    var findWholeWord: Bool = false
    var pendingGlossaryApplyTerm: String? = nil
    var pendingGlossaryApplySourceTerm: String? = nil
    var pendingGlossaryApplyJobUID: UUID? = nil
    var pendingGlossaryApplyCount: Int = 0
    var interruptedBatchBannerMessage: String? = nil
    var interruptedBatchJobUIDs: [UUID] = []
    var showInspector: Bool = false
    var isProbingVideo: Bool = false
    var probeErrorMessage: String? = nil
    var addVideoTriggerCount: Int = 0
    var addFolderTriggerCount: Int = 0
    var pendingFolderImportURL: URL? = nil
    var pendingFolderInitialScan: BatchFolderScanResult? = nil
    var dvdPickerJobUID: UUID? = nil
    var dvdPickerMockResult: WorkerDVDInspectResult? = nil
    var isBatchRunning: Bool = false {
        didSet {
            syncSleepPreventionActivity()
            syncMenuState()
        }
    }
    var isBatchPausedAfterCurrent: Bool = false
    var isBatchPausedRateLimited: Bool = false
    var batchCurrentIndex: Int = 0
    var batchTotalCount: Int = 0
    var batchCompletedCount: Int = 0
    var batchFailedCount: Int = 0
    var batchJobUIDs: [UUID] = []
    var activeRunningStage: PipelineStage? = nil
    var extractionProgressText: String = ""
    var extractionProgressFraction: Double = 0
    var extractionErrorMessage: String? = nil
    var softsubStatusMessage: String? = nil
    var lastExtractedSoftsubURL: URL? = nil
    var rateLimitStatusMessage: String? = nil
    var rateLimitPausedJobUID: UUID? = nil
    var rateLimitPausedStage: PipelineStage? = nil
    var isRateLimitWaiting: Bool = false {
        didSet {
            AppIconController.shared.isExtracting = isExtracting && !isRateLimitWaiting
            syncSleepPreventionActivity()
        }
    }
    var cacheRevision: Int = 0
    var isExtracting: Bool = false {
        didSet {
            AppIconController.shared.isExtracting = isExtracting && !isRateLimitWaiting
            syncSleepPreventionActivity()
            syncMenuState()
        }
    }

    var autoPurgeHeavyCacheAfterExport: Bool = UserDefaults.standard.bool(forKey: "cache.autoPurgeHeavyAfterExport") {
        didSet {
            if !Store.isOverridden {
                UserDefaults.standard.set(autoPurgeHeavyCacheAfterExport, forKey: "cache.autoPurgeHeavyAfterExport")
            }
        }
    }

    @ObservationIgnored
    private var sleepPreventionActivity: NSObjectProtocol? = nil

    var isSleepPrevented: Bool {
        sleepPreventionActivity != nil
    }

    func syncSleepPreventionActivity() {
        let shouldKeepAwake = (isExtracting || isBatchRunning) && !isRateLimitWaiting
        if shouldKeepAwake {
            if sleepPreventionActivity == nil {
                sleepPreventionActivity = ProcessInfo.processInfo.beginActivity(
                    options: [.idleSystemSleepDisabled, .automaticTerminationDisabled],
                    reason: "Active subtitle extraction"
                )
            }
        } else {
            releaseSleepPreventionActivity()
        }
    }

    func releaseSleepPreventionActivity() {
        if let activity = sleepPreventionActivity {
            ProcessInfo.processInfo.endActivity(activity)
            sleepPreventionActivity = nil
        }
    }

    @ObservationIgnored var extractionRunToken: UInt64 = 0
    @ObservationIgnored var stage1JobUID: UUID?

    @ObservationIgnored
    var extractionTask: Task<Void, Never>? = nil

    @ObservationIgnored
    var batchTask: Task<Void, Never>? = nil

    @ObservationIgnored
    var extractionProcessBox = ActiveProcessBox()

    @ObservationIgnored
    var workerProcessBox = WorkerProcessBox()

    var stageCache: StageCacheManager {
        StageCacheManager(rootDirectory: presetAssetsRootDirectory)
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
        self.subCompareOnSessionMutated = { [weak self] in
            self?.persistCurrentSubCompareSession()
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

    // MARK: - Cue Actions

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
            hasSubCompareRows: !subCompareRows.isEmpty,
            isSubCompareActive: sidebar == .subCompare,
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
