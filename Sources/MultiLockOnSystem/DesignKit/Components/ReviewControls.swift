import AppKit
import MultiLockOnSystemKit
import Observation
import SwiftUI

enum ReviewKey {
    case step(Int), play, playAV, text, timing, bookmark, edit, track(Int), verify, conflict(Int), toggleAB
    /// ← and →, which only the gallery of STT Compare uses.
    case side(Int)
    /// 18m: ↑ and ↓, which only the list of STT Compare's **Classic** mode uses. Other lists have their own.
    case arrow(Int)
    /// Comma and period: one video frame back or forward in the gallery.
    case frame(Int)
    /// 18o: [ and ]: start or end the line at the frame that the video shows.
    case frameEdge(CueEdge)
    /// Escape, which ends a selection of several lines in STT Compare.
    case clearSelection

    static let legend = "J/K next or previous · Space preview with 1.5 s pre-roll · T approve text · M approve timing · B bookmark · Return edit. Shortcuts pause while typing."
    static let sttCompareLegend = "J/K next or previous · ⌥⌘↓/↑ next or previous mismatch · ⌥⌘[/] move the line up or down · ⇧-click or ⌘-click select several lines · Esc select one line again · Space preview with 1.5 s pre-roll · T approve text · M approve timing · B bookmark · Return edit. In Gallery: ←/→ next or previous line. In Classic: ↓/↑ next or previous line · Return or a double-click edits the text in the row, Return keeps it, Esc does not. In both: Space play or pause the video · ,/. one frame back or forward · [/] start or end the line at the frame of the video. Shortcuts pause while typing."
    static let subCompareLegend = "J/K next or previous · Space play audio clip · ⇧Space play audio & video section · T approve text · M approve timing · B bookmark · 1–4 pick a track · Return edit. Shortcuts pause while typing."
    static let timingFixerLegend = "J/K next or previous issue · Space preview with 1.5 s pre-roll · A toggle Original/Suggested A/B · M approve timing · B bookmark. Shortcuts pause while typing."

    init?(code: UInt16, key: String, flags: NSEvent.ModifierFlags) {
        if flags == [.command] || flags == [.command, .option] {
            if code == 36 && flags == [.command] { self = .verify; return }
            guard code == 125 || code == 126 else { return nil }
            let delta = code == 125 ? 1 : -1
            self = flags.contains(.option) ? .conflict(delta) : .step(delta)
            return
        }
        // ⇧Space is its own key so tabs that do not handle it let the event through.
        if code == 49 && flags == [.shift] { self = .playAV; return }
        guard flags.isEmpty || flags == [.option] else { return nil }
        if let digit = Int(key), (1...4).contains(digit) { self = .track(digit); return }
        if code == 49 { self = .play; return }
        guard flags.isEmpty else { return nil }
        if code == 53 { self = .clearSelection; return }
        if code == 123 || code == 124 { self = .side(code == 124 ? 1 : -1); return }
        if code == 125 || code == 126 { self = .arrow(code == 125 ? 1 : -1); return }
        switch key {
        case "j": self = .step(1)
        case "k": self = .step(-1)
        case "a": self = .toggleAB
        case "t": self = .text
        case "m": self = .timing
        case "b": self = .bookmark
        case ",": self = .frame(-1)
        case ".": self = .frame(1)
        case "[": self = .frameEdge(.start)
        case "]": self = .frameEdge(.end)
        case "\r", "\u{3}": self = .edit
        default: return nil
        }
    }
}

/// One key press, read from its event.
nonisolated struct KeyDown: Sendable {
    let code: UInt16
    let key: String
    let flags: NSEvent.ModifierFlags
    let isRepeat: Bool
    let windowNumber: Int
    /// 19k: whether the key was let go, for a view that asks for that too.
    let isUp: Bool
    /// When it happened, in seconds since the Mac started.
    let uptime: TimeInterval

    init(_ event: NSEvent) {
        code = event.keyCode
        key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        flags = event.modifierFlags.intersection([.shift, .control, .command, .option])
        isRepeat = event.isARepeat
        windowNumber = event.windowNumber
        (isUp, uptime) = (event.type == .keyUp, event.timestamp)
    }
}

/// Sees the keys of its own window before any other view does, for as long as it is in that window. A key it consumes
/// goes no further, so nothing else acts on it and macOS plays no alert sound for it.
class KeyMonitorView: NSView {
    private var token: Any?

    /// What it sees. Without another answer, keys that go down.
    var events: NSEvent.EventTypeMask { .keyDown }

