import Foundation
import MultiLockOnSystemKit
import SwiftData

// MARK: - 18e New Series

/// Videos that were dropped together. A banner offers to set them up as a series, and the import does not wait for it.
struct SeriesOffer: Equatable {
    let urls: [URL]
    let isFolder: Bool
}

/// State of one open **New Series** or **Edit Series** sheet. Nothing is saved until **Save Series**.
@Observable
final class SeriesSetupSession: Identifiable {
    enum ThemePhase: Equatable {
        case idle, loading, loaded
        case failed(String)
    }

    let id = UUID()
    /// Finds the anime and its cast, the same way as **Import from AniList / MAL…**.
    let lookup: AnimeCastImportSession
    /// The Show Preset whose series this is. Nil for a new one.
    let editedPresetUID: UUID?
    /// The Show Preset to save to. Nil makes a new one.
    var presetUID: UUID? { didSet { lookup.presetUID = presetUID } }
    /// The name of a new Show Preset. It follows the title until somebody types one.
    var presetName = ""
    var series: ShowSeries
    /// Files that go to the Queue with **Save & Queue**.
    var checked: Set<String> = []
    private(set) var themePhase = ThemePhase.idle
    private(set) var isScanning = false
    private(set) var scanMessage: String?
    /// Files that already are in the Queue.
    private(set) var queuedPaths: Set<String>

    @ObservationIgnored private var suggestedName = ""
    @ObservationIgnored private var chosen: AnimeListing?
    @ObservationIgnored private(set) var themeTask: Task<Void, Never>?
    @ObservationIgnored private(set) var scanTask: Task<Void, Never>?

    init(preset: ShowPreset? = nil, queuedPaths: Set<String> = [], engine: AnimeCastImportEngine = .init()) {
        lookup = AnimeCastImportSession(presetUID: preset?.uid, engine: engine)
        editedPresetUID = preset?.uid
        series = preset?.series ?? .empty
        self.queuedPaths = queuedPaths
        presetUID = preset?.uid
        if !series.themes.isEmpty { themePhase = .loaded }
        lookup.didAnswer = { [weak self] in self?.readAnime() }
    }

    // MARK: Show

    func choose(_ anime: AnimeListing) {
        chosen = anime
        lookup.loadCast(of: anime.id)
        adopt(anime)
    }

    func search() {
        chosen = nil
        lookup.search()
    }

    /// A pasted link has no title and maybe not MyAnimeList's number. The cast brings both.
    private func readAnime() {
        guard let anime = lookup.cast?.anime, anime.id != chosen?.id else { return }
        chosen = anime
        adopt(anime)
    }

    private func adopt(_ anime: AnimeListing) {
        suggestName(anime.title)
        guard series.anime != anime.id || series.themes.isEmpty else { return }
        (series.title, series.anime, series.themes) = (anime.title, anime.id, AnimeThemes())
        loadThemes()
    }

    func loadThemes() {
        themeTask?.cancel()
        guard let anime = series.anime else { return }
        themePhase = .loading
        themeTask = Task { [weak self, engine = lookup.engine] in
            let phase: ThemePhase, themes: AnimeThemes?
            do {
                themes = try await engine.themes(for: anime)
                phase = .loaded
            } catch {
                (themes, phase) = (nil, error is CancellationError ? .idle : .failed(error.localizedDescription))
            }
            guard !Task.isCancelled, let self else { return }
            if let themes { series.themes = themes }
            themePhase = phase
        }
    }

    private func suggestName(_ name: String) {
        if presetName.isEmpty || presetName == suggestedName { presetName = name }
        suggestedName = name
    }

    // MARK: Files

    /// Adds videos, or every episode in a folder. Openings, trailers and menus that a folder also has are left out.
    func addFiles(_ urls: [URL]) {
        scanTask?.cancel()
        isScanning = true
        scanMessage = nil
        scanTask = Task { [weak self, queued = queuedPaths] in
            let found = await Self.discover(urls, queued: queued)
            guard !Task.isCancelled, let self else { return }
            isScanning = false
            add(found)
            if found.isEmpty { scanMessage = "No videos found there." }
            else if suggestedName.isEmpty, let folder = urls.first { suggestName(folder.deletingPathExtension().lastPathComponent) }
        }
    }

    func add(_ items: [DiscoveredBatchItem]) {
        let isFirst = series.episodes.isEmpty
        series.addEpisodes(items.map { SeriesEpisode(item: $0) })
        // The first episode is the one to start with. Its opening and ending then help the rest.
        if isFirst, checked.isEmpty, !series.episodes.contains(where: isQueued), let first = series.episodes.first { checked = [first.id] }
    }

    func remove(_ episode: SeriesEpisode) {
        series.episodes.removeAll { $0.id == episode.id }
        checked.remove(episode.id)
    }

    func isQueued(_ episode: SeriesEpisode) -> Bool {
        queuedPaths.contains(URL(fileURLWithPath: episode.item.primaryPath).standardizedFileURL.path)
    }

    /// Episodes that can go to the Queue.
    var openEpisodes: [SeriesEpisode] { series.episodes.filter { !isQueued($0) } }
    var checkedItems: [DiscoveredBatchItem] { openEpisodes.filter { checked.contains($0.id) }.map(\.item) }

