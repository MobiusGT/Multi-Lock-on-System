import MultiLockOnSystemKit
import SwiftData
import SwiftUI

/// Adds a show's characters to its Show Preset from an AniList link, a MyAnimeList link or a title. The network is used
/// only by **Fetch Cast**, and nothing is saved until **Import**.
struct AnimeCastImportSheetView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \ShowPreset.createdAt, order: .reverse) private var presets: [ShowPreset]

    @Bindable var session: AnimeCastImportSession
    let undoManager: UndoManager?

    private static let listHeight: CGFloat = 212

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            header
            inputRow
            content
                .frame(height: Self.listHeight)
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
                message: "Paste a link to the anime, or type its title. Fetch Cast asks AniList. If AniList can’t answer for a MyAnimeList link, it asks MyAnimeList through Jikan. No account is needed, and only the link or title is sent.\n\nNothing is saved until you click Import. Characters and terms that are already there stay as they are."
            )
        }
        .gridProbe("cast-import-header", area: "cast-import-sheet")
    }

    private var inputRow: some View {
        HStack(spacing: Space.sm) {
            TextField("AniList link, MyAnimeList link or title", text: $session.input)
                .textFieldStyle(.roundedBorder)
                .onSubmit { session.fetch() }
                .disabled(session.phase == .loading)
                .accessibilityLabel("AniList link, MyAnimeList link or anime title")
            if session.phase == .loading {
                ProgressView()
                    .controlSize(.small)
                Button("Cancel") { session.cancelFetch() }
                    .help("Stop loading the cast")
            } else {
                Button("Fetch Cast") { session.fetch() }
                    .buttonStyle(.borderedProminent)
                    .disabled(session.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help("Load the character list from AniList or MyAnimeList (Return)")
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
                description: Text("Paste a link or type a title, then click Fetch Cast.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .loading:
            ProgressView("Loading the cast…")
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            ContentUnavailableView {
                Label("Couldn’t Load the Cast", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .loaded(let cast):
            VStack(alignment: .leading, spacing: Space.sm) {
                WrappingRow(spacing: Space.sm) {
                    Text(cast.title)
                        .font(.subheadline.weight(.semibold))
                        .help(cast.nativeTitle ?? cast.title)
                    StatusBadge(title: cast.source.title, symbol: "globe", tone: .info)
                    if cast.isPartial {
                        StatusBadge(title: "First \(cast.members.count) Characters", symbol: "info.circle", tone: .neutral)
                            .help("This show has more characters than were loaded")
                    }
                    quickSelection
                        .rowTrailing()
                }
                memberList(cast)
            }
        }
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
            .padding(Space.sm)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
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

    // MARK: Destination

    private var destination: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            AdaptiveOptionPicker(
                "Show Preset",
                options: presets.map { Optional($0.uid) } + [nil],
                selection: $session.presetUID,
                help: "The Show Preset that gets these characters. New Show Preset makes one named after the anime"
            ) { uid in
                presets.first { $0.uid == uid }?.name ?? "New Show Preset"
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
            Button("Import \(count) \(count == 1 ? "Character" : "Characters")") {
                model.importAnimeCast(session, undoManager: undoManager)
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .disabled(count == 0)
            .help("Add the checked characters to the Show Preset as one ⌘Z step")
        }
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
