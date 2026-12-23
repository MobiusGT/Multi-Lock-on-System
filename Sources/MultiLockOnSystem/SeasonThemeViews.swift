import MultiLockOnSystemKit
import SwiftData
import SwiftUI

// MARK: - 18e Banners in STT Compare

/// What the season did to an episode, and what it asks about it: the opening and ending that were put in, and a name that the
/// subtitles and the cast spell differently.
struct SeriesNoticeBanners: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Query private var presets: [ShowPreset]
    let jobUID: UUID
    let cues: [SubtitleCue]

    @State private var conflicts: [NameSpellingConflict] = []

    var body: some View {
        VStack(spacing: 0) {
            if let notice = model.seasonThemeNotices[jobUID] {
                bar {
                    InlineBanner(
                        symbol: "music.note.list", title: notice.title,
                        detail: notice.skippedLocked > 0 ? Self.skipped(notice.skippedLocked) : nil, tone: .ready,
                        actionTitle: "Undo", actionHelp: "Bring back what OCR read there. Lines you changed since stay",
                        secondaryActionTitle: "Dismiss", secondaryActionHelp: "Keep the lines and hide this message"
                    ) {
                        model.seasonThemeNotices[jobUID] = nil
                    } action: {
                        // Works after other edits too, and ⌘Z then puts the song back.
                        model.removeAppliedSeasonThemes(from: jobUID, undoManager: undoManager)
                    }
                    .gridProbe("season-theme-applied", area: "page")
                }
            }
            if let conflict = conflicts.first, let presetUID = model.fetchJob(uid: jobUID).flatMap({ model.seriesPreset(for: $0) })?.uid {
                bar {
                    NameSpellingBanner(conflict: conflict) { decision in
                        model.settleName(conflict, as: decision, for: presetUID, undoManager: undoManager)
                        conflicts.removeFirst()
                    }
                    .gridProbe("name-spelling", area: "page")
                }
            }
        }
        .kitMotion(.gentle, value: conflicts)
        .kitMotion(.gentle, value: model.seasonThemeNotices[jobUID])
        .task(id: Key(jobUID: jobUID, revision: model.exportRevision, count: cues.count, names: presets.map(Names.init))) {
            // Typing starts this again, so it waits for a pause.
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            conflicts = model.nameConflicts(in: jobUID)
        }
    }

    /// The page's margins, with the same line below as the other banners.
    private func bar(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .padding(.horizontal, Space.margin)
            .padding(.vertical, Space.sm)
            .overlay(alignment: .bottom) { Divider() }
    }

    private static func skipped(_ count: Int) -> String {
        "\(count) locked \(count == 1 ? "line" : "lines") stayed as \(count == 1 ? "it was" : "they were")."
    }

    private struct Names: Equatable {
        let glossary: String
        let characters: String?
        let series: String?

        init(_ preset: ShowPreset) {
            (glossary, characters, series) = (preset.glossaryEntriesJSON, preset.characterSheetJSON, preset.seriesJSON)
        }
    }

    private struct Key: Equatable {
        let jobUID: UUID
        let revision: UInt64
        let count: Int
        let names: [Names]
    }
}

