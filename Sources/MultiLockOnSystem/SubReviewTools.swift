import AppKit
import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI

// MARK: - 19d The state of the timing and karaoke tools

/// What the timing tools, the spectrogram and the karaoke of Sub Review share. Nothing here changes a line by itself.
@MainActor
@Observable
final class SubReviewTools {
    /// What a tool did or why it did nothing, for the bar over the lines. The same words twice are two notes.
    struct Note: Equatable {
        let text: String
        private let id = UUID()

        init(_ text: String) { self.text = text }
    }

    /// The scene cuts of a video, in order.
    struct SceneCuts: Equatable {
        let path: String
        let times: [Int]
    }

    /// The lines that a sheet is for.
    struct LinesRequest: Identifiable {
        let id = UUID()
        let lines: Set<UUID>
        let jobUID: UUID
    }

    /// Work that takes longer than a moment. There is one at a time.
    enum Activity: Equatable {
        case findingSceneCuts
        case timingSyllables(line: Int, of: Int)
    }

    struct Failure: Equatable {
        let title: String
        let detail: String
    }

    static let spectrogramKey = "subReview.showsSpectrogram"
    static let signSpeechKey = "subReview.showsSpeechOnSigns"
    static let stylesKey = "subReview.karaokeStyles"
    static let styleKey = "subReview.karaokeStyle"
    static let tagKey = "subReview.karaokeTag"

    /// Keep the old preference for Detailed only. Each other layout opts in separately.
    private var spectrogramMode = STTCompareViewMode.detailed
    private var spectrogramModes: Set<STTCompareViewMode> = []
    private static func key(_ mode: STTCompareViewMode) -> String {
        mode == .detailed ? spectrogramKey : spectrogramKey + "." + mode.rawValue
    }

    func activate(_ mode: STTCompareViewMode) {
        spectrogramMode = mode
        mirror()
    }

    var showsSpectrogram: Bool {
        get { spectrogramModes.contains(spectrogramMode) }
        set {
            if newValue { spectrogramModes.insert(spectrogramMode) }
            else { spectrogramModes.remove(spectrogramMode) }
            defaults?.set(newValue, forKey: Self.key(spectrogramMode))
            mirror()
        }
    }

    /// 21c: **Show Speech on Signs**. Off hides the transcripts of signs in every layout, and never changes them.
    var showsSpeechOnSigns: Bool {
        didSet { defaults?.set(showsSpeechOnSigns, forKey: Self.signSpeechKey) }
    }

    // MARK: Karaoke

    /// Saved with **Save Style**.
    private(set) var savedStyles: [KaraokeStyle] {
        didSet { defaults?.set(try? JSONEncoder().encode(savedStyles), forKey: Self.stylesKey) }
    }
    /// The look and the tag that the next timed lines get: the last ones that were chosen.
    var style: KaraokeStyle {
        didSet { defaults?.set(try? JSONEncoder().encode(style), forKey: Self.styleKey) }
    }
    var tagStyle: KaraokeTagStyle {
        didSet { defaults?.set(tagStyle.rawValue, forKey: Self.tagKey) }
    }

    var styles: [KaraokeStyle] { KaraokeStyle.choices(saved: savedStyles) }

    /// 19d-2: how karaoke moves.
    let animations: KaraokeAnimationShelf
    /// 19d-3b: the songs that have an effect of their own.
    let songs = KaraokeSongShelf()
    /// 19d-3b: how syllables are timed.
    let pipeline: KaraokePipelineSettings
    /// 19k: what karaoke hears.
    let sound: KaraokeSoundShelf
    /// 21l (S-176): Sub Review subtitle import prompts, stage overwrite guards, and summaries (kept out of `Models.swift`).
    let subtitleImport = SubReviewSubtitleImportState()
    /// 21m (S-177): Unified Songs, Save to Songs, and Fix OP/ED UI state (kept out of `Models.swift`).
    let showSongs = ShowSongsUIState()
    /// 21q (S-181): Transient line-level suspect & overlap timing review state (kept out of `Models.swift`).
    let timingReview = KaraokeTimingReviewState()

    /// Keeps a style under its name. One with the same name goes.
    func save(_ style: KaraokeStyle) {
        savedStyles = savedStyles.filter { $0.name != style.name } + [style]
        self.style = style.replacing(self.style)
    }

    /// The styles of the app stay.
    func delete(styleNamed name: String) { savedStyles.removeAll { $0.name == name } }

