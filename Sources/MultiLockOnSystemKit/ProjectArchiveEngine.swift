import CryptoKit
import Darwin
import Foundation

// MARK: - 12-21c-2 Complete Project Archive & Restore (`.mlosarchive`)

/// SHA-256 integrity record for one file stored inside a `.mlosarchive` package.
public struct ArchiveFileDigest: Codable, Equatable, Hashable, Sendable {
    public var relativePath: String
    public var byteCount: Int
    public var sha256Hex: String

    public init(relativePath: String, byteCount: Int, sha256Hex: String) {
        self.relativePath = relativePath
        self.byteCount = byteCount
        self.sha256Hex = sha256Hex.lowercased()
    }
}

/// Versioned integrity manifest written at the root (`manifest.json`) of every `.mlosarchive` bundle.
public struct ProjectArchiveManifest: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1
    public static let defaultExcludedCategories: [String] = [
        "credentials",
        "cache",
        "downloaded_models",
        "source_media",
    ]

    public var schemaVersion: Int
    public var archiveID: UUID
    public var createdAtMs: Int64
    public var appVersion: String
    public var projectID: UUID
    public var projectTitle: String
    public var episodeTitle: String
    public var showPresetName: String?
    public var showPresetID: UUID?
    public var cueCount: Int
    public var hasUnsnapshottedEdits: Bool
    public var checkpointCount: Int
    public var theaterQCNoteCount: Int
    public var exportRecordCount: Int
    public var translatorNoteCount: Int
    public var hasSubCompareSession: Bool
    public var excludedCategories: [String]
    public var files: [ArchiveFileDigest]

    public init(
        schemaVersion: Int = ProjectArchiveManifest.currentSchemaVersion,
        archiveID: UUID = UUID(),
        createdAtMs: Int64 = EpisodeCheckpoint.milliseconds(since1970: .now),
        appVersion: String,
        projectID: UUID,
        projectTitle: String,
        episodeTitle: String,
        showPresetName: String? = nil,
        showPresetID: UUID? = nil,
        cueCount: Int,
        hasUnsnapshottedEdits: Bool = false,
        checkpointCount: Int = 0,
        theaterQCNoteCount: Int = 0,
        exportRecordCount: Int = 0,
        translatorNoteCount: Int = 0,
        hasSubCompareSession: Bool = false,
        excludedCategories: [String] = ProjectArchiveManifest.defaultExcludedCategories,
        files: [ArchiveFileDigest] = []
    ) {
        self.schemaVersion = schemaVersion
        self.archiveID = archiveID
        self.createdAtMs = createdAtMs
        self.appVersion = appVersion
        self.projectID = projectID
        self.projectTitle = projectTitle
        self.episodeTitle = episodeTitle
        self.showPresetName = showPresetName
        self.showPresetID = showPresetID
        self.cueCount = cueCount
        self.hasUnsnapshottedEdits = hasUnsnapshottedEdits
        self.checkpointCount = checkpointCount
        self.theaterQCNoteCount = theaterQCNoteCount
        self.exportRecordCount = exportRecordCount
        self.translatorNoteCount = translatorNoteCount
        self.hasSubCompareSession = hasSubCompareSession
        self.excludedCategories = excludedCategories
        self.files = files
    }

    public var createdAt: Date {
        Date(timeIntervalSince1970: Double(createdAtMs) / 1_000)
    }
}

// MARK: - Complete Live State Snapshot (`snapshot/project_state.json`)

/// Complete serializable snapshot of a live `ExtractionJob` SwiftData model (strictly excluding credentials & caches).
public struct ArchivedExtractionJob: Codable, Equatable, Sendable {
    public var uid: UUID
    public var title: String
    public var sourcePath: String
    public var statusRaw: String
    public var selectedAudioTrackIndex: Int
    public var sttLanguageOverrideRaw: String?
    public var sttExtraVocabularyRaw: String?
    public var selectedAudioTrackLabel: String
    public var isAudioTrackManuallyPinned: Bool
    public var probedAudioTracks: [AudioTrackInfo]
    public var probedSubtitleTracks: [SubtitleTrackInfo]
    public var probedChapters: [MediaChapter]
    public var hasOrderedChapters: Bool
    public var selectedSubtitleTrackIndex: Int
    public var selectedSubtitleCodec: String
    public var forcedSubtitlesOnly: Bool
    public var presetUID: UUID?
    public var presetName: String
    public var cueCount: Int
    public var flaggedCount: Int
    public var durationSeconds: Double
    public var videoCodec: String
    public var videoWidth: Int
    public var videoHeight: Int
    public var sampleAspectRatio: String
    public var displayAspectRatio: String
    public var frameRate: Double
    public var activeStageSummary: String
    public var staleStagesRaw: String
    public var enableTranslationQA: Bool
    public var isAIDraft: Bool
    public var draftWarningDismissed: Bool
    public var translationRevisions: [TranslationRevisionEntry]
    public var queueOrder: Int
    public var autoExportOnCompletion: Bool
    public var lastErrorMessage: String
    public var inputSourceKindRaw: String
    public var companionVideoPath: String
    public var companionIFOPath: String
    public var companionSubPath: String
    public var dvdTitleNumber: Int
    public var dvdSubtitleStreamID: Int
    public var dvdSubtitleTrackLabel: String
    public var enableStage2VLM: Bool
    public var enableAudioCrossCheck: Bool
    public var mediaSourceDescriptor: MediaSourceDescriptor?
    public var speakerCentroids: [EpisodeSpeakerCentroid]
    public var trackCueInclusionOverrides: [TrackCueInclusionOverride]
    public var createdAtMs: Int64

