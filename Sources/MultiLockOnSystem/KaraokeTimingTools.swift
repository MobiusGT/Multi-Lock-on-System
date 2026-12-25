import AppKit
import MultiLockOnSystemKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 19i Lines of karaoke that change without losing their timing

extension AppModel {
    /// Cuts a line of karaoke in front of a syllable. Both lines keep the duration of every syllable.
    @discardableResult
    func splitKaraokeLine(_ uid: UUID, beforeSyllable index: Int, undoManager: UndoManager? = nil) -> UUID? {
        guard flushPendingCueEdits(), let cue = fetchCue(uid: uid) else { return nil }
        guard cue.cueLocks.permits(structural: true) else {
            lastBatchSkippedLockedCount = 1
            reportTool("Line locked", on: [uid])
            return nil
        }
        guard let karaoke = cue.karaoke, karaoke.fits(cue.editedText), let halves = karaoke.split(beforeSyllable: index), cue.startMs + halves.offsetMs < cue.endMs else {
            reportTool("This line can't be split there", on: [uid])
            return nil
        }
        let cut = cue.startMs + halves.offsetMs, timeline = episodeFrames(of: cue.jobUID).timeline
        let preview = CueSplitPreview(
            originalCue: .init(id: uid, startMs: cue.startMs, endMs: cue.endMs, text: cue.editedText, locks: cue.cueLocks),
            firstHalf: .init(startMs: cue.startMs, endMs: cut, text: halves.first.text), secondHalf: .init(startMs: cut, endMs: cue.endMs, text: halves.second.text)
        )
        return applyIntelligentCueSplit(preview, forJob: cue.jobUID, undoManager: undoManager) { first, second in
            second.song = first.song
            (first.karaoke, second.karaoke) = (halves.first, halves.second)
            for half in [first, second] { half.setTimes(half.startMs...half.endMs, in: timeline, movesSyllables: true) }
        }
    }

    /// The next sung line that belongs to the same song and place. Nil after a long pause.
    func nextKaraokeLine(after cue: SubtitleCue) -> SubtitleCue? {
        fetchCues(for: cue.jobUID)
            .filter { $0.uid != cue.uid && !$0.isNoise && !$0.isSign && $0.startMs > cue.startMs && $0.song.section == cue.song.section && $0.zoneRaw == cue.zoneRaw && $0.karaoke?.fits($0.editedText) == true }
            .min { ($0.startMs, $0.index) < ($1.startMs, $1.index) }
            .flatMap { $0.startMs - cue.endMs <= 10_000 ? $0 : nil }
    }

    /// Makes one line of this one and the next. Every syllable stays at its moment, and the pause between them is kept.
    @discardableResult
    func mergeKaraokeLine(_ uid: UUID, undoManager: UndoManager? = nil) -> Bool {
        lastBatchSkippedLockedCount = 0
        guard flushPendingCueEdits(), let cue = fetchCue(uid: uid), let job = fetchJob(uid: cue.jobUID) else { return false }
        guard let karaoke = cue.karaoke, karaoke.fits(cue.editedText), let next = nextKaraokeLine(after: cue), let other = next.karaoke else {
            reportTool("No karaoke line close after this one", on: [uid])
            return false
        }
        guard cue.cueLocks.permits(structural: true), next.cueLocks.permits(structural: true) else {
            lastBatchSkippedLockedCount = 1
            reportTool("Line locked", on: [uid])
            return false
        }
        guard let merged = karaoke.merged(with: other, offsetMs: next.startMs - cue.startMs) else {
            reportTool("The next line starts before this one is sung", on: [uid])
            return false
        }
        let previous = CueBatchState(job, cues: fetchCues(for: cue.jobUID), selection: selectedCueUID), timeline = episodeFrames(of: cue.jobUID).timeline
        cue.setTimes(cue.startMs...max(cue.endMs, next.endMs), in: timeline, movesSyllables: true)
        (cue.editedText, cue.karaoke, cue.userModifiedText) = (merged.text, merged, true)
        if selectedCueUID == next.uid { selectedCueUID = uid }
        if lineSelection.ids.contains(next.uid) { lineSelection = LineSelection() }
        container.mainContext.delete(next)
        reindexCues(for: job.uid)
        guard finishCueBatch(previous, name: "Merge Karaoke Lines", manager: undoManager) else { return false }
        reportTool("Merged with the next line", on: [uid])
        return true
    }