    /// Whether this view used the key. `isEditingText` is true while a text box has the focus.
    func consumes(_ press: KeyDown, isEditingText: Bool) -> Bool { false }

    /// The window is in front with no sheet over it, and this view shows.
    final func receives(_ press: KeyDown) -> Bool {
        guard let window, press.windowNumber == window.windowNumber, window.isKeyWindow, window.attachedSheet == nil,
              !isHiddenOrHasHiddenAncestor else { return false }
        return consumes(press, isEditingText: window.firstResponder is NSTextView || window.firstResponder is NSTextField)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stop()
        guard window != nil else { return }
        token = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
            let press = KeyDown(event)
            return MainActor.assumeIsolated { self?.receives(press) == true } ? nil : event
        }
    }

    final func stop() {
        if let token { NSEvent.removeMonitor(token) }
        token = nil
    }
}

/// The attached view owns the monitor. Updates replace the handler, including
/// the current selection and window undo manager, without installing a second monitor.
struct ReviewKeyMonitor: NSViewRepresentable {
    @Environment(AppModel.self) private var model
    let tab: SidebarItem
    let handle: @MainActor (ReviewKey) -> Bool

    func makeNSView(context: Context) -> Host { Host() }

    func updateNSView(_ view: Host, context: Context) {
        view.isActive = { [model, tab] in model.sidebar == tab && !model.showKitGallery && !model.isTheaterQCEmbedded }
        view.handle = handle
    }

    static func dismantleNSView(_ view: Host, coordinator: ()) { view.stop() }

    final class Host: KeyMonitorView {
        var isActive: @MainActor () -> Bool = { false }
        var handle: @MainActor (ReviewKey) -> Bool = { _ in false }

        override func consumes(_ press: KeyDown, isEditingText: Bool) -> Bool {
            guard !isEditingText, isActive(), let key = ReviewKey(code: press.code, key: press.key, flags: press.flags) else {
                return false
            }
            guard press.isRepeat else { return handle(key) }
            switch key {
            case .step, .side, .arrow, .frame: return handle(key)
            // Holding a key approves or plays once.
            default: return true
            }
        }
    }
}

struct ReviewBookmarkButton: View {
    let marked: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            Label(marked ? "Remove Bookmark" : "Revisit Later", systemImage: marked ? "bookmark.fill" : "bookmark")
                .labelStyle(.iconOnly)
                .foregroundStyle(marked ? Palette.accentText : .secondary)
        }
        .controlSize(.small)
        .buttonStyle(.borderless)
        .help(marked ? "Remove bookmark (B)" : "Bookmark this line to revisit later (B)")
        .kitMotion(.snappy, value: marked)
    }
}

struct ReviewSignTag: View {
    let reason: String

    var body: some View {
        StatusBadge(title: "Sign", symbol: "signpost.right", tone: .neutral)
            .help("\(reason). Excluded from dialogue timing warnings.")
    }
}

/// **Combine with Next**, or **Combine Selected Lines** while the line is part of a selection.
struct CombineLinesButton: View {
    let selectedCount: Int
    let issue: CueCoalescingEngine.CombineIssue?
    var keepsFirst = true
    /// Names the line below where the order of the list decides which line is next. An empty name means there is none.
    var next: String? = nil
    let action: () -> Void

    private var isLast: Bool { selectedCount < 2 && next?.isEmpty == true }

    var body: some View {
        Button(action: action) {
            Label(CombineLinesCopy.title(selected: selectedCount), systemImage: "arrow.triangle.merge")
                .font(.caption)
        }
        .controlSize(.small)
        .fixedSize()
        .disabled(issue != nil || isLast)
        .help(
            isLast ? "No other line of this episode is below this one. Drag it above another line to combine the two"
                : CombineLinesCopy.help(selected: selectedCount, issue: issue, keepsFirst: keepsFirst, next: next)
        )
    }
}

/// Marks a line that nearly repeats the one before or after it.
struct NearDuplicateMark: View {
    var body: some View {
        Image(systemName: "square.on.square")
            .font(.caption)
            .foregroundStyle(Surface.info)
            .accessibilityLabel("Near-duplicate")
            .help("Nearly the same text as the line before or after it. Combine them, or approve the text to keep both")
    }
}

/// Offers to combine lines that nearly repeat each other. Shown only while there are some.
struct NearDuplicateBanner: View {
    let found: [CueCombination]
    /// `cue` in a job, `row` in Sub Compare.
    let noun: String
    let isShowingLines: Bool
    let toggleLines: @MainActor () -> Void
    let combine: @MainActor () -> Void

