import AppKit
import Foundation
import MultiLockOnSystemKit
import PsychoFrame
import SwiftData
import Translation

/// Keep synchronous work off the UI executor without creating an unstructured task.
nonisolated enum BackgroundIO {
    @concurrent
    static func run<Value: Sendable>(_ operation: @Sendable () throws -> Value) async rethrows -> Value {
        try operation()
    }
}

/// A nil store keeps previews and automated runs independent of real viewer preferences.
struct ViewerPreferences {
    private static let hdrKey = "viewer.hdrOutputEnabled"
    private static let titleSafeKey = "viewer.titleSafeGuideEnabled"
    private let defaults: UserDefaults?
    private(set) var hdrOutputEnabled: Bool
    /// 12-18 Title-Safe Guide (16:9) shared by every PsychoFrame preview pane. Off by default.
    private(set) var titleSafeGuideEnabled: Bool

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        hdrOutputEnabled = defaults?.object(forKey: Self.hdrKey) as? Bool ?? true
        titleSafeGuideEnabled = defaults?.object(forKey: Self.titleSafeKey) as? Bool ?? false
    }

    mutating func setTitleSafeGuideEnabled(_ enabled: Bool) {
        guard enabled != titleSafeGuideEnabled else { return }
        titleSafeGuideEnabled = enabled
        defaults?.set(enabled, forKey: Self.titleSafeKey)
    }

    func makePlayer(
        audioOutputEnabled: Bool = !Store.isOverridden,
        stepsWithSound: Bool = true,
        packetIndexCache: PacketIndexCache? = nil
    ) -> PsychoFramePlayerController {
        PsychoFramePlayerController(
            audioOutputEnabled: audioOutputEnabled,
            hdrOutputEnabled: hdrOutputEnabled,
            stepsWithSound: stepsWithSound,
            packetIndexCache: packetIndexCache
        )
    }

    mutating func setHDROutputEnabled(_ enabled: Bool, for players: [PsychoFramePlayerController]) {
        guard enabled != hdrOutputEnabled else { return }
        hdrOutputEnabled = enabled
        defaults?.set(enabled, forKey: Self.hdrKey)
        for player in players {
            player.engine.hdrOutputEnabled = enabled
        }
    }
}

/// 12-6b Sub Compare waveform choices persisted beside the other viewer preferences.
/// A nil store keeps previews and automated runs on the defaults.
/// 12-6b waveform display preferences. 12-13 reuses the shape for Timing Fixer under its own
/// `prefix` so each workspace keeps independent persisted choices (both default to `.compact`).
struct SubCompareWaveformPreferences: Equatable {
    static let subCompareKeyPrefix = "subCompare"
    static let timingFixerKeyPrefix = "timingFixer"
    private static func modeKey(_ prefix: String) -> String { "\(prefix).waveform.displayMode" }
    private static func styleKey(_ prefix: String) -> String { "\(prefix).waveform.rendererStyle" }
    private static func boostKey(_ prefix: String) -> String { "\(prefix).waveform.visualBoost" }
    private static func scriptKey(_ prefix: String) -> String { "\(prefix).waveform.intervalScript" }

    var displayMode: AudioWaveformDisplayMode = .compact
    var rendererStyle: AudioWaveformRendererStyle = .waveform
    var visualBoost: Double = WaveformVisualBoost.defaultValue
    var intervalScript: WaveformIntervalScript = .japanese

    static func load(from defaults: UserDefaults?, prefix: String = subCompareKeyPrefix) -> Self {
        var prefs = Self()
        guard let defaults else { return prefs }
        if let raw = defaults.string(forKey: modeKey(prefix)), let mode = AudioWaveformDisplayMode(rawValue: raw) {
            prefs.displayMode = mode
        }
        if let raw = defaults.string(forKey: styleKey(prefix)), let style = AudioWaveformRendererStyle(rawValue: raw) {
            prefs.rendererStyle = style
        }
        if let boost = defaults.object(forKey: boostKey(prefix)) as? Double {
            prefs.visualBoost = WaveformVisualBoost.clamp(boost)
        }
        if let raw = defaults.string(forKey: scriptKey(prefix)), let script = WaveformIntervalScript(rawValue: raw) {
            prefs.intervalScript = script
        }
        return prefs
    }

    func save(to defaults: UserDefaults?, prefix: String = subCompareKeyPrefix) {
        guard let defaults else { return }
        defaults.set(displayMode.rawValue, forKey: Self.modeKey(prefix))
        defaults.set(rendererStyle.rawValue, forKey: Self.styleKey(prefix))
        defaults.set(WaveformVisualBoost.clamp(visualBoost), forKey: Self.boostKey(prefix))
        defaults.set(intervalScript.rawValue, forKey: Self.scriptKey(prefix))
    }
}

/// 12-12 Magnetic Timeline snap classes and per-workspace lane visibility, shared by Sub Compare,
/// Timing Fixer and Karaoke. A nil store keeps previews and automated runs on the defaults.
struct MagneticTimelinePreferences: Equatable {
    private static let kindsKey = "magneticTimeline.enabledSnapKinds"
    private static let subCompareKey = "magneticTimeline.showInSubCompare"
    private static let timingFixerKey = "magneticTimeline.showInTimingFixer"
    private static let karaokeKey = "magneticTimeline.showInKaraoke"
    private static let timingHeatmapKey = "magneticTimeline.showTimingHeatmap"

    var snap = MagneticSnapSettings()
    var showInSubCompare = true
    var showInTimingFixer = true
    var showInKaraoke = true
    var showTimingHeatmap = false

    static func load(from defaults: UserDefaults?) -> Self {
        var prefs = Self()
        guard let defaults else { return prefs }
        if let raw = defaults.stringArray(forKey: kindsKey) {
            prefs.snap.enabledKinds = Set(raw.compactMap(MagneticSnapKind.init(rawValue:)))
        }
        prefs.showInSubCompare = defaults.object(forKey: subCompareKey) as? Bool ?? true
        prefs.showInTimingFixer = defaults.object(forKey: timingFixerKey) as? Bool ?? true
        prefs.showInKaraoke = defaults.object(forKey: karaokeKey) as? Bool ?? true
        prefs.showTimingHeatmap = defaults.object(forKey: timingHeatmapKey) as? Bool ?? false
        return prefs
    }

    func save(to defaults: UserDefaults?) {
        guard let defaults else { return }
        let kinds = MagneticSnapKind.allCases.filter { snap.enabledKinds.contains($0) }.map(\.rawValue)
        defaults.set(kinds, forKey: Self.kindsKey)
        defaults.set(showInSubCompare, forKey: Self.subCompareKey)
        defaults.set(showInTimingFixer, forKey: Self.timingFixerKey)
        defaults.set(showInKaraoke, forKey: Self.karaokeKey)
        defaults.set(showTimingHeatmap, forKey: Self.timingHeatmapKey)
    }
}

/// App-wide state shared across the main window, inspector, menus, and Settings.
/// Job mutations live in `AppModel+Jobs.swift`; preset/overlay/sample/glossary mutations live
/// in `AppModel+Presets.swift`; SwiftData models live in `DataModels.swift`.
@MainActor
@Observable
final class AppModel {
    let container: ModelContainer
    let assetsRootOverride: URL?
    let dependencies = DependencyManager()
    let workerSync = WorkerSyncService()
    let modelCache = ModelCacheManager()
    let engines = EngineManager()
    var pipelineIssue: EngineCheck? {
        didSet { showingPipelineIssue = pipelineIssue != nil }
    }
    var showingPipelineIssue = false
    let frameScrubber = FrameScrubberController()
    let audioOwnership = PlaybackAudioOwnership()
    let audioClipPlayer = AudioClipPlayerService()
    /// 12-14b PsychoFrame `extractPCM` representative speaker-clip audition service.
    let voiceClipAudition = VoiceClipAuditionService()
    private var viewerPreferences: ViewerPreferences
    /// 12-11 backup-excluded `Cache/packet_index/` actor shared across app players (SMB-friendly `.metadataOnly` lookups).
    let packetIndexCache: PacketIndexCache?
    let subComparePlayer: PsychoFramePlayerController
    let timingFixerPlayer: PsychoFramePlayerController
    let aiDraftsPlayer: PsychoFramePlayerController
    let glossarySnippetPlayer: PsychoFramePlayerController
    let chapterPreviewPlayer: PsychoFramePlayerController
    let karaokePreviewPlayer: PsychoFramePlayerController
    /// 12-14a Presets & Glossary ASS Typography live preview (paused frame + sample `.ass`).
    let assStylePreviewPlayer: PsychoFramePlayerController
    /// 12-15a Theater QC Mode full-window player with dual live `.ass` slots (`AppModel+TheaterQC.swift`).
    let theaterQCPlayer: PsychoFramePlayerController
    /// 12-11 Decrypted Blu-ray `BDMV/` playlist picker live preview player (`BDMVPlaylistPickerSheet.swift`).
    let bdmvPreviewPlayer: PsychoFramePlayerController
    /// 12-20b-2 BT.2390 HDR-Aware Video Frame Eyedropper player (`HDRColorEyedropperControls.swift`).
    let eyedropperPlayer: PsychoFramePlayerController
    /// 12-21b Multi-Monitor Pop-Out Video Player (`PopOutPlayerWindowView.swift`).
    let popOutPlayer: PsychoFramePlayerController
    /// 18c Gallery of STT Compare (`AppModel+STTGallery.swift`).
    let galleryPlayer: PsychoFramePlayerController
    /// What the gallery's player shows, or nil while the gallery is closed.
    var galleryVideo: GalleryVideo?
    @ObservationIgnored var galleryOpenTask: Task<Void, Never>?
    @ObservationIgnored var galleryTeardownTask: Task<Void, Never>?
    /// Brings the player to the line in view. Nil once it is there.
    @ObservationIgnored var galleryHoldTask: Task<Void, Never>?
    /// 12-21b Native `GameController` service active strictly while Theater QC is open.
    let theaterGameController = TheaterQCGameControllerService()

