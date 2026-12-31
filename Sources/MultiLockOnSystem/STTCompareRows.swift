import AppKit
import MultiLockOnSystemKit
import SwiftUI

// MARK: - 18h The rows of STT Compare

/// What the list, the gallery and the full frame of STT Compare share. The page changes it, and every row reads only the part it
/// shows, so scrolling, selecting or dragging never draws a row again that looks the same.
@Observable
final class STTCompareList {
    let index = CueReviewIndex(followsListOrder: true)
    let hygiene = CueHygieneIndex()
    let widths = RenderedWidthIndex()
    let cutCrossings = SceneCutCrossingIndex()
    let reorder = RowReorder()
    let spelling: SpellcheckIndex
    /// 19c: the text box in a row of **Classic**.
    let inline = ClassicInlineEdit()

    /// The line that is being typed in, but for the rows of **Classic**.
    var focusedCueUID: UUID?
    /// How many locked lines the last tag on the selection left out.
    var tagNote: String?
    var showsFrame = false
    /// The history of the open full frame. The window takes it over when the sheet closes.
    @ObservationIgnored var frameUndo: UndoManager?
    /// Names that the subtitles and the cast of the series spell differently.
    var nameConflicts: [NameSpellingConflict] = []
    @ObservationIgnored private var values: [UUID: LineValues] = [:]
    /// The line whose picture opened the sheet.
    @ObservationIgnored private(set) var frameCueUID: UUID?

    init(dictionary: SpellingDictionary = .system) { spelling = SpellcheckIndex(dictionary: dictionary) }

    /// The episode that the buttons and counts of the page are about. Without a selected one, the list shows every episode, and
    /// this is the one of the selected line.
    func episode(_ model: AppModel) -> UUID? { model.selectedJobUID ?? index.selectedEpisode(model.selectedCueUID) }
    func episodeCues(_ model: AppModel) -> [SubtitleCue] { episode(model).flatMap { index.cuesByEpisode[$0] } ?? [] }

    /// What a row shows of a line. Only the first row that shows it has to look everything up.
    func values(of cue: SubtitleCue, _ model: AppModel) -> CompareLine {
        let known = values[cue.uid].flatMap { $0.cue === cue ? $0 : nil } ?? LineValues(cue)
        values[cue.uid] = known
        return known.read { CompareLine(cue, in: self, model: model) }
    }

    /// Lets go of lines that were deleted.
    func forgetValues() { values = values.filter { index.positions[$0.key] != nil } }

    func isSelected(_ uid: UUID, _ model: AppModel) -> Bool {
        (focusedCueUID ?? model.selectedCueUID) == uid || model.lineSelection.ids.contains(uid)
    }

    /// The row above (-1) or below (1) a line. Nil at the end of its episode.
    func row(_ step: Int, from cue: SubtitleCue) -> SubtitleCue? {
        guard let place = index.positions[cue.uid], index.visible.indices.contains(place + step) else { return nil }
        let row = index.visible[place + step]
        return row.jobUID == cue.jobUID ? row : nil
    }

    /// Names the row below for **Combine with Next**. Empty for the last row.
    func nextLine(after cue: SubtitleCue) -> String { row(1, from: cue).map { "line \($0.index)" } ?? "" }

    // MARK: Actions

    /// A click selects one line, ⇧ every line up to it, and ⌘ adds or removes it. Picking lines ends the typing.
    func click(_ uid: UUID, _ modifiers: NSEvent.ModifierFlags, _ model: AppModel) {
        if focusedCueUID != uid || !modifiers.isDisjoint(with: [.shift, .command]) { focusedCueUID = nil }
        model.clickCue(uid, in: index.visible.map(\.uid), modifiers: modifiers)
    }

    func verifyAndJumpNext(_ cue: SubtitleCue, _ model: AppModel, _ undoManager: UndoManager?) {
        model.verifyCueAndAdvance(uid: cue.uid, visibleCueUIDs: index.visible.map(\.uid), undoManager: undoManager)
        model.goToCue(model.selectedCueUID)
        if let next = model.selectedCueUID { focusedCueUID = next }
    }

    func openFrameSheet(for cue: SubtitleCue, _ model: AppModel) {
        focusedCueUID = nil
        model.selectedCueUID = cue.uid
        frameCueUID = cue.uid
        showsFrame = true
    }
}

/// The values of one line until something changes that they were made of. A row then observes one property instead of forty, which
/// takes SwiftUI less than a tenth of the time.
@Observable
private final class LineValues {
    @ObservationIgnored let cue: SubtitleCue
    @ObservationIgnored private var line: CompareLine?
    private var changes = 0

    init(_ cue: SubtitleCue) { self.cue = cue }

    func read(_ make: () -> CompareLine) -> CompareLine {
        _ = changes
        if let line { return line }
        let line = withObservationTracking(make) { [weak self] in
            // The change itself comes after this, and the row is drawn after that.
            MainActor.assumeIsolated {
                self?.line = nil
                self?.changes += 1
            }
        }
        self.line = line
        return line
    }
}

