import Foundation
import MultiLockOnSystemKit
import SwiftData

struct ThemeLyricsRequest: Identifiable {
    let id: UUID
    let presetID: UUID?
    let destination: String
    var series: ShowSeries
    var assigned: [SongSection: ThemeAssignment]
    let local: [String: ThemeLyrics]
    let initial: ThemeSlot

    func lyrics(_ slot: ThemeSlot) -> ThemeLyrics {
        if presetID == nil { return local[slot.section.rawValue] ?? ThemeLyrics() }
        return series.themes[slot]?.lyrics ?? ThemeLyrics()
    }
}

struct ThemeLyricsNotice {
    let slot: ThemeSlot
    let before: [UUID: CueEditState]
    let after: [UUID: String]
    let skipped: Int

    var title: String {
        "Fixed \(after.count) \(slot.title) \(after.count == 1 ? "line" : "lines") from lyrics" +
            (skipped == 0 ? "" : " · \(skipped) skipped (uncertain/locked)")
    }
}

extension AppModel {
    func openThemeLyrics(for jobID: UUID, section: SongSection) {
        guard flushPendingCueEdits(), savePresetDrafts(), let job = fetchJob(uid: jobID) else { return }
        let preset = seriesPreset(for: job), series = preset?.series ?? .empty
        let assigned = [SongSection.op, .ed].reduce(into: [SongSection: ThemeAssignment]()) {
            $0[$1] = themeAssignment($1, of: job, in: series)
        }
        let active = section == .none ? SongSection.op : section
        themeLyricsSheet = ThemeLyricsRequest(
            id: jobID, presetID: preset?.uid, destination: preset?.name ?? "This episode only", series: series,
            assigned: assigned, local: job.localLyrics, initial: assigned[active]?.slot ?? ThemeSlot(active, 1)
        )
    }

    /// Merge only edited slots into the latest season. An episode copy is removed only after explicit promotion.
    func saveThemeLyrics(
        _ drafts: [ThemeSlot: ThemeLyrics], request: ThemeLyricsRequest, promoting: Set<ThemeSlot> = [],
        choosing: ThemeSlot? = nil
    ) -> Bool {
        guard let job = fetchJob(uid: request.id) else { return false }
        let preset = seriesPreset(for: job)
        guard preset?.uid == request.presetID else { return false }
        if let preset {
            var series = preset.series
            if let choosing {
                guard themeAssignment(choosing.section, of: job, in: series) == .unknown else { return false }
                series.choose(choosing.number, for: choosing.section, fileName: (job.sourcePath as NSString).lastPathComponent)
            }
            for (slot, lyrics) in drafts {
                let current = series.themes[slot], expected = request.series.themes[slot]
                guard current == expected || (current?.title == (expected?.title ?? slot.title) && current?.lyrics == lyrics) else { return false }
                series.themes.setLyrics(lyrics, for: slot)
            }
            preset.series = series
            for slot in promoting where drafts[slot] != nil { job.localLyrics[slot.section.rawValue] = nil }
        } else {
            for (slot, lyrics) in drafts {
                job.localLyrics[slot.section.rawValue] = lyrics.isEmpty ? nil : lyrics
            }
        }
        do {
            try container.mainContext.save()
            seasonMemoryRevision &+= 1
            return true
        } catch {
            container.mainContext.rollback()
            extractionErrorMessage = error.localizedDescription
            return false
        }
    }

    func holdThemeLyrics(_ lyrics: ThemeLyrics, for slot: ThemeSlot, preset: ShowPreset, undoManager: UndoManager?) {
        let key = PresetDrafts.Key.lyrics(slot, in: preset)
        guard lyrics != (preset.series.themes[slot]?.lyrics ?? ThemeLyrics()) else { return presetDrafts.drop(key) }
        presetDrafts.hold(key) { [weak self, weak undoManager] in
            var series = preset.series
            series.themes.setLyrics(lyrics, for: slot)
            self?.updatePresetSeries(series, for: preset.uid, actionName: "Edit \(slot.title) Lyrics", undoManager: undoManager)
        }
    }

    private func lyricCues(_ jobID: UUID, section: SongSection) -> [ThemeLyricCue] {
        fetchCues(for: jobID).filter { !$0.isNoise && !$0.isSign && $0.song.section == section }.map { cue in
            ThemeLyricCue(
                SeasonThemeCue(id: cue.uid, startMs: cue.startMs, endMs: cue.endMs, text: cue.editedText,
                               isDualSpeaker: cue.isDualSpeaker, song: cue.song, locks: cue.cueLocks),
                original: cue.sttOriginal, romanized: cue.sttRomanized
            )
        }.sorted { ($0.cue.startMs, $0.cue.id) < ($1.cue.startMs, $1.cue.id) }
    }