    // MARK: - 12-21b Multi-Monitor Pop-Out & Context Rail State
    var popOutMonitorMode: PopOutMonitorMode? = nil
    var isPopOutMonitorOpen: Bool = false
    var showReviewContextRail: Bool = false
    @ObservationIgnored private var popOutGeneration = UUID()
    @ObservationIgnored var popOutTeardownTask: Task<Void, Never>?

    // MARK: - 12-15a Theater QC State (`AppModel+TheaterQC.swift`, `TheaterQCView.swift`)
    var theaterQC: TheaterQCSession? = nil { didSet { syncMenuState() } }
    var theaterQCIncludeInReleaseNotes: Bool = Store.isOverridden
        ? true
        : (UserDefaults.standard.object(forKey: AppModel.theaterQCIncludeNotesKey) as? Bool ?? true)
    {
        didSet {
            if !Store.isOverridden {
                UserDefaults.standard.set(theaterQCIncludeInReleaseNotes, forKey: Self.theaterQCIncludeNotesKey)
            }
            exportRevision &+= 1
        }
    }
    @ObservationIgnored var theaterQCOpenTask: Task<Void, Never>?
    @ObservationIgnored var theaterQCTeardownTask: Task<Void, Never>?
    @ObservationIgnored var theaterQCSlotTask: Task<Void, Never>?
    @ObservationIgnored var theaterQCNotesTask: Task<Void, Never>?
    @ObservationIgnored var theaterQCPillTask: Task<Void, Never>?
    @ObservationIgnored var theaterQCSubtitleTask: Task<Void, Never>?
    @ObservationIgnored var theaterQCProgressTask: Task<Void, Never>?
    @ObservationIgnored var theaterQCBaselineTask: Task<Void, Never>?
    @ObservationIgnored var theaterQCFrameTasks: [UUID: Task<Void, Never>] = [:]
    /// 12-20a-2 bumped when Theater QC viewing progress updates so Season Progress Matrix refreshes.
    var theaterQCViewingRevision: UInt64 = 0
    /// Saved notes whose frame grab is still running, and finished paths kept for redo.
    @ObservationIgnored var theaterQCPendingFrameNoteIDs = Set<UUID>()
    @ObservationIgnored var theaterQCFramePaths: [UUID: String] = [:]

    // MARK: - 12-19a Checkpoints & Diff (`AppModel+Checkpoints.swift`, `EpisodeCheckpointsSheetView.swift`)
    var episodeCheckpoints: EpisodeCheckpointsSession? = nil

    // MARK: - 12-21c-2 Translator Notes, Spreadsheet Round-Trip & Complete Project Archive
    var translatorNotesByProject: [UUID: [TranslatorNoteRecord]] = [:]
    var lastBatchSkippedStaleCount = 0
    var translatorNotesRevision: UInt64 = 0
    @ObservationIgnored var notesBeingSaved: Set<UUID> = []
    @ObservationIgnored var noteUndoTask: Task<Void, Never>?
    @ObservationIgnored var beforeModelSave: (() throws -> Void)?
    @ObservationIgnored var beforeNoteWrite: (@Sendable () throws -> Void)?
    @ObservationIgnored var readNotes: @Sendable (TranslatorNotesStore) async throws -> [TranslatorNoteRecord] = { store in
        try await BackgroundIO.run { try store.load() }
    }
    @ObservationIgnored var translatorNotesLoadTasks: [UUID: Task<Void, Never>] = [:]
    var spreadsheetImportSession: SpreadsheetImportSession? = nil
    var projectArchiveExportSession: ProjectArchiveExportSession? = nil
    var projectArchiveRestoreSession: ProjectArchiveRestoreSession? = nil
    var projectArchiveNotice: ProjectArchiveNotice? = nil

    // MARK: - 12-22 Selective Re-Extraction & Engine Shootout (`AppModel+SelectiveReextraction.swift`)
    @ObservationIgnored var selectiveReextractProcessBox = WorkerProcessBox()

    // MARK: - 12-16b CoreSpotlight Opt-In Indexing (`CoreSpotlightIndexService.swift`, `AppModel+Jobs.swift`)
    let spotlightIndexService: CoreSpotlightIndexService
    @ObservationIgnored var spotlightGenerations: [UUID: UUID] = [:]
    @ObservationIgnored var pendingSpotlightDeletions: Set<UUID> = []
    let spotlightRetryDirectory: URL?
    @ObservationIgnored var spotlightTasks: [UUID: Task<Void, Never>] = [:]

    var hdrOutputEnabled: Bool {
        get { viewerPreferences.hdrOutputEnabled }
        set { viewerPreferences.setHDROutputEnabled(newValue, for: playbackControllers) }
    }

    /// 12-18 persisted Title-Safe Guide toggle, read by the `SafeAreaGuides` overlay on every
    /// PsychoFrame preview pane (Sub Compare, Timing Fixer, Theater QC and the other players).
    var titleSafeGuideEnabled: Bool {
        get { viewerPreferences.titleSafeGuideEnabled }
        set { viewerPreferences.setTitleSafeGuideEnabled(newValue) }
    }

    /// Centralized teardown registry. Every app-owned `PsychoFramePlayerController` must be listed here
    /// for live viewer changes and teardown on window close and quit.
    var playbackControllers: [PsychoFramePlayerController] {
        [
            subComparePlayer, timingFixerPlayer, aiDraftsPlayer, glossarySnippetPlayer, chapterPreviewPlayer,
            karaokePreviewPlayer, assStylePreviewPlayer, theaterQCPlayer, bdmvPreviewPlayer, eyedropperPlayer,
            popOutPlayer, galleryPlayer,
        ]
    }

    /// Theater QC covers the main window. The pop-out monitor shows it otherwise.
    var isTheaterQCEmbedded: Bool { theaterQC != nil && popOutMonitorMode != .theaterQC }

    /// Prepares the multi-monitor Pop-Out Video Monitor for a job or Sub Compare session, pausing all inline players.
    func preparePopOutVideoPlayer(
        title: String,
        source: MediaSource,
        initialSeekMs: Int? = nil,
        activeCueText: String? = nil,
        subtitleScript: String? = nil,
        fontDirectories: [URL] = []
    ) {
        transitionPopOut(to: .videoPlayer(title: title, activeCueText: activeCueText)) { model in
            let player = model.popOutPlayer
            model.pauseOtherPlaybackControllers(except: player)
            if let subtitleScript { player.setLiveASSScript(subtitleScript, slot: .primary) }
            if player.loadedSource != source || !player.isFileLoaded {
                player.openVideo(source: source, initialSeekMs: initialSeekMs, projectFontDirectories: fontDirectories)
            } else if let initialSeekMs {
                player.seek(toMs: initialSeekMs, exact: true)
            }
        }
    }

    func preparePopOutTheaterQC(scope requested: TheaterQCScope? = nil) {
        guard theaterQC != nil || (requested ?? defaultTheaterQCScope).flatMap(theaterQCMediaURL(for:)) != nil else { return }
        transitionPopOut(to: .theaterQC) { model in
            model.pauseOtherPlaybackControllers(except: model.theaterQCPlayer)
            if model.theaterQC == nil { model.openTheaterQC(scope: requested) }
        }
    }

    /// Teardown always runs, even if a later request supersedes the pending open.
    private func transitionPopOut(to mode: PopOutMonitorMode?, open: @escaping (AppModel) -> Void) {
        if mode == .theaterQC, popOutMonitorMode == .theaterQC, theaterQC != nil { return }
        let token = UUID()
        popOutGeneration = token
        let prior = popOutTeardownTask
        let departing = popOutMonitorMode
        let video = popOutPlayer
        if departing == .theaterQC && mode != .theaterQC { closeTheaterQC() }
        let theaterTeardown = theaterQCTeardownTask
        popOutMonitorMode = nil
        popOutTeardownTask = Task { [weak self] in
            await prior?.value
            if case .videoPlayer = departing { await video.teardown() }
            await theaterTeardown?.value
            guard let self, self.popOutGeneration == token else { return }
            self.popOutMonitorMode = mode
            open(self)
        }
    }

    /// Keeps the popped-out video monitor synced when stepping cues in Flagged Review, STT Compare, or Sub Compare.
    func syncPopOutVideoPlayer(toMs ms: Int, activeCueText: String?) {
        guard isPopOutMonitorOpen, case .videoPlayer(let title, _) = popOutMonitorMode else { return }
        popOutMonitorMode = .videoPlayer(title: title, activeCueText: activeCueText)
        if popOutPlayer.isFileLoaded {
            popOutPlayer.seek(toMs: ms, exact: true)
        }
    }

    /// Ends whatever the pop-out monitor shows. **Done**, Esc, the close button and quitting all come here.
    func handlePopOutMonitorWindowClosed() {
        isPopOutMonitorOpen = false
        transitionPopOut(to: nil) { _ in }
    }

    func teardownAllPlaybackControllers() async {
        handlePopOutMonitorWindowClosed()
        await popOutTeardownTask?.value
        galleryOpenTask?.cancel()
        galleryHoldTask?.cancel()
        // The audio-only section player, voice-clip audition service, and GameController handlers are stopped here too.
        theaterGameController.stop()
        audioClipPlayer.stop()
        voiceClipAudition.stop()
        _ = subCompareSection.stop(audioPlaying: false, videoPlaying: false)
        for player in playbackControllers { await player.teardown() }
    }

    @ObservationIgnored var didRunLaunchTasks = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored var cueSaveTask: Task<Void, Never>?
    @ObservationIgnored var pendingCueEdit: PendingCueEdit?
    @ObservationIgnored let cacheFiles = DispatchQueue(label: "com.mobiusgt.multi-lock-on-system.cache", qos: .utility)
    @ObservationIgnored var batchRecoveryTask: Task<Void, Never>?