    public init(
        uid: UUID,
        title: String,
        sourcePath: String,
        statusRaw: String = "completed",
        selectedAudioTrackIndex: Int = 0,
        sttLanguageOverrideRaw: String? = nil,
        sttExtraVocabularyRaw: String? = nil,
        selectedAudioTrackLabel: String = "Track 1 — Japanese (jpn), AAC 2.0",
        isAudioTrackManuallyPinned: Bool = false,
        probedAudioTracks: [AudioTrackInfo] = [],
        probedSubtitleTracks: [SubtitleTrackInfo] = [],
        probedChapters: [MediaChapter] = [],
        hasOrderedChapters: Bool = false,
        selectedSubtitleTrackIndex: Int = 0,
        selectedSubtitleCodec: String = "",
        forcedSubtitlesOnly: Bool = false,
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
        frameRate: Double = 23.976,
        activeStageSummary: String = "Ready",
        staleStagesRaw: String = "",
        enableTranslationQA: Bool = false,
        isAIDraft: Bool = false,
        draftWarningDismissed: Bool = false,
        translationRevisions: [TranslationRevisionEntry] = [],
        queueOrder: Int = 0,
        autoExportOnCompletion: Bool = false,
        lastErrorMessage: String = "",
        inputSourceKindRaw: String = "burned_in_video",
        companionVideoPath: String = "",
        companionIFOPath: String = "",
        companionSubPath: String = "",
        dvdTitleNumber: Int = 1,
        dvdSubtitleStreamID: Int = 0x20,
        dvdSubtitleTrackLabel: String = "",
        enableStage2VLM: Bool = true,
        enableAudioCrossCheck: Bool = true,
        mediaSourceDescriptor: MediaSourceDescriptor? = nil,
        speakerCentroids: [EpisodeSpeakerCentroid] = [],
        trackCueInclusionOverrides: [TrackCueInclusionOverride] = [],
        createdAtMs: Int64 = EpisodeCheckpoint.milliseconds(since1970: .now)
    ) {
        self.uid = uid
        self.title = title
        self.sourcePath = sourcePath
        self.statusRaw = statusRaw
        self.selectedAudioTrackIndex = selectedAudioTrackIndex
        self.sttLanguageOverrideRaw = sttLanguageOverrideRaw
        self.sttExtraVocabularyRaw = sttExtraVocabularyRaw
        self.selectedAudioTrackLabel = selectedAudioTrackLabel
        self.isAudioTrackManuallyPinned = isAudioTrackManuallyPinned
        self.probedAudioTracks = probedAudioTracks
        self.probedSubtitleTracks = probedSubtitleTracks
        self.probedChapters = probedChapters
        self.hasOrderedChapters = hasOrderedChapters
        self.selectedSubtitleTrackIndex = selectedSubtitleTrackIndex
        self.selectedSubtitleCodec = selectedSubtitleCodec
        self.forcedSubtitlesOnly = forcedSubtitlesOnly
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
        self.frameRate = frameRate
        self.activeStageSummary = activeStageSummary
        self.staleStagesRaw = staleStagesRaw
        self.enableTranslationQA = enableTranslationQA
        self.isAIDraft = isAIDraft
        self.draftWarningDismissed = draftWarningDismissed
        self.translationRevisions = translationRevisions
        self.queueOrder = queueOrder
        self.autoExportOnCompletion = autoExportOnCompletion
        self.lastErrorMessage = lastErrorMessage
        self.inputSourceKindRaw = inputSourceKindRaw
        self.companionVideoPath = companionVideoPath
        self.companionIFOPath = companionIFOPath
        self.companionSubPath = companionSubPath
        self.dvdTitleNumber = dvdTitleNumber
        self.dvdSubtitleStreamID = dvdSubtitleStreamID
        self.dvdSubtitleTrackLabel = dvdSubtitleTrackLabel
        self.enableStage2VLM = enableStage2VLM
        self.enableAudioCrossCheck = enableAudioCrossCheck
        self.mediaSourceDescriptor = mediaSourceDescriptor
        self.speakerCentroids = speakerCentroids
        self.trackCueInclusionOverrides = trackCueInclusionOverrides
        self.createdAtMs = createdAtMs
    }
}