/// Observe only timing, dialogue eligibility and the video data. A keystroke or a scroll has no work here.
@Observable
final class SceneCutCrossingIndex {
    private var crossings: [UUID: SceneCutCrossing] = [:]

    func crossing(for cue: SubtitleCue) -> SceneCutCrossing? { crossings[cue.uid] }

    private nonisolated struct Episode: Sendable {
        let cuts: [Int]
        let timeline: VideoFrameTimeline
        let lines: [(uid: UUID, times: Range<Int>)]
    }

    func follow(_ cues: [SubtitleCue], model: AppModel) async {
        let groups = Dictionary(grouping: cues, by: \.jobUID)
        let inputs = Observations {
            groups.compactMap { job, cues -> Episode? in
                let cuts = model.sceneCuts(of: job)
                guard !cuts.isEmpty else { return nil }
                return Episode(cuts: cuts, timeline: model.episodeFrames(of: job).timeline, lines: cues.compactMap { cue in
                    cue.cutReviewRange.map { (cue.uid, $0) }
                })
            }
        }
        for await episodes in inputs {
            let next = await Self.detect(episodes)
            guard !Task.isCancelled else { return }
            if next != crossings { crossings = next }
        }
    }

    @concurrent
    private nonisolated static func detect(_ episodes: [Episode]) async -> [UUID: SceneCutCrossing] {
        var results: [UUID: SceneCutCrossing] = [:]
        for episode in episodes {
            for line in episode.lines {
                guard !Task.isCancelled else { return [:] }
                results[line.uid] = SceneCutCrossingEngine.crossing(
                    startMs: line.times.lowerBound, endMs: line.times.upperBound, majorCutsMs: episode.cuts, timeline: episode.timeline
                )
            }
        }
        return results
    }
}

/// How wide the lines are in the style of their Show Preset. CoreText measures them away from the main thread.
@Observable
final class RenderedWidthIndex {
    nonisolated struct Style: Equatable, Sendable {
        let profile: ShowPresetASSStyleProfile
        let width: Int
        let height: Int
    }

    private nonisolated struct Line: Equatable, Sendable {
        let text: String
        let isTop: Bool
        let style: Style

        var report: RenderedCueWidthReport {
            RenderedWidthMeasureEngine.measureCue(
                text, profile: style.profile, role: isTop ? .top : .default, playResX: style.width, playResY: style.height
            )
        }
    }

    private var styles: [UUID: Style] = [:]
    @ObservationIgnored private var known: [UUID: (line: Line, report: RenderedCueWidthReport)] = [:]

    func readStyles(of jobs: Set<UUID>, model: AppModel) {
        let next = Dictionary(uniqueKeysWithValues: jobs.compactMap { uid in model.renderedWidthStyle(for: uid).map { (uid, $0) } })
        if next != styles { styles = next }
    }

    func refresh(_ cues: [SubtitleCue]) async {
        let lines = cues.compactMap { cue in line(of: cue).map { (cue.uid, $0) } }.filter { known[$0.0]?.line != $0.1 }
        guard !lines.isEmpty else { return }
        let reports = await Self.reports(for: lines.map(\.1))
        for ((uid, line), report) in zip(lines, reports) { known[uid] = (line, report) }
    }

    /// Nil for a line that nobody wraps, such as a sign, and without a Show Preset.
    func report(for cue: SubtitleCue) -> RenderedCueWidthReport? {
        guard let line = line(of: cue) else { return nil }
        if let known = known[cue.uid], known.line == line { return known.report }
        let report = line.report
        known[cue.uid] = (line, report)
        return report
    }

    private func line(of cue: SubtitleCue) -> Line? {
        guard let style = styles[cue.jobUID], !cue.isNoise, !cue.isSign else { return nil }
        let text = cue.editedText
        guard text.contains(where: { !$0.isWhitespace }) else { return nil }
        return Line(text: text, isTop: cue.zoneRaw == ZoneKind.top.rawValue, style: style)
    }

    @concurrent
    nonisolated private static func reports(for lines: [Line]) async -> [RenderedCueWidthReport] { lines.map(\.report) }
}

private extension STTCompareViewMode {
    /// The gap between two rows.
    var rowSpacing: CGFloat {
        switch self {
        case .detailed, .gallery: Space.md
        case .compact: Space.xs
        case .classic: 0
        }
    }
}

/// The lines as cards, as a table, or as the dense list of **Classic**.
struct STTCompareRowList: View {
    @Environment(AppModel.self) private var model
    let list: STTCompareList