    var sidebar: SidebarItem? = .captureQueue {
        didSet {
            if oldValue != sidebar {
                flushPendingCueEdits()
                lineSelection = LineSelection()
                exportRevision &+= 1
            }
            syncMenuState()
        }
    }
    var showKitGallery: Bool = ProcessInfo.processInfo.environment["APP_KIT_GALLERY"] == "1"

    // S-055 Season Consistency (Capture & Queue panel). Audits run off the main actor.
    var showSeasonConsistency = false
    var seasonConsistencyReport: SeasonConsistencyReport?
    var seasonConsistencyAnchorPresetUID: UUID?
    var seasonConsistencyErrorMessage: String?
    var isAuditingSeason = false
    @ObservationIgnored var seasonConsistencyTask: Task<Void, Never>?
    @ObservationIgnored var seasonConsistencyGeneration: UInt64 = 0
    // 12-20a-2 Season Intelligence (Local Semantic Search, Recaps & OP/ED Version Clusters).
    var seasonIntelligenceRecaps: [RecapMatchSpan] = []
    var seasonIntelligenceOPEDReport: OPEDVersionReport = .empty
    var seasonSearchDocuments: [SemanticSearchCueDocument] = []
    var seasonSearchQuery: String = ""
    var seasonSearchSpeakerFilter: String = ""
    var seasonSearchEpisodeFilter: UUID? = nil
    var seasonSearchApprovedOnly: Bool = false
    var seasonSearchResults: [SemanticSearchResult] = []
    var isComputingSeasonIntelligence: Bool = false
    @ObservationIgnored var seasonIntelligenceTask: Task<Void, Never>?
    @ObservationIgnored var seasonIntelligenceGeneration: UInt64 = 0
    /// 12-20a-2 bumped whenever Season Translation Memory or OCR Correction Memory changes (never invalidates Stage Cache or MasteringFingerprint).
    var seasonMemoryRevision: UInt64 = 0
    /// 18n reference lyrics for the open preset and episode.
    var expandedLyricsSlot: ThemeSlot?
    var themeLyricsSheet: ThemeLyricsRequest?
    var themeLyricsNotices: [UUID: ThemeLyricsNotice] = [:]
    /// 18e openings and endings of the season that went into an episode, by episode, until they are undone or dismissed.
    var seasonThemeNotices: [UUID: SeasonThemeNotice] = [:]
    /// 19e-2 what **Noise** just did, until it is undone or a moment has passed (`AppModel+ShowNoise.swift`).
    var noiseNotice: NoiseNotice?
    /// 19e-2 how many lines of a new episode the show's noise rules hid, by episode, until the note is dismissed.
    var ignoredNoiseCounts: [UUID: Int] = [:]
    /// 20n-QA8 the episodes whose transcript is outdated, with how many of their cues moved. 0 means an earlier version or other settings.
    var outdatedTranscripts: [UUID: Int] = [:]
    /// The undo manager of the main window, for steps that run after an extraction and not from a view.
    @ObservationIgnored weak var mainUndoManager: UndoManager?
    /// 12-21b count of locked cues skipped by the most recent batch cue mutation (Smart Rewrap, QC Fix-It, Find & Replace, Split, Bulk Shift, Relay/Recap/TM/OCR Apply).
    var lastBatchSkippedLockedCount: Int = 0
    // 12-19b Season Progress Matrix (`AppModel+SeasonProgress.swift`), evaluated off the main actor.
    var seasonProgressSummary: SeasonProgressSummary?
    var seasonProgressPresetFilter: UUID?
    var seasonProgressErrorMessage: String?
    var isComputingSeasonProgress = false
    @ObservationIgnored var seasonProgressTask: Task<Void, Never>?
    @ObservationIgnored var seasonProgressGeneration: UInt64 = 0
    // 12-15b-2 Season Auto-Master Queue (`AppModel+AutoMaster.swift`, `SeasonAutoMasterSheetView.swift`).
    var seasonAutoMasterSession: SeasonAutoMasterSession? = nil
    // 12-19b Help > Keyboard Shortcuts… (⌘/) HUD (`KeyboardShortcutsHUDView.swift`).
    var showKeyboardShortcuts = false
    var isCommandPalettePresented = false
    var recentCommandPaletteIDs: [CommandPaletteCommandID] = []
    var workspaceSheet: WorkspaceSheet?
    var reviewFilter: ReviewFilter = .flaggedOnly
    // 18b STT Compare (`AppModel+STTCompare.swift`).
    /// 18m: how STT Compare shows its lines (persisted). What was typed is stored before another mode takes over.
    var sttCompareViewMode = STTCompareViewMode.detailed {
        didSet {
            guard sttCompareViewMode != oldValue else { return }
            flushPendingCueEdits()
            sttCompareViewMode.save(to: sttCompareDefaults)
        }
    }
    /// 18o: whether STT Compare shows times or frame numbers (persisted).
    var sttCompareTimingDisplay = STTCompareTimingDisplay.time {
        didSet {
            guard sttCompareTimingDisplay != oldValue else { return }
            flushPendingCueEdits()
            sttCompareTimingDisplay.save(to: sttCompareDefaults)
        }
    }
    /// 18o: the frames of each episode that was looked at (`AppModel+FrameTiming.swift`).
    var frameTimelines: [UUID: EpisodeFrames] = [:]
    /// Counted frames of the others, so that a list with every episode looks each of them up once.
    @ObservationIgnored var estimatedFrames: [UUID: EpisodeFrames] = [:]
    @ObservationIgnored let frameTimelineLoader = VideoFrameTimelineLoader()
    var frameTimingNote: FrameTimingNote?
    /// 18m: where the dividers of **Classic** are. Saved when a drag ends.
    var classicSplits = ClassicWorkspaceLayoutSolver.Splits()
    /// Nil keeps previews and automated runs away from the user's choices.
    @ObservationIgnored var sttCompareDefaults: UserDefaults?
    /// 19d: the timing tools, the spectrogram and the karaoke of Sub Review.
    let subReviewTools: SubReviewTools
    /// 19p Capture & Queue stepper, EWMA ETA, pause-after-stage & orphan cleanup state.
    let capturePipeline = CaptureQueuePipelineController()
    /// 19v: 3-layer skippable & replayable onboarding state (Welcome Sheet, MLS Field Guide, TipKit reset).
    let onboarding: OnboardingController
    /// The line that a jump asked for. STT Compare scrolls to it once. Selecting or editing a line never sets it.
    var cueToReveal: CueReveal?
    /// Changes with every **Clear All**, so the page starts over with no filter, picture or open sheet of the old project.
    var sttCompareSession = 0
    /// The lines of STT Compare in the order on screen. **Combine with Next**, **Move Up** and **Move Down** follow it.
    @ObservationIgnored var sttCompareRows: [UUID] = []
    /// 19e-2: the lines of Flagged Review that pass its filter and search. Verify, **Noise** and Delete go on in them.
    @ObservationIgnored var flaggedReviewRows: [UUID] = []
    var showSTTOriginal: Bool = true
    var showSTTRomanized: Bool = true
    var showSTTEnglish: Bool = true

    @ObservationIgnored var cueStills = CueStillLoader()
    @ObservationIgnored var stillJob: ExtractionJob?
    /// What STT Compare looks words up in. Tests count how often it is asked.
    @ObservationIgnored var spellingDictionary = SpellingDictionary.system