    var body: some View {
        let notice = EpisodeNotice.nearDuplicates(found, noun: noun, isShowingLines: isShowingLines, toggleLines: toggleLines, combine: combine)
        InlineBanner(notice)
        .gridProbe("near-duplicates", area: "page")
        .padding(.horizontal, Space.margin)
        .padding(.vertical, Space.sm)
        .overlay(alignment: .bottom) { Divider() }
    }
}

enum ReviewChip: String, CaseIterable {
    case unapproved = "Unapproved", lowTiming = "Low Timing", fast = "High CPS"
    case modified = "Modified", bookmarked = "Bookmarked", effects = "Has Effects"
    /// Shown only while there are near-duplicates.
    case nearDuplicate = "Near-Duplicates"

    static func matches(
        text: String, duration: Int, approved: Bool, lowTiming: Bool,
        modified: Bool, bookmarked: Bool, sign: Bool, effects: Bool = false
    ) -> Set<Self> {
        var tags = Set<Self>()
        if !approved { tags.insert(.unapproved) }
        if !sign && lowTiming { tags.insert(.lowTiming) }
        if !sign && text.lazy.filter({ !$0.isNewline }).count * 50 > max(0, duration) { tags.insert(.fast) }
        if modified { tags.insert(.modified) }
        if bookmarked { tags.insert(.bookmarked) }
        if effects { tags.insert(.effects) }
        return tags
    }
}

struct CueReviewToolbar: View {
    let counts: [ReviewChip: Int]
    @Binding var selection: ReviewChip?
    /// Nil where the waveform always shows, which leaves out its button.
    let showWaveform: Binding<Bool>?
    /// Optional layout probe in the `page` area. A probed toolbar keeps a 24 pt grid row height.
    var probe: String? = nil
    var legend = ReviewKey.legend
    let onFindReplace: () -> Void

    var body: some View {
        if let probe {
            content
                .frame(height: Space.xxl)
                .gridProbe(probe, area: "page")
                .padding(.horizontal, Space.margin)
                .padding(.vertical, Space.xs)
        } else {
            content
                .padding(.horizontal, Space.margin)
                .padding(.vertical, Space.xs)
        }
    }

    /// On a narrow page Waveform keeps only its symbol, so every filter stays readable.
    private var content: some View {
        ViewThatFits(in: .horizontal) {
            row(waveformStyle: .titleAndIcon)
            row(waveformStyle: .iconOnly)
        }
    }

    private func row(waveformStyle: some LabelStyle) -> some View {
        HStack(spacing: Space.sm) {
            QuickFilterChips(counts: counts, selection: $selection)
            HStack(spacing: Space.sm) {
                Button(action: onFindReplace) {
                    Label("Find & Replace", systemImage: "text.magnifyingglass")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, Space.sm)
                        .padding(.vertical, Space.xs)
                }
                .buttonStyle(.plain)
                .kitGlassPill()
                .fixedSize()
                .help("Replace a word or name in every cue at once, with a preview (⌥⌘F)")
                if let showWaveform { waveformButton(showWaveform, style: waveformStyle) }
                InfoPopoverButton(title: "Review Shortcuts", message: legend)
                    .padding(Space.xs)
                    .kitGlassPill()
            }
            .kitGlassContainer(spacing: Space.sm)
        }
    }

    private func waveformButton(_ isShown: Binding<Bool>, style: some LabelStyle) -> some View {
        Button {
            isShown.wrappedValue.toggle()
        } label: {
            Label("Waveform", systemImage: "waveform")
                .labelStyle(style)
                .font(.caption.weight(.medium))
                .foregroundStyle(isShown.wrappedValue ? Palette.accentText : .primary)
                .padding(.horizontal, Space.sm)
                .padding(.vertical, Space.xs)
        }
        .buttonStyle(.plain)
        .kitGlassPill()
        .kitMotion(.snappy, value: isShown.wrappedValue)
        .accessibilityAddTraits(isShown.wrappedValue ? .isSelected : [])
        .help("Show audio and adjust timing for the selected line")
    }
}

struct QuickFilterChips: View {
    let counts: [ReviewChip: Int]
    @Binding var selection: ReviewChip?
    var includeEffects = false

