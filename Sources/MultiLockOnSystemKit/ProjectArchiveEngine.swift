import CryptoKit
import Darwin
import Foundation

// MARK: - 12-21c-2 Complete Project Archive & Restore (`.stts`)

/// SHA-256 integrity record for one file stored inside a `.stts` package.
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

/// Versioned integrity manifest written at the root (`manifest.json`) of every `.stts` bundle.
public struct ProjectArchiveManifest: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1
    public static let currentWorkspaceSchemaVersion = 2
    public var episodeCount: Int?
    public var resolvedEpisodeCount: Int { episodeCount ?? (cueCount > 0 || !episodeTitle.isEmpty ? 1 : 0) }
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
    public var subCompareSessionID: UUID?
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
        episodeCount: Int? = nil,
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
        self.episodeCount = episodeCount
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
    public var localLyrics: [String: ThemeLyrics]?
    /// 19s optional persisted MOSS `[Sxx]` speaker-to-character mappings (nil for older archives).
    public var mossSpeakerMappings: [MOSSSpeakerMappingEntry]?
    /// 21l (S-176): optional imported subtitle document metadata for lossless round-trip export (nil for older archives).
    public var importedSubtitleDocument: ImportedSubtitleDocument?
    /// 21r (S-182): optional selected bitmap subtitle track language code (nil for older archives).
    public var selectedSubtitleLanguage: String?
    /// 21s (S-183): optional foreign reference guide configuration (nil for older archives).
    public var foreignReferenceConfig: ForeignReferenceConfig?
    /// 22v (S-214): the Vocal Isolation of this episode. Nil follows the setting of the app.
    public var vocalIsolationModeRaw: String?
    /// 22v (S-214): whether Spotlight may find this episode. Nil in archives from before.
    public var isSpotlightIndexingEnabled: Bool?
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
        localLyrics: [String: ThemeLyrics]? = nil,
        mossSpeakerMappings: [MOSSSpeakerMappingEntry]? = nil,
        importedSubtitleDocument: ImportedSubtitleDocument? = nil,
        selectedSubtitleLanguage: String? = nil,
        foreignReferenceConfig: ForeignReferenceConfig? = nil,
        vocalIsolationModeRaw: String? = nil,
        isSpotlightIndexingEnabled: Bool? = nil,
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
        self.localLyrics = localLyrics
        self.mossSpeakerMappings = mossSpeakerMappings
        self.importedSubtitleDocument = importedSubtitleDocument
        self.selectedSubtitleLanguage = selectedSubtitleLanguage
        self.foreignReferenceConfig = foreignReferenceConfig
        self.vocalIsolationModeRaw = vocalIsolationModeRaw
        self.isSpotlightIndexingEnabled = isSpotlightIndexingEnabled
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
    // 18b. Nil until someone uses them, so archives from before still open and look the same.
    public var isSignMarked: Bool?
    public var signComment: String?
    /// The place in STT Compare's list after a drag.
    public var listOrder: Int?
    public var dismissedHygieneRaw: String?
    /// 18d: the opening, ending or karaoke tag. Nil without one.
    public var song: SongTag?
    /// 18o: the mark of times set on frames. Nil without one.
    public var frameTiming: FrameTiming?
    /// 19d: the timed syllables of the line, `CueKaraoke`. Nil without any.
    public var karaokeRaw: String?
    /// 19s: preserved canonical MOSS `[Sxx]` source speaker tag. Nil without one.
    public var sttRawSpeakerTag: String?
    /// 21l (S-176): lossless snapshot of imported `.ass` / `.ssa` event(s). Nil for non-imported cues.
    public var importedASSState: ImportedASSCueState?
    /// 21s (S-183): optional matched foreign reference dialogue line (nil for older archives / unguided cues).
    public var foreignReferenceText: String?
    /// 22b (S-194): the text comes from Stage 1 and still waits for Stage 2. Nil when it does not.
    public var visionDraft: Bool?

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
        escalatedByModel: String? = nil,
        isSignMarked: Bool = false,
        signComment: String = "",
        listOrder: Int = 0,
        dismissedHygieneRaw: String = "",
        song: SongTag = SongTag(),
        frameTiming: FrameTiming? = nil,
        karaokeRaw: String = "",
        sttRawSpeakerTag: String = "",
        importedASSState: ImportedASSCueState? = nil,
        foreignReferenceText: String? = nil,
        visionDraft: Bool = false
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
        self.isSignMarked = isSignMarked ? true : nil
        self.signComment = signComment.isEmpty ? nil : signComment
        self.listOrder = listOrder == 0 ? nil : listOrder
        self.dismissedHygieneRaw = dismissedHygieneRaw.isEmpty ? nil : dismissedHygieneRaw
        self.song = song.isEmpty ? nil : song
        self.frameTiming = frameTiming
        self.karaokeRaw = karaokeRaw.isEmpty ? nil : karaokeRaw
        self.sttRawSpeakerTag = sttRawSpeakerTag.isEmpty ? nil : sttRawSpeakerTag
        self.importedASSState = importedASSState
        self.foreignReferenceText = foreignReferenceText
        self.visionDraft = visionDraft ? true : nil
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
    public var seasonSongMarks: SeasonSongMarks?
    public var showNoise: ShowNoiseRules?
    public var series: ShowSeries?
    /// 21r (S-182): optional explicit Stage 1 Subtitle OCR Language (nil for older archives / Auto).
    public var subtitleOCRLanguage: SubtitleOCRLanguage?
    /// 22v (S-214): the Clean Copy choice. Nil in archives from before.
    public var cleanCopy: Bool?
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
        seasonSongMarks: SeasonSongMarks? = nil,
        showNoise: ShowNoiseRules? = nil,
        series: ShowSeries? = nil,
        subtitleOCRLanguage: SubtitleOCRLanguage? = nil,
        cleanCopy: Bool? = nil,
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
        self.seasonSongMarks = seasonSongMarks
        self.showNoise = showNoise
        self.series = series
        self.subtitleOCRLanguage = (subtitleOCRLanguage == .auto) ? nil : subtitleOCRLanguage
        self.cleanCopy = cleanCopy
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
    public var workspace: ArchivedWorkspaceSnapshot?
    public var subCompareSession: SubCompareSession?

    public init(
        job: ArchivedExtractionJob? = nil,
        cues: [ArchivedSubtitleCue] = [],
        showPreset: ArchivedShowPreset? = nil,
        karaokeState: ZGMFXKaraokeState? = nil,
        themeSignatures: [AcousticThemeSignature] = [],
        subCompareSession: SubCompareSession? = nil,
        workspace: ArchivedWorkspaceSnapshot? = nil
    ) {
        self.job = job
        self.cues = cues
        self.showPreset = showPreset
        self.karaokeState = karaokeState
        self.themeSignatures = themeSignatures
        self.workspace = workspace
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
    public var matchingSessionExists = false
    public var otherProjectsUsingPreset = 0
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
    case notAnArchiveFile(String)
    case missingManifest
    case unsupportedSchema(Int)
    case unsupportedVersion(Int)
    case missingStateSnapshot
    case integrityVerificationFailed([String])
    case unsafeArchivePath(String)
    case corruptSnapshot(String)
    case ioFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidDestination:
            "Choose a .stts destination file."
        case .notAnArchiveFile(let name):
            "“\(name)” isn’t a project archive. Choose a .stts file."
        case .missingManifest:
            "This archive is missing manifest.json."
        case .unsupportedSchema(let version), .unsupportedVersion(let version):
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
    public static let pathExtension = "stts"
    static let manifestPath = "manifest.json"
    static let stateSnapshotPath = "snapshot/project_state.json"
    static let projectsDirPrefix = "projects_dir/"
    static let presetCharactersPrefix = "preset_assets/characters/"
    static let presetSamplesPrefix = "preset_assets/samples/"

    static let maxPresetAssetBytes = 8 * 1024 * 1024

    // MARK: - Export

    /// Packages live SwiftData state (`stateSnapshot`), `Projects/<projectID>/`, and confined preset assets
    /// into a SHA-256 verified `.stts` ZIP written atomically to `destinationURL`.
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

        guard stateSnapshot.workspace == nil else { throw ProjectArchiveError.invalidDestination }
        var stateSnapshot = stateSnapshot
        if stateSnapshot.showPreset == nil { stateSnapshot.job?.unlinkPreset(unlessIn: []) }
        try validateOwnership(stateSnapshot, projectID: projectID)
        var budget = ArchiveBudget(limits: limits)
        let sources = sourceIdentities(stateSnapshot)
        guard !sources.contains(where: { $0.matches(destinationURL) }) else { throw ProjectArchiveError.invalidDestination }
        let portable = portableSnapshot(stateSnapshot)
        let snapshotData = try portableJSON(encodeJSON(portable))
        _ = try JSONDecoder().decode(ProjectArchiveStateSnapshot.self, from: snapshotData)
        try budget.reserve(stateSnapshotPath, bytes: snapshotData.count)
        var payloadEntries = [SafeZipEntry(path: stateSnapshotPath, data: snapshotData, compressionMethod: .deflated)]

        let project = storageLayout.project(projectID)
        try storageLayout.migrateLegacyData(for: projectID)
        try collectProjectFiles(project.directory, sources: sources, budget: &budget, entries: &payloadEntries)

        if let preset = stateSnapshot.showPreset, let assetsRoot = presetAssetsRoot {
            try collectPresetFiles(preset, assetsRoot: assetsRoot, sources: sources, budget: &budget, entries: &payloadEntries)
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

        var manifest = ProjectArchiveManifest(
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

        manifest.subCompareSessionID = stateSnapshot.subCompareSession?.id
        return try writeArchive(manifest, payloadEntries, to: destinationURL, limits: limits)
    }

    static func writeArchive(_ value: ProjectArchiveManifest, _ payloadEntries: [SafeZipEntry],
                             to destinationURL: URL, limits: SafeZipLimits) throws -> ProjectArchiveManifest {
        var manifest = value
        let manifestData = try portableJSON(encodeJSON(manifest))
        manifest = try JSONDecoder().decode(ProjectArchiveManifest.self, from: manifestData)
        var allEntries = payloadEntries
        allEntries.append(SafeZipEntry(path: Self.manifestPath, data: manifestData, compressionMethod: .deflated))

        try SafeZipArchive.write(entries: allEntries, to: destinationURL, permissions: 0o600, limits: limits)
        return manifest
    }

    // MARK: - Inspect & Verify Integrity

    /// Reads a `.stts`, enforces Zip-Slip/Zip-Bomb guards, verifies every file's SHA-256 digest
    /// against `manifest.json`, and returns a non-destructive `ProjectArchivePreview`.
    /// Never writes to disk or mutates any store.
    public static func inspect(
        archiveURL: URL,
        existingProjectIDs: Set<UUID> = [],
        existingPresetIDs: Set<UUID> = [],
        existingSessionIDs: Set<UUID> = [],
        storageLayout: ProjectStorageLayout? = nil,
        presetAssetsRoot: URL? = nil,
        limits: SafeZipLimits = .default
    ) throws -> ProjectArchivePreview {
        let verified = try readAndVerifyArchive(at: archiveURL, limits: limits, throwOnIntegrityFailure: true)
        let projectFilesCount = verified.entries.count { $0.path.hasPrefix(Self.projectsDirPrefix) || $0.path.hasPrefix(workspaceProjects) }
        let presetAssetFilesCount = verified.entries.count {
            $0.path.hasPrefix(workspacePresets) || $0.path.hasPrefix(Self.presetCharactersPrefix) || $0.path.hasPrefix(Self.presetSamplesPrefix)
        }
        let totalPayloadBytes = verified.entries.reduce(0) { $0 + $1.data.count }

        let occupied = Occupancy(layout: storageLayout, assetsRoot: presetAssetsRoot ?? storageLayout?.baseURL,
                                 jobs: existingProjectIDs, presets: existingPresetIDs, sessions: existingSessionIDs)
        let workspace = verified.snapshot.normalizedWorkspace
        let matchingProject = try (verified.snapshot.workspace?.episodes.map { $0.job.uid } ?? [verified.manifest.projectID])
            .contains(where: occupied.project)
        let matchingPreset = try workspace.showPresets.contains { try occupied.preset($0.uid) }
        var preview = ProjectArchivePreview(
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
        preview.matchingSessionExists = try workspace.subCompareSession.map { try occupied.project($0.id) } ?? false
        return preview
    }

    /// Synchronous file-only clients use the same staged installation as the SwiftData application.
    public static func restoreFiles(
        from archiveURL: URL,
        to storageLayout: ProjectStorageLayout,
        presetAssetsRoot: URL? = nil,
        policy: RestoreConflictPolicy = .createAsNewCopy,
        existingProjectIDs: Set<UUID> = [],
        existingPresetIDs: Set<UUID> = [],
        existingSessionIDs: Set<UUID> = [],
        limits: SafeZipLimits = .default
    ) throws -> ProjectArchiveExtractedResult {
        let occupied = Occupancy(layout: storageLayout, assetsRoot: presetAssetsRoot ?? storageLayout.baseURL,
                                 jobs: existingProjectIDs, presets: existingPresetIDs, sessions: existingSessionIDs)
        var installation = try stage(archiveURL, layout: storageLayout, occupied: occupied, policy: policy, limits: limits)
        do {
            try installation.publish()
            try Task.checkCancellation()
            installation.finish()
            return installation.result
        } catch {
            try installation.rollback()
            throw error
        }
    }

    /// Keep locks and reversible same-volume renames alive through the final isolated model save.
    @concurrent
    package static func restoreAndCommit(
        from archiveURL: URL, to layout: ProjectStorageLayout, policy: RestoreConflictPolicy,
        existingProjectIDs: Set<UUID>, existingPresetIDs: Set<UUID>, existingSessionIDs: Set<UUID>,
        existingCueIDs: Set<UUID>,
        commit: @MainActor @Sendable (ProjectArchiveExtractedResult) throws -> Void
    ) async throws -> ProjectArchiveExtractedResult {
        let occupied = Occupancy(layout: layout, assetsRoot: layout.baseURL, jobs: existingProjectIDs,
                                 presets: existingPresetIDs, sessions: existingSessionIDs, cues: existingCueIDs)
        var installation = try stage(archiveURL, layout: layout, occupied: occupied, policy: policy, limits: .default)
        do {
            try installation.publish()
            try Task.checkCancellation()
            try await commit(installation.result)
            // The save is the commit point. Cancellation after it must not undo just the files.
            installation.finish()
            return installation.result
        } catch {
            try installation.rollback()
            throw error
        }
    }

    // MARK: - Internal Verification & Collection

    struct VerifiedArchivePayload {
        let manifest: ProjectArchiveManifest
        let snapshot: ProjectArchiveStateSnapshot
        let entries: [SafeZipEntry]
        let integrityStatus: ProjectArchiveIntegrityStatus
    }

    /// Check cardinality before materializing an attacker-controlled array of digest records.
    private struct DigestCount: Decodable {
        private enum Key: CodingKey { case files }
        let count: Int?

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: Key.self)
            count = try container.nestedUnkeyedContainer(forKey: .files).count
        }
    }

    static func readAndVerifyArchive(
        at url: URL,
        limits: SafeZipLimits,
        throwOnIntegrityFailure: Bool
    ) throws -> VerifiedArchivePayload {
        // `.stts` is the only archive format. A file with any other extension is never opened.
        guard url.pathExtension.lowercased() == Self.pathExtension else {
            throw ProjectArchiveError.notAnArchiveFile(url.lastPathComponent)
        }
        let entries = try SafeZipArchive.read(from: url, limits: limits)
        let map = SafeZipArchive.entryMap(from: entries)

        guard let manifestData = map[Self.manifestPath] else {
            throw ProjectArchiveError.missingManifest
        }
        let manifest: ProjectArchiveManifest
        do {
            let decoder = JSONDecoder()
            let digests = try decoder.decode(DigestCount.self, from: manifestData)
            guard digests.count == entries.count - 1 else {
                throw ProjectArchiveError.corruptSnapshot("Manifest and archive entry counts differ.")
            }
            manifest = try decoder.decode(ProjectArchiveManifest.self, from: manifestData)
        } catch let error as ProjectArchiveError {
            throw error
        } catch {
            throw ProjectArchiveError.corruptSnapshot("manifest.json: \(error.localizedDescription)")
        }
        guard (1...ProjectArchiveManifest.currentWorkspaceSchemaVersion).contains(manifest.schemaVersion) else {
            throw ProjectArchiveError.unsupportedVersion(manifest.schemaVersion)
        }

        var failures: [String] = []
        var manifestedPaths = Set<String>()

        for digest in manifest.files {
            try Task.checkCancellation()
            guard digest.relativePath != manifestPath, manifestedPaths.insert(digest.relativePath).inserted else {
                throw ProjectArchiveError.corruptSnapshot("Invalid or duplicate manifest entry.")
            }
            if (try? SafeZipArchive.validateEntryPath(digest.relativePath, limits: limits)) == nil {
                failures.append("Unsafe path in manifest: \(digest.relativePath)")
                continue
            }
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
        var snapshot: ProjectArchiveStateSnapshot
        do {
            snapshot = try JSONDecoder().decode(ProjectArchiveStateSnapshot.self, from: snapshotData)
        } catch {
            throw ProjectArchiveError.corruptSnapshot(error.localizedDescription)
        }

        if manifest.schemaVersion == ProjectArchiveManifest.currentWorkspaceSchemaVersion {
            try joinEpisodes(&snapshot, files: map)
            try verifyWorkspace(snapshot, manifest: manifest, entries: entries)
            return VerifiedArchivePayload(manifest: manifest, snapshot: snapshot, entries: entries,
                integrityStatus: failures.isEmpty ? .verified(fileCount: manifest.files.count) : .failed(reasons: failures))
        }
        guard snapshot.workspace == nil else { throw ProjectArchiveError.corruptSnapshot("Unexpected workspace.") }
        try validateOwnership(snapshot, projectID: manifest.projectID)
        guard manifest.showPresetID == snapshot.showPreset?.uid,
              manifest.cueCount == snapshot.cues.count,
              manifest.hasSubCompareSession == (snapshot.subCompareSession != nil),
              manifest.subCompareSessionID == nil || manifest.subCompareSessionID == snapshot.subCompareSession?.id
        else { throw ProjectArchiveError.corruptSnapshot("Manifest ownership does not match the snapshot.") }
        let assets = try snapshot.showPreset.map(presetPaths) ?? []
        var canonical = Set<String>()
        var ids = CueMap(remapping: false)
        for entry in entries where entry.path != manifestPath && entry.path != stateSnapshotPath {
            try Task.checkCancellation()
            guard canonical.insert(entry.path.lowercased()).inserted else {
                throw ProjectArchiveError.unsafeArchivePath(entry.path)
            }
            if entry.path.hasPrefix(projectsDirPrefix) {
                let relative = String(entry.path.dropFirst(projectsDirPrefix.count))
                guard let artifact = Artifact(relative) else { throw ProjectArchiveError.unsafeArchivePath(relative) }
                _ = try artifact.process(entry.data, ids: &ids)
            } else if assets.contains(entry.path) {
                try validateAsset(entry.path, data: entry.data)
            } else {
                throw ProjectArchiveError.unsafeArchivePath(entry.path)
            }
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

    static func detectUnsnapshottedEdits(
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

    static func encodeJSON<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }
}