    // MARK: Sheets, notes and work

    var shift: LinesRequest?
    var styling: LinesRequest?
    /// 19i: the lines that the sheet for frame rates is open for.
    var resync: LinesRequest?
    var note: Note?
    var failure: Failure?
    private(set) var activity: Activity? { didSet { if activity != oldValue { mirror() } } }
    private(set) var sceneCuts: [UUID: SceneCuts] = [:]
    /// The episode in view, whose cuts decide what the menu bar offers.
    var episode: UUID? { didSet { if episode != oldValue { mirror() } } }

    @ObservationIgnored let tiles = SpectrogramTileStore()
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var stopProcess: (() -> Void)?
    /// Nil keeps tests, snapshots and the self-test away from the choices of the user.
    @ObservationIgnored fileprivate let defaults: UserDefaults?

    init(defaults: UserDefaults? = nil) {
        func style(_ key: String) -> KaraokeStyle? { defaults?.data(forKey: key).flatMap { try? JSONDecoder().decode(KaraokeStyle.self, from: $0) } }
        self.defaults = defaults
        animations = KaraokeAnimationShelf(defaults: defaults)
        pipeline = KaraokePipelineSettings(defaults: defaults)
        sound = KaraokeSoundShelf(defaults: defaults)
        showsSpeechOnSigns = defaults?.object(forKey: Self.signSpeechKey) as? Bool ?? true
        spectrogramModes = Set(STTCompareViewMode.allCases.filter { defaults?.bool(forKey: Self.key($0)) == true })
        savedStyles = defaults?.data(forKey: Self.stylesKey).flatMap { try? JSONDecoder().decode([KaraokeStyle].self, from: $0) } ?? []
        self.style = style(Self.styleKey) ?? KaraokeStyle()
        tagStyle = defaults?.string(forKey: Self.tagKey).flatMap(KaraokeTagStyle.init) ?? .kf
        mirror()
    }

    func setSceneCuts(_ cuts: SceneCuts?, of jobUID: UUID) {
        guard sceneCuts[jobUID] != cuts else { return }
        sceneCuts[jobUID] = cuts
        mirror()
    }

    private func mirror() {
        SubReviewMenuState.shared.update(
            showsSpectrogram: showsSpectrogram,
            hasSceneCuts: episode.flatMap { sceneCuts[$0] }?.times.isEmpty == false, activity: activity
        )
    }

    /// Runs one piece of work. `process` ends the process that it started.
    func run(_ activity: Activity, process: @escaping () -> Void, _ work: @escaping @MainActor () async -> Void) {
        guard self.activity == nil else { return }
        (self.activity, failure, stopProcess) = (activity, nil, process)
        task = Task { [weak self] in
            await work()
            guard let self else { return }
            (self.activity, self.task, stopProcess) = (nil, nil, nil)
        }
    }

    /// Auto-Time commits the results received before Stop as the worker exits.
    /// 21v (S-187): the work stays the active one until then, so nothing else can start in between.
    func stop() {
        task?.cancel()
        stopProcess?()
        stopProcess = nil
        subtitleImport.cancel()
        showSongs.cancel()
    }

    /// For tests.
    func finish() async { await task?.value }
}

/// Commands can observe the stored preference directly. Write through the same UI state as Display
/// so the visible sign rows update immediately, even when the Display menu is closed.
struct SignSpeechCommand: View {
    let tools: SubReviewTools
    @AppStorage private var showsSpeech: Bool

    init(tools: SubReviewTools) {
        self.tools = tools
        _showsSpeech = AppStorage(wrappedValue: true, SubReviewTools.signSpeechKey, store: tools.defaults)
    }

    var body: some View {
        Toggle("Show Speech on Signs", isOn: Binding(
            get: { tools.defaults == nil ? tools.showsSpeechOnSigns : showsSpeech },
            set: { tools.showsSpeechOnSigns = $0 }
        ))
            .help("Show or hide Original STT, Romanized and English STT on signs")
    }
}

/// Mirror for the View and Cue menus. SwiftUI `Commands` do not reliably observe `@Observable`.
@MainActor
final class SubReviewMenuState: ObservableObject {
    static let shared = SubReviewMenuState()

    @Published private(set) var showsSpectrogram = false
    @Published private(set) var hasSceneCuts = false
    @Published private(set) var activity: SubReviewTools.Activity?

