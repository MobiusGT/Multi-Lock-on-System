import MultiLockOnSystemKit
import SwiftUI

/// 18e: opens **New Series**. The same button in the toolbar and on the empty page.
struct NewSeriesButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button("New Series…", systemImage: "rectangle.stack.badge.plus") { model.openSeriesSetup() }
            .help("Set up a season once: its characters, openings, endings and files. Queue any episode later with one click")
    }
}

/// 18e: shown after a folder or several videos were added together. The import is already done.
struct SeriesOfferBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let offer = model.seriesOffer {
            InlineBanner(
                symbol: "rectangle.stack.badge.plus",
                title: offer.isFolder ? "Is “\(offer.urls[0].lastPathComponent)” a season?" : "Are these \(offer.urls.count) videos a season?",
                detail: "A series imports the characters once and reuses the clean opening and ending in every episode.",
                tone: .info,
                actionTitle: "New Series…",
                actionHelp: "Set up a series with these files",
                secondaryActionTitle: "Not Now",
                secondaryActionHelp: "Hide this. The files stay as they are"
            ) {
                model.seriesOffer = nil
            } action: {
                model.openSeriesSetup(files: offer.urls)
            }
            .gridProbe("series-offer", area: "page")
        }
    }
}

/// 18e: the files of every series, ready to queue with one click.
struct SeriesEpisodesSection: View {
    @Environment(AppModel.self) private var model
    let presets: [ShowPreset]
    let jobs: [ExtractionJob]

    static func hasEpisodes(_ presets: [ShowPreset]) -> Bool {
        presets.contains { $0.seriesJSON != nil && !$0.series.episodes.isEmpty }
    }

    var body: some View {
        let mapped = presets.filter { $0.seriesJSON != nil }.map { (preset: $0, series: $0.series) }.filter { !$0.series.episodes.isEmpty }
        if !mapped.isEmpty {
            let jobsByPath = Dictionary(jobs.map { ($0.sourcePath, $0) }, uniquingKeysWith: { first, _ in first })
            VStack(alignment: .leading, spacing: Space.md) {
                ForEach(mapped, id: \.preset.uid) { SeriesCard(preset: $0.preset, series: $0.series, jobsByPath: jobsByPath) }
            }
        }
    }
}

private struct SeriesCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let preset: ShowPreset
    let series: ShowSeries
    let jobsByPath: [String: ExtractionJob]

    /// More rows than this wait behind **Show All**.
    private static let shortList = 4
    @State private var showsAll = false
    @State private var queueTask: Task<Void, Never>?

    var body: some View {
        let open = series.episodes.filter { jobsByPath[$0.item.primaryPath] == nil }
        // The next episodes to queue come first. The ones in the Queue have their own cards below.
        let rows = showsAll ? series.episodes : Array(open.prefix(Self.shortList))
        SectionCard {
            VStack(alignment: .leading, spacing: Space.sm) {
                WrappingRow(spacing: Space.sm) {
                    Label(series.title.isEmpty ? preset.name : series.title, systemImage: "rectangle.stack")
                        .font(.headline)
                    Text(open.isEmpty ? "All \(series.episodes.count) episodes are in the Queue"
                        : "\(open.count) of \(series.episodes.count) \(series.episodes.count == 1 ? "episode" : "episodes") ready to queue")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    HStack(spacing: Space.sm) {
                        if series.episodes.count > rows.count || showsAll {
                            Button(showsAll ? "Show Fewer" : "Show All") { showsAll.toggle() }
                                .help(showsAll ? "Show only the next episodes" : "Show every episode of this series")
                        }
                        Button("Edit Series…") { model.openSeriesSetup(preset: preset) }
                            .help("Add files, change episode numbers and choose openings and endings")
                        Button("Queue All (\(open.count))") { queue(open) }
                            .disabled(open.isEmpty)
                            .help("Add every episode that is left to the Queue")
                    }
                    .controlSize(.small)
                    .fixedSize()
                    .rowTrailing()
                }
                if !rows.isEmpty {
                    VStack(spacing: Space.xs) {
                        ForEach(rows) { row($0) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .gridProbe("series-card", area: "page")
        .onDisappear { queueTask?.cancel() }
    }

    private func row(_ episode: SeriesEpisode) -> some View {
        let job = jobsByPath[episode.item.primaryPath]
        return HStack(spacing: Space.sm) {
            Text(episode.number.map { "Ep \($0)" } ?? "–")
                .font(.callout.weight(.medium))
                .monospacedDigit()
                .frame(width: Space.section, alignment: .leading)
            Text(episode.fileName)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Space.sm)
            Text(SeriesSongs.title(of: episode.fileName, number: episode.number, in: series))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .fixedSize()
                .help("The opening and ending of this episode")
            if let job {
                Button("Show") { model.selectedJobUID = job.uid }
                    .controlSize(.small)
                    .help("This episode is in the Queue. Select it")
            } else {
                Button("Queue") { queue([episode]) }
                    .controlSize(.small)
                    .help("Add this episode to the Queue")
                    .accessibilityLabel("Queue \(episode.fileName)")
            }
        }
        .frame(minHeight: Space.xl)
    }

    private func queue(_ episodes: [SeriesEpisode]) {
        queueTask = Task { [model, undoManager] in
            let added = await model.queueEpisodes(episodes.map(\.item), of: preset.uid, undoManager: undoManager)
            if let first = added.first { model.selectedJobUID = first }
        }
    }
}
