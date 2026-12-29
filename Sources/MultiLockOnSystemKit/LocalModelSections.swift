import Foundation

/// What a local model is for, as Settings → Dependencies lists it.
public enum LocalModelRole: String, CaseIterable, Identifiable, Sendable {
    case speechToText = "Speech-to-Text (STT)"
    case karaokeAndVocalAudio = "Karaoke Models"
    case visionOCR = "Vision OCR"
    case textAndTranslation = "Local Text & Translation LLMs"

    public var id: String { rawValue }

    /// Where Settings scrolls to for this list.
    public var sectionID: String { "models-\(self)" }

    /// The one list that shows the model. Speaker matching belongs to speech. A model that reads images and also writes
    /// text is listed once, a translator under text and any other under Vision OCR. `capabilities` has both roles.
    public init(_ spec: LocalModelSpec) {
        self = switch spec.kind {
        case .audioSTT, .speakerStitching: .speechToText
        case .vocalSeparation, .forcedAlignment: .karaokeAndVocalAudio
        case .visionLLM: spec.isJapaneseTranslator ? .textAndTranslation : .visionOCR
        }
    }
}

extension LocalModelSpec {
    /// 18g: every stage that the model can run. Vision models run on `mlx-vlm`, and also as a text model where `mlx-lm`
    /// can load them.
    public var capabilities: Set<LocalModelRole> {
        switch kind {
        case .audioSTT, .speakerStitching: [.speechToText]
        case .vocalSeparation, .forcedAlignment: [.karaokeAndVocalAudio]
        case .visionLLM: LocalLLMSupport.supports(repoID) ? [.visionOCR, .textAndTranslation] : [.visionOCR]
        }
    }

    /// The badge of Dependencies. The type of a model that the user added is not known.
    public var isVisionAndText: Bool { !isCustom && capabilities.isSuperset(of: [.visionOCR, .textAndTranslation]) }

    /// Bits per weight as the name states them: `4bit`, `(6-bit)` or `oQ3e`. Nil for a name without them.
    public var quantizationBits: Int? {
        for name in [repoID, displayName] {
            if let match = name.firstMatch(of: /(?i)(?:^|[^0-9a-z])(\d{1,2})[-_ ]?bit(?![a-z])/) { return Int(match.1) }
            if let match = name.firstMatch(of: /(?:^|[^0-9A-Za-z])oQ(\d)/) { return Int(match.1) }
        }
        return nil
    }

    /// 18g: the order of every model list: least RAM first, then fewer bits, then the name. A model whose RAM nobody
    /// stated comes last.
    public static func precedes(_ first: LocalModelSpec, _ second: LocalModelSpec) -> Bool {
        func key(_ spec: LocalModelSpec) -> (Double, Int) {
            (spec.peakRAMGB > 0 ? spec.peakRAMGB : .infinity, spec.quantizationBits ?? .max)
        }
        let (left, right) = (key(first), key(second))
        if left != right { return left < right }
        let names = first.displayName.compare(second.displayName, options: [.caseInsensitive, .numeric])
        return names == .orderedSame ? first.id < second.id : names == .orderedAscending
    }
}

