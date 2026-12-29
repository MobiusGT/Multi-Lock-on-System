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
    /// Whether the Python worker can run it. SubRoformer runs in the app, with Core ML.
    public var runsInWorker: Bool { self != .rawMix && self != .fourStems }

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
        case .rawMix: "The aligner hears the whole song. MMS 300M Karaoke was most accurate this way in our tests, so start with this one."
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

/// The app sends the same pin to the downloader and to the offline worker.
public enum KaraokeRefinerModel: String, Sendable {
    case kugiri = "boonyakorn-tan/kugiri"

    public var pinnedRevision: String { "4727708732f99dbd4d262c29fe2585ddbf945bba" }
    public var checkpointFilename: String { "refiner-2.safetensors" }
    public var checkpointSHA256: String { "da72eb3f386fc4002f457e16987a7ce4eac491d362b2bda1ed563a16a7566bb4" }
    public var checkpointByteSize: Int64 { 19_921_300 }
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
    /// Follows the sound of the last note of a line until it ends.
    public var detectHeldNotes = false
    public var refineWithKugiri = false
    public var usesKugiri: Bool { refineWithKugiri && aligner == .mmsKaraokeJapanese }
    /// Aligns only the weak lines again, on their voice alone.
    public var retryWeakLinesOnVocals = false
    /// What takes the voice out for that. It depends on the models on this Mac, so it is looked up for each run and never stored.
    public var retrySeparator: KaraokeVocalIsolationModel?
    /// The waveform and the spectrogram show the voice alone, once there is a file of it.
    public var showsDryStem = false
    public var defaultEffect = KaraokeDefaultEffect.none
    /// The name of the combination that newly timed lines get.
    public var animationName = "Classic Sweep"
    public var template = KaraokeTemplatePreset.sparkleTrail

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case vocalIsolation, dereverb, splitsMorae, aligner, comparesRawAndDry, detectHeldNotes, refineWithKugiri, retryWeakLinesOnVocals
        case showsDryStem, defaultEffect, animationName, template
    }

    /// A value of a newer version falls back to its default, so the other settings still load.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), new = Self()
        func value<Value: Decodable>(_ key: CodingKeys, _ fallback: Value) -> Value { (try? c.decodeIfPresent(Value.self, forKey: key)) ?? fallback }
        vocalIsolation = value(.vocalIsolation, new.vocalIsolation)
        dereverb = try? c.decodeIfPresent(KaraokeDereverbModel.self, forKey: .dereverb)
        splitsMorae = value(.splitsMorae, new.splitsMorae)
        aligner = value(.aligner, new.aligner)
        comparesRawAndDry = value(.comparesRawAndDry, new.comparesRawAndDry)
        refineWithKugiri = value(.refineWithKugiri, new.refineWithKugiri)
        detectHeldNotes = value(.detectHeldNotes, new.detectHeldNotes)
        retryWeakLinesOnVocals = value(.retryWeakLinesOnVocals, new.retryWeakLinesOnVocals)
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
    /// With Vocal Isolation, every line has the voice alone already.
    public var activelyRetriesWeakLines: Bool { !isolatesVocals && retryWeakLinesOnVocals }

    /// The separator for weak lines: the first one on this Mac that the worker can run. Never SubRoformer.
    public static func installedRetrySeparator(
        in statuses: [LocalModelStatus], downloadingModelID: String? = nil
    ) -> KaraokeVocalIsolationModel? {
        installedVocalSeparators(in: statuses, downloadingModelID: downloadingModelID).first(where: \.runsInWorker)
    }

    /// Why weak lines stay on the raw mix although they should be tried again. Nil when nothing is missing.
    public var weakLineRetryWarning: String? {
        guard activelyRetriesWeakLines, retrySeparator?.runsInWorker != true else { return nil }
        return "Retry Weak Lines on Isolated Vocals needs a vocal separator other than SubRoformer. Download one in Settings → Dependencies → Karaoke Models. Until then, syllables were aligned on the raw mix instead."
    }

    /// MMS 300M Karaoke only knows Japanese, so a song in another language always goes to Qwen3.
    public func aligner(for text: String, language: String?) -> KaraokeAlignerModel {
        aligner == .qwen3 ? .qwen3 : .recommended(for: text, language: language)
    }

    /// An explicit language can rule Japanese out. Japanese still needs evidence in the lyrics.
    public func aligner(forSong lines: [String], language: String?) -> KaraokeAlignerModel {
        guard aligner != .qwen3, KaraokeAlignerModel.permitsJapanese(language) else {
            return .qwen3
        }
        return lines.contains { KaraokeAlignerModel.recommended(for: $0) == .mmsKaraokeJapanese } ? .mmsKaraokeJapanese : .qwen3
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
        let refiner: KaraokeRefinerModel? = usesKugiri && payload.model == KaraokeAlignerModel.mmsKaraokeJapanese.rawValue ? .kugiri : nil
        payload.kugiriRefinerModel = refiner?.rawValue
        payload.detectHeldNotes = detectHeldNotes ? true : nil
        let separator = activelyRetriesWeakLines && retrySeparator?.runsInWorker == true ? retrySeparator : nil
        payload.retryWeakLinesOnVocals = separator == nil ? nil : true
        payload.retryVocalIsolationModel = separator?.repository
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
            impact: String,
            isBlocking: Bool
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
                scrollTarget: spec?.id ?? step.sectionID,
                isBlocking: isBlocking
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
                impact: "Vocal Isolation cannot run without \(vocalIsolation.title); alignment falls back to the raw mix until you download it.",
                isBlocking: false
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
                impact: "Vocal De-Reverb cannot run without \(dereverb.title); alignment falls back to the raw mix until you download it.",
                isBlocking: false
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
            impact: "Syllable forced alignment cannot run without \(alignerName); Auto-Time Syllables cannot time lyrics.",
            isBlocking: true
        )
        if let alignerItem { missing.append(alignerItem) }

        var refinerStatus = KaraokePipelineStepStatus.notUsed
        if usesKugiri {
            let (status, item) = checkModel(
                repoID: KaraokeRefinerModel.kugiri.rawValue, fallbackName: "Kugiri", step: .timingRefinement,
                impact: "Kugiri is unavailable. Syllables keep their MMS-300M timings.", isBlocking: false
            )
            refinerStatus = status
            if let item { missing.append(item) }
        }

        // 20n-QA5 (S-161): If the chosen aligner is missing, check whether another aligner is already verified
        // on disk so the UI can offer it explicitly without ever switching silently.
        let alternativeAligners: [KaraokeAlignerModel]
        if alignerStatus.isReady {
            alternativeAligners = []
        } else {
            alternativeAligners = KaraokeAlignerModel.allCases.filter { candidate in
                guard candidate != aligner else { return false }
                let (spec, status) = lookup(candidate.rawValue)
                let isDownloading = spec != nil && spec?.id == downloadingModelID
                return status?.presence == .verified && !isDownloading
            }
        }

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
                    scrollTarget: LocalModelRole.karaokeAndVocalAudio.sectionID,
                    isBlocking: true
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
                    scrollTarget: LocalModelRole.karaokeAndVocalAudio.sectionID,
                    isBlocking: true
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
            timingRefiner: refinerStatus,
            runtime: runtimeStatus,
            missingItems: missing,
            availableAlternativeAligners: alternativeAligners,
            retrySeparator: Self.installedRetrySeparator(in: statuses, downloadingModelID: downloadingModelID)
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
    /// True for aligner, Python worker runtime, or FFmpeg (blocks alignment); false for optional vocal
    /// separation / de-reverb models (alignment falls back to raw mix with a warning).
    public var isBlocking: Bool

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
        scrollTarget: String,
        isBlocking: Bool = true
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
        self.isBlocking = isBlocking
    }
}