    var body: some View {
        switch model.sttCompareViewMode {
        case .detailed, .gallery:
            ReusedRowList(
                lines: list.index.visible, spacing: STTCompareViewMode.detailed.rowSpacing, estimatedHeight: LayoutMetric.compareCardHeight, costs: .cards, probe: "stt-cards",
                reveal: model.cueToReveal, didReveal: didReveal, shape: { [model, list] in RowShape(list.values(of: $0, model), hasSpeech: STTLayerVisibility(model).on($0, model) != .none) }
            ) {
                EmptyView()
            } row: { [model, list] cue in
                CardRow(cue: cue, list: list).listRow(cue, in: list).environment(model)
            }
            .liftsRows(of: list.reorder, radius: Radius.md)
        case .compact:
            ReusedRowList(
                lines: list.index.visible, spacing: STTCompareViewMode.compact.rowSpacing, estimatedHeight: LayoutMetric.compareRowHeight, costs: .table, probe: "stt-table",
                reveal: model.cueToReveal, didReveal: didReveal, shape: { [model, list] in RowShape(list.values(of: $0, model), hasSpeech: STTLayerVisibility(model).on($0, model) != .none) }
            ) {
                TableHeader()
            } row: { [model, list] cue in
                TableRow(cue: cue, list: list).listRow(cue, in: list).environment(model)
            }
            .liftsRows(of: list.reorder, radius: Radius.sm)
        case .classic:
            ReusedRowList(
                lines: list.index.visible, spacing: STTCompareViewMode.classic.rowSpacing, estimatedHeight: LayoutMetric.classicRowHeight, hasFixedHeight: true,
                costs: .whole, topMargin: 0, probe: nil,
                reveal: model.cueToReveal, didReveal: didReveal, shape: { [model, list] in RowShape(list.values(of: $0, model), hasSpeech: STTLayerVisibility(model).on($0, model) != .none) }
            ) {
                ClassicHeader()
            } row: { [model, list] cue in
                ClassicRow(cue: cue, list: list).listRow(cue, in: list).environment(model)
            }
            .liftsRows(of: list.reorder, radius: Radius.xs)
        }
    }

    private func didReveal(_ reveal: CueReveal) {
        if model.cueToReveal == reveal { model.cueToReveal = nil }
    }
}

private extension RowShape {
    init(_ line: CompareLine, hasSpeech: Bool) {
        self = []
        if line.warning != nil { insert(.warning) }
        if line.review != nil { insert(.review) }
        if line.isSign { insert(.sign) }
        if hasSpeech, !line.original.isEmpty || !line.romanized.isEmpty || !line.english.isEmpty { insert(.transcripts) }
        if !line.song.isEmpty { insert(.song) }
        if line.isTop { insert(.top) }
        if line.isVerified { insert(.verified) }
        if !line.reasons.isEmpty { insert(.reasons) }
        if !line.speaker.isEmpty { insert(.speaker) }
        if line.hasTwoLines { insert(.twoLines) }
    }
}

private extension View {
    func listRow(_ cue: SubtitleCue, in list: STTCompareList) -> some View {
        WholeHeight { self }
            .reorderRow(cue.uid, in: list.reorder)
            .contextMenu { RowMenu(cue: cue, list: list) }
    }
}

/// What the buttons of a row do, for the line that the row shows now. A row keeps the same object when it goes on to another line.
/// Without a line, as in the Component Gallery, nothing happens.
final class LineActions {
    private var cue: SubtitleCue?
    /// The line can be deleted while its row is still there.
    private var uid = UUID()
    private var list: STTCompareList?
    private var model: AppModel?
    private weak var undoManager: UndoManager?

    func follow(_ cue: SubtitleCue, in list: STTCompareList, model: AppModel, undoManager: UndoManager?) {
        (self.cue, uid, self.list, self.model, self.undoManager) = (cue, cue.uid, list, model, undoManager)
    }

    private func perform(_ action: (SubtitleCue, STTCompareList, AppModel) -> Void) {
        if let cue, let list, let model { action(cue, list, model) }
    }

    /// Changes what is selected first, for actions on the selected line.
    private func performSelected(_ action: (SubtitleCue, AppModel) -> Void) {
        perform { cue, _, model in
            model.selectedCueUID = cue.uid
            action(cue, model)
        }
    }

    var isSelected: Bool {
        guard let list, let model else { return true }
        return list.isSelected(uid, model)
    }

    /// The one line that the editor shows, also among others that are selected with it.
    var isActive: Bool { model?.selectedCueUID == uid }

    var isPlaying: Bool {
        model?.isPlayingAudioClip(of: uid) == true
    }

    /// **Combine with Next**, or **Combine Selected Lines** while the line is part of a selection.
    var combineButton: CombineLinesButton {
        guard let cue, let list, let model else { return CombineLinesButton(selectedCount: 1, issue: nil) {} }
        let picked = model.lineSelection.ids, isPicked = picked.contains(cue.uid)
        return CombineLinesButton(
            selectedCount: isPicked ? picked.count : 1, issue: isPicked ? model.combineIssue(in: list.episodeCues(model)) : nil,
            next: list.nextLine(after: cue)
        ) { [self] in perform { $2.combineLines(at: $0.uid, undoManager: undoManager) } }
    }