    /// Starts lines a little earlier where there is time for it, so they can come in before the first syllable. That one stays where it is.
    @discardableResult
    func addKaraokeLeadIns(to lines: Set<UUID>, undoManager: UndoManager? = nil) -> CueToolResult {
        guard flushPendingCueEdits(), let jobUID = lines.lazy.compactMap({ self.fetchCue(uid: $0)?.jobUID }).first else { return CueToolResult() }
        let cues = fetchCues(for: jobUID).filter { !$0.isNoise && !$0.isSign }, timeline = episodeFrames(of: jobUID).timeline
        let locked = cues.count { lines.contains($0.uid) && $0.karaoke != nil && !$0.cueLocks.canMutateStart }
        let plan = KaraokeLeadInNormalizer.plan(cues.map { cue in
            let isOpen = lines.contains(cue.uid) && cue.cueLocks.canMutateStart && cue.karaoke?.fits(cue.editedText) == true
            return .init(startMs: cue.startMs, endMs: cue.endMs, karaoke: isOpen ? cue.karaoke : nil, zone: cue.zoneRaw == ZoneKind.top.rawValue ? 1 : 0)
        })
        let changes = Dictionary(uniqueKeysWithValues: plan.map { (cues[$0.key].uid, $0.value) })
        let changed = changes.isEmpty ? 0 : changeCues(Set(changes.keys), name: "Add Lead-Ins", respectsTextLock: false, undoManager: undoManager) { cue in
            guard let change = changes[cue.uid] else { return }
            cue.setTimes(change.startMs...cue.endMs, in: timeline, movesSyllables: true)
            cue.karaoke = change.karaoke
        }.changed
        lastBatchSkippedLockedCount = locked
        let result = CueToolResult(changed: changed, skippedLocked: locked)
        reportTool(result.message("start earlier", nothing: "No karaoke line with room for a lead-in"), on: lines)
        return result
    }

    /// Stretches lines to a video with another speed: their times, their syllables, and the times in their tags.
    @discardableResult
    func resyncKaraoke(of lines: Set<UUID>, by resync: KaraokeResync, undoManager: UndoManager? = nil) -> CueToolResult {
        guard flushPendingCueEdits() else { return CueToolResult() }
        let cues = lines.compactMap { fetchCue(uid: $0) }, open = Set(cues.filter { !$0.cueLocks.isTimingLocked }.map(\.uid))
        let changed = changeCues(open, name: "Convert Frame Rate", respectsTextLock: false, undoManager: undoManager) { cue in
            let start = resync.time(cue.startMs), karaoke = cue.karaoke.map { resync.karaoke($0, startMs: cue.startMs) }
            cue.setTimes(start...max(start, resync.time(cue.endMs)), in: self.episodeFrames(of: cue.jobUID).timeline, movesSyllables: true)
            if let karaoke { cue.karaoke = karaoke }
        }.changed
        lastBatchSkippedLockedCount = cues.count - open.count
        let result = CueToolResult(changed: changed, skippedLocked: cues.count - open.count)
        reportTool(result.message("converted", nothing: "Nothing to convert"), on: lines)
        return result
    }
}

// MARK: - 19i Lyrics files

extension AppModel {
    /// The sung lines that a lyrics file gets: the chosen ones, or all of the song around a single one.
    func lyricLines(for lines: Set<UUID>) -> [SubtitleCue] {
        let wanted = lines.count == 1 ? lines.first.map { sungLines(around: $0) } ?? lines : lines
        return wanted.compactMap { fetchCue(uid: $0) }.filter { !$0.isNoise && !$0.isSign }.sorted { ($0.startMs, $0.index) < ($1.startMs, $1.index) }
    }

    func lyricsFile(of lines: Set<UUID>, format: KaraokeLRCInterchange.Format) -> String {
        let cues = lyricLines(for: lines)
        return KaraokeLRCInterchange.export(cues.map { cue in
            .init(startMs: cue.startMs, endMs: cue.endMs, text: cue.editedText, karaoke: cue.karaoke.flatMap { $0.fits(cue.editedText) ? $0 : nil })
        }, format: format, title: cues.first.flatMap { fetchJob(uid: $0.jobUID)?.title } ?? "")
    }

    func exportLyrics(of lines: Set<UUID>, format: KaraokeLRCInterchange.Format) {
        guard flushPendingCueEdits() else { return }
        let count = lyricLines(for: lines).count
        guard count > 0 else { return reportTool("No sung line to export", on: lines) }
        let panel = NSSavePanel()
        panel.title = format == .enhanced ? "Export Enhanced LRC" : "Export LRC"
        panel.allowedContentTypes = [UTType(filenameExtension: "lrc") ?? .plainText]
        panel.canCreateDirectories = true
        let title = lines.lazy.compactMap { self.fetchCue(uid: $0)?.jobUID }.first.flatMap { fetchJob(uid: $0)?.title } ?? "Lyrics"
        panel.nameFieldStringValue = "\(title.replacing("/", with: "-")).lrc"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let text = lyricsFile(of: lines, format: format)
        Task {
            do {
                try await BackgroundIO.run { try Data(text.utf8).write(to: url, options: .atomic) }
                reportTool("\(count) \(count == 1 ? "line" : "lines") saved in \(url.lastPathComponent)", on: lines)
            } catch { subReviewTools.failure = .init(title: "Lyrics Not Saved", detail: error.localizedDescription) }
        }
    }

