import Foundation
import MultiLockOnSystemKit
import Observation

// MARK: - 22h Transient state of the app, kept outside `Models.swift`

// Nothing here is saved. Views and tests go on using `model.theaterQC` and the other names: `AppModel` passes them on
// below, and SwiftUI still observes each property by itself, on the controller that owns it.

/// Which sheet, notice or window is open now.
@MainActor
@Observable
final class WorkspacePresentationController {
    var pipelineIssue: EngineCheck? {
        didSet { showingPipelineIssue = pipelineIssue != nil }
    }
    var showingPipelineIssue = false

    // 12-19b Help > Keyboard Shortcuts… (⌘/) HUD (`KeyboardShortcutsHUDView.swift`).
    var showKeyboardShortcuts = false
    var isCommandPalettePresented = false
    var recentCommandPaletteIDs: [CommandPaletteCommandID] = []
    var workspaceSheet: WorkspaceSheet?
    var showKitGallery: Bool = ProcessInfo.processInfo.environment["APP_KIT_GALLERY"] == "1"

    /// 12-19a Checkpoints & Diff (`AppModel+Checkpoints.swift`, `EpisodeCheckpointsSheetView.swift`).
    var episodeCheckpoints: EpisodeCheckpointsSession?
    // 12-21c-2 Spreadsheet Round-Trip & Complete Project Archive
    var spreadsheetImportSession: SpreadsheetImportSession?
    var projectArchiveExportSession: ProjectArchiveExportSession?
    var projectArchiveRestoreSession: ProjectArchiveRestoreSession?
    var projectArchiveNotice: ProjectArchiveNotice?
    var activeProjectFileURL: URL?
    var projectEdited = false
    var projectTransition: WorkspaceProjectTransitionAlert?
    var projectPresetConflict: ProjectPresetConflict?
    var projectError: String?
    var projectBusy = false
    @ObservationIgnored var projectRevision: UInt64 = 0
    @ObservationIgnored var episodeRefreshTask: Task<Void, Never>?
    /// 12-15b-2 Season Auto-Master Queue (`AppModel+AutoMaster.swift`, `SeasonAutoMasterSheetView.swift`).
    var seasonAutoMasterSession: SeasonAutoMasterSession?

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
    var frameTimingNote: FrameTimingNote?

    // 12-21b Multi-Monitor Pop-Out & Context Rail
    var popOutMonitorMode: PopOutMonitorMode?
    var isPopOutMonitorOpen = false
    var showReviewContextRail = false
    /// A newer request for the pop-out monitor makes an older one stop before it opens anything.
    @ObservationIgnored var popOutGeneration = UUID()
    @ObservationIgnored var popOutTeardownTask: Task<Void, Never>?

    /// For the end of the app model. The teardown of the pop-out player always runs to its end.
    func cancelTasks() {
        episodeRefreshTask?.cancel()
        spreadsheetImportSession?.task?.cancel()
        projectArchiveRestoreSession?.task?.cancel()
    }
}

/// The season tools of Capture & Queue. What they compute runs off the main actor.
@MainActor
@Observable
final class SeasonToolsController {
    // S-055 Season Consistency (`AppModel+SeasonConsistency.swift`)
    var showSeasonConsistency = false
    var seasonConsistencyReport: SeasonConsistencyReport?
    var seasonConsistencyAnchorPresetUID: UUID?
    var seasonConsistencyErrorMessage: String?
    var isAuditingSeason = false
    @ObservationIgnored var seasonConsistencyTask: Task<Void, Never>?
    /// A run whose generation is over writes nothing.
    @ObservationIgnored var seasonConsistencyGeneration: UInt64 = 0