    func click(_ modifiers: NSEvent.ModifierFlags) {
        perform { cue, list, model in
            // What was typed in a row of Classic is stored before another line is chosen.
            list.inline.end(model, undoManager)
            list.click(cue.uid, modifiers, model)
        }
    }
    func openFrame() { perform { $1.openFrameSheet(for: $0, $2) } }
    func editInRow() { perform { $1.editInRow($0, $2, undoManager) } }
    /// 20s: selects the line and puts the cursor into its text, where the click was. A line with locked text is only selected.
    func clickText(at point: NSPoint) {
        // Its box has the cursor already.
        guard list?.inline.cueUID != uid else { return }
        click([])
        perform { if $0.cueLocks.canMutateText { $1.editInRow($0, $2, undoManager, at: point) } }
    }
    /// Nil where the row shows all of its text.
    func cutOffText(in width: CGFloat) -> String? {
        guard let cue, ClassicText.isCutOff(cue.editedText, isItalic: cue.isItalic, in: width) else { return nil }
        return cue.editedText
    }
    func togglePlaying() { performSelected { $1.toggleAudioClip(for: $0) } }
    func verify() { perform { $1.verifyAndJumpNext($0, $2, undoManager) } }
    func polish() { perform { $2.openDialoguePolisher(forCueUID: $0.uid) } }
    func fillFromForeignSub() { perform { cue, _, model in _ = model.fillCueFromForeignReference(cueUID: cue.uid, undoManager: undoManager) } }
    func toggleBookmark() { perform { $2.toggleCueBookmark(uid: $0.uid, undoManager: undoManager) } }
    func toggleTextLock() { perform { $2.toggleCueTextLock(uid: $0.uid, undoManager: undoManager) } }
    func toggleTimingLock() { perform { $2.toggleCueTimingLock(uid: $0.uid, undoManager: undoManager) } }
    func toggleTextApproval() { perform { $2.toggleCueTextApproval(uid: $0.uid, undoManager: undoManager) } }
    func snapToSceneCutCrossing(for line: UUID? = nil) {
        if let line, uid != line { return }
        model?.snapCueToSceneCutCrossing(uid: uid, undoManager: undoManager)
    }
    func toggleTimingApproval() { perform { $2.toggleCueTimingApproval(uid: $0.uid, undoManager: undoManager) } }
    func toggleItalic() { performSelected { $1.toggleSelectedCueItalic(undoManager: undoManager) } }
    func toggleTop() { performSelected { $1.toggleSelectedCueTopZone(undoManager: undoManager) } }
    func toggleDualSpeaker() { performSelected { $1.toggleSelectedCueDualSpeaker(undoManager: undoManager) } }
    func toggleTypeset() { perform { $2.toggleCueTypeset(uid: $0.uid, undoManager: undoManager) } }
    func toggleSign() { perform { $2.setCueSign(!$0.isTaggedSign, uid: $0.uid, undoManager: undoManager) } }
    func toggle(_ tag: LineTag) { perform { $2.toggleTag(tag, on: [$0.uid], undoManager: undoManager) } }
    func fixHygiene() { perform { $2.fixHygiene(uid: $0.uid, undoManager: undoManager) } }
    func dismissHygiene() { perform { $2.dismissHygiene(uid: $0.uid, undoManager: undoManager) } }
    func split() { perform { $2.openSplit($0) } }
    func delete() { perform { $2.deleteCue(uid: $0.uid, undoManager: undoManager) } }

    func nudge(isEnd: Bool, by ms: Int) {
        perform { $2.nudgeCueTiming(uid: $0.uid, deltaStartMs: isEnd ? 0 : ms, deltaEndMs: isEnd ? ms : 0, undoManager: undoManager) }
    }

    func nudgeFrame(_ edge: CueEdge, by delta: Int) {
        perform { $2.nudgeFrame(by: delta, edge, of: $0.uid, undoManager: undoManager) }
    }

    func edit(_ text: String, _ rationale: String) {
        perform { $2.updateCueText(uid: $0.uid, newText: text, logReleaseNoteIfTracked: true, rationale: rationale, undoManager: undoManager) }
    }

    func copyTranscript(_ rationale: String) { perform { cue, _, _ in edit(cue.sttEnglish, rationale) } }

    func insertTranscriptBelow() {
        perform { cue, _, _ in
            let isEmpty = cue.editedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            edit(isEmpty ? cue.sttEnglish : "\(cue.editedText)\n\(cue.sttEnglish)", "Inserted aligned English STT line below OCR text")
        }
    }
}

/// The parts of a row that have a tag to show, for `SteadyPart`.
struct SignPart: Equatable {
    let isSign: Bool
    let comment: String
    let isLocked: Bool

    init(_ line: CompareLine) { (isSign, comment, isLocked) = (line.isSign, line.signComment, !line.locks.canMutateText) }
}

/// The note of a sign belongs to its line, so the box has to know when the row goes on to another one.
struct SignNote: Equatable {
    let uid: UUID
    let part: SignPart

    init(_ line: CompareLine) { (uid, part) = (line.uid, SignPart(line)) }
}

struct SongPart: Equatable {
    let song: SongTag
    let isLocked: Bool

    init(_ line: CompareLine) { (song, isLocked) = (line.song, !line.locks.canMutateText) }
}

extension SignTag {
    init(_ part: SignPart, _ actions: LineActions) {
        // The note is saved when the typing ends, and by then the row can show another line.
        let save = actions.signCommentAction
        self.init(isSign: part.isSign, comment: part.comment, isLocked: part.isLocked, toggle: { actions.toggleSign() }, setComment: save)
    }
}

