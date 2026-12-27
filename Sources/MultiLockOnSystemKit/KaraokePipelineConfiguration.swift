import Foundation

// MARK: - 19d-3b The Karaoke Pipeline

/// A model that takes the voice out of a song. All of them run on this Mac.
public enum KaraokeVocalIsolationModel: String, CaseIterable, Codable, Identifiable, Sendable {
    /// The sound as it is.
    case rawMix = "off"
    case kimVocal2 = "mlx-community/mel-roformer-kim-vocal-2-mlx"
    case leadAndBacking = "mobiusNT/karaoke-bs-roformer-mlx"
    case leadAndBackingBecruily = "mobiusNT/bs-roformer-karaoke-mlx"
    case idolAndDuet = "mobiusNT/bs-roformer-viperx-ep317-mlx-fp32"
    case fourStems = "archimickey/SubRoformer"

    public var id: String { rawValue }
    /// Nil for the raw mix.
    public var repository: String? { self == .rawMix ? nil : rawValue }

    public var title: String {
        switch self {
        case .rawMix: "Off / Raw Mix"
        case .kimVocal2: "Mel-RoFormer Kim Vocal 2"
        case .leadAndBacking: "BS-RoFormer Karaoke (anvuew)"
        case .leadAndBackingBecruily: "BS-RoFormer Karaoke (becruily)"
        case .idolAndDuet: "BS-RoFormer ViperX ep317"
        case .fourStems: "SubRoformer"
        }
    }

    /// What it is good for.
    public var detail: String {
        switch self {
        case .rawMix: "The aligner hears the whole song. MMS 300M Karaoke was trained on raw mixes, so start with this one."
        case .kimVocal2: "All voices together, without the instruments. MIT license."
        case .leadAndBacking: "The lead voice apart from the backing vocals."
        case .leadAndBackingBecruily: "The lead voice apart from the backing vocals, with another training set."
        case .idolAndDuet: "For idol groups and duets, where several people sing the lead."
        case .fourStems: "Splits a 48 kHz mix into 4 stems and keeps the voice."
        }
    }
}

/// Takes the echo off an isolated voice.
public enum KaraokeDereverbModel: String, CaseIterable, Codable, Identifiable, Sendable {
    case bsRoformer = "mobiusNT/dereverb-bs-roformer-mlx"

    public var id: String { rawValue }
    public var title: String { "BS-RoFormer De-Reverb" }
}

/// How a line looks once its syllables are timed.
public enum KaraokeDefaultEffect: String, CaseIterable, Codable, Identifiable, Sendable {
    case none, animation, template

    public var id: String { rawValue }
}

/// The steps between the sound of a song and timed syllables. Every one of them can be left out. A new install works as before there
/// was a pipeline: the raw mix goes to the aligner that fits the language.
public struct KaraokePipelineConfiguration: Codable, Equatable, Sendable {
    public var vocalIsolation = KaraokeVocalIsolationModel.rawMix
    /// Nil leaves the echo in.
    public var dereverb: KaraokeDereverbModel?
    /// Off keeps each word of Romaji in one piece.
    public var splitsMorae = true
    public var aligner = KaraokeAlignerModel.mmsKaraokeJapanese
    /// Aligns both sounds and keeps the better one for each line.
    public var comparesRawAndDry = false
    /// The waveform and the spectrogram show the voice alone, once there is a file of it.
    public var showsDryStem = false
    public var defaultEffect = KaraokeDefaultEffect.none
    /// The name of the combination that newly timed lines get.
    public var animationName = "Classic Sweep"
    public var template = KaraokeTemplatePreset.sparkleTrail

    public init() {}

