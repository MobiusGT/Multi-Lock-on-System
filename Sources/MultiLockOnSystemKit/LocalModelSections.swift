import Foundation

/// What a local model is for, as Settings → Dependencies lists it.
public enum LocalModelRole: String, CaseIterable, Identifiable, Sendable {
    case speechToText = "Speech-to-Text (STT)"
    case visionOCR = "Vision OCR"
    case textAndTranslation = "Local Text & Translation LLMs"

    public var id: String { rawValue }

    /// Speaker matching belongs to speech. A model that reads images and also writes text is listed once, under Vision OCR.
    public init(_ spec: LocalModelSpec) {
        self = switch spec.kind {
        case .audioSTT, .speakerStitching: .speechToText
        case .visionLLM: spec.isJapaneseTranslator ? .textAndTranslation : .visionOCR
        }
    }
}

/// 18c: the models that this Mac's memory budget allows, by role, and apart from them the ones that need more.
/// Every model is in exactly one place, in the order of the catalog.
public struct LocalModelSections: Equatable, Sendable {
    public struct Group: Equatable, Identifiable, Sendable {
        public let role: LocalModelRole
        public let models: [LocalModelStatus]
        public var id: LocalModelRole { role }
        public var downloadedCount: Int { models.count { $0.presence == .verified } }
    }

    /// Roles without a model are left out.
    public let groups: [Group]
    public let overBudget: [LocalModelStatus]

    public init(_ models: [LocalModelStatus], budgetGB: Double) {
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