/// Complete serializable snapshot of a live `SubtitleCue` including unsnapshotted manual edits and `CueLockFlags`.
public struct ArchivedSubtitleCue: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID { uid }

    public var uid: UUID
    public var jobUID: UUID
    public var index: Int
    public var startMs: Int
    public var endMs: Int
    public var zoneRaw: String
    public var engineAText: String
    public var engineBText: String
    public var editedText: String
    public var isItalic: Bool
    public var isDualSpeaker: Bool
    public var secondaryText: String
    public var isNoise: Bool
    public var noiseReason: String
    public var isMissingLineProbe: Bool
    public var isVerified: Bool
    public var flagReasonsRaw: String
    public var sttOriginal: String
    public var sttRomanized: String
    public var sttEnglish: String
    public var sttSpeakerLabel: String
    public var sttPrimaryDialogueText: String
    public var sttMossDialogueText: String
    public var sttReconciliationSource: String
    public var sttReconciliationNote: String
    public var sttHonorificsJSON: String
    public var qaNote: String
    public var qaFlagReason: String
    public var qaSuggestion: String
    public var qaSuggestionIsAI: Bool
    public var cropFilename: String
    public var effectiveCropRect: NormalizedRect?
    public var wasAutoExpanded: Bool
    public var clippedEdgesRaw: String
    public var isTextClipped: Bool
    public var isTypeset: Bool
    public var isForced: Bool
    public var typesetCategory: String
    public var textColorHex: String
    public var isTypesetSweepProbe: Bool
    public var typesetBounds: NormalizedRect?
    public var stage2Confidence: Double
    public var hasLowTimingConfidence: Bool
    public var timingWarningReason: String?
    public var userModifiedText: Bool
    public var userModifiedTiming: Bool
    public var userApprovedText: Bool
    public var userApprovedTiming: Bool
    public var isBookmarked: Bool
    public var cueLocksRawValue: Int
    public var wasEscalated: Bool
    public var escalatedByModel: String?

    public var cueLocks: CueLockFlags {
        CueLockFlags(intRawValue: cueLocksRawValue)
    }

    public init(
        uid: UUID = UUID(),
        jobUID: UUID,
        index: Int,
        startMs: Int,
        endMs: Int,
        zoneRaw: String = "bottom",
        engineAText: String = "",
        engineBText: String = "",
        editedText: String,
        isItalic: Bool = false,
        isDualSpeaker: Bool = false,
        secondaryText: String = "",
        isNoise: Bool = false,
        noiseReason: String = "",
        isMissingLineProbe: Bool = false,
        isVerified: Bool = false,
        flagReasonsRaw: String = "",
        sttOriginal: String = "",
        sttRomanized: String = "",
        sttEnglish: String = "",
        sttSpeakerLabel: String = "",
        sttPrimaryDialogueText: String = "",
        sttMossDialogueText: String = "",
        sttReconciliationSource: String = "",
        sttReconciliationNote: String = "",
        sttHonorificsJSON: String = "",
        qaNote: String = "",
        qaFlagReason: String = "",
        qaSuggestion: String = "",
        qaSuggestionIsAI: Bool = false,
        cropFilename: String = "",
        effectiveCropRect: NormalizedRect? = nil,
        wasAutoExpanded: Bool = false,
        clippedEdgesRaw: String = "",
        isTextClipped: Bool = false,
        isTypeset: Bool = false,
        isForced: Bool = false,
        typesetCategory: String = "",
        textColorHex: String = "",
        isTypesetSweepProbe: Bool = false,
        typesetBounds: NormalizedRect? = nil,
        stage2Confidence: Double = 1.0,
        hasLowTimingConfidence: Bool = false,
        timingWarningReason: String? = nil,
        userModifiedText: Bool = false,
        userModifiedTiming: Bool = false,
        userApprovedText: Bool = false,
        userApprovedTiming: Bool = false,
        isBookmarked: Bool = false,
        cueLocksRawValue: Int = 0,
        wasEscalated: Bool = false,
        escalatedByModel: String? = nil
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
        self.noiseReason = noiseReason
        self.isMissingLineProbe = isMissingLineProbe
        self.isVerified = isVerified
        self.flagReasonsRaw = flagReasonsRaw
        self.sttOriginal = sttOriginal
        self.sttRomanized = sttRomanized
        self.sttEnglish = sttEnglish
        self.sttSpeakerLabel = sttSpeakerLabel
        self.sttPrimaryDialogueText = sttPrimaryDialogueText
        self.sttMossDialogueText = sttMossDialogueText
        self.sttReconciliationSource = sttReconciliationSource
        self.sttReconciliationNote = sttReconciliationNote
        self.sttHonorificsJSON = sttHonorificsJSON
        self.qaNote = qaNote
        self.qaFlagReason = qaFlagReason
        self.qaSuggestion = qaSuggestion
        self.qaSuggestionIsAI = qaSuggestionIsAI
        self.cropFilename = cropFilename
        self.effectiveCropRect = effectiveCropRect
        self.wasAutoExpanded = wasAutoExpanded
        self.clippedEdgesRaw = clippedEdgesRaw
        self.isTextClipped = isTextClipped
        self.isTypeset = isTypeset
        self.isForced = isForced
        self.typesetCategory = typesetCategory
        self.textColorHex = textColorHex
        self.isTypesetSweepProbe = isTypesetSweepProbe
        self.typesetBounds = typesetBounds
        self.stage2Confidence = stage2Confidence
        self.hasLowTimingConfidence = hasLowTimingConfidence
        self.timingWarningReason = timingWarningReason
        self.userModifiedText = userModifiedText
        self.userModifiedTiming = userModifiedTiming
        self.userApprovedText = userApprovedText
        self.userApprovedTiming = userApprovedTiming
        self.isBookmarked = isBookmarked
        self.cueLocksRawValue = cueLocksRawValue
        self.wasEscalated = wasEscalated
        self.escalatedByModel = escalatedByModel
    }
}

/// Complete serializable snapshot of a linked `ShowPreset` (typography, credits, filename template,
/// Character Sheet, relationships, Translation Memory, OCR Correction Memory, style samples, glossary).
public struct ArchivedShowPreset: Codable, Equatable, Sendable {
    public var uid: UUID
    public var name: String
    public var sourceLanguage: String
    public var hasTopZone: Bool
    public var bottomZone: NormalizedRect
    public var topZone: NormalizedRect
    public var exclusionMasks: [ExclusionMask]
    public var styleSamples: [StyleSampleReference]
    public var timingRules: TimingCleanupRules
    public var glossaryEntries: [ShowGlossaryEntry]
    public var honorificsPolicy: HonorificsPolicy
    public var customHonorifics: [CustomHonorificRule]
    public var skipOPEDChaptersInOCR: Bool
    public var assStyleOptions: ASSStyleOptions
    public var assStyleProfile: ShowPresetASSStyleProfile?
    public var characterSheet: ShowCharacterSheet?
    public var staffCredits: ShowStaffCredits?
    public var exportFilenameTemplate: String?
    public var translationMemory: SeasonTranslationMemory?
    public var ocrCorrectionMemory: OCRCorrectionMemory?
    public var createdAtMs: Int64