    // 12-20a-2 Season Intelligence (Local Semantic Search, Recaps & OP/ED Version Clusters)
    var seasonIntelligenceRecaps: [RecapMatchSpan] = []
    var seasonIntelligenceOPEDReport: OPEDVersionReport = .empty
    var seasonSearchDocuments: [SemanticSearchCueDocument] = []
    var seasonSearchQuery = ""
    var seasonSearchSpeakerFilter = ""
    var seasonSearchEpisodeFilter: UUID?
    var seasonSearchApprovedOnly = false
    var seasonSearchResults: [SemanticSearchResult] = []
    var isComputingSeasonIntelligence = false
    @ObservationIgnored var seasonIntelligenceTask: Task<Void, Never>?
    @ObservationIgnored var seasonIntelligenceGeneration: UInt64 = 0
    /// 12-20a-2 bumped whenever Season Translation Memory or OCR Correction Memory changes (never invalidates Stage Cache or MasteringFingerprint).
    var seasonMemoryRevision: UInt64 = 0

    // 12-19b Season Progress Matrix (`AppModel+SeasonProgress.swift`)
    var seasonProgressSummary: SeasonProgressSummary?
    var seasonProgressPresetFilter: UUID?
    var seasonProgressErrorMessage: String?
    var isComputingSeasonProgress = false
    @ObservationIgnored var seasonProgressTask: Task<Void, Never>?
    @ObservationIgnored var seasonProgressGeneration: UInt64 = 0

    /// Stops the audit and, with it, Season Intelligence.
    func cancelConsistency() {
        seasonConsistencyTask?.cancel()
        seasonConsistencyTask = nil
        seasonConsistencyGeneration &+= 1
        isAuditingSeason = false
        cancelIntelligence()
    }

    func cancelIntelligence() {
        seasonIntelligenceTask?.cancel()
        seasonIntelligenceTask = nil
        seasonIntelligenceGeneration &+= 1
        isComputingSeasonIntelligence = false
    }

    func cancelProgress() {
        seasonProgressTask?.cancel()
        seasonProgressTask = nil
        seasonProgressGeneration &+= 1
        isComputingSeasonProgress = false
    }

    /// For the end of the app model: nothing is left to tell.
    func cancelTasks() {
        seasonConsistencyTask?.cancel()
        seasonIntelligenceTask?.cancel()
        seasonProgressTask?.cancel()
    }
}

/// 12-15a The open Theater QC and what it is still working on (`AppModel+TheaterQC.swift`).
@MainActor
@Observable
final class TheaterQCRuntimeController {
    var theaterQC: TheaterQCSession? { didSet { sessionDidChange?() } }
    /// 12-20a-2 bumped when Theater QC viewing progress updates so Season Progress Matrix refreshes.
    var theaterQCViewingRevision: UInt64 = 0

    /// The menu follows every opening and closing.
    @ObservationIgnored var sessionDidChange: (() -> Void)?
    @ObservationIgnored var theaterQCOpenTask: Task<Void, Never>?
    /// Releases the decoder. Nothing cancels it, and the next opening waits for it.
    @ObservationIgnored var theaterQCTeardownTask: Task<Void, Never>?
    @ObservationIgnored var theaterQCSlotTask: Task<Void, Never>?
    @ObservationIgnored var theaterQCNotesTask: Task<Void, Never>?
    @ObservationIgnored var theaterQCPillTask: Task<Void, Never>?
    @ObservationIgnored var theaterQCSubtitleTask: Task<Void, Never>?
    @ObservationIgnored var theaterQCProgressTask: Task<Void, Never>?
    @ObservationIgnored var theaterQCBaselineTask: Task<Void, Never>?
    @ObservationIgnored var theaterQCFrameTasks: [UUID: Task<Void, Never>] = [:]
    /// Saved notes whose frame grab is still running, and finished paths kept for redo.
    @ObservationIgnored var theaterQCPendingFrameNoteIDs = Set<UUID>()
    @ObservationIgnored var theaterQCFramePaths: [UUID: String] = [:]

    /// What a session prepares in the background. A frame grab outlives its session, because its note is saved.
    func cancelSessionTasks() {
        theaterQCOpenTask?.cancel()
        theaterQCSlotTask?.cancel()
        theaterQCNotesTask?.cancel()
        theaterQCPillTask?.cancel()
        theaterQCSubtitleTask?.cancel()
        theaterQCProgressTask?.cancel()
        theaterQCBaselineTask?.cancel()
    }