/// Aggregated readiness snapshot across all selected Karaoke Pipeline steps.
public struct KaraokePipelineReadiness: Equatable, Sendable {
    public var vocalIsolation: KaraokePipelineStepStatus
    public var dereverb: KaraokePipelineStepStatus
    public var aligner: KaraokePipelineStepStatus
    public var timingRefiner: KaraokePipelineStepStatus = .notUsed
    public var runtime: KaraokePipelineStepStatus
    public var missingItems: [KaraokePipelineMissingItem]
    /// Other aligners that are already downloaded and verified on disk when the chosen aligner is missing.
    public var availableAlternativeAligners: [KaraokeAlignerModel]
    /// 22d (S-196): What **Retry Weak Lines on Isolated Vocals** can use on this Mac.
    public var retrySeparator: KaraokeVocalIsolationModel?

    public init(
        vocalIsolation: KaraokePipelineStepStatus,
        dereverb: KaraokePipelineStepStatus,
        aligner: KaraokePipelineStepStatus,
        timingRefiner: KaraokePipelineStepStatus = .notUsed,
        runtime: KaraokePipelineStepStatus,
        missingItems: [KaraokePipelineMissingItem],
        availableAlternativeAligners: [KaraokeAlignerModel] = [],
        retrySeparator: KaraokeVocalIsolationModel? = nil
    ) {
        self.vocalIsolation = vocalIsolation
        self.dereverb = dereverb
        self.aligner = aligner
        self.timingRefiner = timingRefiner
        self.runtime = runtime
        self.missingItems = missingItems
        self.availableAlternativeAligners = availableAlternativeAligners
        self.retrySeparator = retrySeparator
    }

