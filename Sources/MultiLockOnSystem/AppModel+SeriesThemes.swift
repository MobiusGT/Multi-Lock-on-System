import AppKit
import Foundation
import MultiLockOnSystemKit
import SwiftData

/// 18e: songs of the season that went into an episode, for the banner in STT Compare and its **Undo**.
struct SeasonThemeNotice: Equatable {
    struct Song: Equatable {
        /// `OP1`, or `OP` while the season has one opening.
        let label: String
        /// `Ep 1`, where the clean lines come from.
        let source: String
        let startMs: Int
    }

    let songs: [Song]
    let skippedLocked: Int
    let before: [UUID: CueEditState]
    let after: [UUID: CueEditState]

    /// `Applied OP1 from Ep 1 at 01:42`
    var title: String {
        var last: String?
        let parts = songs.map { song in
            defer { last = song.source }
            return "\(song.label)\(song.source == last ? "" : " from \(song.source)") at \(SeasonSongCopy.time(song.startMs))"
        }
        return "Applied \(parts.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))))"
    }
}

/// 18e: a saved song and where it starts in another episode.
struct SeasonThemeMatch: Equatable, Identifiable {
    let template: SeasonThemeTemplate
    let label: String
    /// Nil when the song was not found there.
    let anchor: SeasonThemeAnchor?

    var id: ThemeSlot { template.slot }
}

extension AppModel {
    // MARK: - Episode

    /// The Show Preset an episode was given. Unlike `resolvedPreset(for:)` it never falls back to another one, so songs and names
    /// do not end up in the wrong show.
    func seriesPreset(for job: ExtractionJob) -> ShowPreset? {
        let presets = fetchPresets()
        return presets.first { $0.uid == job.presetUID } ?? presets.first { $0.name == job.presetName }
    }

    /// Every episode of a Show Preset.
    func seriesJobs(of preset: ShowPreset) -> [ExtractionJob] {
        fetchJobs().filter { seriesPreset(for: $0)?.uid == preset.uid }
    }

    func seriesEpisodeNumber(of job: ExtractionJob, in series: ShowSeries) -> Int? {
        let known = series.episode(atPath: job.sourcePath)
        return known.map(\.number) ?? EpisodeNumberParser.number(in: (job.sourcePath as NSString).lastPathComponent)
    }

    /// Which opening or ending an episode has, from a person's choice or MyAnimeList's episodes.
    func themeAssignment(_ section: SongSection, of job: ExtractionJob, in series: ShowSeries) -> ThemeAssignment {
        series.theme(
            section, fileName: (job.sourcePath as NSString).lastPathComponent, episode: seriesEpisodeNumber(of: job, in: series)
        )
    }

    /// Signs and noise over a song are not its lyrics.
    func themeCues(of jobUID: UUID) -> [SeasonThemeCue] {
        fetchCues(for: jobUID).filter { !$0.isNoise && !$0.isSign }.map { cue in
            SeasonThemeCue(
                id: cue.uid, startMs: cue.startMs, endMs: cue.endMs, text: cue.editedText, secondaryText: cue.secondaryText,
                isDualSpeaker: cue.isDualSpeaker, honorificsJSON: cue.sttHonorificsJSON, song: cue.song,
                zone: ZoneKind(rawValue: cue.zoneRaw) ?? .bottom, isItalic: cue.isItalic, bounds: cue.typesetBounds, locks: cue.cueLocks
            )
        }
    }

    func durationMs(of job: ExtractionJob) -> Int { Int((job.durationSeconds * 1_000).rounded()) }

    /// Asks macOS for a word in the language that the lines are written in.
    func dictionaryCheck(for lines: [String]) -> (String) -> Bool { dictionaryCheck(language: writtenLanguage(of: lines)) }

    func writtenLanguage(of lines: [String]) -> String {
        GlossarySpellcheckSupport.language(of: lines, among: NSSpellChecker.shared.availableLanguages)
    }

    func dictionaryCheck(language: String) -> (String) -> Bool {
        let checker = NSSpellChecker.shared
        return { word in
            checker.checkSpelling(of: word, startingAt: 0, language: language, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil)
                .location == NSNotFound
        }
    }

    // MARK: - Save