    private func isShown(_ chip: ReviewChip) -> Bool {
        switch chip {
        case .effects: includeEffects
        case .nearDuplicate: counts[chip, default: 0] > 0 || selection == chip
        default: true
        }
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Space.xs) {
                ForEach(ReviewChip.allCases.filter(isShown), id: \.self) { chip in
                    let selected = selection == chip
                    Button {
                        selection = selected ? nil : chip
                    } label: {
                        Text("\(chip.rawValue) \(counts[chip, default: 0])")
                            .font(.caption.weight(.medium).monospacedDigit())
                            .foregroundStyle(selected ? Palette.accentText : .secondary)
                            .padding(.horizontal, Space.sm)
                            .padding(.vertical, Space.xs)
                            .background(selected ? Palette.accentSoft : Surface.card, in: Capsule())
                            .overlay { Capsule().strokeBorder(selected ? Palette.accent : Surface.hairline) }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .help(selected ? "Clear quick filter" : "Show \(chip.rawValue.lowercased()) lines in the current results")
                    .kitMotion(.snappy, value: selected)
                }
            }
        }
    }
}

extension SubtitleCue {
    var reviewSignReason: String? {
        guard isSign || !typesetCategory.isEmpty ||
                !sttSpeakerLabel.isEmpty || editedText.contains("{") else { return nil }
        return SubtitleTimingAuditEngine.signReason(for: TimingAuditCueInput(SubCompareCue(
            id: uid, index: index, startMs: startMs, endMs: endMs, text: editedText,
            styleName: isSign ? "Typeset" : typesetCategory, actorName: sttSpeakerLabel
        )))
    }
}

extension KitCueReviewControls {
    init(reviewing cue: SubtitleCue, model: AppModel, undoManager: UndoManager?) {
        self.init(
            Values(reviewing: cue), toggleText: { model.toggleCueTextApproval(uid: cue.uid, undoManager: undoManager) },
            toggleTiming: { model.toggleCueTimingApproval(uid: cue.uid, undoManager: undoManager) }
        )
    }

    init(_ values: Values, _ actions: LineActions) {
        self.init(values, toggleText: { actions.toggleTextApproval() }, toggleTiming: { actions.toggleTimingApproval() })
    }
}

extension KitCueReviewControls.Values {
    init(reviewing cue: SubtitleCue) {
        let warning = cue.timingWarningReason?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.init(
            confidence: cue.engineBText.isEmpty ? nil : Stage2ConfidenceTier(score: cue.textConfidence),
            timingWarning: cue.hasLowTimingConfidence && cue.reviewSignReason == nil
                ? (warning.isEmpty ? "Check the cue’s start and end times before export." : warning) : nil,
            textApproved: cue.userApprovedText, timingApproved: cue.userApprovedTiming
        )
    }
}

/// Track SwiftData field edits separately from query membership. Selection,
/// focus and playback changes can reuse the same counts and positions.
@Observable
final class CueReviewIndex {
    /// The list and the place of every line in it change together. SwiftUI may draw between two changes.
    private var shown: (cues: [SubtitleCue], positions: [UUID: Int]) = ([], [:])
    var visible: [SubtitleCue] { shown.cues }
    var positions: [UUID: Int] { shown.positions }
    /// The episodes of the list. Each keeps its place while lines come and go.
    private(set) var episodes: [UUID] = []
    /// The lines of each one by number, also those that a filter hides. Only for a list that follows its own order.
    private(set) var cuesByEpisode: [UUID: [SubtitleCue]] = [:]
    /// The episodes with a line that somebody was heard to say.
    private(set) var spokenEpisodes: Set<UUID> = []
    private(set) var counts: [ReviewChip: Int] = [:]
    private(set) var buckets: [ReviewFilter: Int] = [:]
    private(set) var verified = 0
    private(set) var neighbors: [UUID: [WaveformNeighborSpan]] = [:]
    private(set) var nearDuplicates: [CueCombination] = []
    private(set) var nearDuplicateIDs: Set<UUID> = []
    private(set) var revision = 0
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var entries: [Entry] = []
    /// Flagged Review compares edits in the same pass that indexes the text for both pages.
    private typealias IndexedText = (text: String, edits: Edits?)
    @ObservationIgnored private var texts: [UUID: IndexedText] = [:]
    /// STT Compare shows the lines in the order they were dragged into. Neighbors in time stay neighbors.
    @ObservationIgnored private let followsListOrder: Bool

    // Only the Flagged Review workspace opts in. Keep IDs across selection and search, even while
    // verification hides them, so undo can show an already resolved cue again.
    @ObservationIgnored private let keepsEdits: Bool
    @ObservationIgnored private var kept: Set<UUID> = []
    private(set) var resolved: Set<UUID> = []

