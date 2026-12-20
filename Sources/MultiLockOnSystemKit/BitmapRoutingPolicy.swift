import Foundation

/// Pure routing policy governing how burned-in video vs. standalone/paired DVD bitmap subtitle jobs
/// flow through Stages 1, 1.5, 2, 2.5, and 3.5 cleanly without false warnings or unnecessary video scanning.
public struct BitmapPipelinePlan: Equatable, Sendable {
    public var skipsVideoFrameScan: Bool
    public var runsStage2VLM: Bool
    public var runsAudioSTT: Bool
    public var runsStage25Enrichment: Bool
    public var runsStage35QA: Bool
    public var isStandaloneBitmapMode: Bool

    public init(
        skipsVideoFrameScan: Bool,
        runsStage2VLM: Bool,
        runsAudioSTT: Bool,
        runsStage25Enrichment: Bool,
        runsStage35QA: Bool,
        isStandaloneBitmapMode: Bool
    ) {
        self.skipsVideoFrameScan = skipsVideoFrameScan
        self.runsStage2VLM = runsStage2VLM
        self.runsAudioSTT = runsAudioSTT
        self.runsStage25Enrichment = runsStage25Enrichment
        self.runsStage35QA = runsStage35QA
        self.isStandaloneBitmapMode = isStandaloneBitmapMode
    }
}

public enum BitmapRoutingPolicy: Sendable {
    /// Evaluates exact pipeline stages to execute for a job given its input kind, companion media, and per-job toggles.
    public static func plan(
        sourceKind: InputSourceKind,
        hasCompanionAudioMedia: Bool,
        enableStage2VLM: Bool,
        enableAudioCrossCheck: Bool,
        enableTranslationQA: Bool,
        engines: EngineConfiguration
    ) -> BitmapPipelinePlan {
        let isBitmap = sourceKind.isBitmapSubtitle
        let audioAvailable: Bool = switch sourceKind {
        case .burnedInVideo, .mkvEmbeddedBitmap, .vobIfoSingle, .dvdVideoTS, .bdmvDisc:
            true
        case .pgsSup, .vobSubPair:
            hasCompanionAudioMedia
        }

        let standalone = isBitmap && !audioAvailable
        let runsAudio = audioAvailable
            && enableAudioCrossCheck
            && engines.stage15Engine != .disabled
        let runsEnrich = runsAudio
            && (engines.romanizerEngine != .disabled || engines.translatorEngine != .disabled)
        let runsQA = runsAudio
            && enableTranslationQA
            && engines.stage35Engine != .disabled

        return BitmapPipelinePlan(
            skipsVideoFrameScan: isBitmap,
            runsStage2VLM: enableStage2VLM,
            runsAudioSTT: runsAudio,
            runsStage25Enrichment: runsEnrich,
            runsStage35QA: runsQA,
            isStandaloneBitmapMode: standalone
        )
    }

    /// Auto-selects the preferred target subtitle stream (default English `"eng"`) from DVD/VobSub streams.
    public static func recommendedSubtitleStream(
        in streams: [WorkerDVDSubtitleStream],
        preferredLanguage: String = "eng"
    ) -> WorkerDVDSubtitleStream? {
        guard !streams.isEmpty else { return nil }
        let target = ISO639Language.canonical(preferredLanguage) ?? preferredLanguage.lowercased()
        if let match = streams.first(where: {
            (ISO639Language.canonical($0.language) ?? $0.language.lowercased()) == target
        }) {
            return match
        }
        return streams.first
    }

    /// Auto-selects the DVD audio stream matching the Show Preset's `sourceLanguage` (e.g., `"jpn"`).
    public static func recommendedAudioTrackIndex(
        in streams: [WorkerDVDAudioStream],
        preferredSourceLanguage: String
    ) -> Int {
        guard !streams.isEmpty else { return 0 }
        let target = ISO639Language.canonical(preferredSourceLanguage) ?? preferredSourceLanguage.lowercased()
        if let match = streams.first(where: {
            (ISO639Language.canonical($0.language) ?? $0.language.lowercased()) == target
        }) {
            return match.audioIndex
        }
        return streams.first?.audioIndex ?? 0
    }
}
