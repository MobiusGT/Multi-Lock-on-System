import MultiLockOnSystemKit
import SwiftUI

/// Something to know or to decide about a whole episode. The list shows it as a banner across the page. In the gallery of STT
/// Compare it is a low card beside the video, because a banner there takes height from the video (18k).
struct EpisodeNotice: Identifiable {
    struct Action: Identifiable {
        let title: String
        /// For the card.
        let shortTitle: String
        let help: String
        let run: @MainActor () -> Void

        var id: String { title }

        init(_ title: String, short: String? = nil, help: String, run: @escaping @MainActor () -> Void) {
            (self.title, shortTitle, self.help, self.run) = (title, short ?? title, help, run)
        }
    }

    /// Also the name of its probe.
    let id: String
    let symbol: String
    let title: String
    var shortTitle: String?
    var detail: String?
    let tone: StatusTone
    /// The main one comes last.
    let actions: [Action]
}

extension EpisodeNotice {
    /// Offers to combine lines that nearly repeat each other. `noun` is `cue` in a job and `row` in Sub Compare.
    static func nearDuplicates(
        _ found: [CueCombination], noun: String, isShowingLines: Bool, toggleLines: @escaping @MainActor () -> Void,
        combine: @escaping @MainActor () -> Void
    ) -> EpisodeNotice {
        let count = found.reduce(0) { $0 + $1.ids.count }
        return EpisodeNotice(
            id: "near-duplicates", symbol: "square.on.square", title: "\(count) near-duplicate \(noun)s", shortTitle: "\(count) near-duplicates",
            detail: "Combining them leaves \(found.count) \(found.count == 1 ? noun : noun + "s") with the cleaner text and the full time.",
            tone: .info,
            actions: [
                Action(
                    isShowingLines ? "Show All" : "Show \(noun.capitalized)s",
                    help: isShowingLines ? "Show every \(noun) again" : "List only the near-duplicate \(noun)s to check them first", run: toggleLines
                ),
                Action(
                    "Combine Near-Duplicates", short: "Combine",
                    help: "Combine each group of near-duplicates into one \(noun) (undo with ⌘Z). Locked \(noun)s and approved text stay as they are",
                    run: combine
                ),
            ]
        )
    }

    /// The opening and ending of the season that were put into the episode.
    static func seasonThemes(_ notice: SeasonThemeNotice, dismiss: @escaping @MainActor () -> Void, undo: @escaping @MainActor () -> Void) -> EpisodeNotice {
        let skipped = notice.skippedLocked
        return EpisodeNotice(
            id: "season-theme-applied", symbol: "music.note.list", title: notice.title,
            shortTitle: "Applied \(notice.songs.map(\.label).joined(separator: " and "))",
            detail: skipped > 0 ? "\(skipped) locked \(skipped == 1 ? "line" : "lines") stayed as \(skipped == 1 ? "it was" : "they were")." : nil,
            tone: .ready,
            actions: [
                Action("Dismiss", help: "Keep the lines and hide this message", run: dismiss),
                Action("Undo", help: "Bring back what OCR read there. Lines you changed since stay", run: undo),
            ]
        )
    }

    /// 19e-2: the lines that the noise rules of the show hid in a new episode.
    static func ignoredNoise(_ count: Int, dismiss: @escaping @MainActor () -> Void, show: @escaping @MainActor () -> Void) -> EpisodeNotice {
        let title = "Auto-ignored \(count) show noise \(count == 1 ? "line" : "lines")"
        return EpisodeNotice(
            id: "show-noise-ignored", symbol: "eye.slash", title: title, tone: .neutral,
            actions: [
                Action("Dismiss", help: "Hide this message. The lines stay ignored", run: dismiss),
                Action("Show", help: "List the ignored lines in Flagged Review, where Restore brings one back", run: show),
            ]
        )
    }

    /// 21l (S-176): clear report of what came in from an imported subtitle file, what review data was restored,
    /// and what could not be matched.
    static func subtitleImportSummary(
        _ summary: SubtitleImportSummary,
        needsVideo: Bool,
        attachVideo: @escaping @MainActor () -> Void,
        dismiss: @escaping @MainActor () -> Void
    ) -> EpisodeNotice {
        let hasWarnings = summary.unmatchedMetadataCount > 0 || summary.modifiedAnimatedKaraokeCount > 0
            || summary.droppedStaleTextApprovalsCount > 0 || summary.droppedStaleTimingApprovalsCount > 0
        var actions: [Action] = [
            Action("Dismiss", help: "Hide this import summary", run: dismiss)
        ]
        if needsVideo {
            actions.append(Action(
                "Attach Video…",
                short: "Attach Video",
                help: "Bind a video file to this episode for playback and Audio STT cross-checking",
                run: attachVideo
            ))
        }
        return EpisodeNotice(
            id: "subtitle-import-summary",
            symbol: hasWarnings ? "exclamationmark.bubble.fill" : "checkmark.circle.fill",
            title: summary.title,
            shortTitle: summary.shortTitle,
            detail: summary.detail,
            tone: hasWarnings ? .warning : .ready,
            actions: actions
        )
    }