    /// A value of a newer version falls back to its default, so the other settings still load.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), new = Self()
        func value<Value: Decodable>(_ key: CodingKeys, _ fallback: Value) -> Value { (try? c.decodeIfPresent(Value.self, forKey: key)) ?? fallback }
        vocalIsolation = value(.vocalIsolation, new.vocalIsolation)
        dereverb = try? c.decodeIfPresent(KaraokeDereverbModel.self, forKey: .dereverb)
        splitsMorae = value(.splitsMorae, new.splitsMorae)
        aligner = value(.aligner, new.aligner)
        comparesRawAndDry = value(.comparesRawAndDry, new.comparesRawAndDry)
        showsDryStem = value(.showsDryStem, new.showsDryStem)
        defaultEffect = value(.defaultEffect, new.defaultEffect)
        animationName = value(.animationName, new.animationName)
        template = value(.template, new.template)
    }

    // MARK: What runs

    public var isolatesVocals: Bool { vocalIsolation != .rawMix }
    /// Only a voice without instruments can lose its echo. The choice stays for the next time that isolation is on.
    public var activeDereverb: KaraokeDereverbModel? { isolatesVocals ? dereverb : nil }
    public var activelyComparesRawAndDry: Bool { isolatesVocals && comparesRawAndDry }

    /// MMS 300M Karaoke only knows Japanese, so a song in another language always goes to Qwen3.
    public func aligner(for text: String, language: String?) -> KaraokeAlignerModel {
        aligner == .qwen3 ? .qwen3 : .recommended(for: text, language: language)
    }

    /// The file of a finished voice in the `vocal_isolated` folder of an episode. Each combination of models has its own, so another
    /// choice never shows the sound of an old one. Nil for the raw mix.
    public var dryStemFileName: String? {
        guard let repository = vocalIsolation.repository else { return nil }
        return ([repository] + (activeDereverb.map { [$0.rawValue] } ?? [])).map { $0.split(separator: "/").last.map(String.init) ?? $0 }
            .joined(separator: "+") + ".wav"
    }

    /// Tells the worker about the steps that are on. The raw mix without any of them stays the request of 19d with its mora setting.
    public func apply(to payload: inout WorkerAlignKaraokeSyllablesPayload, vocalCacheDirectory: URL?) {
        payload.vocalIsolationModel = vocalIsolation.repository
        payload.dereverbModel = activeDereverb?.rawValue
        payload.splitMorae = splitsMorae
        payload.compareRawAndDry = activelyComparesRawAndDry ? true : nil
        payload.vocalCacheDir = isolatesVocals ? vocalCacheDirectory?.path : nil
    }

    /// Evaluates every active step in this Karaoke Pipeline against downloaded local models and tools
    /// so Settings → Karaoke Pipeline and Auto-Time Syllables can surface exact missing-item warnings.
    public func readiness(
        statuses: [LocalModelStatus],
        downloadingModelID: String? = nil,
        hasWorkerVenv: Bool = true,
        installedExtras: Set<WorkerExtra> = [.audio],
        hasFFmpeg: Bool = true
    ) -> KaraokePipelineReadiness {
        func lookup(_ repoID: String) -> (spec: LocalModelSpec?, status: LocalModelStatus?) {
            let status = statuses.first { $0.spec.repoID.caseInsensitiveCompare(repoID) == .orderedSame }
            let spec = status?.spec ?? LocalModelSpec.catalog.first { $0.repoID.caseInsensitiveCompare(repoID) == .orderedSame }
            return (spec, status)
        }

        func checkModel(
            repoID: String,
            fallbackName: String,
            step: KaraokeModelStep,
            impact: String
        ) -> (KaraokePipelineStepStatus, KaraokePipelineMissingItem?) {
            let (spec, status) = lookup(repoID)
            let name = spec?.displayName ?? fallbackName
            let isDownloading = spec != nil && spec?.id == downloadingModelID
            if let status, status.presence == .verified, !isDownloading {
                return (.ready("Downloaded"), nil)
            }
            let isIncomplete = isDownloading || status?.presence == .incomplete
            let badgeText = isDownloading ? "Downloading…" : (isIncomplete ? "Incomplete" : "Not Downloaded")
            let item = KaraokePipelineMissingItem(
                id: "model-\(spec?.id ?? repoID)",
                stepTitle: step.title,
                name: name,
                repoID: repoID,
                specID: spec?.id,
                isIncomplete: isIncomplete,
                impact: impact,
                requiresWorkerExtra: nil,
                requiresFFmpeg: false,
                scrollTarget: spec?.id ?? step.sectionID
            )
            return (isIncomplete ? .incomplete(badgeText) : .missing(badgeText), item)
        }

        var missing: [KaraokePipelineMissingItem] = []

        let vocalStatus: KaraokePipelineStepStatus
        if let repo = vocalIsolation.repository {
            let (status, item) = checkModel(
                repoID: repo,
                fallbackName: vocalIsolation.title,
                step: .vocalSeparation,
                impact: "Vocal Isolation cannot run without \(vocalIsolation.title); switch to Off / Raw Mix or download it first."
            )
            vocalStatus = status
            if let item { missing.append(item) }
        } else {
            vocalStatus = .notUsed
        }

        let dereverbStatus: KaraokePipelineStepStatus
        if let dereverb = activeDereverb {
            let (status, item) = checkModel(
                repoID: dereverb.rawValue,
                fallbackName: dereverb.title,
                step: .dereverb,
                impact: "Vocal De-Reverb cannot run without \(dereverb.title); turn off De-Reverb or download it first."
            )
            dereverbStatus = status
            if let item { missing.append(item) }
        } else {
            dereverbStatus = .notUsed
        }

        let alignerName = LocalModelSpec.catalog.first { $0.repoID == aligner.rawValue }?.displayName ?? aligner.title
        let (alignerStatus, alignerItem) = checkModel(
            repoID: aligner.rawValue,
            fallbackName: alignerName,
            step: .forcedAlignment,
            impact: "Syllable forced alignment cannot run without \(alignerName); Auto-Time Syllables cannot time lyrics."
        )
        if let alignerItem { missing.append(alignerItem) }

        var runtimeMissing: [KaraokePipelineMissingItem] = []
        if !hasWorkerVenv || !installedExtras.contains(.audio) {
            runtimeMissing.append(
                KaraokePipelineMissingItem(
                    id: "runtime-audio-extra",
                    stepTitle: "Python Worker Runtime",
                    name: "Python Worker + Audio STT extra (mlx-audio)",
                    repoID: nil,
                    specID: nil,
                    isIncomplete: false,
                    impact: "Forced alignment and MLX vocal separation require the Python worker with the Audio extra installed.",
                    requiresWorkerExtra: .audio,
                    requiresFFmpeg: false,
                    scrollTarget: LocalModelRole.karaokeAndVocalAudio.sectionID
                )
            )
        }
        if !hasFFmpeg {
            runtimeMissing.append(
                KaraokePipelineMissingItem(
                    id: "runtime-ffmpeg",
                    stepTitle: "External Tool",
                    name: "FFmpeg",
                    repoID: nil,
                    specID: nil,
                    isIncomplete: false,
                    impact: "FFmpeg is required to extract audio clips from video files when no cached WAV exists.",
                    requiresWorkerExtra: nil,
                    requiresFFmpeg: true,
                    scrollTarget: LocalModelRole.karaokeAndVocalAudio.sectionID
                )
            )
        }
        missing.append(contentsOf: runtimeMissing)

        let runtimeStatus: KaraokePipelineStepStatus = runtimeMissing.isEmpty
            ? .ready("Ready")
            : .missing(runtimeMissing.map(\.name).joined(separator: ", "))

        return KaraokePipelineReadiness(
            vocalIsolation: vocalStatus,
            dereverb: dereverbStatus,
            aligner: alignerStatus,
            runtime: runtimeStatus,
            missingItems: missing
        )
    }
}