    /// Saves the tagged opening and ending of an episode for the rest of the season, after every change of a tag. The first
    /// episode with a song stays its source, unless another one has more lines of it. A song whose tags are gone goes too, or
    /// comes from the next episode that has it.
    func syncSeasonThemes(with jobUID: UUID) {
        guard let job = fetchJob(uid: jobUID), let preset = seriesPreset(for: job) else { return }
        var series = preset.series
        let cues = themeCues(of: jobUID)
        for section in [SongSection.op, .ed] {
            let template = savedTheme(section, of: job, cues: cues, in: series)
            for old in series.templates where old.slot.section == section && old.episodeID == jobUID && old.slot != template?.slot {
                // 21m: Automatic lyric sync never removes or overwrites an explicitly saved song or saved karaoke bundle.
                if old.isExplicitlySaved == true || series.karaokeBundle(old.slot) != nil { continue }
                series.setTemplate(nil, for: old.slot)
                let others = seriesJobs(of: preset).filter { $0.uid != jobUID }.compactMap { other in
                    savedTheme(section, of: other, cues: themeCues(of: other.uid), in: series)
                }
                series.setTemplate(others.filter { $0.slot == old.slot }.max { $0.lines.count < $1.lines.count }, for: old.slot)
            }
            guard let template else { continue }
            let saved = series.template(template.slot)
            // 21m: Automatic lyric sync must never overwrite explicitly saved songs or saved karaoke timing/effects.
            if saved?.isExplicitlySaved == true || series.karaokeBundle(template.slot) != nil { continue }
            if saved == nil || saved?.episodeID == jobUID || template.lines.count > saved?.lines.count ?? 0 {
                series.replaceTemplate(with: template)
            }
        }
        saveSeries(series, of: preset)
    }

    /// Reads the saved songs from their episodes again, so a lyric that was corrected later is right everywhere.
    func refreshSeasonThemes(of preset: ShowPreset) {
        var series = preset.series
        for template in series.templates {
            // 21m: Never overwrite an explicitly saved song or a slot with saved karaoke timing/effects during auto-refresh.
            if template.isExplicitlySaved == true || series.karaokeBundle(template.slot) != nil { continue }
            guard let job = fetchJob(uid: template.episodeID),
                  let lines = SeasonThemeTemplateEngine.lines(of: template.slot.section, in: themeCues(of: job.uid)) else { continue }
            var fresh = template
            fresh.lines = lines
            fresh.episodeTitle = job.title
            fresh.episodeNumber = seriesEpisodeNumber(of: job, in: series)
            series.replaceTemplate(with: fresh)
        }
        saveSeries(series, of: preset)
    }

    /// The tags are what a person undoes, and the season follows them. So this is no undo step of its own.
    private func saveSeries(_ series: ShowSeries, of preset: ShowPreset) {
        guard series != preset.series else { return }
        preset.series = series
        try? container.mainContext.save()
        seasonMemoryRevision &+= 1
    }

    private func savedTheme(
        _ section: SongSection, of job: ExtractionJob, cues: [SeasonThemeCue], in series: ShowSeries
    ) -> SeasonThemeTemplate? {
        guard let lines = SeasonThemeTemplateEngine.lines(of: section, in: cues) else { return nil }
        let slot: ThemeSlot
        switch themeAssignment(section, of: job, in: series) {
        case .none: return nil
        case .slot(let known): slot = known
        case .unknown:
            // The same words are the same song. Otherwise it takes the first number without lines.
            let templates = series.templates.filter { $0.slot.section == section }
            let same = templates.first { $0.episodeID == job.uid || SeasonThemeTemplateEngine.anchor(of: $0, in: cues)?.isCertain == true }
            let taken = Set(templates.map(\.slot.number))
            guard let number = same?.slot.number ?? series.slotNumbers(section).first(where: { !taken.contains($0) }) else { return nil }
            slot = ThemeSlot(section, number)
        }
        return SeasonThemeTemplate(
            slot: slot, episodeID: job.uid, episodeTitle: job.title, episodeNumber: seriesEpisodeNumber(of: job, in: series), lines: lines
        )
    }

    // MARK: - Find