/// Ordered pipeline-step subcategories inside Settings → Dependencies → Karaoke Models,
/// matching the exact stages configured in Settings → Engines & Pipeline → Karaoke Pipeline.
public enum KaraokeModelStep: String, CaseIterable, Identifiable, Sendable {
    case vocalSeparation = "step1-vocal-separation"
    case dereverb = "step2-dereverb"
    case forcedAlignment = "step3-forced-alignment"
    case timingRefinement = "step4-timing-refinement"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .vocalSeparation: "Step 1 — Vocal Separation"
        case .dereverb: "Step 2 — De-Reverb / Stem Cleanup"
        case .timingRefinement: "Step 4 — Fine-Timing Refinement"
        case .forcedAlignment: "Step 3 — Forced Alignment & Syllable Timing"
        }
    }

    public var subtitle: String {
        switch self {
        case .vocalSeparation: "Separates vocals from backing instruments (optional; start with Raw Mix first)."
        case .dereverb: "Removes hall echo and reverb tails from an isolated vocal stem."
        case .timingRefinement: "Refines MMS-300M syllable starts and held note endings."
        case .forcedAlignment: "Aligns lyrics to sung audio for true per-syllable timings."
        }
    }

    /// Scroll anchor inside Settings → Dependencies → Karaoke Models.
    public var sectionID: String { "models-karaoke-\(rawValue)" }

    /// Classifies a Karaoke model spec into its exact pipeline step, or `nil` for non-Karaoke models.
    public static func classify(_ spec: LocalModelSpec) -> KaraokeModelStep? {
        switch spec.kind {
        case .forcedAlignment:
            return spec.repoID == KaraokeRefinerModel.kugiri.rawValue ? .timingRefinement : .forcedAlignment
        case .vocalSeparation:
            let lowerRepo = spec.repoID.lowercased()
            let lowerID = spec.id.lowercased()
            if KaraokeDereverbModel.allCases.contains(where: { $0.rawValue.caseInsensitiveCompare(spec.repoID) == .orderedSame })
                || lowerRepo.contains("dereverb")
                || lowerID.contains("dereverb")
            {
                return .dereverb
            }
            return .vocalSeparation
        case .audioSTT, .speakerStitching, .visionLLM:
            return nil
        }
    }
}

/// 18c: the models that this Mac's memory budget allows, by role, and apart from them the ones that need more.
/// Every model is in exactly one place, in the order of `LocalModelSpec.precedes`.
public struct LocalModelSections: Equatable, Sendable {
    public struct KaraokeSubgroup: Equatable, Identifiable, Sendable {
        public let step: KaraokeModelStep
        public let models: [LocalModelStatus]
        public var id: KaraokeModelStep { step }
        public var downloadedCount: Int { models.count { $0.presence == .verified } }
    }

    public struct Group: Equatable, Identifiable, Sendable {
        public let role: LocalModelRole
        public let models: [LocalModelStatus]
        public var id: LocalModelRole { role }
        public var downloadedCount: Int { models.count { $0.presence == .verified } }

        /// Ordered pipeline-step subcategories when `role == .karaokeAndVocalAudio`; empty for other roles.
        public var karaokeSubgroups: [KaraokeSubgroup] {
            guard role == .karaokeAndVocalAudio else { return [] }
            return KaraokeModelStep.allCases.compactMap { step in
                let stepModels = models.filter { KaraokeModelStep.classify($0.spec) == step }
                return stepModels.isEmpty ? nil : KaraokeSubgroup(step: step, models: stepModels)
            }
        }
    }

    /// Roles without a model are left out.
    public let groups: [Group]
    public let overBudget: [LocalModelStatus]

    public init(_ models: [LocalModelStatus], budgetGB: Double) {
        let models = models.sorted { LocalModelSpec.precedes($0.spec, $1.spec) }
        let isOver = models.map { MemoryBudgetPolicy.fitRating(for: $0.spec, budgetGB: budgetGB) == .exceedsBudget }
        overBudget = zip(models, isOver).filter(\.1).map(\.0)
        let fitting = zip(models, isOver).filter { !$0.1 }.map(\.0)
        groups = LocalModelRole.allCases.compactMap { role in
            let models = fitting.filter { LocalModelRole($0.spec) == role }
            return models.isEmpty ? nil : Group(role: role, models: models)
        }
    }

    public var overBudgetTitle: String { "Models Exceeding This Mac’s Memory Budget (\(overBudget.count))" }

    /// Files on disk behind the closed list, so nobody has to open it to learn that they are there. Nil without any.
    public var overBudgetOnDisk: String? {
        let kept = overBudget.filter { $0.presence != .notDownloaded }
        guard !kept.isEmpty else { return nil }
        return "\(kept.count) on disk, \(ModelCacheScanner.formatByteCount(kept.reduce(0) { $0 + $1.sizeBytes }))"
    }
}
