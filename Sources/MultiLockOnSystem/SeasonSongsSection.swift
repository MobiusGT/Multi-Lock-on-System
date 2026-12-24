import MultiLockOnSystemKit
import SwiftUI

/// 17d: the OP and ED ranges people marked, in the Season panel. Applying one to another episode is always a choice
/// made here, one episode at a time.
struct SeasonSongsSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    /// The season's episodes, in queue order.
    let jobs: [ExtractionJob]
    @State private var isExpanded = true
    @State private var result: String?

    var body: some View {
        let marks = seasonMarks
        FullRowDisclosure(
            "Season OP / ED",
            collapsedTitle: marks.isEmpty ? "Season OP / ED (None)" : "Season OP / ED (\(marks.count))",
            help: "OP and ED ranges marked in Theater QC, Flagged Review, Sub Review or Sub Compare",
            isExpanded: $isExpanded
        ) {
            VStack(alignment: .leading, spacing: Space.sm) {
                if marks.isEmpty {
                    Text("No OP or ED marked yet. Set the start and end from OP / ED in Theater QC, or select the lyrics and choose Mark Selected as OP in the Cue menu.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(marks) { row($0) }
                if let result {
                    Label(result, systemImage: "checkmark.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, Space.xs)
        }
    }

    /// One season can span several Show Presets.
    private var seasonMarks: [SeasonSongMark] {
        var seen: Set<UUID> = []
        return jobs.flatMap { model.seasonSongMarks(for: .job($0.uid)).marks }.filter { seen.insert($0.id).inserted }
    }

    private func row(_ mark: SeasonSongMark) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
        let title = mark.kind.shortTitle
        let canJump = jobs.contains { $0.uid == mark.episodeID } || model.subCompareSessionID == mark.episodeID
        return WrappingRow(spacing: Space.sm) {
            StatusBadge(title: "\(title) \(SeasonSongCopy.range(mark))", symbol: "music.note",
                        tone: mark.kind == .opening ? .opening : .ending)
                .fixedSize()
            Text("\(SeasonSongCopy.time(mark.durationMs)) long · \(mark.lines.count == 1 ? "1 lyric line" : "\(mark.lines.count) lyric lines")")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
            Text(mark.episodeTitle)
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)
                .help("Marked in \(mark.episodeTitle)")
            Button("Jump to \(title)", systemImage: "arrow.right.circle") { model.jumpToSeasonSong(mark) }
                .controlSize(.small)
                .fixedSize()
                .disabled(!canJump)
                .help(canJump ? "Open \(mark.episodeTitle) at its \(title)" : "This episode is no longer in the queue")
            Menu("Apply Season \(title)") {
                ForEach(jobs.filter { $0.uid != mark.episodeID }, id: \.uid) { job in
                    Button(job.title) {
                        result = "\(job.title): \(model.applySeasonSong(mark, toJob: job.uid, undoManager: undoManager))"
                        model.refreshSeasonConsistency()
                    }
                }
            }
            .menuStyle(.button)
            .controlSize(.small)
            .fixedSize()
            .disabled(!jobs.contains { $0.uid != mark.episodeID })
            .help("Set the \(title) chapter of an episode you choose, correct its lyrics and add missing lines. Locked cues stay as they are. ⌘Z undoes it")
        }
        .padding(Space.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.card, in: shape)
        .overlay { shape.strokeBorder(Surface.hairline, lineWidth: 1) }
        .accessibilityElement(children: .contain)
    }
}

/// **Mark Selected as OP** and **Mark Selected as ED**, for row menus and context menus.
struct MarkSongButtons: View {
    let mark: (OPEDKind) -> Void

    var body: some View {
        ForEach(OPEDKind.allCases) { kind in
            Button(SeasonSongCopy.markSelected(kind)) { mark(kind) }
        }
    }
}

/// Confirms a mark over the page for a moment.
struct SeasonSongNotice: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            if let notice = model.seasonSongNotice {
                Label(notice, systemImage: "music.note")
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, Space.lg)
                    .padding(.vertical, Space.sm)
                    .kitGlassPill()
                    .kitGlassTransition()
                    .padding(Space.lg)
                    .accessibilityAddTraits(.updatesFrequently)
                    .task(id: notice) {
                        try? await Task.sleep(for: .seconds(3))
                        if !Task.isCancelled { model.seasonSongNotice = nil }
                    }
            }
        }
        .kitGlassContainer(spacing: Space.sm)
        .kitMotion(.smooth, value: model.seasonSongNotice)
        .allowsHitTesting(false)
    }
}