    var canSave: Bool { presetUID != nil || !presetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func cancel() {
        lookup.cancelFetch()
        themeTask?.cancel()
        scanTask?.cancel()
    }

    @concurrent
    nonisolated static func discover(_ urls: [URL], queued: Set<String>) async -> [DiscoveredBatchItem] {
        var items: [DiscoveredBatchItem] = [], files: [URL] = []
        for url in urls {
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                items += BatchFolderScanner.scan(folderURL: url, includeSubfolders: true, existingQueuedPaths: queued)
                    .items.filter { !$0.isLikelyExtra }
            } else {
                files.append(url)
            }
        }
        if !files.isEmpty { items += BatchFolderScanner.resolveIndividualURLs(files, existingQueuedPaths: queued) }
        // A disc has playlists to choose from first.
        return items.filter { $0.sourceKind != .bdmvDisc }.map { item in
            var item = item
            item.isAlreadyQueued = false
            return item
        }
    }
}

extension AppModel {
    // MARK: - Open

    func openSeriesSetup(preset: ShowPreset? = nil, files: [URL] = []) {
        savePresetDrafts()
        let session = SeriesSetupSession(preset: preset, queuedPaths: existingQueuedPaths())
        if !files.isEmpty { session.addFiles(files) }
        seriesOffer = nil
        seriesSetup = session
    }

    /// Offers **New Series** for a folder or for two and more videos. One video never asks anything, and neither do files that
    /// already belong to a series.
    func offerSeriesSetup(for urls: [URL], isFolder: Bool = false) {
        guard isFolder || urls.count > 1 else { return }
        let mapped = Set(fetchPresets().flatMap(\.series.episodes).map(\.item.primaryPath))
        let isKnown = isFolder
            ? urls.contains { folder in mapped.contains { $0.hasPrefix(folder.path + "/") } }
            : urls.allSatisfy { mapped.contains($0.path) }
        seriesOffer = isKnown ? nil : SeriesOffer(urls: urls, isFolder: isFolder)
    }

    /// The Show Preset whose series has this exact file.
    func seriesPreset(ofFile path: String) -> ShowPreset? {
        fetchPresets().first { preset in preset.seriesJSON != nil && preset.series.episodes.contains { $0.item.primaryPath == path } }
    }

    // MARK: - Save

    /// Saves the series with its cast, songs and files as one `⌘Z` step and returns its Show Preset. Nothing is queued here.
    @discardableResult
    func saveSeries(_ session: SeriesSetupSession, undoManager: UndoManager?) -> UUID? {
        guard session.canSave else { return nil }
        let name = session.editedPresetUID == nil ? "New Series" : "Edit Series"
        var saved: UUID?
        inOneUndoStep(undoManager) {
            if session.presetUID == nil {
                addPreset(name: session.presetName.trimmingCharacters(in: .whitespacesAndNewlines), undoManager: undoManager)
                session.presetUID = selectedPresetUID
            }
            guard let uid = session.presetUID, let preset = fetchPresets().first(where: { $0.uid == uid }) else { return }
            importAnimeCast(session.lookup, undoManager: undoManager)
            // The show may be known without its cast.
            if session.series.anime != nil, let title = animeName(session.series.title, forPreset: uid) {
                renamePreset(title, for: uid, undoManager: undoManager)
            }
            var series = preset.series.adopting(session.series)
            // Files, choices and numbers that were taken out of an open series are gone.
            if uid == session.editedPresetUID { (series.episodes, series.slotChoices) = (session.series.episodes, session.series.slotChoices) }
            if series.title.isEmpty { series.title = preset.name }
            updatePresetSeries(series, for: uid, actionName: name, undoManager: undoManager)
            // Episodes that were queued before the series had a preset follow it from now on.
            for job in fetchJobs() where job.presetUID != uid && series.episodes.contains(where: { $0.item.primaryPath == job.sourcePath }) {
                assignPreset(preset, to: job.uid, undoManager: undoManager)
            }
            undoManager?.setActionName(name)
            saved = uid
        }
        return saved
    }

    /// Adds files of a series to the Queue. The others stay ready in Capture & Queue.
    @discardableResult
    func queueEpisodes(_ items: [DiscoveredBatchItem], of presetUID: UUID, undoManager: UndoManager?) async -> [UUID] {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return [] }
        let queued = existingQueuedPaths()
        let open = items.filter { !queued.contains(URL(fileURLWithPath: $0.primaryPath).standardizedFileURL.path) }
        let paths = open.map(\.primaryPath)
        let missing = await BackgroundIO.run { paths.filter { !FileManager.default.fileExists(atPath: $0) } }
        guard !Task.isCancelled else { return [] }
        let added = await enqueueBatchItems(open.filter { !missing.contains($0.primaryPath) }, preset: preset, undoManager: undoManager)
        if let first = missing.first {
            let file = (first as NSString).lastPathComponent
            probeErrorMessage = missing.count == 1
                ? "“\(file)” is not where it was. Choose Edit Series… and add it from its new folder."
                : "“\(file)” and \(missing.count - 1) more are not where they were. Choose Edit Series… and add them from their new folder."
        }
        return added
    }
}