    var subCompareAlignmentTask: Task<Void, Never>?
    var subCompareRealignmentSummary: SubCompareRealignmentSummary?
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
    var subCompareSessionID: UUID = UUID() {
        didSet {
            if oldValue != subCompareSessionID,
               relayRun?.scope == .subCompareSession(oldValue) || relayDraftRun?.scope == .subCompareSession(oldValue) {
                invalidateRelaySource()
            }
        }
    }
    var subCompareSessionTitle: String = "Untitled Comparison" { didSet { exportRevision &+= 1 } }
    @ObservationIgnored var compareSourceInfo: [CompareSourceKey: CompareSourceInfo] = [:]
    @ObservationIgnored var compareSourceRevision: UInt64 = 0
    var subCompareTrackRevision: UInt64 = 0
    var subCompareTracks: [SubCompareTrack] = [] {
        didSet {
            subCompareTrackRevision &+= 1
            if subCompareTracks.compactMap(\.sourceJobUID) != oldValue.compactMap(\.sourceJobUID) {
                refreshSubCompareAudioCache()
            }
        }
    }
    var subCompareAnchorSlot: Int = 0
    var subCompareAlignmentMode: SubCompareAlignmentMode = .autoHybrid
    var subCompareTimingMode: SubCompareMasterTimingMode = .recommendedTrack
    var subComparePinnedTimingSlot: Int? = nil
    var subCompareMergeNonDialogueSlot: Int? = nil { didSet { exportRevision &+= 1 } }
    var subCompareFilter: SubCompareFilterMode = .all
    var subCompareRows: [SubCompareRow] = [] {
        didSet {
            exportRevision &+= 1
            syncMenuState()
        }
    }
    var subCompareSelectedRowID: UUID? = nil {
        didSet { if oldValue != subCompareSelectedRowID { lineSelection = LineSelection() } }
    }
    var subCompareTrackScores: [TrackTimingScore] = []
    var subCompareRecommendedSlot: Int = 0
    var subCompareVideoURL: URL? = nil {
        didSet {
            exportRevision &+= 1
            syncMenuState()
        }
    }
    /// 12-11 unified source descriptor for Sub Compare (supports local files and direct `.bdmvPlaylist` previews).
    var subCompareMediaSourceDescriptor: MediaSourceDescriptor? = nil {
        didSet {
            exportRevision &+= 1
            syncMenuState()
        }
    }
    var subCompareAudioTracks: [MultiLockOnSystemKit.AudioTrackInfo] = []
    var subCompareSTTLanguageOverride: String?
    var subCompareVideoWidth: Int = 1920 { didSet { exportRevision &+= 1 } }
    var subCompareVideoHeight: Int = 1080 { didSet { exportRevision &+= 1 } }
    var subCompareOriginalCCSourceLabel: String? = nil
    var subCompareOriginalCCCues: [SubCompareCue] = []
    // 12-6a two-tier JP CC pairing and split section playback.
    var subCompareOriginalCCIsTranscript = false
    var subCompareJPCCReport: JPCCAlignmentReport?
    var subCompareJPCCUnpairedCues: [SubCompareCue] = []
    var subCompareJPCCNudgeMs = 0
    var isSubCompareJPCCPairing = false
    @ObservationIgnored var subCompareJPCCTask: Task<Void, Never>?
    @ObservationIgnored var subCompareJPCCGeneration: UInt64 = 0
    var subCompareSection = SectionPlaybackState()
    var subCompareSceneCutMs: [Int] = [] {
        didSet { subCompareBoundaries = subCompareSceneCutMs.map { SceneCutBoundary(timestampMs: $0) } }
    }
    var subCompareBoundaries: [SceneCutBoundary] = []
    var subCompareChapters: [MultiLockOnSystemKit.MediaChapter] = [] { didSet { exportRevision &+= 1 } }
    var subCompareHasOrderedChapters: Bool = false { didSet { exportRevision &+= 1 } }
    var subCompareShowOriginalCC: Bool = true
    var subCompareShowRomaji: Bool = true
    var subCompareShowAITranslation: Bool = true
    var subCompareShowVideoPane: Bool = true
    var subCompareShowWaveformStrip: Bool = true
    var subCompareWaveformPreferences = SubCompareWaveformPreferences() {
        didSet {
            guard subCompareWaveformPreferences != oldValue else { return }
            subCompareWaveformPreferences.save(to: subCompareWaveformDefaults)
        }
    }
    @ObservationIgnored var subCompareWaveformDefaults: UserDefaults?
    /// Shared across rows (not persisted) so stepping keeps the reviewer's zoom.
    var subCompareWaveformZoomSpanMs: Int = WaveformZoom.defaultSpanMs
    /// 12-12 shared Magnetic Timeline snap settings and lane visibility (persisted).
    var magneticTimelinePreferences = MagneticTimelinePreferences() {
        didSet {
            guard magneticTimelinePreferences != oldValue else { return }
            magneticTimelinePreferences.save(to: subCompareWaveformDefaults)
        }
    }
    /// 12-6b interval lane sources: cached Stage 1.5 word timings and JP CC retimed onto the video.
    var subCompareWordTimedSegments: [CachedSTTSegment] = []
    var subCompareJPCCRetimedCues: [SubCompareCue] = []
    @ObservationIgnored var subCompareWordTimingKey: String?
    @ObservationIgnored var subCompareWordTimingTask: Task<Void, Never>?
    var subCompareAutoPlayOnSelect: Bool = false
    @ObservationIgnored var subCompareAudioCheckTask: Task<Void, Never>?
    @ObservationIgnored var subCompareWavSources: [UUID]?
    @ObservationIgnored var subCompareWavRevision: Int = 0
    var subCompareCachedAudioWavURL: URL?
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

    // Serialize atomic session file writes, opens and deletions, including across session switches.
    @ObservationIgnored let sessionFiles = DispatchQueue(label: "com.mobiusgt.multi-lock-on-system.sessions", qos: .utility)
    @ObservationIgnored var pendingSessionSave: (id: UUID, token: UUID, work: DispatchWorkItem)?
    @ObservationIgnored var deletingSessionIDs = Set<UUID>()
    @ObservationIgnored var sessionLoadTask: Task<Void, Never>?
    @ObservationIgnored var sessionFileGeneration: UInt64 = 0
    @ObservationIgnored var subCompareReferenceTask: Task<Void, Never>?
    @ObservationIgnored var subCompareImportTasks: [Int: Task<Void, Never>] = [:]

    var subCompareSessionStore: SubCompareSessionStore {
        SubCompareSessionStore(rootDirectory: presetAssetsRootDirectory)
    }

    @ObservationIgnored
    var subCompareWaveformCache = AudioWaveformWindowCache(capacity: 24)

    /// 12-6b padded Peak + RMS PCM windows and their spectrograms for Detailed / Super Detailed.
    @ObservationIgnored
    var subComparePCMCache = AudioPCMWindowCache()
    @ObservationIgnored var subCompareLastDetailWindow: AudioWaveformDetailWindow?
    /// Keyed by spectrogram frame ID, so Timing Fixer (12-13) shares it safely.
    @ObservationIgnored let subCompareSpectrogramTiles = SpectrogramTileCache()

    @ObservationIgnored
    var subCompareExtractedPeaksCache: (key: String, peaks: AudioWaveformPeaks, probeStartTime: RationalTime?, durationMs: Int?)? = nil

    @ObservationIgnored
    var subCompareWaveformTask: Task<Void, Never>? = nil

    @ObservationIgnored
    var subComparePolishProcessBox = WorkerProcessBox()

    @ObservationIgnored
    var chapterGenerationProcessBox = WorkerProcessBox()

    @ObservationIgnored
    var subCompareOnSessionMutated: (() -> Void)? = nil

    // MARK: - Timing Fixer State (S-054)
    var timingFixerSessionID: UUID = UUID()
    var timingFixerSourceLabel: String = ""
    var timingFixerSubtitleURL: URL? = nil
    var timingFixerSourceJobUID: UUID? = nil
    var timingFixerVideoURL: URL? = nil
    var timingFixerVideoInfo: ProbedMediaInfo? = nil
    var timingFixerCues: [TimingFixerCueState] = []
    var timingFixerAuditResults: [TimingAuditResult] = []
    var timingFixerSelectedCueID: UUID? = nil
    var timingFixerReadingPreset: ReadingSpeedPreset = .standard
    var timingFixerFilter: TimingFixerFilterMode = .issuesOnly
    var timingFixerPreviewSlot: TimingFixerPreviewSlot = .original
    var timingFixerPreRollMs: Int = 1_500
    var timingFixerFrameSnapEnabled: Bool = true
    var timingFixerSceneBoundaries: [SceneCutBoundary] = []
    var timingFixerSpeechIntervals: [SubtitleTimingAuditEngine.SpeechInterval] = []
    var timingFixerDetectedDrift: GlobalTimingDriftRecommendation? = nil
    var timingFixerGlobalOffsetMs: Int = 0
    var timingFixerFPSPreset: TimingFixerFPSPreset = .none
    var timingFixerCustomFPSScale: Double? = nil
    var timingFixerVFRRescaleAcknowledged: Bool = false
    var timingFixerWaveformWindow: AudioWaveformWindow? = nil
    /// 12-13 Detailed / Super Detailed waveform for Timing Fixer (persisted, `.compact` default).
    var timingFixerWaveformPreferences = SubCompareWaveformPreferences() {
        didSet {
            guard timingFixerWaveformPreferences != oldValue else { return }
            timingFixerWaveformPreferences.save(
                to: subCompareWaveformDefaults, prefix: SubCompareWaveformPreferences.timingFixerKeyPrefix
            )
        }
    }
    var timingFixerWaveformZoomSpanMs: Int = WaveformZoom.defaultSpanMs
    /// Super Detailed lane sources for a job-linked session: Stage 1.5 words and job STT lines.
    var timingFixerWordTimedSegments: [CachedSTTSegment] = []
    var timingFixerIntervalReferences: [WaveformTranscriptReference] = []
    @ObservationIgnored var timingFixerWordTimingKey: String?
    @ObservationIgnored var timingFixerWordTimingTask: Task<Void, Never>?
    @ObservationIgnored var timingFixerLastDetailWindow: AudioWaveformDetailWindow?
    var isLoadingTimingFixerWaveform: Bool = false
    var timingFixerWaveformError: String? = nil
    var isTimingFixerBusy: Bool = false
    var timingFixerStatusMessage: String? = nil
    var timingFixerErrorMessage: String? = nil

    @ObservationIgnored var timingFixerUndoEpoch: UInt64 = 0
    @ObservationIgnored var timingFixerLoadTask: Task<Void, Never>? = nil
    @ObservationIgnored var timingFixerAuditTask: Task<Void, Never>? = nil
    @ObservationIgnored var timingFixerAttachTask: Task<Void, Never>? = nil
    @ObservationIgnored var timingFixerAttachProcessBox = LocalProcessBox()
    @ObservationIgnored var timingFixerWaveformTask: Task<Void, Never>? = nil
    @ObservationIgnored var timingFixerWaveformCache = AudioWaveformWindowCache(capacity: 24)
    /// 12-12 padded Peak + RMS windows the Magnetic Timeline reads speech edges from.
    @ObservationIgnored var timingFixerPCMCache = AudioPCMWindowCache()
    @ObservationIgnored var timingFixerExtractedPeaksCache: (key: String, peaks: AudioWaveformPeaks, probeStartTime: RationalTime?, durationMs: Int?)? = nil
    @ObservationIgnored var smartDropTask: Task<Void, Never>? = nil