extension LineTagButtons {
    init(_ part: SongPart, _ actions: LineActions) {
        self.init(active: Set(LineTagButtons.song.filter { $0.isOn(part.song) }), isLocked: part.isLocked, toggle: { actions.toggle($0) })
    }
}

extension LineActions {
    /// Keeps to the line that the row shows now.
    var signCommentAction: @MainActor (String) -> Void {
        guard let cue, let model else { return { _ in } }
        return { [uid = cue.uid, weak undoManager] in model.setSignComment($0, uid: uid, undoManager: undoManager) }
    }
}

extension CompareLine {
    init(_ cue: SubtitleCue, in list: STTCompareList, model: AppModel) {
        self.init(
            uid: cue.uid, index: cue.index, startMs: cue.startMs, endMs: cue.endMs, isItalic: cue.isItalic,
            isTop: cue.zoneRaw == ZoneKind.top.rawValue, isDualSpeaker: cue.isDualSpeaker, isTypeset: cue.isTypeset,
            visionDraft: cue.showsVisionDraft, isVerified: cue.isVerified, isBookmarked: cue.isBookmarked, reasons: cue.shownFlagReasons, original: cue.sttOriginal,
            romanized: cue.sttRomanized, english: cue.sttEnglish, speaker: cue.sttSpeakerLabel,
            speakerHelp: cue.sttReconciliationTooltip, isNearDuplicate: list.index.nearDuplicateIDs.contains(cue.uid),
            isSign: cue.isTaggedSign, signComment: cue.signComment, song: cue.song, locks: cue.cueLocks,
            isDrawing: model.isCueVectorDrawing(cue), width: list.widths.report(for: cue), warning: list.hygiene.warning(for: cue),
            cutCrossing: list.cutCrossings.crossing(for: cue), review: KitCueReviewControls.Values(reviewing: cue), hasTwoLines: cue.editedText.contains("\n"),
            foreignReferenceText: cue.foreignReferenceText,
            labels: model.sttCompareTimingDisplay == .frames ? Times(model.frameRange(of: cue)) : Times(startMs: cue.startMs, endMs: cue.endMs)
        )
    }
}

// MARK: - Detailed

private struct CardRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let cue: SubtitleCue
    let list: STTCompareList
    @State private var actions = LineActions()

    var body: some View {
        let _ = actions.follow(cue, in: list, model: model, undoManager: undoManager)
        STTCompareCard(
            line: list.values(of: cue, model),
            text: Binding(get: { cue.editedText }, set: { [actions] in actions.edit($0, "Inline Sub Review edit") }),
            layers: STTLayerVisibility(model).on(cue, model), actions: actions,
            source: .init(
                cue: cue, focus: Bindable(list).focusedCueUID, spelling: list.spelling,
                handle: RowHandle(cue, in: list, model: model, undoManager: undoManager)
            )
        )
    }
}

// MARK: - Compact

/// The three columns, for the header and every row. The text gets the width of its buttons as soon as the transcripts have enough
/// left, so a row is two lines tall. On a small page the buttons wrap instead.
private nonisolated struct TableColumns: PlainLayout {
    private func columns(in width: CGFloat) -> [(x: CGFloat, width: CGFloat)] {
        let gaps = 2 * Space.md, row = LayoutMetric.compareEditorWidth
        let isWide = width >= LayoutMetric.comparePlaceWidth + gaps + row + LayoutMetric.compareTranscriptsWidth
        let place = isWide ? LayoutMetric.comparePlaceWidth : LayoutMetric.compareNarrowPlaceWidth, rest = max(0, width - place - gaps)
        let editor = max(rest * 0.53, isWide ? row : min(LayoutMetric.compareNarrowEditorWidth, rest)).rounded()
        return [(0, place), (place + Space.md, editor), (place + gaps + editor, rest - editor)]
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: LayoutMetric.compactPageWidth, height: 0)).width
        let heights = zip(subviews, columns(in: width)).map { $0.sizeThatFits(.init(width: $1.width, height: nil)).height }
        return CGSize(width: width, height: heights.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, column) in zip(subviews, columns(in: bounds.width)) {
            subview.place(at: CGPoint(x: bounds.minX + column.x, y: bounds.minY), proposal: .init(width: column.width, height: nil))
        }
    }
}

private struct TableHeader: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            TableColumns {
                Text("Cue / Time")
                Text("Editable OCR Subtitle")
                Text("Aligned Audio STT Layers")
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.xs)

            Divider()
        }
    }
}