    public init(
        uid: UUID,
        name: String,
        sourceLanguage: String = "jpn",
        hasTopZone: Bool = false,
        bottomZone: NormalizedRect = .defaultBottomZone,
        topZone: NormalizedRect = .defaultTopZone,
        exclusionMasks: [ExclusionMask] = [],
        styleSamples: [StyleSampleReference] = [],
        timingRules: TimingCleanupRules = .default,
        glossaryEntries: [ShowGlossaryEntry] = [],
        honorificsPolicy: HonorificsPolicy = .flagMismatches,
        customHonorifics: [CustomHonorificRule] = [],
        skipOPEDChaptersInOCR: Bool = false,
        assStyleOptions: ASSStyleOptions = .default,
        assStyleProfile: ShowPresetASSStyleProfile? = nil,
        characterSheet: ShowCharacterSheet? = nil,
        staffCredits: ShowStaffCredits? = nil,
        exportFilenameTemplate: String? = nil,
        translationMemory: SeasonTranslationMemory? = nil,
        ocrCorrectionMemory: OCRCorrectionMemory? = nil,
        createdAtMs: Int64 = EpisodeCheckpoint.milliseconds(since1970: .now)
    ) {
        self.uid = uid
        self.name = name
        self.sourceLanguage = sourceLanguage
        self.hasTopZone = hasTopZone
        self.bottomZone = bottomZone
        self.topZone = topZone
        self.exclusionMasks = exclusionMasks
        self.styleSamples = styleSamples
        self.timingRules = timingRules
        self.glossaryEntries = glossaryEntries
        self.honorificsPolicy = honorificsPolicy
        self.customHonorifics = customHonorifics
        self.skipOPEDChaptersInOCR = skipOPEDChaptersInOCR
        self.assStyleOptions = assStyleOptions
        self.assStyleProfile = assStyleProfile
        self.characterSheet = characterSheet
        self.staffCredits = staffCredits
        self.exportFilenameTemplate = exportFilenameTemplate
        self.translationMemory = translationMemory
        self.ocrCorrectionMemory = ocrCorrectionMemory
        self.createdAtMs = createdAtMs
    }
}

/// Complete SwiftData & workspace state written into `snapshot/project_state.json`.
public struct ProjectArchiveStateSnapshot: Codable, Equatable, Sendable {
    public var job: ArchivedExtractionJob?
    public var cues: [ArchivedSubtitleCue]
    public var showPreset: ArchivedShowPreset?
    public var karaokeState: ZGMFXKaraokeState?
    public var themeSignatures: [AcousticThemeSignature]
    public var subCompareSession: SubCompareSession?

    public init(
        job: ArchivedExtractionJob? = nil,
        cues: [ArchivedSubtitleCue] = [],
        showPreset: ArchivedShowPreset? = nil,
        karaokeState: ZGMFXKaraokeState? = nil,
        themeSignatures: [AcousticThemeSignature] = [],
        subCompareSession: SubCompareSession? = nil
    ) {
        self.job = job
        self.cues = cues
        self.showPreset = showPreset
        self.karaokeState = karaokeState
        self.themeSignatures = themeSignatures
        self.subCompareSession = subCompareSession
    }
}

// MARK: - Conflict Policy, Preview & Errors

/// How restore handles an existing project or preset sharing the archived UUID.
public enum RestoreConflictPolicy: String, CaseIterable, Codable, Identifiable, Sendable {
    /// Default safe mode: generates a fresh project ID so existing projects are never overwritten.
    case createAsNewCopy
    /// Replaces the existing project record and its `Projects/<id>/` folder atomically after integrity passes.
    case replaceExisting

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .createAsNewCopy: "Restore as New Copy"
        case .replaceExisting: "Replace Existing Project"
        }
    }
}

public enum ProjectArchiveIntegrityStatus: Equatable, Sendable {
    case verified(fileCount: Int)
    case failed(reasons: [String])

    public var isVerified: Bool {
        if case .verified = self { return true }
        return false
    }
}

/// Non-destructive preview returned by `ProjectArchiveEngine.inspect` before modifying any live store or disk path.
public struct ProjectArchivePreview: Equatable, Sendable {
    public var archiveURL: URL
    public var manifest: ProjectArchiveManifest
    public var stateSnapshot: ProjectArchiveStateSnapshot
    public var integrityStatus: ProjectArchiveIntegrityStatus
    public var matchingProjectExists: Bool
    public var matchingPresetExists: Bool
    public var projectFilesCount: Int
    public var presetAssetFilesCount: Int
    public var totalPayloadBytes: Int

    public init(
        archiveURL: URL,
        manifest: ProjectArchiveManifest,
        stateSnapshot: ProjectArchiveStateSnapshot,
        integrityStatus: ProjectArchiveIntegrityStatus,
        matchingProjectExists: Bool,
        matchingPresetExists: Bool,
        projectFilesCount: Int,
        presetAssetFilesCount: Int,
        totalPayloadBytes: Int
    ) {
        self.archiveURL = archiveURL
        self.manifest = manifest
        self.stateSnapshot = stateSnapshot
        self.integrityStatus = integrityStatus
        self.matchingProjectExists = matchingProjectExists
        self.matchingPresetExists = matchingPresetExists
        self.projectFilesCount = projectFilesCount
        self.presetAssetFilesCount = presetAssetFilesCount
        self.totalPayloadBytes = totalPayloadBytes
    }
}

/// Result returned after staging and atomically installing archived `Projects/<id>/` and preset assets.
public struct ProjectArchiveExtractedResult: Equatable, Sendable {
    public var targetProjectID: UUID
    public var targetPresetID: UUID?
    public var remappedSnapshot: ProjectArchiveStateSnapshot
    public var restoredProjectFileCount: Int
    public var restoredPresetAssetCount: Int