    // MARK: - AI Drafts State (S-053) & Video-Optional Subtitle / Relay Translator (12-20c)
    var aiDraftsWorkspaceMode: AIDraftsWorkspaceMode = .episodeDraft {
        didSet { if oldValue != aiDraftsWorkspaceMode { invalidateRelaySource() } }
    }
    var aiDraftsSourceKind: AIDraftSourceKind = .activeJobSTT
    var aiDraftsImportedCues: [WorkerAIDraftCueInput] = []
    var aiDraftsImportedSourceURL: URL?
    var aiDraftsImportedSourceLabel: String = ""
    var aiDraftsRows: [AIDraftCueRow] = []
    var aiDraftsSelectedRowID: String? = nil
    var aiDraftsIsGenerating: Bool = false
    var aiDraftsProgressText: String = ""
    var aiDraftsProgressFraction: Double = 0
    var aiDraftsErrorMessage: String? = nil
    var aiDraftsStatusMessage: String? = nil
    var aiDraftsWarningDismissed: Bool = false
    var aiDraftsIncludeRomajiComments: Bool = true
    var aiDraftsVideoURL: URL? = nil
    var aiDraftsLastModelLabel: String = ""
    @ObservationIgnored var aiDraftsUndoEpoch: UInt64 = 0
    @ObservationIgnored var aiDraftsTask: Task<Void, Never>? = nil
    @ObservationIgnored var aiDraftsProcessBox = WorkerProcessBox()

    // 12-20c Video-Optional Subtitle File & Relay Translator state (hosted inside AI Drafts ⌘8)
    var relaySourceLanguageCode: String = "jpn" {
        didSet { if oldValue != relaySourceLanguageCode { invalidateRelaySource() } }
    }
    var relayTargetLanguage: RelayTargetLanguage = .english {
        didSet { if oldValue != relayTargetLanguage { invalidateRelaySource() } }
    }
    var relayBackend: SubtitleTranslationBackend = .mlsAIProvider {
        didSet { if oldValue != relayBackend { invalidateRelaySource() } }
    }
    var relayTimingAnchor: RelayTimingAnchorMode = .keepForeignSubTiming {
        didSet { if oldValue != relayTimingAnchor { invalidateRelaySource() } }
    }
    var relayIncludeSignsAndTypesets: Bool = false
    var relayDualHonorificsEnabled: Bool = false
    var relayUseShowPresetContext: Bool = true
    var relayPrimaryInputURLs: [URL] = []
    var relayPrimaryCues: [RelaySourceCue] = [] {
        didSet {
            relayPrimaryInputURLs = []
            invalidateRelaySource()
        }
    }
    var relayPrimarySourceLabel: String = ""
    var relayTranscriptInputURLs: [URL] = []
    var relayTranscriptCues: [RelaySourceCue] = [] {
        didSet {
            relayTranscriptInputURLs = []
            invalidateRelaySource()
        }
    }
    var relayTranscriptSourceLabel: String = ""
    var relayDraftItems: [RelayCueDraftItem] = []
    var relayOmittedIntervals: [RelayOmittedTranscriptInterval] = []
    var relaySelectedCueID: UUID? = nil
    var relayIsTranslating: Bool = false
    var relayProgressText: String = ""
    var relayProgressFraction: Double = 0
    var relayCompletedCues: Int = 0
    var relayTotalCues: Int = 0
    var relayLastProviderLabel: String = ""
    var relayStatusMessage: String? = nil
    var relayErrorMessage: String? = nil
    var relayAppleAvailability: AppleTranslationAvailabilityState = .unknown
    var relayAppleTranslationConfiguration: TranslationSession.Configuration? = nil
    var relayTargetApplyScope: CheckpointScope? = nil {
        didSet { if oldValue != relayTargetApplyScope { invalidateRelaySource() } }
    }
    var relayPendingDiffApply: RelayPendingDiffApplySession? = nil
    @ObservationIgnored var relayImportID = UUID()
    @ObservationIgnored var relayImportTask: Task<Void, Never>?
    @ObservationIgnored var relayTask: Task<Void, Never>? = nil
    @ObservationIgnored var relayProcessBox = WorkerProcessBox()
    @ObservationIgnored var relayAvailabilityTask: Task<Void, Never>? = nil
    var relayRun: RelayRun?
    @ObservationIgnored var relayDraftRun: RelayRun?
    @ObservationIgnored var relayUndoEpoch: UInt64 = 0

    // MARK: - Karaoke State (S-057)
    var karaokeJobUID: UUID? = nil
    var karaokeVideoURL: URL? = nil
    var karaokeMediaTitle: String = ""
    var karaokeVideoWidth: Int = 1920
    var karaokeVideoHeight: Int = 1080
    var karaokeChapters: [MultiLockOnSystemKit.MediaChapter] = []
    var karaokeSongStartMs: Int = 0 { didSet { if karaokeSongStartMs != oldValue { persistKaraokeState() } } }
    var karaokeSongEndMs: Int = 90_000 { didSet { if karaokeSongEndMs != oldValue { persistKaraokeState() } } }
    var karaokeLyricsText: String = "" { didSet { if karaokeLyricsText != oldValue { persistKaraokeState() } } }
    var karaokeTranslationText: String = "" { didSet { if karaokeTranslationText != oldValue { persistKaraokeState() } } }
    var karaokeCutMode: KaraokeCutMode = .auto { didSet { if karaokeCutMode != oldValue { persistKaraokeState() } } }
    /// Layout, tag style, fonts and visibility. Video size and measured advance ratios are applied per render.
    var karaokeRenderConfig = KaraokeRenderConfig() {
        didSet {
            guard karaokeRenderConfig != oldValue else { return }
            exportRevision &+= 1
            refreshKaraokeRender()
            persistKaraokeState()
        }
    }
    var karaokeDocument: KaraokeDocument? = nil {
        didSet {
            guard karaokeDocument != oldValue else { return }
            exportRevision &+= 1
            refreshKaraokeRender()
            persistKaraokeState()
        }
    }
    /// 19k: the beats of the song in `karaokeDocument`.
    var karaokeBeatGrid: KaraokeBeatGrid? { didSet { if karaokeBeatGrid != oldValue { persistKaraokeState() } } }
    /// Media path the current `karaokeDocument` was timed against.
    var karaokeDocumentMediaPath: String? = nil
    var karaokeWarnings: [String] = []
    var karaokePreviewScript: String = ""
    /// Last rendered config, including Core Text measured advance ratios.
    var karaokeResolvedConfig: KaraokeRenderConfig? = nil
    var karaokeSelectedLineIndex: Int? = nil
    var karaokeIsAligning: Bool = false
    var karaokeProgressText: String = ""
    var karaokeStatusMessage: String? = nil
    var karaokeErrorMessage: String? = nil
    @ObservationIgnored var karaokeUndoEpoch: UInt64 = 0
    @ObservationIgnored var karaokeTask: Task<Void, Never>? = nil
    @ObservationIgnored var karaokeProcessBox = WorkerProcessBox()
    @ObservationIgnored var karaokeRenderTask: Task<Void, Never>? = nil
    @ObservationIgnored var karaokeRenderGeneration: UInt64 = 0
    @ObservationIgnored var karaokeProbeTask: Task<Void, Never>? = nil
    @ObservationIgnored var karaokeProbeProcessBox = LocalProcessBox()
    /// Per-job `ZGMFXKaraokeState` relaunch persistence (`AppModel+Karaoke.swift`).
    @ObservationIgnored let karaokeStateWrites = KaraokeStateWriteQueue()
    @ObservationIgnored var karaokeStateRestoreTask: Task<Void, Never>? = nil
    @ObservationIgnored var isKaraokePersistenceSuspended = false
    /// 12-12 Magnetic Timeline: major (`>= 0.30`) shot cuts for the karaoke media (cached, or detected
    /// on demand since 12-13) and the padded Peak + RMS windows its speech edges come from.
    var karaokeSceneCutMs: [Int] = []
    @ObservationIgnored var karaokeSceneCutKey: String?
    /// 12-13 on-demand **Detect Shot Cuts** for the song video (cancellable, off the main actor).
    var isDetectingKaraokeShotCuts = false
    var karaokeShotCutMessage: String?
    @ObservationIgnored var karaokeShotCutTask: Task<Void, Never>?
    @ObservationIgnored var karaokeShotCutProcessBox = LocalProcessBox()
    @ObservationIgnored var karaokePCMCache = AudioPCMWindowCache(capacity: 2)

    // MARK: - Glossary Auto-Extractor State (S-051)
    var glossaryExtractCandidates: [ExtractedGlossaryCandidate] = []
    var glossaryExtractTargetPresetUID: UUID? = nil
    var isExtractingGlossary: Bool = false
    var glossaryExtractProgressText: String = ""
    var glossaryExtractErrorMessage: String? = nil
    var glossaryExtractStatusMessage: String? = nil
    var activeGlossarySnippetTimestampMs: Int? = nil
    @ObservationIgnored var glossaryExtractTask: Task<Void, Never>? = nil
    @ObservationIgnored var glossaryExtractProcessBox = WorkerProcessBox()

    // MARK: - Single-Line AI Dialogue Polisher State (S-059)
    var dialoguePolisherSession: DialoguePolisherSession? = nil
    @ObservationIgnored var dialoguePolisherTask: Task<Void, Never>? = nil
    @ObservationIgnored var dialoguePolisherProcessBox = WorkerProcessBox()

    // MARK: - v1.2.0 .zgmfx Import / Export (`ZGMFXSyncSheetView.swift`)
    var zgmfxImportSession: ZGMFXImportSession? = nil
    var zgmfxNotice: ZGMFXNotice? = nil
    var isExportingZGMFX: Bool = false

    var exportTriggerCount: Int = 0
    var selectedJobUID: UUID? {
        didSet {
            if oldValue != selectedJobUID {
                if relayTargetApplyScope == nil, relayRun != nil || relayDraftRun != nil { invalidateRelaySource() }
                flushPendingCueEdits()
                invalidateExportContext()
            }
            syncMenuState()
        }
    }
    var selectedCueUID: UUID? {
        didSet {
            if oldValue != selectedCueUID {
                flushPendingCueEdits()
                lineSelection = LineSelection()
                if cueToReveal?.uid != selectedCueUID { cueToReveal = nil }
            }
            syncMenuState()
        }
    }
    /// Lines picked beside the active one in Flagged Review, STT Compare or Sub Compare.
    /// 17d: what **Mark Selected as OP / ED** just did, shown for a moment beside the lines.
    var seasonSongNotice: String?

