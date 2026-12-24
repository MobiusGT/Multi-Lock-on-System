import AppKit
import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// 18e: one screen for a whole season. It finds the show with its cast, openings and endings, and lists the episode files. Any
/// number of them goes to the Queue now, and the others stay ready with the series. The network is used only by **Search** and by
/// choosing a result, and nothing is saved until **Save Series**.
struct SeriesSetupSheetView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \ShowPreset.createdAt, order: .reverse) private var presets: [ShowPreset]

    @Bindable var session: SeriesSetupSession
    let undoManager: UndoManager?

    private var lookup: AnimeCastImportSession { session.lookup }
    private var isNew: Bool { session.editedPresetUID == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            header
            searchRow
            HStack(alignment: .top, spacing: Space.md) {
                showColumn
                    .frame(width: LayoutMetric.sheetSeriesShowWidth)
                episodeColumn
                    .frame(maxWidth: .infinity)
            }
            .frame(height: LayoutMetric.sheetSeriesContentHeight)
            destination
            footer
        }
        .padding(Space.xl)
        .frame(width: LayoutMetric.sheetSeries)
        .gridArea("series-sheet")
        .onDisappear { session.cancel() }
    }

    private var header: some View {
        HStack(spacing: Space.sm) {
            Label(isNew ? "New Series" : "Edit Series", systemImage: "rectangle.stack.badge.plus")
                .font(.headline)
            Spacer(minLength: Space.sm)
            InfoPopoverButton(
                title: "Series",
                message: "Find the show to import its characters, and its openings and endings with their episodes. Search asks AniList first and then two free services with MyAnimeList’s data. No account is needed, and only the title or link is sent.\n\nThen add the episode files. Check the ones to work on now. The others stay in Capture & Queue, ready with one click.\n\nEverything here is optional. A single video or movie needs no series."
            )
        }
        .gridProbe("series-header", area: "series-sheet")
    }

    private var searchRow: some View {
        @Bindable var lookup = session.lookup
        return HStack(spacing: Space.sm) {
            TextField("Title, AniList link or MyAnimeList link", text: $lookup.input)
                .textFieldStyle(.roundedBorder)
                .onSubmit { session.search() }
                .disabled(lookup.isBusy)
                .accessibilityLabel("Title, AniList link or MyAnimeList link of the show")
            if lookup.isBusy {
                ProgressView()
                    .controlSize(.small)
                Button("Cancel") { lookup.cancelFetch() }
                    .help(lookup.phase == .searching ? "Stop searching" : "Stop loading the cast")
            } else {
                Button("Search") { session.search() }
                    .disabled(lookup.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help("Find the show by title, or load the one behind a link (Return)")
            }
        }
        .gridProbe("series-search", area: "series-sheet")
    }

    // MARK: - Show

    private var showColumn: some View {
        column("Show", trailing: { showActions }) {
            switch lookup.phase {
            case .searching, .loading:
                ProgressView(lookup.phase == .searching ? "Searching…" : "Loading the cast…")
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .results(let results):
                ScrollView {
                    LazyVStack(spacing: Space.xs) {
                        ForEach(results) { anime in
                            AnimeResultRow(anime: anime) { session.choose(anime) }
                        }
                    }
                    .padding(Space.xs)
                }
            case .loaded(let cast):
                details {
                    Text(cast.anime.title)
                        .font(.callout.weight(.semibold))
                    AnimeListingDetails(anime: cast.anime)
                    themes
                    AnimeCastChecklist(session: lookup, cast: cast)
                }
            case .failed(let message):
                details {
                    if session.series.anime != nil { themes }
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(Surface.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            case .idle:
                if session.series.anime != nil {
                    details {
                        Text(session.series.title)
                            .font(.callout.weight(.semibold))
                        themes
                    }
                } else {
                    ContentUnavailableView(
                        "No Show Yet", systemImage: "magnifyingglass",
                        description: Text("Search for its title to import the characters, openings and endings.")
                    )
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    @ViewBuilder private var showActions: some View {
        if lookup.phase == .results(lookup.results), let source = lookup.results.first?.source {
            StatusBadge(title: source.title, symbol: "globe", tone: .info)
        } else if !lookup.results.isEmpty, !lookup.isBusy {
            Button("Results", systemImage: "chevron.left") { lookup.backToResults() }
                .controlSize(.small)
                .help("Show the search results again to choose another show")
        }
        if let cast = lookup.cast {
            Text("\(lookup.selection.count) of \(cast.members.count)")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .help("Checked characters. They go to the Character Sheet and the Glossary")
        }
    }

    private func details(@ViewBuilder _ content: () -> some View) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.sm, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.sm)
        }
    }

    /// `OP1  Sample Song · Sample Singer  eps 1–13`
    @ViewBuilder private var themes: some View {
        switch session.themePhase {
        case .idle:
            EmptyView()
        case .loading:
            ProgressView("Loading openings and endings…")
                .controlSize(.small)
                .font(.caption)
        case .failed(let message):
            HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                Text("No openings and endings. \(message)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Try Again") { session.loadThemes() }
                    .controlSize(.small)
                    .fixedSize()
                    .help("Ask for the openings and endings again")
            }
        case .loaded where session.series.themes.isEmpty:
            Text("MyAnimeList has no openings or endings for this show.")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .loaded:
            VStack(alignment: .leading, spacing: Space.xs) {
                ForEach([SongSection.op, .ed], id: \.self) { section in
                    ForEach(Array(session.series.themes.themes(section).enumerated()), id: \.offset) { index, theme in
                        ThemeRow(label: session.series.label(ThemeSlot(section, index + 1)), section: section, theme: theme)
                    }
                }
            }
        }
    }

    // MARK: - Episodes

    private var episodeColumn: some View {
        column("Episodes", trailing: { episodeActions }) {
            if session.isScanning {
                ProgressView("Looking for videos…")
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if session.series.episodes.isEmpty {
                ContentUnavailableView {
                    Label("No Files Yet", systemImage: "film.stack")
                } description: {
                    Text(session.scanMessage ?? "Add the season’s folder or some videos. Nothing is extracted yet.")
                } actions: {
                    addButtons
                }
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: Space.xs) {
                        ForEach(session.series.episodes) { SeriesEpisodeSetupRow(session: session, episode: $0) }
                    }
                    .padding(Space.xs)
                }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard !files.isEmpty else { return false }
            session.addFiles(files)
            return true
        }
    }

    @ViewBuilder private var episodeActions: some View {
        if !session.series.episodes.isEmpty {
            HStack(spacing: Space.sm) {
                Button("Select All") { session.checked = Set(session.openEpisodes.map(\.id)) }
                    .disabled(session.openEpisodes.isEmpty)
                    .help("Check every episode that is not in the Queue yet")
                Button("None") { session.checked = [] }
                    .disabled(session.checked.isEmpty)
                    .help("Uncheck every episode")
                addButtons
            }
            .controlSize(.small)
            .fixedSize()
        }
    }

    private var addButtons: some View {
        HStack(spacing: Space.sm) {
            Button("Add Folder…") { chooseFiles(folder: true) }
                .help("Add every episode in a folder")
            Button("Add Files…") { chooseFiles(folder: false) }
                .help("Add single videos or subtitle files")
        }
        .fixedSize()
    }

    private func chooseFiles(folder: Bool) {
        let panel = NSOpenPanel()
        panel.title = folder ? "Add the Folder of a Season" : "Add Episodes"
        panel.prompt = "Add"
        panel.canChooseFiles = !folder
        panel.canChooseDirectories = folder
        panel.allowsMultipleSelection = true
        if !folder {
            panel.allowedContentTypes = [.movie] + ["mkv", "m2ts", "ts", "avi", "sup", "idx", "sub", "vob", "ifo"].map {
                UTType(filenameExtension: $0) ?? .data
            }
        }
        if panel.runModal() == .OK, !panel.urls.isEmpty { session.addFiles(panel.urls) }
    }

    // MARK: - Save

    private var destination: some View {
        HStack(spacing: Space.md) {
            AdaptiveOptionPicker(
                "Show Preset", options: [nil] + presets.map { Optional($0.uid) }, selection: $session.presetUID,
                help: "The Show Preset that gets the characters, names, songs and files. One with a default name takes the title of the anime"
            ) { uid in
                presets.first { $0.uid == uid }?.name ?? ShowPreset.defaultName
            }
            .fixedSize()
            if session.presetUID == nil {
                TextField("Name", text: $session.presetName)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Name of the new Show Preset")
            }
            Spacer(minLength: 0)
            Toggle("Auto-Apply Season OP/ED", isOn: $session.series.appliesThemes)
                .toggleStyle(.checkbox)
                .fixedSize()
                .help("Tag the opening and ending in one episode, and the next ones get its clean lines at the right time. Nothing changes when the song is not clearly there")
        }
        .gridProbe("series-destination", area: "series-sheet")
    }

    private var footer: some View {
        let items = session.checkedItems
        return HStack(spacing: Space.sm) {
            Text(summary(queued: items.count))
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Spacer(minLength: Space.sm)
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .help("Close without saving")
            Button("Save Series") { save(queueing: []) }
                .disabled(!session.canSave)
                .help("Keep the show and its files, and queue nothing yet")
            Button(items.isEmpty ? "Save & Queue" : "Save & Queue \(items.count)") { save(queueing: items) }
                .buttonStyle(.borderedProminent)
                .disabled(!session.canSave || items.isEmpty)
                .help("Save the series and add the checked episodes to the Queue")
        }
        .gridProbe("series-footer", area: "series-sheet")
    }

    private func summary(queued: Int) -> String {
        let count = session.series.episodes.count
        guard count > 0 else { return "" }
        return "\(queued) of \(count) \(count == 1 ? "episode" : "episodes") to the Queue"
    }

    private func save(queueing items: [DiscoveredBatchItem]) {
        guard let uid = model.saveSeries(session, undoManager: undoManager) else { return }
        dismiss()
        guard !session.series.episodes.isEmpty else { return }
        model.sidebar = .captureQueue
        guard !items.isEmpty else { return }
        Task { [model, undoManager] in await model.queueEpisodes(items, of: uid, undoManager: undoManager) }
    }

    // MARK: - Columns

    private func column(
        _ title: String, @ViewBuilder trailing: () -> some View, @ViewBuilder content: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: Space.sm)
                trailing()
            }
            .frame(height: Space.xl)
            VStack(spacing: 0, content: content)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        }
    }
}