    public init(
        targetProjectID: UUID,
        targetPresetID: UUID?,
        remappedSnapshot: ProjectArchiveStateSnapshot,
        restoredProjectFileCount: Int,
        restoredPresetAssetCount: Int
    ) {
        self.targetProjectID = targetProjectID
        self.targetPresetID = targetPresetID
        self.remappedSnapshot = remappedSnapshot
        self.restoredProjectFileCount = restoredProjectFileCount
        self.restoredPresetAssetCount = restoredPresetAssetCount
    }
}

public enum ProjectArchiveError: Error, Equatable, LocalizedError, Sendable {
    case invalidDestination
    case missingManifest
    case unsupportedSchema(Int)
    case missingStateSnapshot
    case integrityVerificationFailed([String])
    case unsafeArchivePath(String)
    case corruptSnapshot(String)
    case ioFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidDestination:
            "Choose a .mlosarchive destination file."
        case .missingManifest:
            "This archive is missing manifest.json."
        case .unsupportedSchema(let version):
            "Archive schema version \(version) is newer than this version of Multi Lock-on System supports."
        case .missingStateSnapshot:
            "This archive is missing snapshot/project_state.json."
        case .integrityVerificationFailed(let reasons):
            "Archive integrity verification failed: \(reasons.prefix(3).joined(separator: "; "))"
        case .unsafeArchivePath(let path):
            "Archive contains an unsafe file path: “\(path)”."
        case .corruptSnapshot(let detail):
            "Could not decode project state snapshot: \(detail)"
        case .ioFailed(let detail):
            "Archive operation failed: \(detail)"
        }
    }
}

// MARK: - Complete Project Archive Engine

public enum ProjectArchiveEngine: Sendable {
    public static let pathExtension = "mlosarchive"
    static let manifestPath = "manifest.json"
    static let stateSnapshotPath = "snapshot/project_state.json"
    static let projectsDirPrefix = "projects_dir/"
    static let presetCharactersPrefix = "preset_assets/characters/"
    static let presetSamplesPrefix = "preset_assets/samples/"

    /// Forbidden extensions (source media & downloaded ML weights are strictly excluded by default).
    private static let excludedExtensions: Set<String> = [
        "mkv", "mp4", "m4v", "mov", "m2ts", "ts", "avi", "vob", "webm", "mpg", "mpeg",
        "wav", "flac", "aac", "mka", "mp3", "opus", "ac3", "dts",
        "gguf", "safetensors", "onnx", "pt", "pth", "bin", "mlmodel", "mlmodelc",
    ]

    private static let maxPresetAssetBytes = 8 * 1024 * 1024

    // MARK: - Export

    /// Packages live SwiftData state (`stateSnapshot`), `Projects/<projectID>/`, and confined preset assets
    /// into a SHA-256 verified `.mlosarchive` ZIP written atomically to `destinationURL`.
    /// Strictly excludes credentials, `Cache/`, downloaded ML models, and source media files.
    @discardableResult
    public static func createArchive(
        projectID: UUID,
        projectTitle: String,
        episodeTitle: String,
        appVersion: String,
        stateSnapshot: ProjectArchiveStateSnapshot,
        storageLayout: ProjectStorageLayout,
        presetAssetsRoot: URL? = nil,
        to destinationURL: URL,
        limits: SafeZipLimits = .default
    ) throws -> ProjectArchiveManifest {
        guard destinationURL.isFileURL,
              destinationURL.pathExtension.lowercased() == Self.pathExtension
        else {
            throw ProjectArchiveError.invalidDestination
        }

        var payloadEntries: [SafeZipEntry] = []

        // 1. Live SwiftData & workspace state snapshot.
        let snapshotData = try encodeJSON(stateSnapshot)
        payloadEntries.append(SafeZipEntry(path: Self.stateSnapshotPath, data: snapshotData, compressionMethod: .deflated))

        // 2. Complete recursive capture of `Projects/<projectID>/`.
        let project = storageLayout.project(projectID)
        try? storageLayout.migrateLegacyData(for: projectID)
        let projectDir = project.directory
        if try ProjectStorageLayout.checkDirectory(projectDir) {
            let collected = try collectRegularFilesRecursively(
                in: projectDir,
                archivePrefix: Self.projectsDirPrefix,
                maxSingleBytes: limits.maxSingleEntryBytes
            )
            payloadEntries.append(contentsOf: collected)
        }

        // 3. Small confined Show Preset assets (character thumbnails & style sample PNGs), if present.
        if let preset = stateSnapshot.showPreset, let assetsRoot = presetAssetsRoot {
            if let sheet = preset.characterSheet {
                for character in sheet.characters {
                    guard let filename = character.faceThumbnailFilename,
                          let valid = CharacterSheetEntry.validatedThumbnailFilename(filename),
                          let data = CharacterThumbnailStorage.readPNGData(
                            filename: valid, rootDirectory: assetsRoot, presetUID: preset.uid
                          ),
                          data.count <= maxPresetAssetBytes
                    else { continue }
                    let path = Self.presetCharactersPrefix + valid
                    if !payloadEntries.contains(where: { $0.path == path }) {
                        payloadEntries.append(SafeZipEntry(path: path, data: data, compressionMethod: .stored))
                    }
                }
            }
            for sample in preset.styleSamples {
                guard let data = StyleSampleStorage.readPNGData(
                    filename: sample.filename, rootDirectory: assetsRoot, presetUID: preset.uid
                ),
                data.count <= maxPresetAssetBytes
                else { continue }
                let path = Self.presetSamplesPrefix + sample.filename
                if !payloadEntries.contains(where: { $0.path == path }) {
                    payloadEntries.append(SafeZipEntry(path: path, data: data, compressionMethod: .stored))
                }
            }
        }

        // Sort deterministically before hashing manifest digests.
        payloadEntries.sort { $0.path < $1.path }

        // Gather manifest metrics from captured state and project files.
        let checkpointCount = (try? project.checkpoints.list().count) ?? 0
        let theaterQCNoteCount = (try? project.theaterQC.load().count) ?? 0
        let exportRecordCount = (try? project.exportHistory.list().count) ?? 0
        let translatorNoteCount = (try? project.translatorNotes.load().count) ?? 0
        let hasUnsnapshottedEdits = detectUnsnapshottedEdits(stateSnapshot: stateSnapshot, project: project)

        let digests = payloadEntries.map { entry in
            ArchiveFileDigest(
                relativePath: entry.path,
                byteCount: entry.data.count,
                sha256Hex: sha256Hex(entry.data)
            )
        }

        let manifest = ProjectArchiveManifest(
            appVersion: appVersion,
            projectID: projectID,
            projectTitle: projectTitle,
            episodeTitle: episodeTitle,
            showPresetName: stateSnapshot.showPreset?.name,
            showPresetID: stateSnapshot.showPreset?.uid,
            cueCount: stateSnapshot.cues.count,
            hasUnsnapshottedEdits: hasUnsnapshottedEdits,
            checkpointCount: checkpointCount,
            theaterQCNoteCount: theaterQCNoteCount,
            exportRecordCount: exportRecordCount,
            translatorNoteCount: translatorNoteCount,
            hasSubCompareSession: stateSnapshot.subCompareSession != nil,
            excludedCategories: ProjectArchiveManifest.defaultExcludedCategories,
            files: digests
        )

        let manifestData = try encodeJSON(manifest)
        var allEntries = payloadEntries
        allEntries.append(SafeZipEntry(path: Self.manifestPath, data: manifestData, compressionMethod: .deflated))

        try SafeZipArchive.write(entries: allEntries, to: destinationURL, permissions: 0o600)
        return manifest
    }