private struct TableRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let cue: SubtitleCue
    let list: STTCompareList
    @State private var actions = LineActions()

    var body: some View {
        let _ = actions.follow(cue, in: list, model: model, undoManager: undoManager)
        let line = list.values(of: cue, model), shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        TableColumns {
            HStack(alignment: .top, spacing: Space.sm) {
                RowHandle(cue, in: list, model: model, undoManager: undoManager)
                RowPart(step: 2) { Place(line: line, actions: actions) }
            }
            editor(line)
            RowPart(step: 9) {
                Transcripts(line: line, layers: STTLayerVisibility(model).on(cue, model), hasDivergence: cue.hasSTTMismatch, actions: actions)
            }
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .background { SteadyPart(line.uid, actions) { _, actions in Ground(isSelected: actions.isSelected) } }
        .contentShape(shape)
        .onTapGesture { [actions] in actions.click(NSEvent.modifierFlags) }
    }

    /// The color and outline of the row, which are all that a selection changes.
    private struct Ground: View {
        let isSelected: Bool

        var body: some View {
            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                .fill(isSelected ? Palette.accentSoft : Surface.card)
                .strokeBorder(isSelected ? Palette.accent : Surface.hairline, lineWidth: isSelected ? 1.5 : 1)
        }
    }

    /// The start of a line as a time, or as much of its frames as there is room for. Its row never gets taller for them.
    private struct PlaceTimes: View {
        let times: CompareLine.Times

        var body: some View {
            if let spoken = times.spoken {
                PaintedText(texts: times.places, font: .caption2, isSecondary: true, spoken: spoken)
                    .help(Text(verbatim: times.places[0]))
            } else {
                PaintedText(texts: [times.start], font: .caption2, isSecondary: true)
            }
        }
    }

    /// Two rows: the number with the time and the marks of signs and songs, and the buttons for sound, **Verify** and AI with the
    /// badges of the line.
    private struct Place: View {
        let line: CompareLine
        let actions: LineActions

        var body: some View {
            KeptStack(spacing: Space.xs) {
                WrappingRow(spacing: Space.xs) {
                    PaintedText(texts: [String(format: "#%03d", line.index)], font: .caption)
                    SteadyPart(line.isBookmarked, actions) { isMarked, actions in
                        ReviewBookmarkButton(marked: isMarked) { actions.toggleBookmark() }
                    }
                    PlaceTimes(times: line.times)
                        .rowFilling()
                    KeptPart(line.isSign ? line.signComment : nil, actions) { comment, _ in LineMarkPill(mark: .sign(comment: comment)) }
                    KeptPart(line.song.isEmpty ? nil : line.song, actions) { song, _ in SongMarks(song: song) }
                    KeptPart(line.isNearDuplicate ? true : nil, actions) { _, _ in NearDuplicateMark() }
                }
                WrappingRow(spacing: Space.xs) {
                    SteadyPart(Number(uid: line.uid, index: line.index), actions) { number, actions in
                        IconButton(symbol: actions.isPlaying ? "stop.fill" : "play.fill", help: "Play audio clip (⌥Space)") { actions.togglePlaying() }
                            .accessibilityLabel(Text(verbatim: "\(actions.isPlaying ? "Stop" : "Play") audio clip for cue #\(number.index)"))
                    }

                    SteadyPart(true, actions) { _, actions in
                        IconButton(symbol: "checkmark", help: "Verify & advance (⌘Return)") { actions.verify() }
                    }
                    .accessibilityLabel(Text(verbatim: "Verify cue #\(line.index) and advance"))

                    SteadyPart(line.isDrawing, actions) { isDrawing, actions in
                        IconButton(
                            symbol: "sparkles",
                            help: isDrawing ? "Disabled for \\p[1-9] vector drawing cues" : "Open Single-Line AI Dialogue Polisher (⇧⌘P)"
                        ) { actions.polish() }
                        .disabled(isDrawing)
                    }
                    .accessibilityLabel(Text(verbatim: "Polish cue #\(line.index)"))

                    KeptPart(line.visionDraft ? true : nil, actions) { _, _ in LineMarkPill(mark: .visionDraft) }
                    KeptPart(line.isVerified ? true : nil, actions) { _, _ in LineMarkPill(mark: .verified) }
                    KeptPart(line.isTop ? true : nil, actions) { _, _ in LineMarkPill(mark: .top) }
                    SpeakerPart(line: line, actions: actions)
                }
            }
        }
    }

    private struct Number: Equatable {
        let uid: UUID
        let index: Int
    }

    private struct IconButton: View {
        let symbol: String
        let help: String
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                Image(systemName: symbol)
                    .font(.caption2)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .help(help)
        }
    }

    private func editor(_ line: CompareLine) -> some View {
        KeptStack(spacing: Space.xs) {
            RowPart(step: 5) {
                SpelledTextField(
                    title: "Subtitle text",
                    text: Binding(get: { cue.editedText }, set: { [actions] in actions.edit($0, "Inline STT table edit") }),
                    cue: cue, spelling: list.spelling, style: .callout, lines: 1...3,
                    help: "Edit the OCR subtitle text for this cue.", focus: Bindable(list).focusedCueUID,
                    onClick: { [actions] in actions.click($0) }
                )
                .kitConfidenceOutline(line.review?.confidence, radius: Radius.xs)
            }
            RowPart(step: 6) { HygieneRow(line: line, actions: actions) }
            RowPart(step: 6) {
                if let foreign = line.foreignReferenceText,
                   !foreign.isEmpty,
                   (actions.isSelected
                    || line.reasons.contains(CueFlagReason.missingOCRFromForeign.rawValue)
                    || line.reasons.contains(CueFlagReason.truncatedOCRFromForeign.rawValue))
                {
                    ForeignReferenceContextRow(
                        cueUID: line.uid,
                        foreignText: foreign,
                        isCoverageFlagged: line.reasons.contains(CueFlagReason.missingOCRFromForeign.rawValue)
                            || line.reasons.contains(CueFlagReason.truncatedOCRFromForeign.rawValue),
                        isTextLocked: !line.locks.canMutateText,
                        isCompact: true
                    ) {
                        actions.fillFromForeignSub()
                    }
                }
            }
            RowPart(step: 7) { ReviewAndTags(line: line, actions: actions) }
            RowPart(step: 8) {
                KeptPart(line.isSign ? SignNote(line) : nil, actions) { note, actions in
                    SignCommentField(tag: SignTag(note.part, actions), line: note.uid)
                }
            }
        }
    }

    /// The approvals and the tags in one row. The scores are symbols here, and the text box has the color of its score.
    private struct ReviewAndTags: View {
        let line: CompareLine
        let actions: LineActions

        var body: some View {
            WrappingRow(spacing: Space.xs) {
                KeptPart(line.review?.confidence, actions) { confidence, _ in KitTextConfidenceLabel(confidence: confidence) }
                    .labelStyle(.iconOnly)
                KeptPart(line.review?.timingWarning, actions) { warning, _ in KitLowTimingBadge(warning: warning) }
                    .labelStyle(.iconOnly)
                CutCrossingPart(line: line, actions: actions)
                KeptPart(line.review?.textApproved, actions) { isApproved, actions in
                    KitApprovalButton(subject: .text, isApproved: isApproved) { actions.toggleTextApproval() }
                }
                KeptPart(line.review?.timingApproved, actions) { isApproved, actions in
                    KitApprovalButton(subject: .timing, isApproved: isApproved) { actions.toggleTimingApproval() }
                }
                SteadyPart(SignPart(line), actions) { part, actions in SignTagButton(tag: SignTag(part, actions), isCompact: true) }
                SteadyPart(SongPart(line), actions) { part, actions in SongTagPicker(tags: LineTagButtons(part, actions), isCompact: true) }
            }
            .labelStyle(.titleOnly)
            .font(.caption2)
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
    }

    /// 20o: the texts are one picture, because SwiftUI measures and draws each of them on its own.
    private struct Transcripts: View {
        let line: CompareLine
        let layers: STTLayerVisibility
        let hasDivergence: Bool
        let actions: LineActions

        /// The texts below each other, with the button beside the last one.
        private nonisolated struct Columns: PlainLayout {
            struct Cache { var width: CGFloat?, paragraphs = PaintedParagraphs(), places: [CGRect] = [] }

            let paragraphs: PaintedParagraphs

            func makeCache(subviews: Subviews) -> Cache { Cache() }
            /// Kept, because a row is laid out again for each of its parts and Japanese takes long to measure.
            func updateCache(_ cache: inout Cache, subviews: Subviews) {}

            private func places(in width: CGFloat, _ cache: inout Cache) -> [CGRect] {
                if cache.width != width || cache.paragraphs != paragraphs {
                    cache = Cache(width: width, paragraphs: paragraphs, places: paragraphs.places(in: width))
                }
                return cache.places
            }

            func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
                let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: LayoutMetric.compareTranscriptsWidth, height: 0)).width
                return CGSize(width: width, height: places(in: width, &cache).last?.maxY ?? 0)
            }

            func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
                subviews.first?.place(at: bounds.origin, proposal: .init(bounds.size))
                guard subviews.count > 1, let last = places(in: bounds.width, &cache).last else { return }
                subviews[1].place(at: CGPoint(x: bounds.maxX, y: bounds.minY + last.minY), anchor: .topTrailing, proposal: .unspecified)
            }
        }

        private var showsEnglish: Bool { layers.showEnglish && !line.english.isEmpty }

        private var paragraphs: PaintedParagraphs {
            var texts: [PaintedParagraphs.Text] = []
            if layers.showOriginal && !line.original.isEmpty { texts.append(.init(text: line.original, font: .caption, color: .labelColor)) }
            if layers.showRomanized && !line.romanized.isEmpty {
                texts.append(.init(text: line.romanized, font: .caption2, color: .secondaryLabelColor))
            }
            if showsEnglish { texts.append(.init(text: line.english, font: .caption, color: NSColor(hasDivergence ? Surface.warning : Palette.accentText))) }
            return PaintedParagraphs(texts: texts, spacing: 2, trailing: showsEnglish ? LayoutMetric.compareCopyWidth + Space.xs : 0)
        }

        var body: some View {
            let paragraphs = paragraphs
            Columns(paragraphs: paragraphs) {
                PaintedParagraphsPicture(paragraphs: paragraphs)
                if showsEnglish {
                    SteadyPart(true, actions) { _, actions in
                        Button("Copy") { actions.copyTranscript("Copied English STT from Split Table") }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .help("Copy English STT translation into OCR editor")
                    }
                }
            }
        }
    }
}