    func update(showsSpectrogram: Bool, hasSceneCuts: Bool, activity: SubReviewTools.Activity?) {
        if self.showsSpectrogram != showsSpectrogram { self.showsSpectrogram = showsSpectrogram }
        if self.hasSceneCuts != hasSceneCuts { self.hasSceneCuts = hasSceneCuts }
        if self.activity != activity { self.activity = activity }
    }
}

/// How many lines a tool changed and how many it had to leave alone.
struct CueToolResult: Equatable {
    var changed = 0
    var skippedLocked = 0
    /// Lines that the tool could not do anything with, for another reason than a lock.
    var leftAlone = 0

    /// `3 lines shifted · 1 locked line skipped`.
    func message(_ verb: String, nothing: String) -> String {
        func lines(_ count: Int, _ kind: String = "") -> String { "\(count) \(kind)\(count == 1 ? "line" : "lines")" }
        var parts = changed > 0 ? ["\(lines(changed)) \(verb)"] : skippedLocked + leftAlone > 0 ? [] : [nothing]
        if leftAlone > 0 { parts.append("\(lines(leftAlone)) left alone") }
        if skippedLocked > 0 { parts.append("\(lines(skippedLocked, "locked ")) skipped") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Which lines, and what to say

extension AppModel {
    /// The lines that a tool works on: the selected ones, or the line in view.
    var subReviewTargets: Set<UUID> { lineSelection.ids.isEmpty ? Set([selectedCueUID].compactMap(\.self)) : lineSelection.ids }

    /// For one line it shows over its times, and for more in the bar above the lines.
    func reportTool(_ text: String, on lines: Set<UUID>) {
        if lines.count == 1, let uid = lines.first { note(text, on: uid) } else { subReviewTools.note = .init(text) }
    }

    private func timingTrack(of lines: Set<UUID>) -> (jobUID: UUID, track: [CueTimingSpan])? {
        guard flushPendingCueEdits(), let jobUID = lines.lazy.compactMap({ self.fetchCue(uid: $0)?.jobUID }).first else { return nil }
        return (jobUID, fetchCues(for: jobUID).map {
            CueTimingSpan(id: $0.uid, startMs: $0.startMs, endMs: $0.endMs, locks: $0.cueLocks, isDialogue: !$0.isSign && !$0.isNoise)
        })
    }

    private func install(
        _ plan: CueTimingPlan, name: String, in timeline: VideoFrameTimeline, movesSyllables: Bool, undoManager: UndoManager?
    ) -> CueToolResult {
        guard !plan.changes.isEmpty else { return CueToolResult(skippedLocked: plan.skippedLocked) }
        let changed = changeCues(Set(plan.changes.keys), name: name, respectsTextLock: false, undoManager: undoManager) { cue in
            guard let times = plan.changes[cue.uid], !cue.cueLocks.isTimingLocked else { return }
            cue.setTimes(times, in: timeline, movesSyllables: movesSyllables)
        }.changed
        if changed > 0 { karaokeTimingReview.clearSuspectFlags(forCues: Set(plan.changes.keys)) }
        lastBatchSkippedLockedCount = plan.skippedLocked
        return CueToolResult(changed: changed, skippedLocked: plan.skippedLocked)
    }
}

// MARK: - Scene cuts

extension AppModel {
    /// The major cuts of the video of an episode, in order. Empty until they were found once, here or in another workspace.
    func sceneCuts(of jobUID: UUID) -> [Int] { subReviewTools.sceneCuts[jobUID]?.times ?? [] }

    /// Reads the cuts that were found before. Nothing is computed here.
    func loadSceneCuts(of jobUID: UUID) async {
        subReviewTools.episode = jobUID
        guard let path = frameSource(of: jobUID) else { return subReviewTools.setSceneCuts(nil, of: jobUID) }
        guard subReviewTools.sceneCuts[jobUID]?.path != path else { return }
        let folder = sceneCutDirectory, threshold = Self.timingFixerMajorSceneCutThreshold
        let times = await BackgroundIO.run {
            SceneCutDetector.loadCachedSceneBoundaries(in: folder, videoURL: URL(fileURLWithPath: path))
                .map { SceneCutSnapper.majorCuts($0, threshold: threshold) }
        }
        guard !Task.isCancelled else { return }
        subReviewTools.setSceneCuts(times.map { .init(path: path, times: $0) }, of: jobUID)
    }

    /// Finds the cuts of the whole video with FFmpeg. Timing Fixer, Sub Compare and Karaoke then know them too.
    func findSceneCuts(of jobUID: UUID) {
        let title = "Scene Cuts Not Found"
        guard let path = frameSource(of: jobUID), FileManager.default.fileExists(atPath: path) else {
            subReviewTools.failure = .init(title: title, detail: "The video of this episode is not available. Relink it in Capture & Queue.")
            return
        }
        guard let ffmpeg = dependencies.probes[.ffmpeg]?.executablePath, !ffmpeg.isEmpty else {
            subReviewTools.failure = .init(title: title, detail: "Install FFmpeg in Settings > Dependencies to find scene cuts.")
            return
        }
        let folder = sceneCutDirectory, video = URL(fileURLWithPath: path), box = LocalProcessBox()
        guard subReviewTools.activity == nil else { return }
        let run = activity("Scene Cuts", page: .sttCompare, jobUID: jobUID, step: "Reading video…") { [weak self] in self?.subReviewTools.stop() }
        subReviewTools.run(.findingSceneCuts, process: { box.cancel() }) { [weak self] in
            defer { run.finish() }
            do {
                let found = try await Self.detectTimingFixerSceneCuts(video: video, ffmpeg: ffmpeg, box: box)
                try Task.checkCancellation()
                await BackgroundIO.run { SceneCutDetector.saveCachedSceneBoundaries(found, in: folder, videoURL: video) }
                guard let self, !Task.isCancelled else { return }
                let times = SceneCutSnapper.majorCuts(found, threshold: Self.timingFixerMajorSceneCutThreshold)
                subReviewTools.setSceneCuts(.init(path: path, times: times), of: jobUID)
                reportTool(times.isEmpty ? "No scene cuts found" : "\(times.count) scene \(times.count == 1 ? "cut" : "cuts") found", on: subReviewTargets)
            } catch {
                guard !Task.isCancelled else { return }
                run.fail(error)
                self?.subReviewTools.failure = .init(title: title, detail: "FFmpeg could not read the video. Check that it plays.")
            }
        }
    }

    /// Recheck the current line and video on click. A popover may predate a timing edit or an exact frame table.
    @discardableResult
    func snapCueToSceneCutCrossing(uid: UUID, undoManager: UndoManager?) -> Bool {
        guard flushPendingCueEdits(), let cue = fetchCue(uid: uid), !cue.cueLocks.isTimingLocked,
              let range = cue.cutReviewRange else { return false }
        let timeline = episodeFrames(of: cue.jobUID).timeline
        guard let crossing = SceneCutCrossingEngine.crossing(
            startMs: range.lowerBound, endMs: range.upperBound, majorCutsMs: sceneCuts(of: cue.jobUID), timeline: timeline
        ) else { return false }

        // Display order can be manual. Use the closest non-overlapping dialogue on each side in time.
        var floor = 0, ceiling = Int.max
        for other in fetchCues(for: cue.jobUID) where !other.isSign && !other.isNoise {
            if other.endMs <= cue.startMs { floor = max(floor, other.endMs) }
            if other.startMs >= cue.endMs { ceiling = min(ceiling, other.startMs) }
        }
        guard let times = crossing.snappedTimes(
            startMs: cue.startMs, endMs: cue.endMs, minStartMs: floor, maxEndMs: ceiling
        ) else { return false }
        let plan = CueTimingPlan(changes: [uid: times.startMs...times.endMs])
        return install(plan, name: "Snap to Cut", in: timeline, movesSyllables: false, undoManager: undoManager).changed == 1
    }

    /// Moves the starts and ends of lines to the cuts next to them, by the lead-in and lead-out of the Timing Post-Processor.
    @discardableResult
    func snapToSceneCuts(_ lines: Set<UUID>, undoManager: UndoManager? = nil) -> CueToolResult {
        guard let (jobUID, track) = timingTrack(of: lines) else { return CueToolResult() }
        let timeline = episodeFrames(of: jobUID).timeline
        // FFmpeg rounds the time of a cut on its own, so the frame that starts there decides.
        let cuts = timeline.isExact ? sceneCuts(of: jobUID)
            .map { timeline.startMs(ofFrame: timeline.nearestStart(toMs: $0)) } : sceneCuts(of: jobUID)
        let result = install(
            SceneCutSnapper().plan(track, selected: lines, cutsMs: cuts), name: "Snap to Scene Cuts", in: timeline, movesSyllables: false,
            undoManager: undoManager
        )
        reportTool(result.message("snapped", nothing: "No scene cut nearby"), on: lines)
        return result
    }
}

// MARK: - Shift and split

extension AppModel {
    @discardableResult
    func shiftCues(_ lines: Set<UUID>, by shift: CueShift, undoManager: UndoManager? = nil) -> CueToolResult {
        guard let (jobUID, track) = timingTrack(of: lines) else { return CueToolResult() }
        let timeline = episodeFrames(of: jobUID).timeline
        let result = install(
            shift.plan(track, selected: lines, timeline: timeline), name: "Shift \(shift.label)", in: timeline, movesSyllables: true,
            undoManager: undoManager
        )
        reportTool(result.message("shifted", nothing: "Nothing to shift"), on: lines)
        return result
    }

    /// Splits the line in view at the frame that the video shows, which becomes the first one of the second half.
    @discardableResult
    func splitCueAtPlayhead(undoManager: UndoManager? = nil) -> UUID? {
        guard flushPendingCueEdits(), let uid = selectedCueUID, let cue = fetchCue(uid: uid) else { return nil }
        guard let frame = galleryFrame(of: cue.jobUID) else {
            reportTool("Open the video in Classic or Gallery first", on: [uid])
            return nil
        }
        return splitCue(uid, atFrame: frame, undoManager: undoManager)
    }

    func splitCue(_ uid: UUID, atFrame frame: Int, undoManager: UndoManager? = nil) -> UUID? {
        guard let cue = fetchCue(uid: uid) else { return nil }
        let timeline = episodeFrames(of: cue.jobUID).timeline
        let input = IntelligentCueSplitInput(id: uid, startMs: cue.startMs, endMs: cue.endMs, text: cue.editedText, locks: cue.cueLocks)
        switch PlayheadSplit.preview(input, atMs: timeline.startMs(ofFrame: frame), timeline: timeline) {
        case .failure(.locked):
            lastBatchSkippedLockedCount = 1
            reportTool("Line locked", on: [uid])
            return nil
        case .failure(.outside):
            reportTool("Move the video into the line first", on: [uid])
            return nil
        case .success(var preview):
            // Timed syllables are divided at that moment, and the text goes with them.
            let halves = cue.karaoke.flatMap { karaoke in
                karaoke.fits(cue.editedText) ? preview.firstHalf.flatMap { karaoke.split(atMs: $0.endMs - cue.startMs) } : nil
            }
            if let halves {
                preview.firstHalf?.text = halves.first.text
                preview.secondHalf?.text = halves.second.text
            }
            return applyIntelligentCueSplit(preview, forJob: cue.jobUID, undoManager: undoManager) { first, second in
                second.song = first.song
                (first.karaoke, second.karaoke) = (halves?.first, halves?.second)
                for half in [first, second] { half.setTimes(half.startMs...half.endMs, in: timeline, movesSyllables: true) }
            }
        }
    }
}

extension SubtitleCue {
    var cutReviewRange: Range<Int>? {
        SceneCutCrossingEngine.dialogueRange(
            startMs: startMs, endMs: endMs, isTaggedSign: isTaggedSign, isTypeset: isTypeset, isNoise: isNoise
        )
    }

    /// New times from a timing tool. A time that is the edge of a frame keeps it in `.ass` too.
    /// - Parameter movesSyllables: Whether the karaoke moves with the line. Otherwise it stays with the sound.
    func setTimes(_ times: ClosedRange<Int>, in timeline: VideoFrameTimeline, movesSyllables: Bool) {
        let (start, end) = (times.lowerBound, times.upperBound), delta = start - startMs
        var mark = frameTiming ?? FrameTiming(start: nil, end: nil)
        if timeline.isExact {
            let first = timeline.frameIndex(atMs: start)
            let edges = timeline.timing(of: FrameRange(start: first, end: max(first, timeline.frameIndex(atMs: end) - 1)))
            if edges.start?.ms == start { mark.start = edges.start }
            if edges.end?.ms == end { mark.end = edges.end }
        }
        if mark.start?.ms != start { mark.start = nil }
        if mark.end?.ms != end { mark.end = nil }
        if startMs != start || endMs != end { (startMs, endMs, userModifiedTiming) = (start, end, true) }
        frameTiming = mark
        if !movesSyllables { keepSyllablesInPlace(startMovedBy: delta) }
    }

    /// The syllables stay with the sound when the start of the line moves.
    func keepSyllablesInPlace(startMovedBy delta: Int) {
        if delta != 0, let karaoke { self.karaoke = karaoke.moved(startByMs: delta) }
    }
}