    // MARK: - Inspect & Verify Integrity

    /// Reads a `.mlosarchive`, enforces Zip-Slip/Zip-Bomb guards, verifies every file's SHA-256 digest
    /// against `manifest.json`, and returns a non-destructive `ProjectArchivePreview`.
    /// Never writes to disk or mutates any store.
    public static func inspect(
        archiveURL: URL,
        existingProjectIDs: Set<UUID> = [],
        existingPresetIDs: Set<UUID> = [],
        limits: SafeZipLimits = .default
    ) throws -> ProjectArchivePreview {
        let verified = try readAndVerifyArchive(at: archiveURL, limits: limits, throwOnIntegrityFailure: true)
        let projectFilesCount = verified.entries.count { $0.path.hasPrefix(Self.projectsDirPrefix) }
        let presetAssetFilesCount = verified.entries.count {
            $0.path.hasPrefix(Self.presetCharactersPrefix) || $0.path.hasPrefix(Self.presetSamplesPrefix)
        }
        let totalPayloadBytes = verified.entries.reduce(0) { $0 + $1.data.count }

        let matchingProject = existingProjectIDs.contains(verified.manifest.projectID)
        let matchingPreset = verified.manifest.showPresetID.map { existingPresetIDs.contains($0) } ?? false

        return ProjectArchivePreview(
            archiveURL: archiveURL,
            manifest: verified.manifest,
            stateSnapshot: verified.snapshot,
            integrityStatus: verified.integrityStatus,
            matchingProjectExists: matchingProject,
            matchingPresetExists: matchingPreset,
            projectFilesCount: projectFilesCount,
            presetAssetFilesCount: presetAssetFilesCount,
            totalPayloadBytes: totalPayloadBytes
        )
    }

    // MARK: - Atomic Restore Staging