    /// Saved songs that an episode can have, and where they start in it. Songs that belong to other episodes are left out,
    /// unless `everySong` asks for them.
    func seasonThemeMatches(_ section: SongSection, in jobUID: UUID, everySong: Bool = false) -> [SeasonThemeMatch] {
        guard let job = fetchJob(uid: jobUID), let preset = seriesPreset(for: job) else { return [] }
        let series = preset.series, assignment = themeAssignment(section, of: job, in: series)
        let templates = series.templates.filter { template in
            guard template.slot.section == section, template.episodeID != jobUID else { return false }
            return switch assignment {
            case _ where everySong: true
            case .none: false
            case .unknown: true
            case .slot(let slot): template.slot == slot
            }
        }
        guard !templates.isEmpty else { return [] }
        let cues = themeCues(of: jobUID), duration = durationMs(of: job)
        return templates.map {
            SeasonThemeMatch(
                template: $0, label: series.label($0.slot),
                anchor: SeasonThemeTemplateEngine.anchor(of: $0, in: cues, durationMs: duration)
            )
        }
    }

    /// Whether the season has a clean opening or ending from another episode.
    func hasSeasonThemes(for jobUID: UUID) -> Bool {
        _ = seasonMemoryRevision
        guard let preset = fetchJob(uid: jobUID).flatMap({ seriesPreset(for: $0) }), preset.seriesJSON != nil else { return false }
        return preset.series.templates.contains { $0.episodeID != jobUID }
    }

    // MARK: - Apply

    /// Puts the season's opening and ending into an episode that was just extracted, when it is certain where they start. An
    /// episode that skips its opening stays as it is, and so does a song that somebody tagged by hand.
    @discardableResult
    func autoApplySeasonThemes(to jobUID: UUID) -> SeasonThemeNotice? {
        guard let job = fetchJob(uid: jobUID), let preset = seriesPreset(for: job) else { return nil }
        let series = preset.series
        guard series.appliesThemes, series.templates.contains(where: { $0.episodeID != jobUID }) else { return nil }
        refreshSeasonThemes(of: preset)
        let cues = themeCues(of: jobUID)
        let matches = [SongSection.op, .ed].compactMap { section -> SeasonThemeMatch? in
            let match = seasonThemeMatches(section, in: jobUID).filter { $0.anchor?.isCertain == true }
                .max { $0.anchor?.confidence ?? 0 < $1.anchor?.confidence ?? 0 }
            // Lines that are there from an earlier run may be replaced again.
            let lyrics = Set(match?.template.lines.map(\.text) ?? [])
            return cues.contains { $0.song.section == section && !lyrics.contains($0.text) } ? nil : match
        }
        return applySeasonThemes(
            matches.compactMap { match in match.anchor.map { (match.template, $0.startMs) } }, to: jobUID, undoManager: mainUndoManager
        )
    }

    /// Replaces what OCR read of a song with the clean lines of the season, as one `⌘Z` step. Locked cues, signs and dialogue over
    /// the song stay. Returns nil when that changes nothing.
    @discardableResult
    func applySeasonThemes(
        _ songs: [(template: SeasonThemeTemplate, startMs: Int)], to jobUID: UUID, undoManager: UndoManager?
    ) -> SeasonThemeNotice? {
        guard !songs.isEmpty, flushPendingCueEdits(), let job = fetchJob(uid: jobUID), let preset = seriesPreset(for: job) else { return nil }
        let series = preset.series, cues = fetchCues(for: jobUID)
        let previous = CueBatchState(job, cues: cues, selection: selectedCueUID)
        let isKnownWord = dictionaryCheck(for: cues.map(\.editedText))
        var applied: [SeasonThemeNotice.Song] = [], skippedLocked = 0
        for (template, startMs) in songs {
            let plan = SeasonThemeTemplateEngine.plan(
                template, startMs: startMs, cues: themeCues(of: jobUID), durationMs: durationMs(of: job), isKnownWord: isKnownWord
            )
            skippedLocked += plan.skippedLocked
            guard !plan.isEmpty else { continue }
            let first = install(plan, in: jobUID)
            if let selected = selectedCueUID, plan.removals.contains(selected) { selectedCueUID = first }
            applied.append(.init(label: series.label(template.slot), source: template.episodeLabel, startMs: startMs))
        }
        lastBatchSkippedLockedCount = skippedLocked
        guard !applied.isEmpty else { return nil }
        reindexCues(for: jobUID)

        let name = "Apply Season \(applied.map(\.label).joined(separator: " and "))"
        var notice: SeasonThemeNotice?
        inOneUndoStep(undoManager) {
            guard finishCueBatch(previous, name: name, manager: undoManager) else { return }
            let current = Dictionary(fetchCues(for: jobUID).map { ($0.uid, CueEditState($0)) }, uniquingKeysWith: { first, _ in first })
            let new = SeasonThemeNotice(
                songs: applied, skippedLocked: skippedLocked,
                before: previous.cues.filter { current[$0.key] != $0.value }, after: current.filter { previous.cues[$0.key] != $0.value }
            )
            setSeasonThemeNotice(new, for: jobUID, undoManager: undoManager)
            undoManager?.setActionName(name)
            notice = new
        }
        return notice
    }