/// Who speaks, when the audio stages could tell.
struct SpeakerPart: View {
    private struct Part: Equatable {
        let name: String
        let help: String
    }

    let line: CompareLine
    let actions: LineActions

    var body: some View {
        KeptPart(line.speaker.isEmpty ? nil : Part(name: line.speaker, help: line.speakerHelp), actions) { part, _ in
            StatusBadge(title: part.name, symbol: "person.wave.2", tone: .info)
                .help(part.help.isEmpty ? "Speaker \(part.name)" : part.help)
        }
    }
}

/// The punctuation and spacing problems of the line in a row.
struct HygieneRow: View {
    private struct Part: Equatable {
        let warning: CueHygieneIndex.Warning
        let isLocked: Bool
    }

    let line: CompareLine
    let actions: LineActions

    var body: some View {
        KeptPart(line.warning.map { Part(warning: $0, isLocked: !line.locks.canMutateText) }, actions) { part, actions in
            HygieneCallout(
                findings: part.warning.findings, suggestion: part.warning.suggestion, isLocked: part.isLocked,
                fix: { actions.fixHygiene() }, dismiss: { actions.dismissHygiene() }
            )
        }
    }
}

// MARK: - Parts of All

extension RowHandle {
    init(_ cue: SubtitleCue, in list: STTCompareList, model: AppModel, undoManager: UndoManager?) {
        let uid = cue.uid
        self.init(
            id: uid, label: "Move line \(cue.index)", reorder: list.reorder,
            spacing: model.sttCompareViewMode.rowSpacing,
            moving: { model.lineTargets(uid) },
            rows: { model.sttCompareRows(inEpisodeOf: uid) },
            select: { list.click(uid, $0, model) },
            move: { model.moveCues($0, to: $1, undoManager: undoManager) },
            step: { model.moveCue(uid, by: $0, undoManager: undoManager) }
        )
    }
}