/// Availability status for one Karaoke Pipeline step.
public enum KaraokePipelineStepStatus: Equatable, Sendable {
    case notUsed
    case ready(String)
    case incomplete(String)
    case missing(String)

    public var isReady: Bool {
        switch self {
        case .notUsed, .ready: true
        case .incomplete, .missing: false
        }
    }

    public var badgeTitle: String? {
        switch self {
        case .notUsed: nil
        case .ready(let title), .incomplete(let title), .missing(let title): title
        }
    }
}

/// One missing or incomplete model, worker extra, or tool required by the active Karaoke Pipeline.
public struct KaraokePipelineMissingItem: Equatable, Identifiable, Sendable {
    public var id: String
    public var stepTitle: String
    public var name: String
    public var repoID: String?
    public var specID: String?
    public var isIncomplete: Bool
    public var impact: String
    public var requiresWorkerExtra: WorkerExtra?
    public var requiresFFmpeg: Bool
    public var scrollTarget: String

    public init(
        id: String,
        stepTitle: String,
        name: String,
        repoID: String? = nil,
        specID: String? = nil,
        isIncomplete: Bool = false,
        impact: String,
        requiresWorkerExtra: WorkerExtra? = nil,
        requiresFFmpeg: Bool = false,
        scrollTarget: String
    ) {
        self.id = id
        self.stepTitle = stepTitle
        self.name = name
        self.repoID = repoID
        self.specID = specID
        self.isIncomplete = isIncomplete
        self.impact = impact
        self.requiresWorkerExtra = requiresWorkerExtra
        self.requiresFFmpeg = requiresFFmpeg
        self.scrollTarget = scrollTarget
    }
}

/// Aggregated readiness snapshot across all selected Karaoke Pipeline steps.
public struct KaraokePipelineReadiness: Equatable, Sendable {
    public var vocalIsolation: KaraokePipelineStepStatus
    public var dereverb: KaraokePipelineStepStatus
    public var aligner: KaraokePipelineStepStatus
    public var runtime: KaraokePipelineStepStatus
    public var missingItems: [KaraokePipelineMissingItem]

    public var isReady: Bool { missingItems.isEmpty }
    public var missingModels: [KaraokePipelineMissingItem] { missingItems.filter { $0.repoID != nil } }

    public var summaryHeadline: String {
        let count = missingItems.count
        if count == 0 { return "All Karaoke Pipeline components are ready" }
        return count == 1
            ? "1 Karaoke Pipeline component is missing"
            : "\(count) Karaoke Pipeline components are missing"
    }

    /// Plain-text error explanation when Auto-Time Syllables cannot run due to missing models or tools.
    public var blockingErrorDescription: String? {
        guard !missingItems.isEmpty else { return nil }
        let names = missingItems.map(\.name).joined(separator: ", ")
        let firstImpact = missingItems[0].impact
        return "Missing Karaoke Pipeline requirement(s): \(names). \(firstImpact) Download or install them in Settings → Dependencies → Karaoke Models."
    }
}
