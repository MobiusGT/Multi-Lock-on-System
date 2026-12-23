import MultiLockOnSystemKit
import SwiftData
import SwiftUI

/// Adds a show's characters to its Show Preset from an AniList link, a MyAnimeList link or a title. The network is used
/// only by **Search** and by choosing a result, and nothing is saved until **Import**.
struct AnimeCastImportSheetView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \ShowPreset.createdAt, order: .reverse) private var presets: [ShowPreset]

    @Bindable var session: AnimeCastImportSession
    let undoManager: UndoManager?

    private static let contentHeight: CGFloat = 260

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            header
            inputRow
            content
                .frame(height: Self.contentHeight)
            destination
            footer
        }
        .padding(Space.xl)
        .frame(width: LayoutMetric.sheetWide)
        .gridArea("cast-import-sheet")
        .onDisappear { session.cancelFetch() }
    }

    private var header: some View {
        HStack(spacing: Space.sm) {
            Label("Import from AniList / MAL", systemImage: "person.2.badge.plus")
                .font(.headline)
            Spacer(minLength: Space.sm)
            InfoPopoverButton(
                title: "Import from AniList / MAL",
                message: "Type a title and choose the right anime from the results, or paste a link to load its cast at once. Search asks AniList. If AniList can’t answer, it asks Tenrai and then jikan-edge, two free services with MyAnimeList’s data. No account is needed, and only the link or title is sent.\n\nNothing is saved until you click Import. Characters and terms that are already there stay as they are."
            )
        }
        .gridProbe("cast-import-header", area: "cast-import-sheet")
    }

    private var inputRow: some View {
        HStack(spacing: Space.sm) {
            TextField("AniList link, MyAnimeList link or title", text: $session.input)
                .textFieldStyle(.roundedBorder)
                .onSubmit { session.search() }
                .disabled(session.isBusy)
                .accessibilityLabel("AniList link, MyAnimeList link or anime title")
            if session.isBusy {
                ProgressView()
                    .controlSize(.small)
                Button("Cancel") { session.cancelFetch() }
                    .help(session.phase == .searching ? "Stop searching" : "Stop loading the cast")
            } else {
                Button("Search") { session.search() }
                    .buttonStyle(.borderedProminent)
                    .disabled(session.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help("Find the anime by title, or load the cast behind a link (Return)")
            }
        }
        .gridProbe("cast-import-input", area: "cast-import-sheet")
    }

    // MARK: Cast

    @ViewBuilder private var content: some View {
        switch session.phase {
        case .idle:
            ContentUnavailableView(
                "No Cast Loaded", systemImage: "person.2",
                description: Text("Type a title or paste a link, then click Search.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .searching, .loading:
            ProgressView(session.phase == .searching ? "Searching…" : "Loading the cast…")
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            ContentUnavailableView {
                Label("Couldn’t Load the Cast", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                if !session.results.isEmpty { backToResults }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .results(let results):
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    Text("Choose the Anime")
                        .font(.subheadline.weight(.semibold))
                    if let source = results.first?.source {
                        StatusBadge(title: source.title, symbol: "globe", tone: .info)
                    }
                }
                ScrollView {
                    LazyVStack(spacing: Space.xs) {
                        ForEach(results) { anime in
                            AnimeResultRow(anime: anime) { session.loadCast(of: anime.id) }
                        }
                    }
                    .padding(Space.xs)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            }
        case .loaded(let cast):
            VStack(alignment: .leading, spacing: Space.sm) {
                WrappingRow(spacing: Space.sm) {
                    if !session.results.isEmpty { backToResults }
                    Text(cast.anime.title)
                        .font(.subheadline.weight(.semibold))
                    StatusBadge(title: cast.source.title, symbol: "globe", tone: .info)
                    if cast.isPartial {
                        StatusBadge(title: "First \(cast.members.count) Characters", symbol: "info.circle", tone: .neutral)
                            .help("This show has more characters than were loaded")
                    }
                    quickSelection
                        .rowTrailing()
                }
                AnimeListingDetails(anime: cast.anime)
                memberList(cast)
            }
        }
    }

    private var backToResults: some View {
        Button("Back to Results", systemImage: "chevron.left") { session.backToResults() }
            .controlSize(.small)
            .fixedSize()
            .help("Show the search results again to choose another anime")
    }

    private var quickSelection: some View {
        HStack(spacing: Space.sm) {
            Button("Select All") { session.select(roles: Set(AnimeCastRole.allCases)) }
                .help("Check every character")
            Button("Main & Supporting") { session.select(roles: [.main, .supporting]) }
                .help("Check only main and supporting characters")
            Button("None") { session.selection = [] }
                .help("Uncheck every character")
        }
        .controlSize(.small)
        .fixedSize()
    }

    private func memberList(_ cast: AnimeCast) -> some View {
        ScrollView {
            AnimeCastChecklist(session: session, cast: cast)
                .padding(Space.sm)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    // MARK: Destination

    /// 18i: the name that the chosen Show Preset takes from the anime.
    private var title: String? {
        session.cast.flatMap { model.animeName($0.anime.title, forPreset: session.presetUID) }
    }

    private var destination: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            AdaptiveOptionPicker(
                "Show Preset",
                options: presets.map { Optional($0.uid) } + [nil],
                selection: $session.presetUID,
                help: "The Show Preset that gets these characters. New Show Preset makes one named after the anime"
            ) { uid in
                presets.first { $0.uid == uid }?.name ?? ShowPreset.defaultName
            }
            if let title {
                Text("This Show Preset has a default name and will be renamed to “\(title)”.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            WrappingRow(spacing: Space.lg) {
                Toggle("Add to Character Sheet", isOn: $session.addsToSheet)
                    .help("Add a card for each character, with the Japanese name and other names")
                Toggle("Also add names to Glossary", isOn: $session.addsToGlossary)
                    .help("Add full, given and family names, so OCR and translation spell them right. Results made with the old glossary are marked as out of date")
            }
            .toggleStyle(.checkbox)
        }
        .gridProbe("cast-import-options", area: "cast-import-sheet")
    }

    private var footer: some View {
        let count = model.animeCastPlan(session, members: session.selectedMembers).contributors.count
        return HStack(spacing: Space.sm) {
            Spacer(minLength: 0)
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .help("Close without importing")
            Button(count == 0 && title != nil ? "Rename Show Preset" : "Import \(count) \(count == 1 ? "Character" : "Characters")") {
                model.importAnimeCast(session, undoManager: undoManager)
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .disabled(count == 0 && title == nil)
            .help(count == 0 && title != nil ? "Give the Show Preset the title of the anime" : "Add the checked characters to the Show Preset as one ⌘Z step")
        }
    }
}

/// The characters of a loaded cast by role, each with a checkbox.
struct AnimeCastChecklist: View {
    @Environment(AppModel.self) private var model
    @Bindable var session: AnimeCastImportSession
    let cast: AnimeCast

    var body: some View {
        LazyVStack(alignment: .leading, spacing: Space.xs) {
            ForEach(AnimeCastRole.allCases) { role in
                let members = cast.members.filter { $0.role == role }
                if !members.isEmpty {
                    Text("\(role.title) (\(members.count))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.top, Space.xs)
                    ForEach(members) { memberRow($0) }
                }
            }
        }
    }

    private func memberRow(_ member: AnimeCastMember) -> some View {
        let exists = (session.addsToSheet || session.addsToGlossary)
            && model.animeCastPlan(session, members: [member]).contributors.isEmpty
        return HStack(spacing: Space.sm) {
            Toggle(isOn: Binding(
                get: { session.selection.contains(member.id) },
                set: { if $0 { session.selection.insert(member.id) } else { session.selection.remove(member.id) } }
            )) {
                HStack(spacing: Space.sm) {
                    Text(member.name)
                    if let native = member.nativeName {
                        Text(native)
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
            }
            .toggleStyle(.checkbox)
            Spacer(minLength: Space.sm)
            if exists {
                StatusBadge(title: "Already in Preset", symbol: "checkmark", tone: .neutral)
                    .help("Importing adds nothing new for this character")
            }
        }
        .frame(minHeight: Space.xl)
    }
}

/// The romaji and Japanese titles, with the format, year and episode count at the end of the row.
/// A search on jikan-edge has no other titles, so these details take their place.
struct AnimeListingDetails: View {
    let anime: AnimeListing

    var body: some View {
        if !(anime.otherTitles.isEmpty && anime.details.isEmpty) {
            HStack(alignment: .firstTextBaseline, spacing: Space.md) {
                if !anime.otherTitles.isEmpty {
                    Text(anime.otherTitles.joined(separator: " · "))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                Text(anime.details)
                    .monospacedDigit()
                    .fixedSize()
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

/// One search result. A click loads its cast.
struct AnimeResultRow: View {
    let anime: AnimeListing
    let choose: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: choose) {
            HStack(spacing: Space.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(anime.title)
                        .font(.callout.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                    AnimeListingDetails(anime: anime)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Space.sm)
            .padding(.vertical, Space.xs)
            .background(isHovered ? Surface.cardHover : .clear, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("Load the characters of \(anime.title)")
    }
}

/// The same button in the Character Sheet, the Show Glossary and the empty page.
struct AnimeCastImportButton: View {
    @Environment(AppModel.self) private var model
    let presetUID: UUID?

    var body: some View {
        Button("Import from AniList / MAL…", systemImage: "person.2.badge.plus") {
            model.openAnimeCastImport(presetUID: presetUID)
        }
        .fixedSize()
        .help("Add characters and their names from an AniList link, a MyAnimeList link or a title")
    }
}