extension STTLayerVisibility {
    init(_ model: AppModel) {
        self.init(showOriginal: model.showSTTOriginal, showRomanized: model.showSTTRomanized, showEnglish: model.showSTTEnglish)
    }

    /// 21c: nothing for a sign while **Show Speech on Signs** is off. Only views of signs read that choice, so no other row is drawn again.
    func on(_ cue: SubtitleCue, _ model: AppModel) -> Self { cue.isSign && !model.subReviewTools.showsSpeechOnSigns ? .none : self }
}

/// Everything that needs no pointer: moving a line, combining it, tagging it and deleting it. Looked up when the menu opens.
private struct RowMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let cue: SubtitleCue
    let list: STTCompareList

    var body: some View {
        let uid = cue.uid, picked = model.lineSelection.ids
        let count = picked.contains(uid) ? picked.count : 1
        let isLast = list.row(1, from: cue) == nil
        if model.sttCompareViewMode == .classic {
            Button("Open Frame & Subtitle", systemImage: "rectangle.inset.filled") { list.openFrameSheet(for: cue, model) }
            Divider()
        }
        Button("Move Up", systemImage: "arrow.up") { model.moveCue(uid, by: -1, undoManager: undoManager) }
            .disabled(list.row(-1, from: cue) == nil)
        Button("Move Down", systemImage: "arrow.down") { model.moveCue(uid, by: 1, undoManager: undoManager) }
            .disabled(isLast)
        Divider()
        Button(CombineLinesCopy.title(selected: count), systemImage: "arrow.triangle.merge") {
            model.combineLines(at: uid, undoManager: undoManager)
        }
        .disabled(count < 2 && isLast)
        if let foreign = cue.foreignReferenceText, !foreign.isEmpty {
            Button("Fill from Foreign Sub", systemImage: "sparkles") {
                _ = model.fillCueFromForeignReference(cueUID: uid, undoManager: undoManager)
            }
            .disabled(!cue.cueLocks.canMutateText)
        }
        Button("OP/ED Lyrics…", systemImage: "music.note") {
            model.openThemeLyrics(for: cue.jobUID, section: cue.song.section)
        }
        LineTagMenuItems(cue: cue, targets: model.lineTargets(uid)) { tag, targets in
            list.tagNote = model.toggleTag(tag, on: targets, undoManager: undoManager).message
        }
        Button(count > 1 ? "Snap \(count) Lines to Frames" : "Snap to Frames", systemImage: "rectangle.split.3x1") {
            list.tagNote = model.snapToFrames(model.lineTargets(uid), undoManager: undoManager).message
        }
        .disabled(count == 1 && !cue.cueLocks.canMutateStart && !cue.cueLocks.canMutateEnd)
        if !cue.dismissedHygieneRaw.isEmpty {
            Button("Restore Dismissed Warnings", systemImage: "arrow.uturn.backward") {
                model.restoreDismissedHygiene(for: cue.jobUID, uid: uid, undoManager: undoManager)
            }
        }
        Divider()
        MarkSongButtons { model.markSelectionAsSong($0, at: uid, undoManager: undoManager) }
        Divider()
        Button("Delete Line", systemImage: "trash", role: .destructive) { model.deleteCue(uid: uid, undoManager: undoManager) }
            .disabled(!cue.cueLocks.permits(structural: true))
    }
}