    func pickLyrics(for jobUID: UUID, undoManager: UndoManager?) {
        let panel = NSOpenPanel()
        panel.title = "Import Lyrics"
        panel.allowedContentTypes = [UTType(filenameExtension: "lrc") ?? .plainText, UTType(filenameExtension: "elrc") ?? .plainText, .plainText]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await importLyrics(at: url, to: jobUID, undoManager: undoManager) }
    }

    func importLyrics(at url: URL, to jobUID: UUID, undoManager: UndoManager?) async {
        let tools = subReviewTools, (fill, style) = (tools.tagStyle, tools.style), durationMs = fetchJob(uid: jobUID).map(durationMs(of:)) ?? 0
        do {
            let lyrics = try await BackgroundIO.run {
                let data = try ZGMFXLocalStore.readRegularFile(url, limit: ZGMFXBundle.maxFileBytes)
                let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) ?? String(decoding: data, as: UTF8.self)
                return KaraokeLRCInterchange.parse(text, tagStyle: fill, style: style, durationMs: durationMs)
            }
            guard !lyrics.lines.isEmpty else {
                tools.failure = .init(title: "No Lyrics Found", detail: "\(url.lastPathComponent) has no lines with a time, such as [00:12.50].")
                return
            }
            addLyrics(lyrics, to: jobUID, undoManager: undoManager)
        } catch { tools.failure = .init(title: "Lyrics Not Read", detail: error.localizedDescription) }
    }

    /// Adds the lines of a lyrics file as karaoke, in one step. Lines that are there already stay as they are.
    @discardableResult
    func addLyrics(_ lyrics: KaraokeLRCInterchange.Lyrics, to jobUID: UUID, undoManager: UndoManager?) -> CueToolResult {
        guard flushPendingCueEdits(), let job = fetchJob(uid: jobUID) else { return CueToolResult() }
        let cues = fetchCues(for: jobUID), timeline = episodeFrames(of: jobUID).timeline
        let known = Set(cues.map { "\($0.startMs / 10) \($0.editedText)" }), new = lyrics.lines.filter { !known.contains("\($0.startMs / 10) \($0.text)") }
        let result = CueToolResult(changed: new.count, leftAlone: lyrics.lines.count - new.count)
        if !new.isEmpty {
            let previous = CueBatchState(job, cues: cues, selection: selectedCueUID)
            for (place, line) in new.enumerated() {
                let cue = SubtitleCue(
                    jobUID: jobUID, index: cues.count + place + 1, startMs: line.startMs, endMs: line.endMs, zoneRaw: ZoneKind.bottom.rawValue, engineAText: "", engineBText: line.text,
                    editedText: line.text
                )
                (cue.song, cue.karaoke, cue.userModifiedText) = (SongTag(isKaraoke: true), line.karaoke, true)
                cue.setTimes(line.startMs...line.endMs, in: timeline, movesSyllables: true)
                cue.userModifiedTiming = true
                container.mainContext.insert(cue)
            }
            reindexCues(for: jobUID)
            guard finishCueBatch(previous, name: "Import Lyrics", manager: undoManager) else { return CueToolResult() }
        }
        subReviewTools.note = .init(result.message("imported", nothing: "Nothing to import"))
        return result
    }
}

// MARK: - 19i Menus

/// What can be done to lines of karaoke besides their syllables: in **Timing Tools** of the page and of the menu bar.
struct KaraokeLineItems: View {
    let model: AppModel
    let lines: @MainActor () -> Set<UUID>
    /// Nil in the menu bar, which does not follow the line in view.
    var cue: SubtitleCue?
    let undoManager: @MainActor () -> UndoManager?