    init(followsListOrder: Bool = false, keepsEdits: Bool = false) {
        self.followsListOrder = followsListOrder
        self.keepsEdits = keepsEdits
    }

    func keep(_ id: UUID) {
        if keepsEdits, positions[id] != nil { kept.insert(id) }
    }

    func clearResolved() { kept.subtract(resolved) }
    func resetKept() { kept.removeAll() }

    /// Compare just the editable fields, never the findings themselves. A background recheck can
    /// withdraw a flag without anyone having touched that cue.
    private struct Edits: Equatable {
        let start, end: Int
        let zone, secondary, song: String
        let italic, dual, sign, typeset, karaoke: Bool
        let modifiedText, modifiedTiming, approvedText, approvedTiming, bookmarked: Bool

        init(_ cue: SubtitleCue) {
            (start, end) = (cue.startMs, cue.endMs)
            (zone, secondary, song) = (cue.zoneRaw, cue.secondaryText, cue.songSectionRaw)
            (italic, dual, sign, typeset, karaoke) = (cue.isItalic, cue.isDualSpeaker, cue.isTaggedSign, cue.isTypeset, cue.isKaraoke)
            (modifiedText, modifiedTiming) = (cue.userModifiedText, cue.userModifiedTiming)
            (approvedText, approvedTiming, bookmarked) = (cue.userApprovedText, cue.userApprovedTiming, cue.isBookmarked)
        }
    }

    private struct Entry {
        let cue: SubtitleCue
        let place: CueListItem?
        let tags: Set<ReviewChip>
        let filters: Set<ReviewFilter>
        let isSign: Bool
        let hasTranscript: Bool
        let fields: [String]
        let verified: Bool
    }

