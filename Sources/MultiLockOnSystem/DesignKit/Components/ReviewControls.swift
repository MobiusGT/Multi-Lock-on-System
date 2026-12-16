import AppKit
import MultiLockOnSystemKit
import Observation
import SwiftUI

enum ReviewKey {
    case step(Int), play, playAV, text, timing, bookmark, edit, track(Int), verify, conflict(Int), toggleAB

    static let legend = "J/K next or previous · Space preview with 1.5 s pre-roll · T approve text · M approve timing · B bookmark · Return edit. Shortcuts pause while typing."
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
        switch key {
        case "j": self = .step(1)
        case "k": self = .step(-1)
        case "a": self = .toggleAB
        case "t": self = .text
        case "m": self = .timing
        case "b": self = .bookmark
        case "\r", "\u{3}": self = .edit
        default: return nil
        }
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
        view.handle = { [model, tab, handle] key in
            model.sidebar == tab && !model.showKitGallery && handle(key)
        }
    }

    static func dismantleNSView(_ view: Host, coordinator: ()) { view.stop() }

    final class Host: NSView {
        var handle: (@MainActor (ReviewKey) -> Bool)?
        private var token: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            token = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                let number = event.windowNumber
                let code = event.keyCode
                let keyText = event.charactersIgnoringModifiers?.lowercased() ?? ""
                let flags = event.modifierFlags.intersection([.shift, .control, .command, .option])
                let repeated = event.isARepeat
                let consumed = MainActor.assumeIsolated {
                    guard let self, let window = self.window, number == window.windowNumber, window.isKeyWindow,
                          !self.isHiddenOrHasHiddenAncestor, window.attachedSheet == nil,
                          !(window.firstResponder is NSTextView), !(window.firstResponder is NSTextField),
                          let key = ReviewKey(code: code, key: keyText, flags: flags) else { return false }
                    if repeated {
                        guard case .step = key else { return false }
                    }
                    return self.handle?(key) == true
                }
                return consumed ? nil : event
            }
        }

        func stop() {
            if let token { NSEvent.removeMonitor(token) }
            token = nil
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

enum ReviewChip: String, CaseIterable {
    case unapproved = "Unapproved", lowTiming = "Low Timing", fast = "High CPS"
    case modified = "Modified", bookmarked = "Bookmarked", effects = "Has Effects"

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
    @Binding var showWaveform: Bool
    /// Optional layout probe in the `page` area. A probed toolbar keeps a 24 pt grid row height.
    var probe: String? = nil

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

    private var content: some View {
        HStack(spacing: Space.sm) {
            QuickFilterChips(counts: counts, selection: $selection)
            HStack(spacing: Space.sm) {
                Button {
                    showWaveform.toggle()
                } label: {
                    Label("Waveform", systemImage: "waveform")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(showWaveform ? Palette.accentText : .primary)
                        .padding(.horizontal, Space.sm)
                        .padding(.vertical, Space.xs)
                }
                .buttonStyle(.plain)
                .kitGlassPill()
                .kitMotion(.snappy, value: showWaveform)
                .accessibilityAddTraits(showWaveform ? .isSelected : [])
                .help("Show audio and adjust timing for the selected line")
                InfoPopoverButton(title: "Review Shortcuts", message: ReviewKey.legend)
                    .padding(Space.xs)
                    .kitGlassPill()
            }
            .kitGlassContainer(spacing: Space.sm)
        }
    }
}

struct QuickFilterChips: View {
    let counts: [ReviewChip: Int]
    @Binding var selection: ReviewChip?
    var includeEffects = false

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Space.xs) {
                ForEach(ReviewChip.allCases.filter { includeEffects || $0 != .effects }, id: \.self) { chip in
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
        guard isTypeset || isTypesetSweepProbe || !typesetCategory.isEmpty ||
                !sttSpeakerLabel.isEmpty || editedText.contains("{") else { return nil }
        return SubtitleTimingAuditEngine.signReason(for: TimingAuditCueInput(SubCompareCue(
            id: uid, index: index, startMs: startMs, endMs: endMs, text: editedText,
            styleName: isTypeset || isTypesetSweepProbe ? "Typeset" : typesetCategory, actorName: sttSpeakerLabel
        )))
    }
}

extension KitCueReviewControls {
    init(reviewing cue: SubtitleCue, model: AppModel, undoManager: UndoManager?) {
        let warning = cue.timingWarningReason?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.init(
            confidence: cue.engineBText.isEmpty ? nil : Stage2ConfidenceTier(score: cue.stage2Confidence),
            timingWarning: cue.hasLowTimingConfidence && cue.reviewSignReason == nil
                ? (warning.isEmpty ? "Check the cue’s start and end times before export." : warning) : nil,
            textApproved: cue.userApprovedText, timingApproved: cue.userApprovedTiming,
            toggleText: { model.toggleCueTextApproval(uid: cue.uid, undoManager: undoManager) },
            toggleTiming: { model.toggleCueTimingApproval(uid: cue.uid, undoManager: undoManager) }
        )
    }
}

/// Track SwiftData field edits separately from query membership. Selection,
/// focus and playback changes can reuse the same counts and positions.
@Observable
final class CueReviewIndex {
    private(set) var visible: [SubtitleCue] = []
    private(set) var textsByJob: [UUID: [String]] = [:]
    private(set) var positions: [UUID: Int] = [:]
    private(set) var counts: [ReviewChip: Int] = [:]
    private(set) var buckets: [ReviewFilter: Int] = [:]
    private(set) var verified = 0
    private(set) var neighbors: [UUID: [WaveformNeighborSpan]] = [:]
    private(set) var revision = 0
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var entries: [Entry] = []

    private struct Entry {
        let cue: SubtitleCue
        let tags: Set<ReviewChip>
        let filters: Set<ReviewFilter>
        let hasTranscript: Bool
        let fields: [String]
        let verified: Bool
    }

    /// Arm one observation per data revision. Searching and changing filters
    /// only project the cached entries, without accumulating subscriptions.
    func rebuild(_ cues: [SubtitleCue]) {
        generation &+= 1
        let stamp = generation
        var texts: [UUID: [String]] = [:]
        var byFilter: [ReviewFilter: Int] = [:]
        var adjacent: [UUID: [WaveformNeighborSpan]] = [:]
        var previous: [UUID: WaveformNeighborSpan] = [:]
        entries = withObservationTracking {
            cues.map { cue in
                let text = cue.editedText
                texts[cue.jobUID, default: []].append(text)
                let sign = cue.reviewSignReason != nil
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
                return Entry(
                    cue: cue, tags: tags, filters: filters,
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
        textsByJob = texts
        neighbors = adjacent
        buckets = byFilter
    }

    func refresh(filter: ReviewFilter?, search: String, chip: ReviewChip?) {
        var rows: [SubtitleCue] = []
        var totals: [ReviewChip: Int] = [:]
        var verifiedCount = 0
        let requireSTT = filter == nil && entries.contains(where: \.hasTranscript)
        for entry in entries {
            if filter != nil && entry.verified { verifiedCount += 1 }
            guard entry.filters.contains(filter ?? .allCues), !requireSTT || entry.hasTranscript else { continue }
            if !search.isEmpty && !entry.fields.contains(where: { $0.localizedStandardContains(search) }) { continue }
            for tag in entry.tags { totals[tag, default: 0] += 1 }
            if let chip, !entry.tags.contains(chip) { continue }
            if filter == nil && entry.verified { verifiedCount += 1 }
            rows.append(entry.cue)
        }
        visible = rows
        positions = Dictionary(rows.enumerated().map { ($0.element.uid, $0.offset) }, uniquingKeysWith: { first, _ in first })
        counts = totals
        verified = verifiedCount
    }

    func selected(_ id: UUID?) -> SubtitleCue? {
        if let id, let index = positions[id] { return visible[index] }
        return visible.first
    }

    func step(from id: UUID?, by delta: Int) -> UUID? {
        guard !visible.isEmpty else { return nil }
        let position = id.flatMap { positions[$0] } ?? 0
        return visible[min(max(0, position + delta), visible.count - 1)].uid
    }
}