    public var isReady: Bool { missingItems.isEmpty }
    public var missingModels: [KaraokePipelineMissingItem] { missingItems.filter { $0.repoID != nil } }
    /// Missing requirements that truly prevent forced alignment (aligner, worker runtime, required FFmpeg).
    public var blockingItems: [KaraokePipelineMissingItem] { missingItems.filter(\.isBlocking) }
    /// Missing optional preprocessing models (vocal separator or de-reverb) that downgrade cleanly to raw mix.
    public var fallbackItems: [KaraokePipelineMissingItem] {
        missingItems.filter { !$0.isBlocking && $0.repoID != KaraokeRefinerModel.kugiri.rawValue }
    }

    public var refinerFallbackWarning: String? {
        missingItems.first { $0.repoID == KaraokeRefinerModel.kugiri.rawValue }?.impact
    }
    /// True whenever the aligner and runtime can run, even if vocal separation or de-reverb falls back to raw mix.
    public var canAlign: Bool { blockingItems.isEmpty }
    public var fallsBackToRawMix: Bool { canAlign && !fallbackItems.isEmpty }

    public var summaryHeadline: String {
        let count = missingItems.count
        if count == 0 { return "All Karaoke Pipeline components are ready" }
        return count == 1
            ? "1 Karaoke Pipeline component is missing"
            : "\(count) Karaoke Pipeline components are missing"
    }

    /// Warning naming the missing separator / de-reverb model(s) when alignment runs on the raw mix instead.
    public var rawMixFallbackWarning: String? {
        guard !fallbackItems.isEmpty else { return nil }
        let names = fallbackItems.map { item -> String in
            if let repo = item.repoID, !repo.isEmpty {
                return "\(item.name) (\(repo))"
            }
            return item.name
        }.joined(separator: ", ")
        let verb = fallbackItems.count == 1 ? "is" : "are"
        return "\(names) \(verb) not installed on this Mac; syllables were aligned on the raw mix instead."
    }

    /// Returns a pipeline downgraded to raw mix when a chosen separator or de-reverb model is missing, with the separator for
    /// weak lines that is on this Mac.
    public func effectivePipeline(from pipeline: KaraokePipelineConfiguration) -> KaraokePipelineConfiguration {
        var effective = pipeline
        effective.retrySeparator = retrySeparator
        if !timingRefiner.isReady { effective.refineWithKugiri = false }
        guard !fallbackItems.isEmpty else { return effective }
        // The switch is off in Settings while Vocal Isolation is chosen, so a missing model must not turn it on.
        effective.retryWeakLinesOnVocals = false
        effective.vocalIsolation = .rawMix
        effective.dereverb = nil
        effective.comparesRawAndDry = false
        return effective
    }

    /// Plain-text error explanation when Auto-Time Syllables is blocked by a missing aligner, worker runtime, or FFmpeg.
    /// Returns `nil` when only an optional vocal separator or de-reverb model is missing (which falls back to raw mix).
    public var blockingErrorDescription: String? {
        guard !blockingItems.isEmpty else { return nil }
        let names = blockingItems.map(\.name).joined(separator: ", ")
        let firstImpact = blockingItems[0].impact
        if !aligner.isReady, let alt = availableAlternativeAligners.first {
            return "Missing Karaoke Pipeline requirement(s): \(names). \(alt.title) is installed on this Mac — switch to it or download the missing aligner in Settings → Dependencies → Karaoke Models."
        }
        return "Missing Karaoke Pipeline requirement(s): \(names). \(firstImpact) Download or install them in Settings → Dependencies → Karaoke Models."
    }
}

/// Post-processing for accepted alignments only. Quality checks always see the original spans.
public enum KaraokeSyllableTiming {
    public static let maximumHoldGapMs = 400

    public static func holdingLastNote(
        _ durations: [Int], leadCs: Int, lastEndSeconds: Double, startMs: Int, endMs: Int, hasCue: Bool
    ) -> [Int] {
        let gap = Double(endMs) - (lastEndSeconds * 1_000).rounded()
        guard hasCue, gap > 0, gap <= Double(maximumHoldGapMs), let last = durations.indices.last,
              durations[last] > 0 else { return durations }
        let room = KaraokeEngine.centiseconds(endMs) - KaraokeEngine.centiseconds(startMs)
        let extra = room - leadCs - durations.reduce(0, +)
        guard extra > 0 else { return durations }
        var held = durations
        held[last] += extra
        return held
    }

    /// Merge overlapping lines and short gaps before adding the sound margin to each cut.
    public static func cuts(for lines: [ClosedRange<Int>]) -> [ClosedRange<Int>] {
        var cuts: [ClosedRange<Int>] = []
        for line in lines.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = cuts.last, line.lowerBound - last.upperBound <= 10_000 {
                cuts[cuts.count - 1] = last.lowerBound...max(last.upperBound, line.upperBound)
            } else {
                cuts.append(line)
            }
        }
        return cuts
    }
}