    var body: some View {
        if let cue, lines().count == 1, let karaoke = cue.karaoke, karaoke.fits(cue.editedText) {
            Menu("Split Line Before", systemImage: "scissors") {
                ForEach(Array(karaoke.syllables.enumerated()), id: \.offset) { index, syllable in
                    if karaoke.split(beforeSyllable: index) != nil, !syllable.text.isEmpty {
                        Button("\(index + 1). \(syllable.text.trimmingCharacters(in: .whitespaces))") { model.splitKaraokeLine(cue.uid, beforeSyllable: index, undoManager: undoManager()) }
                    }
                }
            }
            .disabled(!cue.cueLocks.permits(structural: true))
        }
        Button("Merge with Next Karaoke Line", systemImage: "arrow.triangle.merge") {
            if let line = lines().first, lines().count == 1 { model.mergeKaraokeLine(line, undoManager: undoManager()) } else { model.subReviewTools.note = .init("Choose one line to merge with the next") }
        }
        .help("Make one line of two. Every syllable stays at its moment")
        Button("Add Lead-Ins", systemImage: "arrow.left.to.line") { model.addKaraokeLeadIns(to: lines(), undoManager: undoManager()) }
            .help("Start lines up to \(KaraokeLeadInNormalizer.usualLeadMs) ms before their first syllable, where there is room")
        Button("Convert Frame Rate…", systemImage: "speedometer") {
            if let episode = model.subReviewTools.episode { model.subReviewTools.resync = .init(lines: lines(), jobUID: episode) }
        }
        .help("Stretch times and syllables to a release with another speed, such as 25 and 23.976 fps")
        Divider()
        Button("Import Lyrics (.lrc)…", systemImage: "square.and.arrow.down") {
            if let episode = model.subReviewTools.episode { model.pickLyrics(for: episode, undoManager: undoManager()) }
        }
        .help("Add the lines of an LRC or Enhanced LRC file as karaoke")
        Button("Export LRC…", systemImage: "square.and.arrow.up") { model.exportLyrics(of: lines(), format: .standard) }
            .help("Save the song with a time for each line. Every player reads it")
        Button("Export Enhanced LRC…", systemImage: "square.and.arrow.up.on.square") { model.exportLyrics(of: lines(), format: .enhanced) }
            .help("Save the song with a time for each syllable too")
    }
}

// MARK: - 19i Convert Frame Rate

/// From the speed that lines were timed for to the one of the video.
struct KaraokeResyncSheet: View {
    private enum Rate: String, CaseIterable {
        case palToFilm = "25 → 23.976 fps", filmToPAL = "23.976 → 25 fps", custom = "Other Ratio"

        var help: String {
            switch self {
            case .palToFilm: "For lines of a PAL release on a video at 23.976 fps. They get longer"
            case .filmToPAL: "For lines of a 23.976 fps release on a PAL video. They get shorter"
            case .custom: "Multiply every time by a number"
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    /// The song, or how many lines.
    let what: String
    let firstMs: Int
    let lastMs: Int
    var lockedCount = 0
    let apply: @MainActor (KaraokeResync) -> Void
    @State private var rate = Rate.palToFilm
    @State private var ratio = 1.0

    private var resync: KaraokeResync? {
        switch rate {
        case .palToFilm: .palToFilm
        case .filmToPAL: .filmToPAL
        case .custom: ratio == 1 ? nil : KaraokeResync(ratio: ratio)
        }
    }

    var body: some View {
        let resync = resync
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Convert Frame Rate")
                .font(.headline)
            Text("\(what) moves to a video with another speed. Lines, syllables and the times in tags are stretched together, and nothing drifts.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Picker("Frame Rate", selection: $rate) {
                ForEach(Rate.allCases, id: \.self) { Text($0.rawValue).help($0.help) }
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            if rate == .custom {
                HStack(spacing: Space.sm) {
                    Text("Ratio")
                    TextField("Ratio", value: $ratio, format: .number.precision(.fractionLength(0...6)).grouping(.never))
                        .textFieldStyle(.roundedBorder)
                        .monospacedDigit()
                        .frame(width: LayoutMetric.classicTimeFieldWidth)
                        .help("From \(KaraokeResync.ratioRange.lowerBound.formatted()) to \(KaraokeResync.ratioRange.upperBound.formatted()). A number above 1 makes everything longer")
                }
            }
            VStack(alignment: .leading, spacing: Space.xs) {
                change("First start", firstMs, resync)
                change("Last end", lastMs, resync)
                if lockedCount > 0 {
                    Label(CueToolResult(skippedLocked: lockedCount).message("", nothing: ""), systemImage: "lock.fill")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            HStack(spacing: Space.sm) {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Convert") {
                    guard let resync else { return }
                    dismiss()
                    apply(resync)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(resync == nil)
                .help("Change all times in one step (undo with ⌘Z)")
            }
        }
        .padding(Space.xl)
        .frame(width: LayoutMetric.sheetCompact)
    }

    private func change(_ title: String, _ ms: Int, _ resync: KaraokeResync?) -> some View {
        LabeledContent(title) {
            Text(verbatim: "\(SubtitleCue.formatMs(ms)) → \(SubtitleCue.formatMs(resync?.time(ms) ?? ms))")
                .monospacedDigit()
        }
    }
}
