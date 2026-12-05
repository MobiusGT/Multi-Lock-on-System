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
    var selectedAudioTrackLabel: String = "Track 1 — Japanese (jpn, AAC 2.0)"
    var presetName: String = "Default"
    var cueCount: Int = 0
    var flaggedCount: Int = 0
    var durationSeconds: Double = 0
    var videoResolution: String = "1920×1080"
    var frameRate: Double = 23.976
    var activeStageSummary: String = "Ready"
    var createdAt: Date = Date.now

    var status: JobStatus {
        get { JobStatus(rawValue: statusRaw) ?? .queued }
        set { statusRaw = newValue.rawValue }
    }

    init(
        uid: UUID = UUID(),
        title: String,
        sourcePath: String,
        status: JobStatus = .queued,
        selectedAudioTrackIndex: Int = 0,
        selectedAudioTrackLabel: String = "Track 1 — Japanese (jpn, AAC 2.0)",
        presetName: String = "Default",
        cueCount: Int = 0,
        flaggedCount: Int = 0,
        durationSeconds: Double = 0
    ) {
        self.uid = uid
        self.title = title
        self.sourcePath = sourcePath
        self.statusRaw = status.rawValue
        self.selectedAudioTrackIndex = selectedAudioTrackIndex
        self.selectedAudioTrackLabel = selectedAudioTrackLabel
        self.presetName = presetName
        self.cueCount = cueCount
        self.flaggedCount = flaggedCount
        self.durationSeconds = durationSeconds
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
    var exclusionMaskCount: Int = 0
    var styleSampleCount: Int = 0
    var glossaryTermsRaw: String = ""
    var createdAt: Date = Date.now

    var glossaryTerms: [String] {
        glossaryTermsRaw.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    init(
        uid: UUID = UUID(),
        name: String,
        sourceLanguage: String = "jpn",
        hasTopZone: Bool = false,
        exclusionMaskCount: Int = 0,
        styleSampleCount: Int = 0,
        glossaryTerms: [String] = []
    ) {
        self.uid = uid
        self.name = name
        self.sourceLanguage = sourceLanguage
        self.hasTopZone = hasTopZone
        self.exclusionMaskCount = exclusionMaskCount
        self.styleSampleCount = styleSampleCount
        self.glossaryTermsRaw = glossaryTerms.joined(separator: "\n")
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

    var sidebar: SidebarItem? = .captureQueue
    var selectedJobUID: UUID? { didSet { syncMenuState() } }
    var selectedCueUID: UUID? { didSet { syncMenuState() } }
    var selectedPresetUID: UUID?
    var searchText: String = ""
    var showInspector: Bool = false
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
        let snapshotMasks = preset.exclusionMaskCount
        let snapshotSamples = preset.styleSampleCount
        let snapshotGlossary = preset.glossaryTerms

        container.mainContext.delete(preset)
        try? container.mainContext.save()
        if selectedPresetUID == uid { selectedPresetUID = nil }

        undoManager?.registerUndo(withTarget: self) { model in
            let restored = ShowPreset(
                uid: uid,
                name: snapshotName,
                sourceLanguage: snapshotLang,
                hasTopZone: snapshotTop,
                exclusionMaskCount: snapshotMasks,
                styleSampleCount: snapshotSamples,
                glossaryTerms: snapshotGlossary
            )
            model.container.mainContext.insert(restored)
            try? model.container.mainContext.save()
            model.selectedPresetUID = uid
        }
        undoManager?.setActionName("Delete Show Preset")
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
