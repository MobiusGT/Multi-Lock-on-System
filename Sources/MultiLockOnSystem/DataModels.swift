import Foundation
import MultiLockOnSystemKit
import SwiftData

/// Job lifecycle status persisted as raw string in SwiftData.
enum JobStatus: String, CaseIterable, Codable, Sendable {
    case queued
    case extracting
    case pausedRateLimited
    case completed
    case failed

    var title: String {
        switch self {
        case .queued: "Queued"
        case .extracting: "Extracting"
        case .pausedRateLimited: "Paused (Rate Limited)"
        case .completed: "Completed"
        case .failed: "Failed"
        }
    }

    var symbol: String {
        switch self {
        case .queued: "clock"
        case .extracting: "arrow.trianglehead.2.clockwise"
        case .pausedRateLimited: "pause.circle.fill"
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
    var statusRaw: String = "queued"
    var selectedAudioTrackIndex: Int = 0
    var sttLanguageOverrideRaw: String? = nil
    var sttExtraVocabularyRaw: String? = nil
    var selectedAudioTrackLabel: String = "Track 1 — Japanese (jpn), AAC 2.0"
    var isAudioTrackManuallyPinned: Bool = false
    var probedAudioTracksJSON: String = "[]"
    var probedSubtitleTracksJSON: String = "[]"
    var probedChaptersJSON: String = "[]"
    var hasOrderedChapters: Bool = false
    /// Zero-based subtitle stream ordinal (`ffmpeg -map 0:s:<idx>`) for MKV/M2TS embedded bitmap/softsub tracks.
    var selectedSubtitleTrackIndex: Int = 0
    /// Codec name of the selected embedded subtitle stream (e.g. `hdmv_pgs_subtitle` or `dvd_subtitle`).
    var selectedSubtitleCodec: String = ""
    /// 21r (S-182): Optional language code of the selected bitmap subtitle stream (nil default for migration).
    var selectedSubtitleLanguage: String? = nil
    /// Filter bitmap subtitle decoding to only forced cues (`PGS 0x40` / `DVD FSTA_DSP`).
    var forcedSubtitlesOnly: Bool = false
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
    /// Opt-in per job (disabled by default for verbatim rips); runs advisory Stage 3.5 Translation QA.
    var enableTranslationQA: Bool = false
    var isAIDraft: Bool = false
    var draftWarningDismissed: Bool = false
    var translationRevisionsJSON: String = ""
    /// Explicit batch queue ordering (ascending; lower runs earlier).
    var queueOrder: Int = 0
    /// Automatically writes `.srt` and styled `.ass` beside the source file when batch extraction completes.
    var autoExportOnCompletion: Bool = false
    /// Inline failure message surfaced on failed batch jobs so sequential batch execution continues cleanly.
    var lastErrorMessage: String = ""
    /// Source media or DVD bitmap subtitle input type (S-027 / S-028).
    var inputSourceKindRaw: String = "burned_in_video"
    /// Optional sibling video/audio path paired with a VobSub (`.idx`/`.sub`) job.
    var companionVideoPath: String = ""
    /// Optional paired `.ifo` palette file for single `.vob` inputs.
    var companionIFOPath: String = ""
    /// Paired `.sub` binary path for VobSub jobs.
    var companionSubPath: String = ""
    /// Selected DVD PGC / Title number for `VIDEO_TS` inputs (1-based).
    var dvdTitleNumber: Int = 1
    /// Selected DVD SPU stream ID (`0x20`–`0x3F`) for VOB+IFO / `VIDEO_TS` / VobSub inputs.
    var dvdSubtitleStreamID: Int = 0x20
    /// Human-readable label for the selected DVD subtitle stream.
    var dvdSubtitleTrackLabel: String = ""
    /// Per-job Stage 2 Vision LLM verification toggle (defaults ON).
    var enableStage2VLM: Bool = true
    var fastVision: Bool { !inputSourceKind.isBitmapSubtitle && !enableStage2VLM }
    /// Per-job Audio STT + Stage 2.5 cross-check toggle (automatically skipped for standalone VobSub with no companion media).
    var enableAudioCrossCheck: Bool = true
    /// 12-11 persistent `MediaSourceDescriptor` JSON (optional with nil default for transparent SwiftData migration).
    var mediaSourceDescriptorJSON: String? = nil
    /// 12-14b optional Stage 1.5 `[EpisodeSpeakerCentroid]` JSON (nil for pre-12-14b jobs or non-diarized runs).
    var speakerCentroidsJSON: String? = nil
    /// 19s optional persisted MOSS `[Sxx]` speaker-to-character mappings JSON (nil for unmapped jobs).
    var mossSpeakerMappingsJSON: String? = nil
    /// 12-20b-1 optional manual per-cue inclusion/exclusion overrides for the Signs & Songs Track Builder.
    var trackCueInclusionOverridesJSON: String? = nil
    /// Until a Show Preset is linked, the episode has one opening and one ending.
    var localLyricsJSON: String? = nil
    /// 21l (S-176): optional imported subtitle document JSON for lossless round-trip export (`nil` for non-imported jobs).
    var importedSubtitleDocumentJSON: String? = nil
    /// 21s (S-183): optional foreign reference guide configuration JSON (`nil` when unattached for SwiftData migration safety).
    var foreignReferenceConfigJSON: String? = nil

    var foreignReferenceConfig: ForeignReferenceConfig? {
        get {
            guard let json = foreignReferenceConfigJSON else { return nil }
            return try? JSONDecoder().decode(ForeignReferenceConfig.self, from: Data(json.utf8))
        }
        set {
            guard let newValue, let data = try? JSONEncoder().encode(newValue) else {
                foreignReferenceConfigJSON = nil
                return
            }
            foreignReferenceConfigJSON = String(decoding: data, as: UTF8.self)
        }
    }

    var importedSubtitleDocument: ImportedSubtitleDocument? {
        get {
            guard let json = importedSubtitleDocumentJSON else { return nil }
            return try? JSONDecoder().decode(ImportedSubtitleDocument.self, from: Data(json.utf8))
        }
        set {
            guard let newValue, let data = try? JSONEncoder().encode(newValue) else {
                importedSubtitleDocumentJSON = nil
                return
            }
            importedSubtitleDocumentJSON = String(decoding: data, as: UTF8.self)
        }
    }

    var hasImportedSubtitleSource: Bool {
        importedSubtitleDocumentJSON != nil
    }

    var localLyrics: [String: ThemeLyrics] {
        get {
            guard let json = localLyricsJSON else { return [:] }
            return (try? JSONDecoder().decode([String: ThemeLyrics].self, from: Data(json.utf8))) ?? [:]
        }
        set {
            localLyricsJSON = newValue.isEmpty ? nil : (try? JSONEncoder().encode(newValue)).map { String(decoding: $0, as: UTF8.self) }
        }
    }
    /// 12-22 optional per-job Vocal Isolation Before STT mode (`nil` inherits global Stage 1.5 setting, defaulting to `.off`).
    var vocalIsolationModeRawValue: String? = nil
    /// 12-16b explicit per-project opt-in for macOS CoreSpotlight indexing (default `false`; never affects Stage caches or `MasteringFingerprint`).
    var isSpotlightIndexingEnabled: Bool = false
    var createdAt: Date = Date.now

    var vocalIsolationModeOverride: VocalIsolationMode? {
        get { vocalIsolationModeRawValue.flatMap(VocalIsolationMode.init(rawValue:)) }
        set { vocalIsolationModeRawValue = newValue?.rawValue }
    }

    var trackCueInclusionOverrides: [TrackCueInclusionOverride] {
        get {
            guard let data = trackCueInclusionOverridesJSON?.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([TrackCueInclusionOverride].self, from: data)
            else { return [] }
            return decoded
        }
        set {
            if newValue.isEmpty {
                trackCueInclusionOverridesJSON = nil
            } else if let data = try? JSONEncoder().encode(newValue),
                      let json = String(data: data, encoding: .utf8)
            {
                trackCueInclusionOverridesJSON = json
            }
        }
    }

    var speakerCentroids: [EpisodeSpeakerCentroid] {
        get {
            guard let data = speakerCentroidsJSON?.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([EpisodeSpeakerCentroid].self, from: data)
            else { return [] }
            return decoded
        }
        set {
            if newValue.isEmpty {
                speakerCentroidsJSON = nil
            } else if let data = try? JSONEncoder().encode(newValue),
                      let json = String(data: data, encoding: .utf8)
            {
                speakerCentroidsJSON = json
            }
        }
    }

    var mossSpeakerMappings: [MOSSSpeakerMappingEntry] {
        get {
            guard let data = mossSpeakerMappingsJSON?.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([MOSSSpeakerMappingEntry].self, from: data)
            else { return [] }
            return decoded
        }
        set {
            if newValue.isEmpty {
                mossSpeakerMappingsJSON = nil
            } else if let data = try? JSONEncoder().encode(newValue),
                      let json = String(data: data, encoding: .utf8)
            {
                mossSpeakerMappingsJSON = json
            }
        }
    }

    var mediaSourceDescriptor: MediaSourceDescriptor? {
        get { MediaSourceDescriptor.decodeJSON(mediaSourceDescriptorJSON) }
        set { mediaSourceDescriptorJSON = newValue?.encodedJSON() }
    }

    /// Returns the persisted descriptor or synthesizes one from legacy `sourcePath` / `inputSourceKind`.
    var resolvedMediaSourceDescriptor: MediaSourceDescriptor? {
        if let saved = mediaSourceDescriptor {
            return saved
        }
        let media = effectiveMediaPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !media.isEmpty else { return nil }
        switch inputSourceKind {
        case .dvdVideoTS:
            return .dvdTitle(videoTSPath: media, titleIndex: dvdTitleNumber)
        default:
            return .file(path: media)
        }
    }

    var inputSourceKind: InputSourceKind {
        get { InputSourceKind(rawValue: inputSourceKindRaw) ?? .burnedInVideo }
        set { inputSourceKindRaw = newValue.rawValue }
    }

    var exportInputPaths: [String] {
        [sourcePath, companionVideoPath, companionIFOPath, companionSubPath].filter { !$0.isEmpty }
    }

    /// Resolves the actual audio/video media path to probe or extract audio from (sourcePath for video/MKV/VOB, companionVideoPath for PGS/VobSub).
    var effectiveMediaPath: String {
        switch inputSourceKind {
        case .burnedInVideo, .mkvEmbeddedBitmap, .vobIfoSingle, .dvdVideoTS, .bdmvDisc:
            return sourcePath
        case .pgsSup, .vobSubPair:
            return companionVideoPath
        }
    }

    var hasAudioMedia: Bool {
        !effectiveMediaPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var translationRevisions: [TranslationRevisionEntry] {
        get {
            guard !translationRevisionsJSON.isEmpty,
                  let data = translationRevisionsJSON.data(using: .utf8),
                  let entries = try? JSONDecoder().decode([TranslationRevisionEntry].self, from: data)
            else { return [] }
            return entries
        }
        set {
            if let data = try? JSONEncoder().encode(newValue),
               let json = String(data: data, encoding: .utf8)
            {
                translationRevisionsJSON = json
            }
        }
    }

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

    var probedSubtitleTracks: [SubtitleTrackInfo] {
        get {
            guard let data = probedSubtitleTracksJSON.data(using: .utf8),
                  let tracks = try? JSONDecoder().decode([SubtitleTrackInfo].self, from: data)
            else { return [] }
            return tracks
        }
        set {
            if let data = try? JSONEncoder().encode(newValue),
               let json = String(data: data, encoding: .utf8)
            {
                probedSubtitleTracksJSON = json
            }
        }
    }

    var probedChapters: [MediaChapter] {
        get {
            guard let data = probedChaptersJSON.data(using: .utf8),
                  let chapters = try? JSONDecoder().decode([MediaChapter].self, from: data)
            else { return [] }
            return chapters
        }
        set {
            if let data = try? JSONEncoder().encode(newValue),
               let json = String(data: data, encoding: .utf8)
            {
                probedChaptersJSON = json
            }
        }
    }

    var bitmapSubtitleTracks: [SubtitleTrackInfo] {
        probedSubtitleTracks.filter(\.isBitmap)
    }

    var textSubtitleTracks: [SubtitleTrackInfo] {
        probedSubtitleTracks.filter(\.isTextSoftsub)
    }

    /// 21r (S-182): Best-effort language tag for the selected bitmap subtitle track (MKV/M2TS track tag,
    /// stored DVD/VobSub stream language, or inferred from the track label).
    var resolvedBitmapSubtitleLanguage: String? {
        if let embedded = bitmapSubtitleTracks.first(where: { $0.subtitleIndex == selectedSubtitleTrackIndex })?.languageCode,
           !embedded.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            return embedded
        }
        if let stored = selectedSubtitleLanguage?.trimmingCharacters(in: .whitespacesAndNewlines),
           !stored.isEmpty
        {
            return stored
        }
        return Stage1VisionSupport.inferLanguageTag(fromTrackLabel: dvdSubtitleTrackLabel)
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
            audioTracks: probedAudioTracks,
            subtitleTracks: probedSubtitleTracks,
            chapters: probedChapters,
            hasOrderedChapters: hasOrderedChapters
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
        probedSubtitleTracks = info.subtitleTracks
        probedChapters = info.chapters
        hasOrderedChapters = info.hasOrderedChapters

        let bitmapSubs = info.bitmapSubtitleTracks
        if !bitmapSubs.isEmpty {
            let bestSubIdx = FFprobeParser.recommendedSubtitleTrackIndex(in: bitmapSubs, preferredLanguage: "eng")
            if let match = bitmapSubs.first(where: { $0.subtitleIndex == bestSubIdx }) ?? bitmapSubs.first {
                selectedSubtitleTrackIndex = match.subtitleIndex
                selectedSubtitleCodec = match.codecName
                selectedSubtitleLanguage = match.languageCode
                if dvdSubtitleTrackLabel.isEmpty {
                    dvdSubtitleTrackLabel = match.displayLabel
                }
            }
        }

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
nonisolated final class SubtitleCue {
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
    var noiseReason: String = ""
    var isMissingLineProbe: Bool = false
    var isVerified: Bool = false
    var flagReasonsRaw: String = ""
    var sttOriginal: String = ""
    var sttRomanized: String = ""
    var sttEnglish: String = ""
    var sttSpeakerLabel: String = ""
    /// 19s: preserved canonical MOSS `[Sxx]` source tag (empty before mapping or for non-MOSS speakers).
    var sttRawSpeakerTag: String = ""
    var sttPrimaryDialogueText: String = ""
    var sttMossDialogueText: String = ""
    var sttReconciliationSource: String = ""
    var sttReconciliationNote: String = ""
    /// 12-9b JSON `CueHonorificEvidence` from Stage 2.5; empty in older stores and when no honorific was retained.
    var sttHonorificsJSON: String = ""
    var qaNote: String = ""
    var qaFlagReason: String = ""
    var qaSuggestion: String = ""
    var qaSuggestionIsAI: Bool = false
    var cropFilename: String = ""
    var effectiveCropRectJSON: String = ""
    var wasAutoExpanded: Bool = false
    var clippedEdgesRaw: String = ""
    /// Reserved for Stage 2's VLM safety net if text remains clipped after Stage 1 auto-expansion.
    var isTextClipped: Bool = false
    var isTypeset: Bool = false
    var isForced: Bool = false
    var typesetCategory: String = ""
    var textColorHex: String = ""
    var isTypesetSweepProbe: Bool = false
    var typesetBoundsJSON: String = ""
    var stage2Confidence: Double = 1.0
    var visionDraft: Bool = false
    var showsVisionDraft: Bool {
        visionDraft && !shouldSuppressLowTextConfidenceComment && !isVerified && engineBText.isEmpty
    }

    /// 20n-QA2: how sure the text is with the doubts of `OCRTextConfidence`. `stage2Confidence` stays what was read.
    var textConfidence: Double { OCRTextConfidence.confidence(stage2Confidence, reasons: flagReasons, text: editedText) }

    /// 20n-QA2: replaces the doubts about this text. They are flags like the others.
    func setTextFindings(_ findings: [OCRTextFinding]) {
        let others = flagReasonsRaw.split(separator: "|").map(String.init).filter { !OCRTextConfidence.isFinding($0) }
        flagReasonsRaw = (others + findings.map(\.reason)).joined(separator: "|")
    }

    /// Text that a person wrote, approved or locked is settled. OCR has no doubts about it.
    var hasSettledText: Bool { shouldSuppressLowTextConfidenceComment || cueLocks.isTextLocked }

    func flagLowVisionConfidence() {
        let reason = "Low Vision Confidence"
        if stage2Confidence < 0.88, !shouldSuppressLowTextConfidenceComment, !flagReasons.contains(reason) {
            flagReasonsRaw = (flagReasons + [reason]).joined(separator: "|")
            isVerified = false
        }
    }
    var hasLowTimingConfidence: Bool = false
    var timingWarningReason: String? = nil
    var userModifiedText: Bool = false
    var userModifiedTiming: Bool = false
    var userApprovedText: Bool = false
    var userApprovedTiming: Bool = false
    var isBookmarked: Bool = false
    /// 18b: tagged as a sign by hand. `isTaggedSign` also covers Dynamic Auto-Signs.
    var isSignMarked: Bool = false
    /// 18b: `Sign: store plaque`. It goes above the sign in `.ass` exports.
    var signComment: String = ""
    /// 18d: `SongSection`, empty for none. A store from before 18d opens with no tags.
    var songSectionRaw: String = ""
    var isKaraoke: Bool = false
    /// 18b: the place in STT Compare's list after a drag, starting at 1. 0 follows the cue number.
    var listOrder: Int = 0
    /// 18b: the `SubtitleHygieneRule` IDs someone dismissed, joined with `|`.
    var dismissedHygieneRaw: String = ""
    /// 12-21b persisted `CueLockFlags` bitmask (default `0` for transparent SwiftData migration;
    /// toggling locks never invalidates Stage 1–3.5 caches or `MasteringFingerprint`).
    var cueLocksRawValue: Int = 0
    /// 18o: `FrameTiming`, empty for a line whose times were never set on frames.
    var frameTimingRaw: String = ""
    /// 19d: `CueKaraoke`, empty for a line without timed syllables.
    var karaokeRaw: String = ""
    /// 21l (S-176): optional lossless snapshot of imported `.ass` / `.ssa` event(s) (`nil` for non-imported cues).
    var importedASSStateJSON: String? = nil
    /// 21s (S-183): optional matched foreign reference dialogue line (`nil` for unguided / legacy cues).
    var foreignReferenceText: String? = nil

    var importedASSState: ImportedASSCueState? {
        get {
            guard let json = importedASSStateJSON else { return nil }
            return try? JSONDecoder().decode(ImportedASSCueState.self, from: Data(json.utf8))
        }
        set {
            guard let newValue, let data = try? JSONEncoder().encode(newValue) else {
                importedASSStateJSON = nil
                return
            }
            importedASSStateJSON = String(decoding: data, as: UTF8.self)
        }
    }

    var cueLocks: CueLockFlags {
        get { CueLockFlags(intRawValue: cueLocksRawValue) }
        set { cueLocksRawValue = newValue.intRawValue }
    }

    /// Tagged as a sign, by hand or by Dynamic Auto-Signs. It shows the Sign badge and exports in the `sign` style.
    var isTaggedSign: Bool { isSignMarked || isTypesetSweepProbe }

    /// 18d: the opening, ending or karaoke tag.
    var song: SongTag {
        get { SongTag(sectionRaw: songSectionRaw, isKaraoke: isKaraoke) }
        set {
            songSectionRaw = newValue.section == .none ? "" : newValue.section.rawValue
            isKaraoke = newValue.isKaraoke
        }
    }

    /// 18o: the mark of times set on frames. Each edge drops out of it as soon as something else moves that edge.
    var frameTiming: FrameTiming? {
        get { FrameTiming(rawValue: frameTimingRaw) }
        set { frameTimingRaw = newValue?.rawValue ?? "" }
    }

    /// 19d: the timed syllables of the line with their look. They show and export while they belong to its text.
    var karaoke: CueKaraoke? {
        get { CueKaraoke(rawValue: karaokeRaw) }
        set { karaokeRaw = newValue?.rawValue ?? "" }
    }

    /// 18e: a lyric that a person corrected, or that came from the season. OCR of the same place never replaces it again.
    var keepsSongText: Bool { song.section != .none && userModifiedText }

    /// On-screen text such as a sign, not dialogue. Dialogue checks and steps skip it.
    var isSign: Bool { isTypeset || isTaggedSign }

    var dismissedHygieneRuleIDs: Set<String> {
        get { Set(dismissedHygieneRaw.split(separator: "|").map(String.init)) }
        set { dismissedHygieneRaw = newValue.sorted().joined(separator: "|") }
    }

    /// `noiseReason` of a cue in whose image Stage 2 saw no subtitle.
    static let noTextReason = "no_subtitle_text"

    /// True while nobody has edited, approved, bookmarked or locked this cue, so automatic steps may change it.
    var isUntouched: Bool {
        !userModifiedText && !userModifiedTiming && !userApprovedText && !userApprovedTiming && !isBookmarked
            && cueLocks.permits(structural: true)
    }

    var shouldSuppressLowTextConfidenceComment: Bool { userModifiedText || userApprovedText }
    var shouldSuppressLowTimingConfidenceComment: Bool { userModifiedTiming || userApprovedTiming }

    var wasEscalated: Bool = false
    var escalatedByModel: String? = nil

    var sttReconciliationTooltip: String {
        AlignedSTTContext.formatReconciliationTooltip(
            speakerLabel: sttSpeakerLabel,
            reconciliationSource: sttReconciliationSource,
            primaryDialogueText: sttPrimaryDialogueText,
            mossDialogueText: sttMossDialogueText,
            reconciliationNote: sttReconciliationNote
        )
    }

    var typesetBounds: NormalizedRect? {
        get {
            guard !typesetBoundsJSON.isEmpty,
                  let data = typesetBoundsJSON.data(using: .utf8)
            else { return nil }
            return try? JSONDecoder().decode(NormalizedRect.self, from: data)
        }
        set {
            if let newValue,
               let data = try? JSONEncoder().encode(newValue.clamped()),
               let json = String(data: data, encoding: .utf8)
            {
                typesetBoundsJSON = json
            } else {
                typesetBoundsJSON = ""
            }
        }
    }

    var effectiveCropRect: NormalizedRect? {
        get {
            guard !effectiveCropRectJSON.isEmpty,
                  let data = effectiveCropRectJSON.data(using: .utf8)
            else { return nil }
            return try? JSONDecoder().decode(NormalizedRect.self, from: data)
        }
        set {
            if let newValue,
               let data = try? JSONEncoder().encode(newValue.clamped()),
               let json = String(data: data, encoding: .utf8)
            {
                effectiveCropRectJSON = json
            } else {
                effectiveCropRectJSON = ""
            }
        }
    }

    var clippedEdges: [CropEdge] {
        clippedEdgesRaw
            .split(separator: "|")
            .compactMap { CropEdge(rawValue: String($0)) }
    }

    /// Romanized songs are full of words no dictionary knows. A karaoke line hides **Unknown Term** and shows it again once
    /// **Karaoke** is off.
    var flagReasons: [String] {
        guard !flagReasonsRaw.isEmpty else { return [] }
        var reasons = flagReasonsRaw.split(separator: "|").map(String.init)
        if isKaraoke || hasSettledText { reasons.removeAll(where: OCRTextConfidence.isFinding) }
        if hasSettledText || isSign || isNoise {
            reasons.removeAll {
                $0 == CueFlagReason.missingOCRFromForeign.rawValue
                    || $0 == CueFlagReason.truncatedOCRFromForeign.rawValue
            }
        }
        return isKaraoke ? reasons.filter { $0 != CueFlagReason.unknownTerm.rawValue } : reasons
    }

    /// The flags to show. **Possible Misspelling** names the words that **Unknown Term** only counts.
    var shownFlagReasons: [String] {
        let reasons = flagReasons
        guard reasons.contains(where: { CueFlagReason(reason: $0) == .possibleMisspelling }) else { return reasons }
        return reasons.filter { $0 != CueFlagReason.unknownTerm.rawValue }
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
        qaNote: String = "",
        cropFilename: String = "",
        effectiveCropRect: NormalizedRect? = nil,
        wasAutoExpanded: Bool = false,
        clippedEdges: [CropEdge] = [],
        isTextClipped: Bool = false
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
        self.cropFilename = cropFilename
        if let effectiveCropRect,
           let data = try? JSONEncoder().encode(effectiveCropRect.clamped()),
           let json = String(data: data, encoding: .utf8)
        {
            self.effectiveCropRectJSON = json
        }
        self.wasAutoExpanded = wasAutoExpanded
        self.clippedEdgesRaw = clippedEdges.map(\.rawValue).joined(separator: "|")
        self.isTextClipped = isTextClipped
    }
}

@Model
final class ShowPreset {
    var uid: UUID = UUID()
    var name: String = ""
    var sourceLanguage: String = "jpn"
    /// 21r (S-182): Explicit Stage 1 Subtitle OCR Language/Script setting, decoupled from spoken `sourceLanguage`.
    /// Optional with a `nil` default (`nil` = Auto / English-Latin) so existing SwiftData stores migrate cleanly.
    var subtitleOCRLanguageRaw: String? = nil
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
    var honorificsPolicyRaw: String = "flag_mismatches"
    /// JSON `[CustomHonorificRule]`; the `"[]"` default keeps existing stores migrating lightly.
    var customHonorificsJSON: String = "[]"
    var skipOPEDChaptersInOCR: Bool = false
    var openingTemplateASSPath: String? = nil
    var endingTemplateASSPath: String? = nil
    /// 21m (S-177): Optional per-slot local `.ass` chapter template paths (`OP2`, `ED2`, etc.).
    /// Optional with a `nil` default for lightweight SwiftData migration; never exported in portable bundles.
    var songTemplateASSPathsJSON: String? = nil
    var assFontName: String = "Arial"
    var assFontSize: Int = 48
    var assOutlineWidth: Double = 2.0
    var assShadowDepth: Double = 1.0
    var assMarginV: Int = 36
    var globalTimingOffsetMs: Int = 0
    /// 12-14a JSON `ShowPresetASSStyleProfile`. Optional with a nil default so existing stores migrate
    /// lightly; nil keeps the built-in export styles derived from the legacy `ass*` fields.
    var assStyleProfileJSON: String? = nil
    /// 12-14b JSON `ShowCharacterSheet` (unified Character Sheet, relationships & confirmed WavLM Voice Bank).
    /// Optional with a nil default for transparent SwiftData migration; legacy `S-059` voice notes lift seamlessly.
    var characterSheetJSON: String? = nil
    /// 12-15b-1 JSON `ShowStaffCredits` written to ASS `[Script Info]` headers and `{group}` filename templates.
    /// Optional with a nil default for transparent SwiftData migration; excluded from Stage 1–3.5 cache fingerprints.
    var staffCreditsJSON: String? = nil
    /// 12-15b-1 optional `ExportFilenameTemplate` pattern. Nil uses legacy MLS filenames; excluded from Stage 1–3.5 caches.
    var exportFilenameTemplate: String? = nil
    /// Local export preference only. Leave the extraction and mastering fingerprints alone.
    var cleanCopy: Bool = false
    /// 12-20a-2 JSON `SeasonTranslationMemory`. Optional with nil default for transparent SwiftData migration;
    /// excluded from Stage 1–3.5 extraction caches and `MasteringFingerprint`.
    var translationMemoryJSON: String? = nil
    /// 12-20a-2 JSON `OCRCorrectionMemory`. Optional with nil default for transparent SwiftData migration;
    /// excluded from Stage 1–3.5 extraction caches and `MasteringFingerprint`.
    var ocrCorrectionMemoryJSON: String? = nil
    /// 17d JSON `SeasonSongMarks`. Optional with nil default for transparent SwiftData migration.
    var seasonSongMarksJSON: String? = nil
    /// 19e-2 JSON `ShowNoiseRules`. Optional with nil default for transparent SwiftData migration.
    var showNoiseJSON: String? = nil
    /// 18e JSON `ShowSeries`. Optional with nil default for transparent SwiftData migration.
    var seriesJSON: String? = nil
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

    /// 21r (S-182): Explicit Stage 1 Subtitle OCR Language (`nil` = Auto / English-Latin).
    var subtitleOCRLanguage: SubtitleOCRLanguage? {
        get {
            guard let raw = subtitleOCRLanguageRaw?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty
            else { return nil }
            let parsed = SubtitleOCRLanguage(rawValue: raw)
            return parsed == .auto ? nil : parsed
        }
        set {
            if let newValue, newValue != .auto {
                subtitleOCRLanguageRaw = newValue.rawValue
            } else {
                subtitleOCRLanguageRaw = nil
            }
        }
    }

    var honorificsPolicy: HonorificsPolicy {
        get { HonorificsPolicy(rawValue: honorificsPolicyRaw) ?? .flagMismatches }
        set { honorificsPolicyRaw = newValue.rawValue }
    }

    var customHonorifics: [CustomHonorificRule] {
        get {
            guard let data = customHonorificsJSON.data(using: .utf8),
                  let rules = try? JSONDecoder().decode([CustomHonorificRule].self, from: data)
            else { return [] }
            return rules
        }
        set {
            if let data = try? JSONEncoder().encode(newValue),
               let json = String(data: data, encoding: .utf8)
            {
                customHonorificsJSON = json
            }
        }
    }

    var assStyleOptions: ASSStyleOptions {
        get {
            ASSStyleOptions(
                assFontName: assFontName,
                assFontSize: assFontSize,
                assOutlineWidth: assOutlineWidth,
                assShadowDepth: assShadowDepth,
                assMarginV: assMarginV,
                globalTimingOffsetMs: globalTimingOffsetMs
            )
        }
        set {
            assFontName = newValue.assFontName
            assFontSize = newValue.assFontSize
            assOutlineWidth = newValue.assOutlineWidth
            assShadowDepth = newValue.assShadowDepth
            assMarginV = newValue.assMarginV
            globalTimingOffsetMs = newValue.globalTimingOffsetMs
        }
    }

    /// Per-show `Default`/`Top`/`Secondary`/`Typeset` typography, or nil for the built-in styles.
    var assStyleProfile: ShowPresetASSStyleProfile? {
        get {
            guard let data = assStyleProfileJSON?.data(using: .utf8) else { return nil }
            return try? JSONDecoder().decode(ShowPresetASSStyleProfile.self, from: data)
        }
        set {
            guard let newValue else {
                assStyleProfileJSON = nil
                return
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            if let data = try? encoder.encode(newValue), let json = String(data: data, encoding: .utf8) {
                assStyleProfileJSON = json
            }
        }
    }

    /// What the typography editor shows: the saved profile, else the built-in styles at 1080p.
    var effectiveASSStyleProfile: ShowPresetASSStyleProfile {
        assStyleProfile ?? .mlsDefault(from: assStyleOptions)
    }

    /// 12-14b unified Character Sheet, relationship-aware honorifics, and confirmed WavLM Voice Bank.
    /// Transparently migrates legacy `S-059` `characterVoiceNotes` from `UserDefaults` with zero data loss.
    var characterSheet: ShowCharacterSheet {
        get {
            let stored: ShowCharacterSheet? = {
                guard let data = characterSheetJSON?.data(using: .utf8) else { return nil }
                return try? JSONDecoder().decode(ShowCharacterSheet.self, from: data)
            }()
            let legacyNotes = UserDefaults.standard.dictionary(forKey: "preset.voiceNotes.\(uid)") as? [String: String] ?? [:]
            if let stored {
                return legacyNotes.isEmpty
                    ? stored
                    : ShowCharacterSheet.migratingLegacyVoiceNotes(legacyNotes, into: stored)
            }
            return ShowCharacterSheet.migratingLegacyVoiceNotes(legacyNotes, into: nil)
        }
        set {
            if newValue.isEmpty {
                characterSheetJSON = nil
                UserDefaults.standard.removeObject(forKey: "preset.voiceNotes.\(uid)")
            } else {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                if let data = try? encoder.encode(newValue),
                   let json = String(data: data, encoding: .utf8)
                {
                    characterSheetJSON = json
                }
                let legacyMirror = newValue.legacyVoiceNotesDictionary
                UserDefaults.standard.set(legacyMirror.isEmpty ? nil : legacyMirror, forKey: "preset.voiceNotes.\(uid)")
            }
        }
    }

    /// 12-15b-1 per-show `[Script Info]` staff credits. Export-only; never invalidates Stage 1–3.5 caches.
    var staffCredits: ShowStaffCredits {
        get {
            guard let data = staffCreditsJSON?.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode(ShowStaffCredits.self, from: data)
            else { return .empty }
            return decoded
        }
        set {
            if newValue.isEmpty {
                staffCreditsJSON = nil
            } else {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                if let data = try? encoder.encode(newValue), let json = String(data: data, encoding: .utf8) {
                    staffCreditsJSON = json
                }
            }
        }
    }

    /// 12-15b-1 resolved filename template, or `nil` when unset/blank (default MLS naming).
    var resolvedExportFilenameTemplate: ExportFilenameTemplate? {
        guard let raw = exportFilenameTemplate?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty
        else { return nil }
        return ExportFilenameTemplate(pattern: raw)
    }

    /// 12-20a-2 per-show local Season Translation Memory. Never invalidates Stage 1–3.5 caches or `MasteringFingerprint`.
    var translationMemory: SeasonTranslationMemory {
        get {
            guard let data = translationMemoryJSON?.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode(SeasonTranslationMemory.self, from: data)
            else { return .empty }
            return decoded
        }
        set {
            if newValue.isEmpty {
                translationMemoryJSON = nil
            } else {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                if let data = try? encoder.encode(newValue), let json = String(data: data, encoding: .utf8) {
                    translationMemoryJSON = json
                }
            }
        }
    }

    /// 12-20a-2 per-show scoped OCR Correction Memory. Never invalidates Stage 1–3.5 caches or `MasteringFingerprint`.
    var ocrCorrectionMemory: OCRCorrectionMemory {
        get {
            guard let data = ocrCorrectionMemoryJSON?.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode(OCRCorrectionMemory.self, from: data)
            else { return .empty }
            return decoded
        }
        set {
            if newValue.isEmpty {
                ocrCorrectionMemoryJSON = nil
            } else {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                if let data = try? encoder.encode(newValue), let json = String(data: data, encoding: .utf8) {
                    ocrCorrectionMemoryJSON = json
                }
            }
        }
    }

    /// 17d OP and ED ranges marked in the season's episodes. Never invalidates Stage 1–3.5 caches.
    var seasonSongMarks: SeasonSongMarks {
        get {
            guard let data = seasonSongMarksJSON?.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode(SeasonSongMarks.self, from: data)
            else { return .empty }
            return decoded
        }
        set {
            if newValue.isEmpty {
                seasonSongMarksJSON = nil
            } else {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                if let data = try? encoder.encode(newValue), let json = String(data: data, encoding: .utf8) {
                    seasonSongMarksJSON = json
                }
            }
        }
    }

    /// 19e-2 texts that every new episode of the show ignores. Never invalidates Stage 1–3.5 caches.
    var showNoise: ShowNoiseRules {
        get {
            guard let data = showNoiseJSON?.data(using: .utf8) else { return .empty }
            return (try? JSONDecoder().decode(ShowNoiseRules.self, from: data)) ?? .empty
        }
        set {
            guard !newValue.isEmpty else { return showNoiseJSON = nil }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            if let data = try? encoder.encode(newValue) { showNoiseJSON = String(data: data, encoding: .utf8) }
        }
    }

    /// 18e openings, endings, files and saved song lines of the season. Never invalidates Stage 1–3.5 caches.
    var series: ShowSeries {
        get {
            guard let data = seriesJSON?.data(using: .utf8) else { return .empty }
            return (try? JSONDecoder().decode(ShowSeries.self, from: data)) ?? .empty
        }
        set {
            guard !newValue.isEmpty else { return seriesJSON = nil }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            if let data = try? encoder.encode(newValue) { seriesJSON = String(data: data, encoding: .utf8) }
        }
    }

    /// 21m: Per-slot local `.ass` chapter automation paths beyond OP1/ED1 (`openingTemplateASSPath` / `endingTemplateASSPath`).
    var songTemplateASSPaths: [String: String] {
        get {
            guard let data = songTemplateASSPathsJSON?.data(using: .utf8),
                  let map = try? JSONDecoder().decode([String: String].self, from: data)
            else { return [:] }
            return map
        }
        set {
            let cleaned = newValue.compactMapValues { raw -> String? in
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
            guard !cleaned.isEmpty else { return songTemplateASSPathsJSON = nil }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            if let data = try? encoder.encode(cleaned) {
                songTemplateASSPathsJSON = String(data: data, encoding: .utf8)
            }
        }
    }

    func templateASSPath(for slot: ThemeSlot) -> String? {
        if slot == ThemeSlot(.op, 1) { return openingTemplateASSPath }
        if slot == ThemeSlot(.ed, 1) { return endingTemplateASSPath }
        return songTemplateASSPaths[slot.title]
    }

    func setTemplateASSPath(_ path: String?, for slot: ThemeSlot) {
        let trimmed = path?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = (trimmed?.isEmpty == false) ? trimmed : nil
        if slot == ThemeSlot(.op, 1) {
            openingTemplateASSPath = cleaned
        } else if slot == ThemeSlot(.ed, 1) {
            endingTemplateASSPath = cleaned
        } else {
            var map = songTemplateASSPaths
            map[slot.title] = cleaned
            songTemplateASSPaths = map
        }
    }

    /// Resolves the chapter automation `.ass` template path for an episode's assigned OP/ED slot,
    /// falling back cleanly to legacy `openingTemplateASSPath` / `endingTemplateASSPath`.
    func resolvedTemplateASSPath(for section: SongSection, job: ExtractionJob) -> String? {
        guard section != .none else { return nil }
        let fileName = (job.sourcePath as NSString).lastPathComponent
        let currentSeries = series
        let known = currentSeries.episode(atPath: job.sourcePath)
        let epNumber = known.map(\.number) ?? EpisodeNumberParser.number(in: fileName)
        if let slot = currentSeries.theme(section, fileName: fileName, episode: epNumber).slot,
           let slotPath = templateASSPath(for: slot), !slotPath.isEmpty {
            return slotPath
        }
        return section == .op ? openingTemplateASSPath : endingTemplateASSPath
    }

    var snapshot: ShowPresetSnapshot {
        let portableSheet = characterSheet.strippingLocalThumbnailFilenames()
        let credits = staffCredits
        let tm = translationMemory
        let ocr = ocrCorrectionMemory
        let songs = seasonSongMarks
        return ShowPresetSnapshot(
            sourceLanguage: sourceLanguage,
            bottomZone: bottomZone,
            hasTopZone: hasTopZone,
            topZone: topZone,
            exclusionMasks: exclusionMasks,
            styleSampleFilenames: styleSamples.map(\.filename),
            timingRules: timingRules,
            glossaryEntries: glossaryEntries,
            skipOPEDChaptersInOCR: skipOPEDChaptersInOCR,
            customHonorifics: customHonorifics,
            honorificsPolicy: honorificsPolicy,
            assStyleProfile: assStyleProfile,
            characterSheet: portableSheet.isEmpty ? nil : portableSheet,
            staffCredits: credits.isEmpty ? nil : credits,
            exportFilenameTemplate: exportFilenameTemplate,
            translationMemory: tm.isEmpty ? nil : tm,
            ocrCorrectionMemory: ocr.isEmpty ? nil : ocr,
            seasonSongMarks: songs.isEmpty ? nil : songs,
            showNoise: showNoise,
            series: series,
            subtitleOCRLanguage: subtitleOCRLanguage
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
        subtitleOCRLanguage: SubtitleOCRLanguage? = nil,
        hasTopZone: Bool = false,
        bottomZone: NormalizedRect = .defaultBottomZone,
        topZone: NormalizedRect = .defaultTopZone,
        exclusionMasks: [ExclusionMask] = [],
        exclusionMaskCount: Int? = nil,
        styleSamples: [StyleSampleReference] = [],
        styleSampleCount: Int? = nil,
        timingRules: TimingCleanupRules = .default,
        assStyleOptions: ASSStyleOptions = .default,
        glossaryEntries: [ShowGlossaryEntry]? = nil,
        glossaryTerms: [String] = []
    ) {
        self.uid = uid
        self.name = name
        self.sourceLanguage = sourceLanguage
        self.subtitleOCRLanguageRaw = (subtitleOCRLanguage == .auto) ? nil : subtitleOCRLanguage?.rawValue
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
        self.assFontName = assStyleOptions.assFontName
        self.assFontSize = assStyleOptions.assFontSize
        self.assOutlineWidth = assStyleOptions.assOutlineWidth
        self.assShadowDepth = assStyleOptions.assShadowDepth
        self.assMarginV = assStyleOptions.assMarginV
        self.globalTimingOffsetMs = assStyleOptions.globalTimingOffsetMs
        self.glossaryTermsRaw = resolvedEntries
            .map { $0.term.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}

// MARK: - Schema versions

/// The store of 1.3.0. The models stay at the top level: nested in the schema they would be other entities, and the
/// tables of every existing store (`ZEXTRACTIONJOB`, `ZSUBTITLECUE`, `ZSHOWPRESET`) would be lost.
///
/// A change that SwiftData cannot make by itself (a rename, a new type, a unique value) needs a second version with
/// frozen copies of these models and a stage in `MLSMigrationPlan`. A new property with a default value does not.
nonisolated enum MLSSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 3, 0)
    static var models: [any PersistentModel.Type] { [ExtractionJob.self, SubtitleCue.self, ShowPreset.self] }
}

nonisolated enum MLSMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [MLSSchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}

/// Top-level sidebar pages. Snapshot mode walks through every case.
enum SidebarItem: String, CaseIterable, Identifiable {
    case captureQueue = "capture-queue"
    case bitmapSubs = "bitmap-subs"
    case flaggedReview = "flagged-review"
    case sttCompare = "stt-compare"
    case presetsGlossary = "presets-glossary"
    case subCompare = "sub-compare"
    case timingFixer = "timing-fixer"
    case aiDrafts = "ai-drafts"
    case karaoke = "karaoke"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .captureQueue: "Capture & Queue"
        case .bitmapSubs: "Bitmap Subs"
        case .flaggedReview: "Flagged Review"
        case .sttCompare: "Sub Review"
        case .presetsGlossary: "Presets & Glossary"
        case .subCompare: "Sub Compare"
        case .timingFixer: "Timing Fixer"
        case .aiDrafts: "AI Drafts"
        case .karaoke: "Karaoke"
        }
    }

    var symbol: String {
        switch self {
        case .captureQueue: "film.stack"
        case .bitmapSubs: "sparkles.tv"
        case .flaggedReview: "checklist.checked"
        case .sttCompare: "captions.bubble"
        case .presetsGlossary: "slider.horizontal.3"
        case .subCompare: "square.split.2x2"
        case .timingFixer: "timer"
        case .aiDrafts: "sparkles.rectangle.stack"
        case .karaoke: "music.mic"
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

    @Published private(set) var episodeCount = 0
    func updateEpisodeCount(_ count: Int) {
        if episodeCount != count { episodeCount = count }
    }

    @Published private(set) var hasSelectedJob: Bool = false
    @Published private(set) var hasSelectedCue: Bool = false
    @Published private(set) var hasAnyCues: Bool = false
    @Published private(set) var hasSubCompareRows: Bool = false
    @Published private(set) var isSubCompareActive: Bool = false
    @Published private(set) var isSTTCompareActive = false
    @Published private(set) var isPresetsActive = false
    @Published private(set) var canPolishLine: Bool = false
    /// Lines picked together with ⌘-click or ⇧-click. Zero while only the active line is selected.
    @Published private(set) var selectedLineCount = 0
    @Published private(set) var isExtracting: Bool = false
    @Published private(set) var textScale: Double = 1.0
    @Published private(set) var activePreset: PipelinePreset = .maxAccuracy

    func update(
        hasSelectedJob: Bool,
        hasSelectedCue: Bool,
        hasAnyCues: Bool,
        hasSubCompareRows: Bool,
        isSubCompareActive: Bool,
        isSTTCompareActive: Bool = false,
        isPresetsActive: Bool = false,
        canPolishLine: Bool = false,
        selectedLineCount: Int = 0,
        isExtracting: Bool,
        textScale: Double,
        activePreset: PipelinePreset
    ) {
        if self.hasSelectedJob != hasSelectedJob { self.hasSelectedJob = hasSelectedJob }
        if self.hasSelectedCue != hasSelectedCue { self.hasSelectedCue = hasSelectedCue }
        if self.hasAnyCues != hasAnyCues { self.hasAnyCues = hasAnyCues }
        if self.hasSubCompareRows != hasSubCompareRows { self.hasSubCompareRows = hasSubCompareRows }
        if self.isSubCompareActive != isSubCompareActive { self.isSubCompareActive = isSubCompareActive }
        if self.isSTTCompareActive != isSTTCompareActive { self.isSTTCompareActive = isSTTCompareActive }
        if self.isPresetsActive != isPresetsActive { self.isPresetsActive = isPresetsActive }
        if self.canPolishLine != canPolishLine { self.canPolishLine = canPolishLine }
        if self.selectedLineCount != selectedLineCount { self.selectedLineCount = selectedLineCount }
        if self.isExtracting != isExtracting { self.isExtracting = isExtracting }
        if self.textScale != textScale { self.textScale = textScale }
        if self.activePreset != activePreset { self.activePreset = activePreset }
    }
}