    var lineSelection = LineSelection() {
        didSet { if oldValue != lineSelection { syncMenuState() } }
    }

    private(set) var exportRevision: UInt64 = 0
    /// The language that the lines of an episode are written in, for **Unknown Term**, until the next change.
    @ObservationIgnored var writtenLanguageCache: (jobUID: UUID, revision: UInt64, language: String)?
    /// 20n-QA7: the names that Flagged Review suggests.
    @ObservationIgnored var nameSuggesterCache: NameSuggesterCache?
    /// 12-15b-1 bumped whenever an `EpisodeExportRecord` is saved so `SeasonProgressMatrixView` refreshes.
    var exportHistoryRevision: UInt64 = 0
    @ObservationIgnored private var exportTarget: (job: ExtractionJob?, hasCues: Bool)?

    /// Invalidate after changing job membership, cue content or export metadata.
    func invalidateExportContext() {
        exportTarget = nil
        exportRevision &+= 1
        refreshTheaterQCSlots()
    }

    var hasExportableJob: Bool {
        _ = activeExportJob()
        return exportTarget?.hasCues == true
    }

    /// Main-context only. Cache the empty result too, including before the first import.
    func activeExportJob() -> ExtractionJob? {
        _ = exportRevision
        if let exportTarget { return exportTarget.job }
        let selected = selectedJobUID.flatMap { fetchJob(uid: $0) }
        if let selected, hasCues(for: selected.uid) {
            exportTarget = (selected, true)
            return selected
        }
        if let candidate = firstJob(predicate: #Predicate<ExtractionJob> { $0.cueCount > 0 }),
           hasCues(for: candidate.uid) {
            exportTarget = (candidate, true)
            return candidate
        }
        // Imported and legacy jobs may have a missing or stale summary count.
        var descriptor = FetchDescriptor<SubtitleCue>()
        descriptor.fetchLimit = 1
        if let cue = try? container.mainContext.fetch(descriptor).first,
           let owner = fetchJob(uid: cue.jobUID) {
            exportTarget = (owner, true)
            return owner
        }
        let fallback = selected ?? firstJob()
        exportTarget = (fallback, false)
        return fallback
    }
    var selectedPresetUID: UUID? { didSet { exportRevision &+= 1 } }
    var selectedOverlayRegion: OverlayRegionSelection = .bottomZone
    /// Auto-Detect Zones run (`AppModel+CaptureZones.swift`).
    var captureZoneStatus: CaptureZoneDetectionStatus?
    @ObservationIgnored var captureZoneRunID = UUID()
    @ObservationIgnored var captureZoneTask: Task<Void, Never>?
    var scrubTimestampByJob: [UUID: Double] = [:]
    var searchText: String = ""
    /// Find & Replace over a review workspace. Theater QC keeps its own in `TheaterQCSession`.
    var isFindReplacePresented = false
    /// 17e: the open **Import from AniList / MAL…** sheet.
    var animeCastImport: AnimeCastImportSession?
    @ObservationIgnored let presetDrafts = PresetDrafts()
    /// The New Preset… and Rename… sheet on Presets & Glossary.
    var presetNameRequest: PresetNameRequest?
    /// 18e: the open **New Series** sheet.
    var seriesSetup: SeriesSetupSession?
    /// 18e: files that were just added together and may be a season.
    var seriesOffer: SeriesOffer?
    /// 18e: the episode of the open **Apply Season OP/ED…** sheet.
    var seasonThemeSheet: SeasonThemeSheetRequest?
    var findQuery: String = ""
    var replaceQuery: String = ""
    var findCaseSensitive: Bool = false
    var findWholeWord: Bool = false
    /// 12-18 Find & Replace upgrades: regex, ASS tag protection (on by default) and scope.
    var findUseRegex: Bool = false
    var findPreserveASSTags: Bool = true
    var findScope: FindReplaceScope = .currentEpisode
    var findTrack: FindReplaceTrack = .both
    var pendingGlossaryApplyTerm: String? = nil
    var pendingGlossaryApplySourceTerm: String? = nil
    var pendingGlossaryApplyJobUID: UUID? = nil
    var pendingGlossaryApplyCount: Int = 0
    var interruptedBatchBannerMessage: String? = nil
    var interruptedBatchJobUIDs: [UUID] = []
    var showInspector: Bool = false
    var activeImportCount = 0
    var isProbingVideo: Bool { activeImportCount > 0 }
    var probeErrorMessage: String? = nil {
        didSet { AppDiagnostics.logIssue("probe_issue", probeErrorMessage, after: oldValue) }
    }
    var addVideoTriggerCount: Int = 0
    var addFolderTriggerCount: Int = 0
    var openBDMVTriggerCount: Int = 0
    var pendingFolderImportURL: URL? = nil
    var pendingFolderInitialScan: BatchFolderScanResult? = nil
    var dvdPickerJobUID: UUID? = nil
    var dvdPickerMockResult: WorkerDVDInspectResult? = nil

    // MARK: - 12-11 Decrypted Blu-ray BDMV Picker & Lossless Remux (`AppModel+BDMV.swift`)
    var bdmvPickerRequest: BDMVPickerRequest? = nil
    var bdmvRemuxSummaryBanner: String? = nil
    var bdmvRemuxErrorMessage: String? = nil
    @ObservationIgnored var bdmvRemuxTask: Task<Void, Never>? = nil

    // MARK: - 12-11 Media Relinking & Recovery (`AppModel+MediaRelink.swift`)
    var mediaStatusByJobUID: [UUID: MediaAvailabilityStatus] = [:]
    var subCompareMediaStatus: MediaAvailabilityStatus = .available
    var seasonRelinkSession: SeasonRelinkSession? = nil
    var pendingSingleRelinkConfirmation: PendingSingleRelinkConfirmation? = nil
    var relinkNoticeMessage: String? = nil
    @ObservationIgnored var mediaStatusCheckTask: Task<Void, Never>? = nil
    @ObservationIgnored var seasonRelinkScanTask: Task<Void, Never>? = nil

    // MARK: - 12-11 Native PGS / Standalone `.sup` Bitmap Probing (`AppModel+BitmapSources.swift`)
    var nativeBitmapProbeByJobUID: [UUID: NativeBitmapSubtitleTrackProbe] = [:]
    /// 17c which English track repeats each hardsub or bitmap episode's on-screen subtitles.
    var honorificsSourceMatches: [UUID: HonorificsSourceMatch] = [:]
    var isProbingNativeBitmap: Bool = false
    @ObservationIgnored var nativeBitmapProbeTask: Task<Void, Never>? = nil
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
    var extractionErrorMessage: String? = nil {
        didSet { AppDiagnostics.logIssue("extraction_issue", extractionErrorMessage, after: oldValue) }
    }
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
    var cacheRevision: Int = 0 {
        didSet { if subCompareWavSources != nil { refreshSubCompareAudioCache() } }
    }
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

    @ObservationIgnored var scanWatchdog: Task<Void, Never>?
    @ObservationIgnored var scanTimeout: Stage1Watchdog?
    @ObservationIgnored var scanTimeLimits = Stage1Watchdog.Limits()
    @ObservationIgnored var extractionRunToken: UInt64 = 0
    @ObservationIgnored var extractionJobUID: UUID?

    @ObservationIgnored
    var extractionTask: Task<Void, Never>? = nil

    @ObservationIgnored
    var batchTask: Task<Void, Never>? = nil

    @ObservationIgnored
    var extractionProcessBox = ActiveProcessBox()

    @ObservationIgnored
    var workerProcessBox = WorkerProcessBox()

    /// 12-20b-2 Opt-in Raw Japanese Sign OCR & Translation process handle (`AppModel+RawSigns.swift`).
    @ObservationIgnored var rawCaptureTask: Task<Void, Error>?
    @ObservationIgnored var rawCaptureID = UUID()
    var rawSignProcessBox = WorkerProcessBox()

    // MARK: - 12-21a Source Pre-Flight, Broadcast Captions, SoundAnalysis SDH & Coverage Inspector
    var preFlightReportByJobUID: [UUID: SourcePreFlightReport] = [:]
    var isRunningPreFlight: Bool = false
    var preFlightProgressFraction: Double = 0
    var preFlightProgressText: String = ""
    var preFlightErrorMessage: String? = nil
    @ObservationIgnored var preFlightID = UUID()
    @ObservationIgnored var preFlightTask: Task<Void, Never>? = nil

    var broadcastCCCuesByScopeID: [UUID: [BroadcastCaptionCue]] = [:]
    var broadcastCCSourceLabelByScopeID: [UUID: String] = [:]
    var soundEventsByScopeID: [UUID: [SoundEventCue]] = [:]
    var isScanningSoundEvents: Bool = false
    var soundEventScanProgress: Double = 0
    var soundEventStatusMessage: String? = nil
    var soundEventErrorMessage: String? = nil
    @ObservationIgnored var soundEventID = UUID()
    @ObservationIgnored var soundEventTask: Task<Void, Never>? = nil

    @ObservationIgnored var inspectionRequest: CacheInspectionRequest?
    @ObservationIgnored var inspectionTask: Task<Void, Never>?
    var cacheInspection: CacheInspection?

    var projectStorage: ProjectStorageLayout { ProjectStorageLayout(baseURL: presetAssetsRootDirectory) }

    var stageCache: StageCacheManager {
        var cache = StageCacheManager(rootDirectory: presetAssetsRootDirectory)
        if let uid = inspectionRequest?.jobUID {
            cache.measuredUsage = (uid, cacheInspection?.request.jobUID == uid ? (cacheInspection?.bytes ?? 0) : 0)
        }
        return cache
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

    /// 19s: set on startup if `SwiftDataBackupManager` had to quarantine an unreadable store and recover.
    var swiftDataRecoveryOutcome: SwiftDataRecoveryOutcome? = Store.lastRecoveryOutcome

    /// Opens Settings → Dependencies at one of its rows or sections. The window itself must be open or opened by the caller.
    func showDependencies(at target: String) {
        settingsScrollTarget = target
        settingsTab = .dependencies
        Task {
            // The page has read it by now. A later visit to the tab starts at the top.
            try? await Task.sleep(for: .seconds(1))
            if settingsScrollTarget == target { settingsScrollTarget = nil }
        }
    }

    static func makePacketIndexCache(in layout: ProjectStorageLayout) -> PacketIndexCache? {
        guard let dir = try? layout.packetIndexCacheDirectory(create: true) else { return nil }
        return try? PacketIndexCache(directory: dir)
    }

    init(
        container: ModelContainer,
        audioOutputEnabled: Bool = !Store.isOverridden,
        assetsRootOverride: URL? = nil,
        spotlightClient: (any SpotlightIndexClient)? = nil
    ) {
        self.container = container
        self.assetsRootOverride = assetsRootOverride
        let isEphemeralTestStore = Store.isOverridden || container.configurations.allSatisfy(\.isStoredInMemoryOnly)
        let resolvedSpotlightClient: any SpotlightIndexClient = spotlightClient
            ?? (isEphemeralTestStore ? NoOpSpotlightIndexClient() : CoreSpotlightIndexClient())
        self.spotlightIndexService = CoreSpotlightIndexService(client: resolvedSpotlightClient)
        let cacheBase: URL
        if let assetsRootOverride {
            cacheBase = assetsRootOverride
        } else if isEphemeralTestStore {
            cacheBase = FileManager.default.temporaryDirectory
                .appending(path: "MultiLockOnSystem-test-assets", directoryHint: .isDirectory)
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support", directoryHint: .isDirectory)
            cacheBase = appSupport.appending(path: "Multi Lock-on System", directoryHint: .isDirectory)
        }
        spotlightRetryDirectory = isEphemeralTestStore && assetsRootOverride == nil
            ? nil : cacheBase.appending(path: "PendingSpotlightDeletes", directoryHint: .isDirectory)
        let sharedPacketCache = Self.makePacketIndexCache(in: ProjectStorageLayout(baseURL: cacheBase))
        self.packetIndexCache = sharedPacketCache

        let viewer = ViewerPreferences(defaults: Store.isOverridden ? nil : .standard)
        viewerPreferences = viewer
        let waveformDefaults: UserDefaults? = Store.isOverridden ? nil : .standard
        subCompareWaveformDefaults = waveformDefaults
        subCompareWaveformPreferences = SubCompareWaveformPreferences.load(from: waveformDefaults)
        let sttCompareDefaults: UserDefaults? = isEphemeralTestStore ? nil : .standard
        self.sttCompareDefaults = sttCompareDefaults
        subReviewTools = SubReviewTools(defaults: sttCompareDefaults)
        onboarding = OnboardingController(defaults: sttCompareDefaults)
        subReviewTools.animations.previews = KaraokePreviewThumbnailCache(layout: ProjectStorageLayout(baseURL: cacheBase))
        // 19j: a test without a folder of its own keeps nothing.
        if !isEphemeralTestStore || assetsRootOverride != nil {
            subReviewTools.animations.keep(in: KaraokePresetStore(layout: ProjectStorageLayout(baseURL: cacheBase)))
            subReviewTools.animations.icons.keep(in: KaraokeIconStore(layout: ProjectStorageLayout(baseURL: cacheBase)))
        }
        sttCompareViewMode = STTCompareViewMode.load(from: sttCompareDefaults)
        sttCompareTimingDisplay = STTCompareTimingDisplay.load(from: sttCompareDefaults)
        classicSplits = ClassicWorkspaceLayoutSolver.Splits.load(from: sttCompareDefaults)
        timingFixerWaveformPreferences = SubCompareWaveformPreferences.load(
            from: waveformDefaults, prefix: SubCompareWaveformPreferences.timingFixerKeyPrefix
        )
        magneticTimelinePreferences = MagneticTimelinePreferences.load(from: waveformDefaults)
        subComparePlayer = viewer.makePlayer(audioOutputEnabled: audioOutputEnabled, packetIndexCache: sharedPacketCache)
        timingFixerPlayer = viewer.makePlayer(audioOutputEnabled: audioOutputEnabled, packetIndexCache: sharedPacketCache)
        aiDraftsPlayer = viewer.makePlayer(audioOutputEnabled: audioOutputEnabled, packetIndexCache: sharedPacketCache)
        glossarySnippetPlayer = viewer.makePlayer(audioOutputEnabled: audioOutputEnabled, packetIndexCache: sharedPacketCache)
        chapterPreviewPlayer = viewer.makePlayer(audioOutputEnabled: audioOutputEnabled, packetIndexCache: sharedPacketCache)
        karaokePreviewPlayer = viewer.makePlayer(audioOutputEnabled: audioOutputEnabled, packetIndexCache: sharedPacketCache)
        assStylePreviewPlayer = viewer.makePlayer(audioOutputEnabled: false, packetIndexCache: sharedPacketCache)
        theaterQCPlayer = viewer.makePlayer(audioOutputEnabled: audioOutputEnabled, packetIndexCache: sharedPacketCache)
        bdmvPreviewPlayer = viewer.makePlayer(audioOutputEnabled: audioOutputEnabled, packetIndexCache: sharedPacketCache)
        eyedropperPlayer = viewer.makePlayer(audioOutputEnabled: false, packetIndexCache: sharedPacketCache)
        popOutPlayer = viewer.makePlayer(audioOutputEnabled: audioOutputEnabled, packetIndexCache: sharedPacketCache)
        galleryPlayer = viewer.makePlayer(
            audioOutputEnabled: audioOutputEnabled, stepsWithSound: false, packetIndexCache: sharedPacketCache
        )

        for player in playbackControllers { player.audioOwnership = audioOwnership }
        audioClipPlayer.audioOwnership = audioOwnership
        voiceClipAudition.audioOwnership = audioOwnership
        audioClipPlayer.audioOutputEnabled = audioOutputEnabled
        voiceClipAudition.audioOutputEnabled = audioOutputEnabled

        // Include saves by importers and other windows that share our main context.
        observers.append(NotificationCenter.default.addObserver(
            forName: ModelContext.didSave, object: container.mainContext, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.invalidateExportContext() }
        })
        for name in [NSControl.textDidEndEditingNotification, NSText.didEndEditingNotification,
                     NSWindow.willCloseNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // Any window of the app counts, also the ones of macOS for input sources. A row of Classic ends its step itself.
                MainActor.assumeIsolated { _ = self?.flushPendingCueEdits(keepsOneStep: true) }
            })
        }
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.flushPendingCueEdits()
                self.batchTask?.cancel()
                self.batchRecoveryTask?.cancel()
                self.stopExtraction()
                self.engines.cancelBackgroundWork()
                self.frameScrubber.cancelAll()
                self.cueStills.cancelAll()
                self.cancelCaptureZoneDetection()
                self.inspectionTask?.cancel()
                self.sessionLoadTask?.cancel()
                self.cancelSubCompareImports()
                self.cancelSubCompareBackgroundWork()
                self.cancelTimingFixerBackgroundWork()
                self.cancelAIDraftsBackgroundWork()
                self.cancelGlossaryExtractBackgroundWork()
                self.cancelDialoguePolisherBackgroundWork()
                self.cancelSeasonConsistencyAudit()
                self.cancelTheaterQCBackgroundWork()
                self.bdmvRemuxTask?.cancel()
                self.mediaStatusCheckTask?.cancel()
                self.seasonRelinkScanTask?.cancel()
                self.nativeBitmapProbeTask?.cancel()
                self.smartDropTask?.cancel()
                // Finish already submitted atomic writes before the application exits.
                self.sessionFiles.sync {}
                self.cacheFiles.sync {}
            }
        })
        self.engines.workerSync = workerSync
        self.workerSync.modelCache = modelCache
        self.engines.onConfigurationChanged = { [weak self] in
            self?.syncMenuState()
        }
        self.modelCache.onBudgetChanged = { [weak self] in
            guard let self else { return }
            self.engines.syncLocalOfflineDefaultForBudget(self.modelCache.effectiveBudgetGB)
        }
        self.subCompareOnSessionMutated = { [weak self] in
            self?.persistCurrentSubCompareSession()
            self?.refreshTheaterQCSlots()
        }
        syncMenuState()
        retryPendingSpotlightDeletions()
    }

    /// Only the app itself calls this, and only with the user's own store. Tests, snapshots and the self-test have no
    /// policy, so they can never ask for an administrator.
    func allowWiredLimitLeases() {
        guard !Store.isOverridden else { return }
        Task { [modelCache] in
            await MetalWiredLimitLeaseManager.shared.setPolicy { [weak modelCache] in await modelCache?.wiredLimitPolicy }
        }
    }

    isolated deinit {
        rawCaptureTask?.cancel()
        relayImportTask?.cancel()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        cueSaveTask?.cancel()
        inspectionTask?.cancel()
        sessionLoadTask?.cancel()
        subCompareReferenceTask?.cancel()
        for task in subCompareImportTasks.values { task.cancel() }
        batchRecoveryTask?.cancel()
        cueStills.cancelAll()
        captureZoneTask?.cancel()
        scanWatchdog?.cancel()
        extractionTask?.cancel()
        batchTask?.cancel()
        subCompareAlignmentTask?.cancel()
        subCompareAttachTask?.cancel()
        subCompareSTTTask?.cancel()
        subCompareEnrichTask?.cancel()
        subCompareJudgeTask?.cancel()
        subComparePolishTask?.cancel()
        subCompareWaveformTask?.cancel()
        seasonConsistencyTask?.cancel()
        subCompareAudioCheckTask?.cancel()
        timingFixerLoadTask?.cancel()
        timingFixerAuditTask?.cancel()
        timingFixerAttachTask?.cancel()
        timingFixerWaveformTask?.cancel()
        timingFixerWordTimingTask?.cancel()
        karaokeShotCutTask?.cancel()
        karaokeShotCutProcessBox.cancel()
        subReviewTools.stop()
        capturePipeline.cancelTasks()
        aiDraftsTask?.cancel()
        glossaryExtractTask?.cancel()
        dialoguePolisherTask?.cancel()
        smartDropTask?.cancel()
        theaterQCOpenTask?.cancel()
        theaterQCSlotTask?.cancel()
        theaterQCNotesTask?.cancel()
        theaterQCPillTask?.cancel()
        theaterQCSubtitleTask?.cancel()
        for task in theaterQCFrameTasks.values { task.cancel() }
        bdmvRemuxTask?.cancel()
        mediaStatusCheckTask?.cancel()
        seasonRelinkScanTask?.cancel()
        nativeBitmapProbeTask?.cancel()
        for task in translatorNotesLoadTasks.values { task.cancel() }
        for task in spotlightTasks.values { task.cancel() }
        spreadsheetImportSession?.task?.cancel()
        projectArchiveRestoreSession?.task?.cancel()
    }

    func pipelineStages(for job: ExtractionJob?) -> [PipelineStage] {
        guard let job else { return PipelineStage.allCases }
        let plan = bitmapPipelinePlan(for: job)
        var stages: [PipelineStage] = plan.skipsVideoFrameScan ? [] : [.stage1CueDetection]
        if plan.runsAudioSTT { stages.append(.stage15AudioSTT) }
        if plan.runsStage2VLM { stages.append(.stage2VisionOCR) }
        if plan.runsStage25Enrichment { stages.append(.stage25Enrichment) }
        if plan.runsStage35QA { stages.append(.stage35TranslationQA) }
        return stages
    }

    var settingsSpeechLocale: String {
        if sidebar == .subCompare {
            return engines.configuration.forEpisode(languageOverride: subCompareSTTLanguageOverride)
                .speechLocale(sourceLanguage: resolvedSubComparePreset()?.sourceLanguage ?? "jpn",
                              audioLanguageTag: subCompareAudioLanguageTag)
        }
        if let job = selectedJobUID.flatMap({ fetchJob(uid: $0) }) ?? firstJob() {
            let inputs = stageCacheInputs(for: job)
            return inputs.engines.speechLocale(sourceLanguage: inputs.preset.sourceLanguage, audioLanguageTag: inputs.audioLanguageTag)
        }
        let presets = fetchPresets()
        let preset = presets.first { $0.uid == selectedPresetUID } ?? presets.first
        return engines.configuration.speechLocale(sourceLanguage: preset?.sourceLanguage ?? "jpn", audioLanguageTag: nil)
    }

    func firstPipelineIssue(stages: [PipelineStage], language: String = "jpn", bitmap: Bool = false,
                            inputs: StageCacheInputs? = nil, fixture: EngineReadinessContext? = nil) -> EngineCheck? {
        let config = inputs?.engines ?? engines.configuration
        let isolated = fixture != nil && SelfTest.requested && Store.isOverridden
        var context = (isolated ? fixture : nil) ?? engines.readinessContext(modelCache, language: inputs?.preset.sourceLanguage ?? language)
        context.audioLanguageTag = inputs?.audioLanguageTag
        if let issue = EngineRegistry.firstIssue(in: stages, config: config, context: context) {
            return issue
        }
        if EngineRegistry.requiresWorker(for: stages, config: config, bitmap: bitmap),
           workerSync.state == .syncing || !context.worker.hasInterpreter {
            return EngineCheck(.packageNotInstalled, "Install the Python worker in Dependencies.")
        }
        if stages.contains(.stage1CueDetection) || stages.contains(.stage15AudioSTT),
           dependencies.hasCompletedInitialProbe && dependencies.probes[.ffmpeg]?.isInstalled != true {
            return EngineCheck(.packageNotInstalled, "Install or locate ffmpeg in Dependencies.")
        }
        return nil
    }

    func pipelineReadiness(for job: ExtractionJob?, language: String) -> (summary: ReadinessSummary, issue: EngineCheck?) {
        let stages = pipelineStages(for: job)
        let bitmap = job?.inputSourceKind.isBitmapSubtitle == true
        let config = engines.configuration
        let tools = EngineRegistry.requiredTools(for: config, stages: stages, bitmap: bitmap)
        var summary = dependencies.readinessSummary(presetName: engines.activePreset.title, requiredTools: tools)
        let inputs = config.stage15Engine == .appleSpeechAnalyzer ? job.map(stageCacheInputs) : nil
        let issue = firstPipelineIssue(stages: stages, language: language, bitmap: bitmap, inputs: inputs)
        if let issue { summary.missingItems.append(issue.detail) }
        return (summary, issue)
    }

    func activeReadinessSummary() -> ReadinessSummary {
        pipelineReadiness(for: nil, language: "jpn").summary
    }

    func firstJob(predicate: Predicate<ExtractionJob>? = nil) -> ExtractionJob? {
        var descriptor = FetchDescriptor<ExtractionJob>(
            predicate: predicate, sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return try? container.mainContext.fetch(descriptor).first
    }

    func fetchJob(uid: UUID) -> ExtractionJob? {
        firstJob(predicate: #Predicate { $0.uid == uid })
    }

    func fetchCue(uid: UUID) -> SubtitleCue? {
        var descriptor = FetchDescriptor<SubtitleCue>(predicate: #Predicate { $0.uid == uid })
        descriptor.fetchLimit = 1
        return try? container.mainContext.fetch(descriptor).first
    }

    func fetchCues(for jobUID: UUID) -> [SubtitleCue] {
        let descriptor = FetchDescriptor<SubtitleCue>(
            predicate: #Predicate { $0.jobUID == jobUID }, sortBy: [SortDescriptor(\.index)]
        )
        return (try? container.mainContext.fetch(descriptor)) ?? []
    }

    func hasCues(for jobUID: UUID) -> Bool {
        var descriptor = FetchDescriptor<SubtitleCue>(predicate: #Predicate { $0.jobUID == jobUID })
        descriptor.fetchLimit = 1
        return ((try? container.mainContext.fetchCount(descriptor)) ?? 0) > 0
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
              let cue = fetchCue(uid: uid) else { return }
        if sidebar == .flaggedReview {
            return verifyCueAndAdvance(uid: uid, visibleCueUIDs: reviewRows(around: cue), undoManager: undoManager)
        }
        let previous = cue.isVerified
        cue.isVerified = true
        try? container.mainContext.save()
        undoManager?.registerUndo(withTarget: self) { model in
            if let restored = model.fetchCue(uid: uid) {
                restored.isVerified = previous
                try? model.container.mainContext.save()
            }
        }
        undoManager?.setActionName("Verify Cue")
    }

    func toggleSelectedCueItalic(undoManager: UndoManager? = nil) {
        guard let uid = selectedCueUID,
              let cue = fetchCue(uid: uid) else { return }
        cue.isItalic.toggle()
        try? container.mainContext.save()
        undoManager?.registerUndo(withTarget: self) { model in
            if let target = model.fetchCue(uid: uid) {
                target.isItalic.toggle()
                try? model.container.mainContext.save()
            }
        }
        undoManager?.setActionName("Toggle Italic")
    }

    func toggleSelectedCueTopZone(undoManager: UndoManager? = nil) {
        guard let uid = selectedCueUID,
              let cue = fetchCue(uid: uid) else { return }
        let previous = cue.zoneRaw
        cue.zoneRaw = previous == "top" ? "bottom" : "top"
        try? container.mainContext.save()
        undoManager?.registerUndo(withTarget: self) { model in
            if let target = model.fetchCue(uid: uid) {
                target.zoneRaw = previous
                try? model.container.mainContext.save()
            }
        }
        undoManager?.setActionName("Toggle Top Zone")
    }

    func toggleSelectedCueDualSpeaker(undoManager: UndoManager? = nil) {
        guard let uid = selectedCueUID,
              let cue = fetchCue(uid: uid) else { return }
        cue.isDualSpeaker.toggle()
        try? container.mainContext.save()
        undoManager?.registerUndo(withTarget: self) { model in
            if let target = model.fetchCue(uid: uid) {
                target.isDualSpeaker.toggle()
                try? model.container.mainContext.save()
            }
        }
        undoManager?.setActionName("Toggle Dual Speaker")
    }

    func markSelectedCueAsNoise(undoManager: UndoManager? = nil) {
        if let uid = selectedCueUID { toggleNoise(uid: uid, undoManager: undoManager) }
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
        let canPolish: Bool = {
            switch sidebar {
            case .flaggedReview, .sttCompare:
                return selectedCueUID != nil
            case .subCompare:
                return !subCompareRows.isEmpty
            default:
                return false
            }
        }()
        MenuState.shared.update(
            hasSelectedJob: selectedJobUID != nil,
            hasSelectedCue: selectedCueUID != nil,
            hasAnyCues: hasExportableJob,
            hasSubCompareRows: !subCompareRows.isEmpty,
            isSubCompareActive: sidebar == .subCompare,
            isSTTCompareActive: sidebar == .sttCompare,
            isPresetsActive: sidebar == .presetsGlossary,
            canPolishLine: canPolish,
            selectedLineCount: lineSelection.ids.count,
            isExtracting: isExtracting,
            textScale: textScale,
            activePreset: engines.activePreset
        )
        TheaterQCMenuState.shared.update(canOpen: theaterQC == nil && defaultTheaterQCScope != nil)
    }
}

private extension Double {
    var roundedToTenth: Double {
        (self * 10).rounded() / 10
    }
}