/// One opening or ending as MyAnimeList lists it.
private struct ThemeRow: View {
    let label: String
    let section: SongSection
    let theme: AnimeTheme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            StatusBadge(title: label, symbol: "music.note", tone: section.tone)
                .fixedSize()
            Text([theme.title, theme.artist].compactMap(\.self).joined(separator: " · "))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if !theme.episodes.isEmpty {
                Text(EpisodeSpan.summary(theme.episodes))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
    }
}

/// One file of the season with its episode number and songs.
private struct SeriesEpisodeSetupRow: View {
    @Bindable var session: SeriesSetupSession
    let episode: SeriesEpisode

    var body: some View {
        let isQueued = session.isQueued(episode)
        HStack(spacing: Space.sm) {
            Toggle(isOn: Binding(
                get: { session.checked.contains(episode.id) && !isQueued },
                set: { if $0 { session.checked.insert(episode.id) } else { session.checked.remove(episode.id) } }
            )) {
                Text(episode.fileName)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(isQueued ? .secondary : .primary)
            }
            .toggleStyle(.checkbox)
            .disabled(isQueued)
            .help(isQueued ? "This episode is in the Queue" : "Add this episode to the Queue with Save & Queue")
            Spacer(minLength: Space.sm)
            if isQueued { StatusBadge(title: "In Queue", symbol: "checkmark", tone: .neutral).fixedSize() }
            TextField("Ep", value: number, format: .number.grouping(.never))
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: Space.xxl + Space.sm)
                .help("Episode number, read from the file name. It decides which opening and ending the episode has")
                .accessibilityLabel("Episode number of \(episode.fileName)")
            ThemeSlotMenu(series: $session.series, fileName: episode.fileName, number: episode.number)
        }
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xs)
        .contextMenu {
            Button("Remove from Series", role: .destructive) { session.remove(episode) }
        }
    }

    private var number: Binding<Int?> {
        Binding {
            episode.number
        } set: { number in
            guard let index = session.series.episodes.firstIndex(where: { $0.id == episode.id }) else { return }
            session.series.episodes[index].number = number
        }
    }
}

