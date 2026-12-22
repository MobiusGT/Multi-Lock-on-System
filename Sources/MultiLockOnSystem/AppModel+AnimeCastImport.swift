import Foundation
import MultiLockOnSystemKit

// MARK: - 17e Import from AniList / MAL

/// State of one open **Import from AniList / MAL…** sheet. Nothing is saved until **Import**.
@Observable
final class AnimeCastImportSession: Identifiable {
    enum Phase: Equatable {
        case idle
        case loading
        case loaded(AnimeCast)
        case failed(String)
    }

    let id = UUID()
    /// The Show Preset to add to. Nil makes a new one, named after the anime.
    var presetUID: UUID?
    var input = ""
    var phase: Phase = .idle
    var selection: Set<Int> = []
    var addsToSheet = true
    var addsToGlossary = true

    @ObservationIgnored private let engine: AnimeCastImportEngine
    @ObservationIgnored private(set) var task: Task<Void, Never>?

    init(presetUID: UUID?, engine: AnimeCastImportEngine = .init()) {
        self.presetUID = presetUID
        self.engine = engine
    }

    var cast: AnimeCast? {
        if case .loaded(let cast) = phase { cast } else { nil }
    }

    var selectedMembers: [AnimeCastMember] {
        cast?.members.filter { selection.contains($0.id) } ?? []
    }

    func fetch() {
        task?.cancel()
        let query: AnimeCastQuery
        do { query = try AnimeCastQuery(parsing: input) } catch {
            phase = .failed(error.localizedDescription)
            return
        }
        phase = .loading
        selection = []
        task = Task { [weak self, engine] in
            let result: Phase
            do {
                result = .loaded(try await engine.cast(for: query))
            } catch {
                result = error is CancellationError ? .idle : .failed(error.localizedDescription)
            }
            guard !Task.isCancelled, let self else { return }
            phase = result
            select(roles: [.main, .supporting])
        }
    }

    func cancelFetch() {
        task?.cancel()
        if phase == .loading { phase = .idle }
    }

    func select(roles: Set<AnimeCastRole>) {
        selection = Set(cast?.members.filter { roles.contains($0.role) }.map(\.id) ?? [])
    }
}

extension AppModel {
    func openAnimeCastImport(presetUID: UUID?) {
        animeCastImport = AnimeCastImportSession(presetUID: presetUID)
    }

    /// What importing `members` would add to the chosen Show Preset.
    func animeCastPlan(_ session: AnimeCastImportSession, members: [AnimeCastMember]) -> AnimeCastImportPlan {
        let preset = session.presetUID.flatMap { uid in fetchPresets().first { $0.uid == uid } }
        return AnimeCastImportPlan(
            members: members, sheet: preset?.characterSheet ?? .empty, glossary: preset?.glossaryEntries ?? [],
            addsToSheet: session.addsToSheet, addsToGlossary: session.addsToGlossary
        )
    }

    /// Adds the selected characters as one `⌘Z` step, in a new Show Preset when none was chosen. Returns how many
    /// characters added something.
    @discardableResult
    func importAnimeCast(_ session: AnimeCastImportSession, undoManager: UndoManager?) -> Int {
        let plan = animeCastPlan(session, members: session.selectedMembers)
        guard let cast = session.cast, !plan.contributors.isEmpty else { return 0 }
        let actionName = "Import Characters"
        inOneUndoStep(undoManager) {
            if session.presetUID == nil {
                addPreset(name: cast.title, undoManager: undoManager)
                session.presetUID = selectedPresetUID
            }
            guard let uid = session.presetUID, let preset = fetchPresets().first(where: { $0.uid == uid }) else { return }
            if !plan.characters.isEmpty {
                var sheet = preset.characterSheet
                sheet.characters += plan.characters
                updatePresetCharacterSheet(sheet, for: uid, actionName: actionName, undoManager: undoManager)
            }
            if !plan.terms.isEmpty {
                replaceGlossaryEntries(preset.glossaryEntries + plan.terms, for: uid, actionName: actionName, undoManager: undoManager)
            }
            undoManager?.setActionName(actionName)
        }
        return plan.contributors.count
    }
}
