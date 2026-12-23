import Foundation
import MultiLockOnSystemKit

// MARK: - 17e Import from AniList / MAL

/// State of one open **Import from AniList / MAL…** sheet. Nothing is saved until **Import**.
@Observable
final class AnimeCastImportSession: Identifiable {
    enum Phase: Equatable {
        case idle
        case searching
        /// A title matched these. One of them is picked next.
        case results([AnimeListing])
        case loading
        case loaded(AnimeCast)
        case failed(String)
    }

    let id = UUID()
    /// The Show Preset to add to. Nil makes a new one, named after the anime.
    var presetUID: UUID?
    var input = ""
    private(set) var phase: Phase = .idle
    /// The latest search. It stays while a cast is open, so going back to pick another anime asks nothing again.
    private(set) var results: [AnimeListing] = []
    var selection: Set<Int> = []
    var addsToSheet = true
    var addsToGlossary = true

    @ObservationIgnored let engine: AnimeCastImportEngine
    /// 18e: called after every answer, for the sheet that also needs the openings and endings.
    @ObservationIgnored var didAnswer: (() -> Void)?
    @ObservationIgnored private(set) var task: Task<Void, Never>?

    init(presetUID: UUID?, engine: AnimeCastImportEngine = .init()) {
        self.presetUID = presetUID
        self.engine = engine
    }

    var cast: AnimeCast? {
        if case .loaded(let cast) = phase { cast } else { nil }
    }

    var isBusy: Bool { phase == .searching || phase == .loading }

    var selectedMembers: [AnimeCastMember] {
        cast?.members.filter { selection.contains($0.id) } ?? []
    }

    /// Lists the anime that match a title. A link names one anime, so its cast loads right away.
    func search() {
        task?.cancel()
        (results, selection) = ([], [])
        do {
            switch try AnimeCastQuery(parsing: input) {
            case .anime(let anime): loadCast(of: anime)
            case .titleSearch(let title): run(.searching) { [engine] in .results(try await engine.search(title: title)) }
            }
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    func loadCast(of anime: AnimeReference) {
        run(.loading) { [engine] in .loaded(try await engine.cast(for: anime)) }
    }

    func backToResults() {
        task?.cancel()
        selection = []
        phase = results.isEmpty ? .idle : .results(results)
    }

    func cancelFetch() {
        if isBusy { backToResults() }
    }

    private func run(_ busy: Phase, _ work: @escaping () async throws -> Phase) {
        task?.cancel()
        phase = busy
        selection = []
        task = Task { [weak self] in
            let result: Phase
            do {
                result = try await work()
            } catch {
                result = error is CancellationError ? .idle : .failed(error.localizedDescription)
            }
            guard !Task.isCancelled, let self else { return }
            if case .results(let found) = result { results = found }
            phase = result
            select(roles: [.main, .supporting])
            didAnswer?()
        }
    }

    func select(roles: Set<AnimeCastRole>) {
        selection = Set(cast?.members.filter { roles.contains($0.role) }.map(\.id) ?? [])
    }
}

extension AppModel {
    func openAnimeCastImport(presetUID: UUID?) {
        // A name that is typed and not stored yet is a name of one's own.
        savePresetDrafts()
        animeCastImport = AnimeCastImportSession(presetUID: presetUID)
    }

    /// What importing `members` would add to the chosen Show Preset.
    func animeCastPlan(_ session: AnimeCastImportSession, members: [AnimeCastMember]) -> AnimeCastImportPlan {
        let preset = session.presetUID.flatMap { uid in fetchPresets().first { $0.uid == uid } }
        let series = preset?.series ?? .empty
        // A name that the series spells in its own way is no second character.
        let members = series.nameChoices.isEmpty ? members : members.map { member in
            var member = member
            member.name = series.settledName(member.name)
            member.givenName = member.givenName.map(series.settledName)
            member.alternativeNames = member.alternativeNames.map(series.settledName).filter { $0 != member.name }
            return member
        }
        return AnimeCastImportPlan(
            members: members, sheet: preset?.characterSheet ?? .empty, glossary: preset?.glossaryEntries ?? [],
            addsToSheet: session.addsToSheet, addsToGlossary: session.addsToGlossary
        )
    }

    /// Adds the selected characters as one `⌘Z` step, in a new Show Preset when none was chosen. One that still has a
    /// default name takes the title of the anime, also when it has every character already. Returns how many characters
    /// added something.
    @discardableResult
    func importAnimeCast(_ session: AnimeCastImportSession, undoManager: UndoManager?) -> Int {
        let plan = animeCastPlan(session, members: session.selectedMembers)
        guard let cast = session.cast else { return 0 }
        let title = animeName(cast.anime.title, forPreset: session.presetUID)
        guard !plan.contributors.isEmpty || title != nil else { return 0 }
        let actionName = plan.contributors.isEmpty ? "Rename Show Preset" : "Import Characters"
        inOneUndoStep(undoManager) {
            if session.presetUID == nil {
                addPreset(name: cast.anime.title, undoManager: undoManager)
                session.presetUID = selectedPresetUID
            }
            guard let uid = session.presetUID, let preset = fetchPresets().first(where: { $0.uid == uid }) else { return }
            if let title { renamePreset(title, for: uid, undoManager: undoManager) }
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