    /// Re-verifies every SHA-256 digest in `archiveURL`, stages `Projects/<targetProjectID>/` into a temporary
    /// directory on the destination volume, and atomically moves/replaces it only after all validations pass.
    /// Returns the remapped `ProjectArchiveStateSnapshot` ready for SwiftData insertion.
    public static func restoreFiles(
        from archiveURL: URL,
        to storageLayout: ProjectStorageLayout,
        presetAssetsRoot: URL? = nil,
        policy: RestoreConflictPolicy = .createAsNewCopy,
        existingProjectIDs: Set<UUID> = [],
        existingPresetIDs: Set<UUID> = [],
        limits: SafeZipLimits = .default
    ) throws -> ProjectArchiveExtractedResult {
        let verified = try readAndVerifyArchive(at: archiveURL, limits: limits, throwOnIntegrityFailure: true)
        let map = SafeZipArchive.entryMap(from: verified.entries)

        let originalProjectID = verified.manifest.projectID
        let shouldMintNewProjectID = (policy == .createAsNewCopy) && existingProjectIDs.contains(originalProjectID)
        let targetProjectID: UUID = shouldMintNewProjectID ? UUID() : originalProjectID

        let originalPresetID = verified.stateSnapshot.showPreset?.uid
        let targetPresetID: UUID? = {
            guard let originalPresetID else { return nil }
            if policy == .createAsNewCopy, existingPresetIDs.contains(originalPresetID) {
                return UUID()
            }
            return originalPresetID
        }()

        // Remap snapshot IDs cleanly when restoring as a new copy.
        var remapped = verified.stateSnapshot
        if var job = remapped.job {
            job.uid = targetProjectID
            if let targetPresetID { job.presetUID = targetPresetID }
            if shouldMintNewProjectID, !job.title.hasSuffix(" (Restored)") {
                job.title += " (Restored)"
            }
            remapped.job = job
        }
        remapped.cues = remapped.cues.map { cue in
            var copy = cue
            copy.jobUID = targetProjectID
            if shouldMintNewProjectID {
                copy.uid = UUID()
            }
            return copy
        }
        if var preset = remapped.showPreset, let targetPresetID {
            preset.uid = targetPresetID
            if policy == .createAsNewCopy, existingPresetIDs.contains(originalPresetID ?? targetPresetID) {
                preset.name += " (Restored)"
            }
            remapped.showPreset = preset
        }
        if var sc = remapped.subCompareSession {
            if remapped.job == nil {
                sc.id = targetProjectID
            } else if shouldMintNewProjectID {
                sc.id = UUID()
            }
            remapped.subCompareSession = sc
        }

        // Stage `projects_dir/...` files into a temp directory before touching `Projects/<targetProjectID>/`.
        let fm = FileManager.default
        let projectFiles = verified.entries.filter { $0.path.hasPrefix(Self.projectsDirPrefix) }
        var restoredProjectFileCount = 0

        if !projectFiles.isEmpty {
            try ProjectStorageLayout.checkDirectory(storageLayout.projectsRoot, create: true)
            let destinationDir = storageLayout.project(targetProjectID).directory

            let stagingParent = try fm.url(
                for: .itemReplacementDirectory,
                in: .userDomainMask,
                appropriateFor: storageLayout.projectsRoot,
                create: true
            )
            defer { try? fm.removeItem(at: stagingParent) }

            let stagedProjectDir = stagingParent.appending(component: targetProjectID.uuidString, directoryHint: .isDirectory)
            try fm.createDirectory(at: stagedProjectDir, withIntermediateDirectories: false)

            for entry in projectFiles {
                try Task.checkCancellation()
                let relative = String(entry.path.dropFirst(Self.projectsDirPrefix.count))
                guard !relative.isEmpty else { continue }
                _ = try SafeZipArchive.validateEntryPath(relative, allowDirectoryTrailingSlash: false, limits: limits)

                let components = relative.split(separator: "/").map(String.init)
                var parentDir = stagedProjectDir
                for folder in components.dropLast() {
                    parentDir = parentDir.appending(component: folder, directoryHint: .isDirectory)
                }
                try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
                let fileURL = parentDir.appending(component: components.last!, directoryHint: .notDirectory)

                // If restoring as a new copy with new cue UUIDs, remap cueID references in translator_notes/notes.json.
                let payloadToWrite: Data
                if shouldMintNewProjectID,
                   relative == "\(TranslatorNotesStore.folderName)/\(TranslatorNotesStore.filename)",
                   let decodedNotes = try? JSONDecoder().decode([TranslatorNoteRecord].self, from: entry.data)
                {
                    let cueIDMap = Dictionary(
                        zip(verified.stateSnapshot.cues.map(\.uid), remapped.cues.map(\.uid)),
                        uniquingKeysWith: { first, _ in first }
                    )
                    let remappedNotes = decodedNotes.map { note -> TranslatorNoteRecord in
                        var copy = note
                        copy.id = UUID()
                        if let mappedCue = cueIDMap[note.cueID] {
                            copy.cueID = mappedCue
                        }
                        return copy
                    }
                    payloadToWrite = (try? encodeJSON(remappedNotes)) ?? entry.data
                } else {
                    payloadToWrite = entry.data
                }

                try payloadToWrite.write(to: fileURL, options: .withoutOverwriting)
                try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
                restoredProjectFileCount += 1
            }

            try Task.checkCancellation()
            if fm.fileExists(atPath: destinationDir.path) {
                guard try ProjectStorageLayout.checkDirectory(destinationDir) else {
                    throw ProjectArchiveError.unsafeArchivePath(destinationDir.lastPathComponent)
                }
                _ = try fm.replaceItemAt(destinationDir, withItemAt: stagedProjectDir)
            } else {
                try fm.moveItem(at: stagedProjectDir, to: destinationDir)
            }
        }

        // Restore confined Show Preset assets (character thumbnails & style sample PNGs).
        var restoredPresetAssetCount = 0
        if let targetPresetID, let assetsRoot = presetAssetsRoot {
            for (path, data) in map {
                if path.hasPrefix(Self.presetCharactersPrefix) {
                    let filename = String(path.dropFirst(Self.presetCharactersPrefix.count))
                    if (try? CharacterThumbnailStorage.writePNGData(
                        data, filename: filename, rootDirectory: assetsRoot, presetUID: targetPresetID
                    )) != nil {
                        restoredPresetAssetCount += 1
                    }
                } else if path.hasPrefix(Self.presetSamplesPrefix) {
                    let filename = String(path.dropFirst(Self.presetSamplesPrefix.count))
                    if (try? StyleSampleStorage.writePNGData(
                        data, filename: filename, rootDirectory: assetsRoot, presetUID: targetPresetID
                    )) != nil {
                        restoredPresetAssetCount += 1
                    }
                }
            }
        }

        return ProjectArchiveExtractedResult(
            targetProjectID: targetProjectID,
            targetPresetID: targetPresetID,
            remappedSnapshot: remapped,
            restoredProjectFileCount: restoredProjectFileCount,
            restoredPresetAssetCount: restoredPresetAssetCount
        )
    }

    // MARK: - Internal Verification & Collection

    private struct VerifiedArchivePayload {
        let manifest: ProjectArchiveManifest
        let snapshot: ProjectArchiveStateSnapshot
        let entries: [SafeZipEntry]
        let integrityStatus: ProjectArchiveIntegrityStatus

        var stateSnapshot: ProjectArchiveStateSnapshot { snapshot }
    }