/// `OP1 · ED1`: the songs of an episode, and the menu to choose others when the list has no episodes or counts them differently.
struct ThemeSlotMenu: View {
    @Binding var series: ShowSeries
    let fileName: String
    let number: Int?

    var body: some View {
        Menu {
            ForEach([SongSection.op, .ed], id: \.self) { section in
                Picker(section == .op ? "Opening" : "Ending", selection: choice(section)) {
                    Text("Automatic (\(Self.title(series.listedTheme(section, episode: number), section, series)))").tag(Int?.none)
                    ForEach(series.slotNumbers(section), id: \.self) { number in
                        Text(series.label(ThemeSlot(section, number))).tag(Optional(number))
                    }
                    Text("None").tag(Optional(0))
                }
                .pickerStyle(.inline)
            }
        } label: {
            Text(SeriesSongs.title(of: fileName, number: number, in: series))
                .monospacedDigit()
        }
        .controlSize(.small)
        .fixedSize()
        .help("The opening and ending of this episode, from MyAnimeList’s episodes. Choose others here")
        .accessibilityLabel("Opening and ending of \(fileName)")
    }

    private func choice(_ section: SongSection) -> Binding<Int?> {
        Binding {
            series.choice(section, fileName: fileName)
        } set: { number in
            series.choose(number, for: section, fileName: fileName)
        }
    }

    static func title(_ assignment: ThemeAssignment, _ section: SongSection, _ series: ShowSeries) -> String {
        SeriesSongs.title(assignment, section, in: series)
    }
}

/// The short names of an episode's songs, the same in the sheet and in Capture & Queue.
enum SeriesSongs {
    static func title(_ assignment: ThemeAssignment, _ section: SongSection, in series: ShowSeries) -> String {
        switch assignment {
        case .slot(let slot): series.label(slot)
        case .none: "No \(section.shortTitle)"
        case .unknown: "\(section.shortTitle)?"
        }
    }

    static func title(of fileName: String, number: Int?, in series: ShowSeries) -> String {
        [SongSection.op, .ed]
            .map { title(series.theme($0, fileName: fileName, episode: number), $0, in: series) }
            .joined(separator: " · ")
    }
}