    /// 20n-QA8: the speech on screen does not belong to the settings or the cues of now. It stays until somebody runs Stage 1.5 again.
    static func outdatedTranscript(retimedCues count: Int, failure: String? = nil, rerun: @escaping @MainActor () -> Void) -> EpisodeNotice {
        let moved = "\(count) \(count == 1 ? "cue was" : "cues were") moved, added, split or merged since."
        return EpisodeNotice(
            id: "transcript-outdated", symbol: "waveform.badge.exclamationmark", title: "This transcript is from an earlier version or other settings",
            shortTitle: "Outdated transcript", detail: failure.map(DiagnosticRedactor.redact) ?? (count > 0 ? moved : nil), tone: .warning,
            actions: [
                Action(
                    "Re-Run Speech to Text", short: "Re-Run",
                    help: "Transcribe the audio again. Your text, approvals, locks and times stay as they are", run: rerun
                )
            ]
        )
    }

    /// Asked once for each name of a series. Nothing changes until somebody chooses.
    static func nameSpelling(_ conflict: NameSpellingConflict, decide: @escaping @MainActor (NameSpellingDecision) -> Void) -> EpisodeNotice {
        EpisodeNotice(
            id: "name-spelling", symbol: "character.book.closed",
            title: "Subs use “\(conflict.inSubtitles)”, imported cast lists “\(conflict.listed)”",
            shortTitle: "“\(conflict.inSubtitles)” or “\(conflict.listed)”?",
            detail: "Found in \(conflict.lines) \(conflict.lines == 1 ? "line" : "lines"). Your choice counts for the whole series.",
            tone: .info,
            actions: [
                Action("Keep Both", help: "They are two different names. Change nothing and don’t ask again") { decide(.both) },
                Action(
                    "Use “\(conflict.listed)”",
                    help: "Change “\(conflict.inSubtitles)” to “\(conflict.listed)” in every episode of this series. Locked lines stay"
                ) { decide(.listed) },
                Action(
                    "Use “\(conflict.inSubtitles)”",
                    help: "Keep the spelling of the subtitles and change the Glossary and Character Sheet to it"
                ) { decide(.subtitles) },
            ]
        )
    }
}

/// A notice across the page, above the lines.
struct EpisodeNoticeBanner: View {
    let notice: EpisodeNotice

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        WrappingRow(spacing: Space.md) {
            HStack(spacing: Space.md) {
                Image(systemName: notice.symbol)
                    .font(.headline)
                    .foregroundStyle(notice.tone.foreground)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(notice.title)
                        .font(.headline)
                    if let detail = notice.detail {
                        Text(detail)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .fixedSize()
            }
            HStack(spacing: Space.sm) {
                ForEach(notice.actions.dropLast()) { Button($0.title, action: $0.run).help($0.help) }
                if let main = notice.actions.last {
                    Button(main.title, action: main.run)
                        .buttonStyle(.borderedProminent)
                        .help(main.help)
                }
            }
            .fixedSize()
            .rowTrailing()
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .background(notice.tone.fill, in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
    }
}

/// The notices of an episode in the editor of the gallery, between the text of the line and its buttons. One notice is one low
/// row. Of several, the first one shows, and a button brings out the others.
struct EpisodeNoticeCard: View {
    let notices: [EpisodeNotice]
    @State private var isExpanded = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
        VStack(alignment: .leading, spacing: Space.xs) {
            ForEach(isExpanded ? notices : Array(notices.prefix(1))) { notice in
                HStack(spacing: Space.xs) {
                    row(notice).gridProbe(notice.id, area: "", edge: "=\(notice.id)")
                    if notices.count > 1, notice.id == notices[0].id { expander }
                }
            }
        }
        .controlSize(.mini)
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background((notices.first?.tone ?? .info).fill, in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
        .kitMotion(.snappy, value: isExpanded)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("About this episode")
    }

    private var expander: some View {
        Button { isExpanded.toggle() } label: {
            HStack(spacing: 2) {
                if !isExpanded { Text("+\(notices.count - 1)").monospacedDigit() }
                Image(systemName: isExpanded ? "chevron.down" : "chevron.up")
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel(isExpanded ? "Show Fewer Notices" : "Show All Notices")
        .help(isExpanded ? "Show only the first notice" : "Show \(notices.count - 1) more about this episode")
    }

    /// As much of the wording as fits in one row.
    private func row(_ notice: EpisodeNotice) -> some View {
        ViewThatFits(in: .horizontal) {
            line(notice, title: notice.title, isShort: false)
            line(notice, title: notice.title, isShort: true)
            line(notice, title: notice.shortTitle ?? notice.title, isShort: true)
        }
        .help([notice.title, notice.detail].compactMap(\.self).joined(separator: ". "))
    }

    private func line(_ notice: EpisodeNotice, title: String, isShort: Bool) -> some View {
        HStack(spacing: Space.xs) {
            Image(systemName: notice.symbol)
                .foregroundStyle(notice.tone.foreground)
                .accessibilityHidden(true)
            Text(title)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: Space.xs)
            // Three choices with names in them are too wide for the card.
            if notice.actions.count > 2 {
                Menu("Choose") {
                    ForEach(notice.actions) { Button($0.title, action: $0.run).help($0.help) }
                }
                .fixedSize()
                .help("Choose the spelling for the whole series")
            } else {
                ForEach(notice.actions) { action in
                    Button(isShort ? action.shortTitle : action.title, action: action.run)
                        .fixedSize()
                        .accessibilityLabel(action.title)
                        .help(action.help)
                }
            }
        }
        .font(.caption.weight(.medium))
    }
}
