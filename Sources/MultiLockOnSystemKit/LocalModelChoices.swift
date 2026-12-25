import Foundation

/// 18g: what a local model picker of Settings → Engines & Pipelines offers: only models whose files are on this Mac.
/// It never changes the saved choice. A choice without its files stays, with a warning.
public struct LocalModelChoices: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        /// The models folder has not been read yet, so nothing is known to be missing.
        case checking
        case noneInstalled
        case ready
        case savedIsMissing
    }

    public let role: LocalModelRole
    /// In the order of `LocalModelSpec.precedes`.
    public let installed: [LocalModelStatus]
    public let state: State
    public let savedID: String
    /// The saved model as people know it, or its ID when the catalog does not have it.
    public let savedName: String

    /// - Parameters:
    ///   - statuses: The last scan of the models folder. Empty before the first one.
    ///   - needsCTranslate: faster-whisper reads only CTranslate2 weights.
    public init(role: LocalModelRole, saved: String, statuses: [LocalModelStatus], needsCTranslate: Bool = false) {
        self.role = role
        savedID = saved
        installed = statuses.filter {
            $0.presence == .verified && $0.spec.kind != .speakerStitching && $0.spec.capabilities.contains(role)
                && (!needsCTranslate || $0.hasCTranslateWeights)
        }.sorted { LocalModelSpec.precedes($0.spec, $1.spec) }
        state = if statuses.isEmpty {
            .checking
        } else if installed.isEmpty {
            .noneInstalled
        } else {
            installed.contains { $0.spec.repoID == saved } ? .ready : .savedIsMissing
        }
        savedName = statuses.first { $0.spec.repoID == saved }?.spec.pickerTitle ?? saved
    }

    public var installedIDs: [String] { installed.map(\.spec.repoID) }

    public var emptyTitle: String {
        switch role {
        case .speechToText: "No local STT models installed"
        case .karaokeAndVocalAudio: "No local vocal separation or alignment models installed"
        case .visionOCR: "No local Vision OCR models installed"
        case .textAndTranslation: "No local text or translation models installed"
        }
    }

    public var missingTitle: String { "\(savedName) (Not Installed)" }

    /// The model after a change to a local engine: the recommended one if it is there or nothing is, or else one that is.
    /// The largest that fits the budget reads and translates best. Gemma 4 misreads small subtitles, so for OCR it is the
    /// last choice.
    public func model(recommended: String, budgetGB: Double) -> String {
        guard !installed.isEmpty, !installedIDs.contains(recommended) else { return recommended }
        // Speech models are listed by accuracy in the catalog. Their size says little.
        if role == .speechToText {
            return LocalModelSpec.audioCatalog.first { installedIDs.contains($0.repoID) }?.repoID ?? installedIDs[0]
        }
        let fitting = installed.filter { MemoryBudgetPolicy.fitRating(for: $0.spec, budgetGB: budgetGB) != .exceedsBudget }
        let preferred = role == .visionOCR ? fitting.filter { !$0.spec.repoID.localizedCaseInsensitiveContains("gemma") } : fitting
        return (preferred.last ?? fitting.last ?? installed[0]).spec.repoID
    }

    /// The row or section of Settings → Dependencies that helps: the saved model when only that one is missing, or else the
    /// first list with a model for this job.
    public func dependenciesTarget(in sections: LocalModelSections) -> String? {
        let listed = sections.groups.flatMap(\.models) + sections.overBudget
        if state == .savedIsMissing, let row = listed.first(where: { $0.spec.repoID == savedID }) { return row.id }
        let groups = sections.groups.filter { $0.models.contains { $0.spec.capabilities.contains(role) } }
        if let group = groups.first(where: { $0.role == role }) ?? groups.first { return group.role.sectionID }
        return sections.overBudget.first { $0.spec.capabilities.contains(role) }?.id
    }
}