    @discardableResult
    func fixThemeLyrics(_ slot: ThemeSlot, in jobID: UUID, undoManager: UndoManager?) async throws -> ThemeLyricsNotice? {
        guard flushPendingCueEdits(), let job = fetchJob(uid: jobID) else { return nil }
        let preset = seriesPreset(for: job), series = preset?.series ?? .empty
        let assignment = themeAssignment(slot.section, of: job, in: series)
        guard assignment.slot == slot else { return nil }
        let lyrics = preset == nil ? job.localLyrics[slot.section.rawValue] : series.themes[slot]?.lyrics
        guard let lyrics, !lyrics.isEmpty else { return nil }
        let cues = lyricCues(jobID, section: slot.section)
        let launch = workerSync.makeLaunchConfiguration(uvPath: nil)
        let plan = try await SeasonThemeTemplateEngine.lyricPlan(lyrics, slot: slot, assignment: assignment, cues: cues) { payload in
            guard let launch else { return nil }
            return try await WorkerProcessClient.alignKaraoke(payload, launch: launch, deadline: .now() + .seconds(30))
        }
        try Task.checkCancellation()
        // A lock, new tag, different assignment or intervening edit invalidates the whole result.
        guard let current = fetchJob(uid: jobID), seriesPreset(for: current)?.uid == preset?.uid,
              themeAssignment(slot.section, of: current, in: preset?.series ?? .empty) == assignment,
              (preset == nil ? current.localLyrics[slot.section.rawValue] : preset?.series.themes[slot]?.lyrics) == lyrics,
              cues == lyricCues(jobID, section: slot.section) else { return nil }
        let name = "Auto-Fix \(slot.title) Subs"
        var notice: ThemeLyricsNotice?
        inOneUndoStep(undoManager) {
            var before: [UUID: CueEditState] = [:]
            var appliedChanges: [UUID: String] = [:]
            var skippedKaraoke = 0
            // 21m: Automatic lyric sync must never overwrite cues that already carry saved karaoke timing/effects.
            let eligibleIDs = Set(plan.changes.keys.filter { uid in
                guard let cue = fetchCue(uid: uid) else { return false }
                if cue.karaoke != nil, cue.editedText != plan.changes[uid] {
                    skippedKaraoke += 1
                    return false
                }
                return true
            })
            let result = changeCues(eligibleIDs, name: name, undoManager: undoManager) { cue in
                guard let text = plan.changes[cue.uid] else { return }
                before[cue.uid] = CueEditState(cue)
                cue.editedText = text
                cue.userModifiedText = true
                appliedChanges[cue.uid] = text
            }
            guard result.changed == eligibleIDs.count else { return }
            let applied = ThemeLyricsNotice(slot: slot, before: before, after: appliedChanges, skipped: plan.skipped + skippedKaraoke)
            if !before.isEmpty {
                setLyricsNotice(applied, jobID: jobID, undoManager: undoManager)
                undoManager?.setActionName(name)
            }
            notice = applied
            lastBatchSkippedLockedCount = plan.locked
        }
        return notice
    }

    private func setLyricsNotice(_ notice: ThemeLyricsNotice?, jobID: UUID, undoManager: UndoManager?) {
        let old = themeLyricsNotices[jobID]
        themeLyricsNotices[jobID] = notice
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.setLyricsNotice(old, jobID: jobID, undoManager: undoManager)
        }
    }

    /// The notice may outlive other edits. Undo only the text that still matches our change.
    func undoThemeLyrics(in jobID: UUID, undoManager: UndoManager?) {
        guard let notice = themeLyricsNotices[jobID] else { return }
        let name = "Undo \(notice.slot.title) Lyrics"
        inOneUndoStep(undoManager) {
            _ = changeCues(Set(notice.before.keys), name: name, undoManager: undoManager) { cue in
                guard let previous = notice.before[cue.uid]?.record, cue.jobUID == jobID, !cue.isSign, !cue.isNoise,
                      cue.song == previous.song, cue.editedText == notice.after[cue.uid] else { return }
                cue.editedText = previous.editedText
                cue.userModifiedText = previous.userModifiedText
            }
            setLyricsNotice(nil, jobID: jobID, undoManager: undoManager)
            undoManager?.setActionName(name)
        }
    }
}

extension PresetDrafts.Key {
    static func lyrics(_ slot: ThemeSlot, in preset: ShowPreset) -> Self {
        Self(presetUID: preset.uid, field: "lyrics-\(slot.title)")
    }
}