    /// For the end of the app or its model: also the frame grabs.
    func cancelTasks() {
        cancelSessionTasks()
        for task in theaterQCFrameTasks.values { task.cancel() }
        theaterQCFrameTasks.removeAll()
    }
}

// MARK: - The names that views and tests use

extension AppModel {
    var pipelineIssue: EngineCheck? { get { presentation.pipelineIssue } set { presentation.pipelineIssue = newValue } }
    var showingPipelineIssue: Bool { get { presentation.showingPipelineIssue } set { presentation.showingPipelineIssue = newValue } }
    var showKeyboardShortcuts: Bool { get { presentation.showKeyboardShortcuts } set { presentation.showKeyboardShortcuts = newValue } }
    var isCommandPalettePresented: Bool { get { presentation.isCommandPalettePresented } set { presentation.isCommandPalettePresented = newValue } }
    var recentCommandPaletteIDs: [CommandPaletteCommandID] { get { presentation.recentCommandPaletteIDs } set { presentation.recentCommandPaletteIDs = newValue } }
    var workspaceSheet: WorkspaceSheet? { get { presentation.workspaceSheet } set { presentation.workspaceSheet = newValue } }
    var showKitGallery: Bool { get { presentation.showKitGallery } set { presentation.showKitGallery = newValue } }
    var episodeCheckpoints: EpisodeCheckpointsSession? { get { presentation.episodeCheckpoints } set { presentation.episodeCheckpoints = newValue } }
    var spreadsheetImportSession: SpreadsheetImportSession? { get { presentation.spreadsheetImportSession } set { presentation.spreadsheetImportSession = newValue } }
    var projectArchiveExportSession: ProjectArchiveExportSession? { get { presentation.projectArchiveExportSession } set { presentation.projectArchiveExportSession = newValue } }
    var projectArchiveRestoreSession: ProjectArchiveRestoreSession? { get { presentation.projectArchiveRestoreSession } set { presentation.projectArchiveRestoreSession = newValue } }
    var projectArchiveNotice: ProjectArchiveNotice? { get { presentation.projectArchiveNotice } set { presentation.projectArchiveNotice = newValue } }
    var seasonAutoMasterSession: SeasonAutoMasterSession? { get { presentation.seasonAutoMasterSession } set { presentation.seasonAutoMasterSession = newValue } }
    var expandedLyricsSlot: ThemeSlot? { get { presentation.expandedLyricsSlot } set { presentation.expandedLyricsSlot = newValue } }
    var themeLyricsSheet: ThemeLyricsRequest? { get { presentation.themeLyricsSheet } set { presentation.themeLyricsSheet = newValue } }
    var themeLyricsNotices: [UUID: ThemeLyricsNotice] { get { presentation.themeLyricsNotices } set { presentation.themeLyricsNotices = newValue } }
    var seasonThemeNotices: [UUID: SeasonThemeNotice] { get { presentation.seasonThemeNotices } set { presentation.seasonThemeNotices = newValue } }
    var noiseNotice: NoiseNotice? { get { presentation.noiseNotice } set { presentation.noiseNotice = newValue } }
    var ignoredNoiseCounts: [UUID: Int] { get { presentation.ignoredNoiseCounts } set { presentation.ignoredNoiseCounts = newValue } }
    var frameTimingNote: FrameTimingNote? { get { presentation.frameTimingNote } set { presentation.frameTimingNote = newValue } }
    var popOutMonitorMode: PopOutMonitorMode? { get { presentation.popOutMonitorMode } set { presentation.popOutMonitorMode = newValue } }
    var isPopOutMonitorOpen: Bool { get { presentation.isPopOutMonitorOpen } set { presentation.isPopOutMonitorOpen = newValue } }
    var showReviewContextRail: Bool { get { presentation.showReviewContextRail } set { presentation.showReviewContextRail = newValue } }
    var popOutTeardownTask: Task<Void, Never>? { presentation.popOutTeardownTask }
}