    /// Returns the first line of the song.
    private func install(_ plan: SeasonThemePlan, in jobUID: UUID) -> UUID? {
        let context = container.mainContext
        let live = Dictionary(fetchCues(for: jobUID).map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
        for id in plan.removals { if let cue = live[id] { context.delete(cue) } }
        var first: UUID?
        for placed in plan.lines {
            let line = placed.line, cue: SubtitleCue
            if let known = placed.cueID.flatMap({ live[$0] }) {
                cue = known
            } else {
                cue = SubtitleCue(
                    jobUID: jobUID, index: 0, startMs: placed.startMs, endMs: placed.endMs, engineAText: "", engineBText: "", editedText: line.text
                )
                context.insert(cue)
            }
            (cue.startMs, cue.endMs) = (placed.startMs, placed.endMs)
            (cue.editedText, cue.secondaryText, cue.isDualSpeaker) = (line.text, line.secondaryText, line.isDualSpeaker)
            (cue.song, cue.zoneRaw, cue.isItalic) = (line.song, line.zone.rawValue, line.isItalic)
            cue.sttHonorificsJSON = line.honorificsJSON
            cue.typesetBounds = line.bounds
            // These lines were checked in the episode they come from.
            (cue.flagReasonsRaw, cue.isVerified, cue.isMissingLineProbe, cue.isTextClipped) = ("", true, false, false)
            (cue.hasLowTimingConfidence, cue.timingWarningReason) = (false, nil)
            (cue.userModifiedText, cue.userModifiedTiming) = (true, true)
            if first == nil { first = cue.uid }
        }
        return first
    }

    // MARK: - Banner

    private func setSeasonThemeNotice(_ notice: SeasonThemeNotice?, for jobUID: UUID, undoManager: UndoManager?) {
        let previous = seasonThemeNotices[jobUID]
        seasonThemeNotices[jobUID] = notice
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.setSeasonThemeNotice(previous, for: jobUID, undoManager: undoManager)
        }
    }

    /// **Undo** in the banner, also after other edits. What OCR read comes back, and `⌘Z` brings the song back. Lines that were
    /// changed since stay.
    @discardableResult
    func removeAppliedSeasonThemes(from jobUID: UUID, undoManager: UndoManager?) -> Bool {
        guard let notice = seasonThemeNotices[jobUID], flushPendingCueEdits(), let job = fetchJob(uid: jobUID) else { return false }
        let cues = fetchCues(for: jobUID)
        let previous = CueBatchState(job, cues: cues, selection: selectedCueUID)
        let live = Dictionary(cues.map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
        func isAsApplied(_ cue: SubtitleCue) -> Bool {
            // A line that the song had replaced and that is back again is somebody's as well.
            guard let state = notice.after[cue.uid] else { return false }
            return cue.cueLocks.permits(structural: true) && CueEditState(cue).isUnchanged(from: state)
        }
        for id in notice.after.keys where notice.before[id] == nil {
            if let cue = live[id], isAsApplied(cue) { container.mainContext.delete(cue) }
        }
        for (id, state) in notice.before {
            if let cue = live[id] {
                if isAsApplied(cue) { state.install(on: cue) }
            } else if notice.after[id] == nil {
                container.mainContext.insert(state.makeCue())
            }
        }
        reindexCues(for: jobUID)
        if let selected = selectedCueUID, live[selected] != nil, fetchCue(uid: selected) == nil {
            selectedCueUID = fetchCues(for: jobUID).min { $0.index < $1.index }?.uid
        }
        let name = "Remove Season \(notice.songs.map(\.label).joined(separator: " and "))"
        var isDone = false
        inOneUndoStep(undoManager) {
            isDone = finishCueBatch(previous, name: name, manager: undoManager)
            guard isDone else { return }
            setSeasonThemeNotice(nil, for: jobUID, undoManager: undoManager)
            undoManager?.setActionName(name)
        }
        return isDone
    }
}