    private static func readAndVerifyArchive(
        at url: URL,
        limits: SafeZipLimits,
        throwOnIntegrityFailure: Bool
    ) throws -> VerifiedArchivePayload {
        let entries = try SafeZipArchive.read(from: url, limits: limits)
        let map = SafeZipArchive.entryMap(from: entries)

        guard let manifestData = map[Self.manifestPath] else {
            throw ProjectArchiveError.missingManifest
        }
        let manifest: ProjectArchiveManifest
        do {
            manifest = try JSONDecoder().decode(ProjectArchiveManifest.self, from: manifestData)
        } catch {
            throw ProjectArchiveError.corruptSnapshot("manifest.json: \(error.localizedDescription)")
        }
        guard (1...ProjectArchiveManifest.currentSchemaVersion).contains(manifest.schemaVersion) else {
            throw ProjectArchiveError.unsupportedSchema(manifest.schemaVersion)
        }

        var failures: [String] = []
        var manifestedPaths = Set<String>()

        for digest in manifest.files {
            if (try? SafeZipArchive.validateEntryPath(digest.relativePath, limits: limits)) == nil {
                failures.append("Unsafe path in manifest: \(digest.relativePath)")
                continue
            }
            manifestedPaths.insert(digest.relativePath)
            guard let data = map[digest.relativePath] else {
                failures.append("Missing file: \(digest.relativePath)")
                continue
            }
            if data.count != digest.byteCount {
                failures.append("Byte count mismatch for \(digest.relativePath)")
                continue
            }
            let actualHash = sha256Hex(data)
            if actualHash != digest.sha256Hex.lowercased() {
                failures.append("SHA-256 mismatch for \(digest.relativePath)")
            }
        }

        // Reject unmanifested payload files (anything other than manifest.json itself).
        for entry in entries where entry.path != Self.manifestPath {
            if !manifestedPaths.contains(entry.path) {
                failures.append("Unmanifested file in archive: \(entry.path)")
            }
        }

        if !failures.isEmpty && throwOnIntegrityFailure {
            throw ProjectArchiveError.integrityVerificationFailed(failures)
        }

        guard let snapshotData = map[Self.stateSnapshotPath] else {
            throw ProjectArchiveError.missingStateSnapshot
        }
        let snapshot: ProjectArchiveStateSnapshot
        do {
            snapshot = try JSONDecoder().decode(ProjectArchiveStateSnapshot.self, from: snapshotData)
        } catch {
            throw ProjectArchiveError.corruptSnapshot(error.localizedDescription)
        }

        let status: ProjectArchiveIntegrityStatus = failures.isEmpty
            ? .verified(fileCount: manifest.files.count)
            : .failed(reasons: failures)

        return VerifiedArchivePayload(
            manifest: manifest,
            snapshot: snapshot,
            entries: entries,
            integrityStatus: status
        )
    }

    private static func collectRegularFilesRecursively(
        in directory: URL,
        archivePrefix: String,
        maxSingleBytes: Int
    ) throws -> [SafeZipEntry] {
        var collected: [SafeZipEntry] = []
        let fm = FileManager.default

        func walk(_ currentDir: URL, relativeBase: String) throws {
            let names = try fm.contentsOfDirectory(atPath: currentDir.path).sorted()
            for name in names {
                try Task.checkCancellation()
                if name.hasPrefix(".") || name == "Cache" || name == "cache" { continue }
                guard !name.contains("/"), !name.contains("\\"), name != "..", name != "." else { continue }

                let child = currentDir.appending(component: name)
                var info = stat()
                guard lstat(child.path, &info) == 0 else { continue }
                let kind = info.st_mode & S_IFMT

                // Strictly reject symlinks and special nodes.
                if kind == S_IFLNK {
                    throw ProjectArchiveError.unsafeArchivePath(relativeBase + name)
                }
                if kind == S_IFDIR {
                    try walk(child, relativeBase: relativeBase + name + "/")
                } else if kind == S_IFREG {
                    guard info.st_nlink == 1 else {
                        throw ProjectArchiveError.unsafeArchivePath(relativeBase + name)
                    }
                    let ext = child.pathExtension.lowercased()
                    if excludedExtensions.contains(ext) { continue }
                    guard info.st_size <= maxSingleBytes else { continue }
                    let data = try SafeFiles.read(child, limit: maxSingleBytes)
                    let archivePath = archivePrefix + relativeBase + name
                    let method: SafeZipCompressionMethod = (ext == "png" || ext == "jpg" || ext == "jpeg") ? .stored : .deflated
                    collected.append(SafeZipEntry(path: archivePath, data: data, compressionMethod: method))
                }
            }
        }

        try walk(directory, relativeBase: "")
        return collected
    }

    private static func detectUnsnapshottedEdits(
        stateSnapshot: ProjectArchiveStateSnapshot,
        project: ProjectStorageLayout.Project
    ) -> Bool {
        let liveCues = stateSnapshot.cues
        guard !liveCues.isEmpty else { return false }
        guard let latestSummary = try? project.checkpoints.list().first,
              let latestCheckpoint = try? project.checkpoints.load(id: latestSummary.id)
        else {
            return liveCues.contains { $0.userModifiedText || $0.userModifiedTiming || $0.cueLocksRawValue != 0 }
        }
        let liveSnapshots = liveCues.map { cue in
            CheckpointCueSnapshot(
                id: cue.uid,
                index: cue.index,
                startMs: cue.startMs,
                endMs: cue.endMs,
                text: cue.editedText,
                secondaryText: cue.secondaryText,
                isItalic: cue.isItalic,
                zone: ZoneKind(rawValue: cue.zoneRaw) ?? .bottom,
                isTypeset: cue.isTypeset,
                isNoise: cue.isNoise,
                isVerified: cue.isVerified,
                textApproved: cue.userApprovedText,
                timingApproved: cue.userApprovedTiming,
                speakerLabel: cue.sttSpeakerLabel,
                textModified: cue.userModifiedText,
                timingModified: cue.userModifiedTiming
            )
        }
        let diff = CheckpointDiffEngine.diff(
            baseline: latestCheckpoint.cues,
            current: liveSnapshots,
            options: CheckpointDiffOptions(matchByTime: false, compareStyleProfiles: false)
        )
        return diff.summary.changed > 0
    }

    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func encodeJSON<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }
}