extension AppModel {
    var showSeasonConsistency: Bool { get { seasonTools.showSeasonConsistency } set { seasonTools.showSeasonConsistency = newValue } }
    var seasonConsistencyReport: SeasonConsistencyReport? { get { seasonTools.seasonConsistencyReport } set { seasonTools.seasonConsistencyReport = newValue } }
    var seasonConsistencyAnchorPresetUID: UUID? { get { seasonTools.seasonConsistencyAnchorPresetUID } set { seasonTools.seasonConsistencyAnchorPresetUID = newValue } }
    var seasonConsistencyErrorMessage: String? { get { seasonTools.seasonConsistencyErrorMessage } set { seasonTools.seasonConsistencyErrorMessage = newValue } }
    var isAuditingSeason: Bool { get { seasonTools.isAuditingSeason } set { seasonTools.isAuditingSeason = newValue } }
    var seasonConsistencyTask: Task<Void, Never>? { seasonTools.seasonConsistencyTask }
    var seasonIntelligenceRecaps: [RecapMatchSpan] { get { seasonTools.seasonIntelligenceRecaps } set { seasonTools.seasonIntelligenceRecaps = newValue } }
    var seasonIntelligenceOPEDReport: OPEDVersionReport { get { seasonTools.seasonIntelligenceOPEDReport } set { seasonTools.seasonIntelligenceOPEDReport = newValue } }
    var seasonSearchDocuments: [SemanticSearchCueDocument] { get { seasonTools.seasonSearchDocuments } set { seasonTools.seasonSearchDocuments = newValue } }
    var seasonSearchQuery: String { get { seasonTools.seasonSearchQuery } set { seasonTools.seasonSearchQuery = newValue } }
    var seasonSearchSpeakerFilter: String { get { seasonTools.seasonSearchSpeakerFilter } set { seasonTools.seasonSearchSpeakerFilter = newValue } }
    var seasonSearchEpisodeFilter: UUID? { get { seasonTools.seasonSearchEpisodeFilter } set { seasonTools.seasonSearchEpisodeFilter = newValue } }
    var seasonSearchApprovedOnly: Bool { get { seasonTools.seasonSearchApprovedOnly } set { seasonTools.seasonSearchApprovedOnly = newValue } }
    var seasonSearchResults: [SemanticSearchResult] { get { seasonTools.seasonSearchResults } set { seasonTools.seasonSearchResults = newValue } }
    var isComputingSeasonIntelligence: Bool { get { seasonTools.isComputingSeasonIntelligence } set { seasonTools.isComputingSeasonIntelligence = newValue } }
    var seasonMemoryRevision: UInt64 { get { seasonTools.seasonMemoryRevision } set { seasonTools.seasonMemoryRevision = newValue } }
    var seasonProgressSummary: SeasonProgressSummary? { get { seasonTools.seasonProgressSummary } set { seasonTools.seasonProgressSummary = newValue } }
    var seasonProgressPresetFilter: UUID? { get { seasonTools.seasonProgressPresetFilter } set { seasonTools.seasonProgressPresetFilter = newValue } }
    var seasonProgressErrorMessage: String? { get { seasonTools.seasonProgressErrorMessage } set { seasonTools.seasonProgressErrorMessage = newValue } }
    var isComputingSeasonProgress: Bool { get { seasonTools.isComputingSeasonProgress } set { seasonTools.isComputingSeasonProgress = newValue } }
    var seasonProgressTask: Task<Void, Never>? { seasonTools.seasonProgressTask }
}

extension AppModel {
    var theaterQC: TheaterQCSession? { get { theaterQCRuntime.theaterQC } set { theaterQCRuntime.theaterQC = newValue } }
    var theaterQCViewingRevision: UInt64 { theaterQCRuntime.theaterQCViewingRevision }
    var theaterQCTeardownTask: Task<Void, Never>? { theaterQCRuntime.theaterQCTeardownTask }
    var theaterQCSubtitleTask: Task<Void, Never>? { theaterQCRuntime.theaterQCSubtitleTask }
}