    /// Arm one observation per data revision. Searching and changing filters
    /// only project the cached entries, without accumulating subscriptions.
    func rebuild(_ cues: [SubtitleCue]) {
        generation &+= 1
        let stamp = generation
        var texts: [UUID: IndexedText] = [:], spoken: Set<UUID> = [], known: Set<UUID> = []
        var found: [UUID] = []
        var byFilter: [ReviewFilter: Int] = [:]
        var adjacent: [UUID: [WaveformNeighborSpan]] = [:]
        var previous: [UUID: WaveformNeighborSpan] = [:]
        let wasVisible = positions
        entries = withObservationTracking {
            cues.map { cue in
                let text = cue.editedText
                if known.insert(cue.jobUID).inserted { found.append(cue.jobUID) }
                let edits = keepsEdits ? Edits(cue) : nil
                if keepsEdits, wasVisible[cue.uid] != nil, let previous = self.texts[cue.uid],
                   previous.text != text || previous.edits != edits {
                    kept.insert(cue.uid)
                }
                texts[cue.uid] = (text, edits)
                let sign = cue.reviewSignReason != nil
                if !cue.isNoise, !cue.isSign, cue.sttSpeakerLabel.contains(where: { !$0.isWhitespace }) { spoken.insert(cue.jobUID) }
                if !cue.isNoise && !sign {
                    let span = WaveformNeighborSpan(id: cue.uid, startMs: cue.startMs, endMs: cue.endMs, label: "#\(cue.index)")
                    if let prior = previous.updateValue(span, forKey: cue.jobUID) {
                        adjacent[cue.uid, default: []].append(prior)
                        adjacent[prior.id, default: []].append(span)
                    }
                }
                let filters = Set(ReviewFilter.allCases.filter { $0.matches(cue) })
                for bucket in filters { byFilter[bucket, default: 0] += 1 }
                let tags = ReviewChip.matches(
                    text: text, duration: cue.endMs - cue.startMs,
                    approved: cue.userApprovedText && cue.userApprovedTiming, lowTiming: cue.hasLowTimingConfidence,
                    modified: cue.userModifiedText || cue.userModifiedTiming, bookmarked: cue.isBookmarked, sign: sign
                )
                let stt = [cue.sttOriginal, cue.sttRomanized, cue.sttEnglish]
                // The hygiene warnings of STT Compare depend on these too, so a change must bump `revision`.
                if followsListOrder { _ = (cue.dismissedHygieneRaw, cue.cueLocks) }
                return Entry(
                    cue: cue, place: followsListOrder ? cue.listItem : nil, tags: tags, filters: filters, isSign: cue.isSign,
                    hasTranscript: !cue.isNoise && stt.contains { !$0.isEmpty },
                    fields: [text, cue.engineAText, cue.engineBText] + stt, verified: cue.isVerified && !cue.isNoise
                )
            }
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.generation == stamp else { return }
                self.revision &+= 1
            }
        }
        // SwiftUI draws again what reads one of these, also when it gets the same value. Most typing changes none of them.
        let episodes = self.episodes.filter(known.contains) + found.filter { !self.episodes.contains($0) }
        if episodes != self.episodes { self.episodes = episodes }
        if followsListOrder {
            // Every episode has cue numbers and an order of its own. While none is selected, they follow each other.
            let byID = Dictionary(entries.map { ($0.cue.uid, $0) }, uniquingKeysWith: { first, _ in first })
            let groups = Dictionary(grouping: entries, by: \.cue.jobUID)
            let cues = groups.mapValues { $0.map(\.cue) }
            if cues != cuesByEpisode { cuesByEpisode = cues }
            entries = episodes.flatMap { CueListOrderEngine.ordered(groups[$0, default: []].compactMap(\.place)) }.compactMap { byID[$0] }
        }
        if keepsEdits { kept.formIntersection(texts.keys) }
        self.texts = texts
        if spoken != spokenEpisodes { spokenEpisodes = spoken }
        if adjacent != neighbors { neighbors = adjacent }
        if byFilter != buckets { buckets = byFilter }
    }

    /// Whether someone typed in a line since the last `rebuild`.
    func isBehind(_ cue: SubtitleCue) -> Bool { texts[cue.uid].map { $0.text != cue.editedText } ?? false }

    /// Compares neighboring cues off the main actor. Returns true when the result changed and needs a `refresh`.
    func findNearDuplicates(in cues: [SubtitleCue]) async -> Bool {
        let found = await NearDuplicateFinder.find(in: AppModel.nearDuplicateLines(cues))
        guard !Task.isCancelled, found != nearDuplicates else { return false }
        setNearDuplicates(found)
        return true
    }

    func setNearDuplicates(_ found: [CueCombination]) {
        nearDuplicates = found
        nearDuplicateIDs = Set(found.flatMap(\.ids))
    }

    func refresh(filter: ReviewFilter?, search: String, chip: ReviewChip?) {
        var rows: [SubtitleCue] = []
        var totals: [ReviewChip: Int] = [:]
        var verifiedCount = 0
        var resolvedIDs: Set<UUID> = []
        let requireSTT = filter == nil && entries.contains(where: \.hasTranscript)
        for entry in entries {
            if filter != nil && entry.verified { verifiedCount += 1 }
            let matches = entry.filters.contains(filter ?? .allCues)
            let isKept = keepsEdits && filter != .noise && !entry.verified
                && !entry.filters.contains(.noise) && kept.contains(entry.cue.uid)
            guard matches || isKept, !requireSTT || entry.hasTranscript || entry.isSign else { continue }
            if !search.isEmpty && !entry.fields.contains(where: { $0.localizedStandardContains(search) }) { continue }
            let tags = nearDuplicateIDs.contains(entry.cue.uid) ? entry.tags.union([.nearDuplicate]) : entry.tags
            if matches {
                for tag in tags { totals[tag, default: 0] += 1 }
            }
            if !matches || (chip.map(tags.contains) == false) {
                guard isKept else { continue }
                resolvedIDs.insert(entry.cue.uid)
            }
            if filter == nil && entry.verified { verifiedCount += 1 }
            rows.append(entry.cue)
        }
        if resolvedIDs != resolved { resolved = resolvedIDs }
        if rows != shown.cues || rows.count != shown.positions.count {
            shown = (rows, Dictionary(rows.enumerated().map { ($0.element.uid, $0.offset) }, uniquingKeysWith: { first, _ in first }))
        }
        if totals != counts { counts = totals }
        if verifiedCount != verified { verified = verifiedCount }
    }

    func selected(_ id: UUID?) -> SubtitleCue? {
        if let id, let index = positions[id] { return visible[index] }
        return visible.first
    }

    /// The episode of the selected line, for the tools that work on one episode while the list shows several.
    func selectedEpisode(_ id: UUID?) -> UUID? { selected(id)?.jobUID ?? episodes.first }

    func step(from id: UUID?, by delta: Int) -> UUID? {
        guard !visible.isEmpty else { return nil }
        let position = id.flatMap { positions[$0] } ?? 0
        return visible[min(max(0, position + delta), visible.count - 1)].uid
    }
}