/// Asked once for each name of a series. Nothing changes until somebody chooses.
private struct NameSpellingBanner: View {
    let conflict: NameSpellingConflict
    let decide: (NameSpellingDecision) -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        WrappingRow(spacing: Space.md) {
            HStack(spacing: Space.md) {
                Image(systemName: "character.book.closed")
                    .font(.headline)
                    .foregroundStyle(StatusTone.info.foreground)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Subs use “\(conflict.inSubtitles)”, imported cast lists “\(conflict.listed)”")
                        .font(.headline)
                    Text("Found in \(conflict.lines) \(conflict.lines == 1 ? "line" : "lines"). Your choice counts for the whole series.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .fixedSize()
            }
            HStack(spacing: Space.sm) {
                Button("Keep Both") { decide(.both) }
                    .help("They are two different names. Change nothing and don’t ask again")
                Button("Use “\(conflict.listed)”") { decide(.listed) }
                    .help("Change “\(conflict.inSubtitles)” to “\(conflict.listed)” in every episode of this series. Locked lines stay")
                Button("Use “\(conflict.inSubtitles)”") { decide(.subtitles) }
                    .buttonStyle(.borderedProminent)
                    .help("Keep the spelling of the subtitles and change the Glossary and Character Sheet to it")
            }
            .fixedSize()
            .rowTrailing()
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .background(StatusTone.info.fill, in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
    }
}

// MARK: - 18e Apply Season OP/ED…

struct SeasonThemeSheetRequest: Identifiable, Equatable {
    let jobUID: UUID
    var id: UUID { jobUID }
}

/// Puts a clean opening or ending of the season into an episode by hand, for a song that was not found for certain or starts a
/// little earlier or later.
struct SeasonThemeSheetView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let request: SeasonThemeSheetRequest
    let undoManager: UndoManager?

    private struct Choice {
        var slot: ThemeSlot?
        var startMs = 0
    }

    @State private var matches: [SongSection: [SeasonThemeMatch]] = [:]
    @State private var choices: [SongSection: Choice] = [:]
    @State private var appliesThemes = true
    @State private var changesNothing = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack(spacing: Space.sm) {
                Label("Apply Season OP/ED", systemImage: "music.note.list")
                    .font(.headline)
                Spacer(minLength: Space.sm)
                InfoPopoverButton(
                    title: "Season OP/ED",
                    message: "The tagged opening and ending of one episode are the clean lines for every episode with the same song. Here you can put them in by hand and move the start.\n\nThe lines that OCR read of the song are replaced. Locked lines, signs and dialogue over the song stay. One ⌘Z brings everything back."
                )
            }
            .gridProbe("season-theme-header", area: "season-theme-sheet")

            ForEach([SongSection.op, .ed], id: \.self) { section in
                if let songs = matches[section], !songs.isEmpty { songRow(section, songs) }
            }

            Toggle("Auto-Apply Season OP/ED", isOn: $appliesThemes)
                .toggleStyle(.checkbox)
                .help("Do this for every new episode when the song is clearly there")
                .gridProbe("season-theme-auto", area: "season-theme-sheet")

            HStack(spacing: Space.sm) {
                if changesNothing {
                    Text("These lines are in place already.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .help("Close and change nothing")
                Button("Apply", action: apply)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .help("Put the chosen songs into this episode as one ⌘Z step")
            }
            .gridProbe("season-theme-footer", area: "season-theme-sheet")
        }
        .padding(Space.xl)
        .frame(width: LayoutMetric.sheetWide)
        .gridArea("season-theme-sheet")
        .onAppear(perform: load)
    }

    private func songRow(_ section: SongSection, _ songs: [SeasonThemeMatch]) -> some View {
        let choice = choices[section] ?? Choice()
        let match = songs.first { $0.id == choice.slot }
        return VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                Text(section == .op ? "Opening" : "Ending")
                    .font(.subheadline.weight(.semibold))
                if match != nil { status(match?.anchor) }
            }
            HStack(spacing: Space.md) {
                AdaptiveOptionPicker(
                    section == .op ? "Opening" : "Ending", options: songs.map { Optional($0.id) } + [nil],
                    selection: Binding { choice.slot } set: { select($0, section) },
                    help: "The song of this episode, and the episode its clean lines come from"
                ) { slot in
                    songs.first { $0.id == slot }.map { "\($0.label) from \($0.template.episodeLabel)" } ?? "None"
                }
                .labelsHidden()
                .fixedSize()
                if let match {
                    Text("\(match.template.lines.count) \(match.template.lines.count == 1 ? "line" : "lines")")
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Spacer(minLength: Space.sm)
                    startControl(section, choice)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .gridProbe("season-theme-\(section.rawValue)", area: "season-theme-sheet")
    }

    private func startControl(_ section: SongSection, _ choice: Choice) -> some View {
        HStack(spacing: Space.sm) {
            Text("Starts at")
                .font(.callout)
            Text(TheaterQCEngine.formatTenthsTimestamp(choice.startMs))
                .font(.callout.monospacedDigit())
                .accessibilityLabel("Start of the song")
            Stepper("Move the start by 0.1 seconds") {
                move(section, by: 100)
            } onDecrement: {
                move(section, by: -100)
            }
            .labelsHidden()
            .help("Move the whole song 0.1 seconds later or earlier")
            if let selected = model.selectedCueUID.flatMap({ model.fetchCue(uid: $0) }), selected.jobUID == request.jobUID {
                Button("Selected Line") { choices[section]?.startMs = selected.startMs }
                    .controlSize(.small)
                    .help("Start the song where the selected line starts")
            }
        }
        .fixedSize()
    }

    @ViewBuilder private func status(_ anchor: SeasonThemeAnchor?) -> some View {
        if let anchor, anchor.isCertain {
            StatusBadge(title: "Found", symbol: "checkmark.circle", tone: .ready)
                .help("The lyrics and their rhythm fit here")
        } else if anchor != nil {
            StatusBadge(title: "Check the Start", symbol: "questionmark.circle", tone: .warning)
                .help("This is only the most likely place")
        } else {
            StatusBadge(title: "Not Found", symbol: "exclamationmark.triangle", tone: .warning)
                .help("The song was not found in this episode. Set the start yourself")
        }
    }

    // MARK: Actions

    private var preset: ShowPreset? { model.fetchJob(uid: request.jobUID).flatMap { model.seriesPreset(for: $0) } }

    private func load() {
        guard let preset, let job = model.fetchJob(uid: request.jobUID) else { return }
        model.refreshSeasonThemes(of: preset)
        let series = preset.series
        appliesThemes = series.appliesThemes
        for section in [SongSection.op, .ed] {
            let songs = model.seasonThemeMatches(section, in: request.jobUID, everySong: true)
            matches[section] = songs
            let expected = model.themeAssignment(section, of: job, in: series)
            let likely = songs.max { $0.anchor?.confidence ?? 0 < $1.anchor?.confidence ?? 0 }
            let match: SeasonThemeMatch? = switch expected {
            case .slot(let slot): songs.first { $0.id == slot }
            case .none: nil
            case .unknown: likely?.anchor == nil ? nil : likely
            }
            // A song that is not there would land on the first line of the episode, so it is not chosen by itself.
            choices[section] = Choice(slot: match?.anchor == nil ? nil : match?.id, startMs: match?.anchor?.startMs ?? 0)
        }
    }

    private func select(_ slot: ThemeSlot?, _ section: SongSection) {
        changesNothing = false
        let match = matches[section]?.first { $0.id == slot }
        let selected = model.selectedCueUID.flatMap { model.fetchCue(uid: $0) }
        choices[section] = Choice(slot: slot, startMs: match?.anchor?.startMs ?? selected?.startMs ?? 0)
    }

    private func move(_ section: SongSection, by ms: Int) {
        changesNothing = false
        choices[section]?.startMs = max(0, (choices[section]?.startMs ?? 0) + ms)
    }

    private func apply() {
        guard let preset, let job = model.fetchJob(uid: request.jobUID) else { return dismiss() }
        let fileName = (job.sourcePath as NSString).lastPathComponent
        var series = preset.series
        series.appliesThemes = appliesThemes
        var songs: [(template: SeasonThemeTemplate, startMs: Int)] = []
        for section in [SongSection.op, .ed] {
            guard let choice = choices[section], let match = matches[section]?.first(where: { $0.id == choice.slot }) else { continue }
            songs.append((match.template, choice.startMs))
            // Another song than the list expects is this episode's song from now on.
            if model.themeAssignment(section, of: job, in: series).slot != match.id {
                series.choose(match.id.number, for: section, fileName: fileName)
            }
        }
        var notice: SeasonThemeNotice?
        model.inOneUndoStep(undoManager) {
            model.updatePresetSeries(series, for: preset.uid, actionName: "Season OP/ED", undoManager: undoManager)
            notice = model.applySeasonThemes(songs, to: request.jobUID, undoManager: undoManager)
        }
        if notice == nil, !songs.isEmpty { changesNothing = true } else { dismiss() }
    }
}
