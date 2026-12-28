import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19d-3b The syllables of a line on its sound

/// The syllables of one line with its place in the video.
struct SyllableTrack: Equatable {
    /// Of the cue, the lyric line of a song, or the line of the Karaoke page.
    let line: AnyHashable
    let karaoke: CueKaraoke
    let startMs: Int
    let endMs: Int
    /// With locked timing the syllables can only be played.
    var isLocked = false
    /// Off for lines whose syllables come from their readings.
    var canSplit = true

    var totalCs: Int { max(0, (endMs - startMs) / 10) }

    func ms(ofBoundary index: Int, in karaoke: CueKaraoke? = nil) -> Int { startMs + (karaoke ?? self.karaoke).boundaries[index] * 10 }

    /// The time of a syllable in the video, or nil without any.
    func span(of index: Int, in karaoke: CueKaraoke) -> ClosedRange<Int>? {
        karaoke.span(of: index).flatMap { $0.isEmpty ? nil : startMs + $0.lowerBound * 10...startMs + $0.upperBound * 10 }
    }
}

/// What the strips do with the syllables of a line.
struct SyllableActions {
    let play: @MainActor (ClosedRange<Int>) -> Void
    /// Each call is one `⌘Z` step: the syllables, the ones that they replace, and what was done.
    let commit: @MainActor (_ new: CueKaraoke, _ old: CueKaraoke, _ name: String) -> Void
    /// 19i: starts a new line at a syllable. Nil where a line stays one line.
    var splitLine: (@MainActor (Int) -> Void)?
}

/// What the pointer does. It belongs to the strips of one line and never to the model, so a drag draws only the dividers again. The
/// line changes once, when the button is let go.
@MainActor
@Observable
final class SyllableDrag {
    private(set) var index: Int?
    private(set) var moved: CueKaraoke?
    var hovered: Int?
    /// What the drag started with. A line that changes in the meantime keeps its change.
    @ObservationIgnored private var start: SyllableTrack?

    func karaoke(of track: SyllableTrack) -> CueKaraoke { start?.line == track.line ? moved ?? track.karaoke : track.karaoke }

    func begin(_ index: Int, on track: SyllableTrack) {
        guard !track.isLocked, start == nil else { return }
        (self.index, start, moved) = (index, track, track.karaoke)
    }

    func move(toMs ms: Int) {
        guard let start, let index else { return }
        let next = start.karaoke.movingBoundary(index, toCs: Int((Double(ms - start.startMs) / 10).rounded()), totalCs: start.totalCs)
        if next != moved { moved = next }
    }

    /// Ends the drag. Nil when nothing moved.
    func end() -> (new: CueKaraoke, old: CueKaraoke)? {
        defer { cancel() }
        guard let start, let moved, moved != start.karaoke else { return nil }
        return (moved, start.karaoke)
    }

    func cancel() { (index, start, moved) = (nil, nil, nil) }
}

/// Where a time is on a strip.
nonisolated private struct SyllableScale {
    let viewport: WaveformViewport
    let width: CGFloat

    func x(_ ms: Int) -> CGFloat { width * CGFloat(ms - viewport.startMs) / CGFloat(max(1, viewport.spanMs)) }
    func ms(_ x: CGFloat) -> Int { viewport.startMs + Int((x / max(1, width) * CGFloat(viewport.spanMs)).rounded()) }
}

/// The lines between the syllables, over a waveform or a spectrogram. Everywhere else a click still reaches the strip below.
struct SyllableDividers: View {
    let track: SyllableTrack
    let viewport: WaveformViewport
    let drag: SyllableDrag
    let actions: SyllableActions
    /// Where the strip has handles for the start and the end of the line. Those win at the same place.
    var keepsLineHandles = false
    @GestureState private var isDragging = false

    /// How far from a divider the pointer takes it.
    private static let reach: CGFloat = 5
    /// Of the handles of the line.
    private static let handleReach: CGFloat = 10

    var body: some View {
        GeometryReader { proxy in
            let scale = SyllableScale(viewport: viewport, width: proxy.size.width)
            SyllableRails(track: track, scale: scale, drag: drag, height: proxy.size.height)
                .contentShape(targets(scale, height: proxy.size.height))
                .onContinuousHover { phase in
                    if case .active(let point) = phase { hover(boundary(at: point.x, scale)) } else { hover(nil) }
                }
                .pointerStyle(.columnResize)
                .gesture(gesture(scale))
        }
        .onChange(of: isDragging) { _, isDragging in if !isDragging { drag.cancel() } }
        .onDisappear { drag.cancel() }
        // A locked line leaves every click to the strip.
        .allowsHitTesting(!track.isLocked)
        .help("Drag to change when the next syllable starts (undo with ⌘Z)")
        .accessibilityHidden(true)
    }

    private func gesture(_ scale: SyllableScale) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .updating($isDragging) { _, isDragging, _ in isDragging = true }
            .onChanged { value in
                if drag.index == nil, let index = boundary(at: value.startLocation.x, scale) { drag.begin(index, on: track) }
                // The divider stays under the place where it was taken.
                if let index = drag.index { drag.move(toMs: track.ms(ofBoundary: index) + scale.ms(value.translation.width) - scale.ms(0)) }
            }
            .onEnded { _ in if let change = drag.end() { actions.commit(change.new, change.old, "Adjust Syllable") } }
    }

    private func hover(_ index: Int?) { if drag.hovered != index { drag.hovered = index } }

    private func boundary(at x: CGFloat, _ scale: SyllableScale) -> Int? {
        places(scale).min { abs($0.x - x) < abs($1.x - x) }.flatMap { abs($0.x - x) <= Self.reach + 1 ? $0.index : nil }
    }

    private func targets(_ scale: SyllableScale, height: CGFloat) -> Path {
        var path = Path()
        for place in places(scale) { path.addRect(CGRect(x: place.x - Self.reach, y: 0, width: Self.reach * 2, height: height)) }
        return path
    }

    private func places(_ scale: SyllableScale) -> [(index: Int, x: CGFloat)] {
        let ends = [scale.x(track.startMs), scale.x(track.endMs)]
        return track.karaoke.boundaries.enumerated().compactMap { index, time in
            let x = scale.x(track.startMs + time * 10), isOuter = index == 0 || index == track.karaoke.syllables.count
            guard x >= 0, x <= scale.width else { return nil }
            return keepsLineHandles && isOuter && ends.contains { abs($0 - x) <= Self.handleReach } ? nil : (index, x)
        }
    }
}

/// Draws the dividers. This is all that follows the pointer.
private struct SyllableRails: View {
    let track: SyllableTrack
    let scale: SyllableScale
    let drag: SyllableDrag
    let height: CGFloat

    var body: some View {
        let karaoke = drag.karaoke(of: track), active = drag.index ?? (track.isLocked ? nil : drag.hovered)
        Canvas { context, size in
            for (index, time) in karaoke.boundaries.enumerated() {
                let isActive = index == active, width: CGFloat = isActive ? 3 : 1
                let rail = CGRect(x: scale.x(track.startMs + time * 10).rounded() - width / 2, y: 0, width: width, height: size.height)
                context.fill(Path(rail), with: .color(isActive ? Palette.accent : Surface.karaoke.opacity(track.isLocked ? 0.4 : 0.8)))
            }
        }
        .overlay(alignment: .topLeading) {
            if let index = drag.index {
                Text(ClassicTimeField.text(track.ms(ofBoundary: index, in: karaoke)))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(KitInk.scrimText)
                    .padding(.horizontal, Space.sm)
                    .padding(.vertical, 2)
                    .background(KitInk.scrim, in: Capsule())
                    .padding(Space.xs)
            }
        }
    }
}

// MARK: - The syllables

/// The syllables in a band along the bottom of a waveform. A click plays one, and its menu divides and joins them.
struct SyllableLane: View {
    static let height = LayoutMetric.markHeight

    let track: SyllableTrack
    let viewport: WaveformViewport
    let drag: SyllableDrag
    let actions: SyllableActions

    var body: some View {
        let karaoke = drag.karaoke(of: track)
        SyllableLaneLayout(viewport: viewport) {
            ForEach(Array(karaoke.syllables.enumerated()), id: \.offset) { index, syllable in
                if let span = track.span(of: index, in: karaoke) {
                    SyllableButton(text: syllable.text, lengthMs: span.count - 1) { actions.play(span) }
                        .contextMenu { menu(index, karaoke, span) }
                        .accessibilityActions { menu(index, karaoke, span) }
                        .layoutValue(key: SyllableLaneLayout.Span.self, value: span)
                }
            }
        }
        .frame(height: Self.height)
        .clipped()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Syllables")
    }

    @ViewBuilder
    private func menu(_ index: Int, _ karaoke: CueKaraoke, _ span: ClosedRange<Int>) -> some View {
        Button("Play Syllable", systemImage: "play") { actions.play(span) }
        if track.canSplit {
            Divider()
            change("Split Syllable", "scissors", karaoke.splittingSyllable(index))
            change("Merge with Next", "arrow.right.to.line", karaoke.mergingSyllable(index))
            change("Merge with Previous", "arrow.left.to.line", index > 0 ? karaoke.mergingSyllable(index - 1) : nil)
        }
        if let splitLine = actions.splitLine {
            Divider()
            Button("Split Line Here", systemImage: "square.split.2x1") { splitLine(index) }
                .disabled(track.isLocked || karaoke.split(beforeSyllable: index) == nil)
        }
    }

    private func change(_ title: String, _ symbol: String, _ new: CueKaraoke?) -> some View {
        Button(title, systemImage: symbol) { if let new { actions.commit(new, track.karaoke, title) } }
            .disabled(new == nil || track.isLocked)
    }
}

private struct SyllableButton: View {
    let text: String
    let lengthMs: Int
    let play: () -> Void
    @State private var isHovered = false

    var body: some View {
        let words = text.trimmingCharacters(in: .whitespaces)
        Button(action: play) {
            // A short syllable in a long view has no room for its text. Its tooltip has it.
            ViewThatFits(in: .horizontal) {
                Text(words.isEmpty ? "·" : words)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(isHovered ? Palette.accentText : Surface.karaoke)
                    .lineLimit(1)
                    .fixedSize()
                Color.clear
            }
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
            .background(isHovered ? Palette.accentSoft : Surface.karaokeFill)
            .padding(.trailing, 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("\(words.isEmpty ? "Pause" : words) · \(lengthMs) ms. Click to hear it. Right-click to split or merge")
        .accessibilityLabel("Play \(words.isEmpty ? "pause" : words)")
        .accessibilityValue("\(lengthMs) milliseconds")
    }
}

/// Puts each syllable at its time.
nonisolated private struct SyllableLaneLayout: Layout {
    struct Span: LayoutValueKey { static let defaultValue = 0...0 }

    let viewport: WaveformViewport

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let scale = SyllableScale(viewport: viewport, width: bounds.width)
        for view in subviews {
            let span = view[Span.self], start = scale.x(span.lowerBound), end = scale.x(span.upperBound)
            view.place(at: CGPoint(x: bounds.minX + start, y: bounds.minY), proposal: ProposedViewSize(width: max(0, end - start), height: bounds.height))
        }
    }
}

/// The dividers, and below them the syllables. As large as the strip that it is on.
struct SyllableOverlay: View {
    let track: SyllableTrack
    let viewport: WaveformViewport
    let drag: SyllableDrag
    let actions: SyllableActions
    var keepsLineHandles = false
    /// Off below a waveform that has them.
    var showsLane = true

    var body: some View {
        VStack(spacing: 0) {
            SyllableDividers(track: track, viewport: viewport, drag: drag, actions: actions, keepsLineHandles: keepsLineHandles)
            if showsLane { SyllableLane(track: track, viewport: viewport, drag: drag, actions: actions) }
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
    }
}

// MARK: - Lines of Sub Review

extension AppModel {
    /// The syllables of a line that its strips show. Nil when it has none or its words changed since they were timed.
    func syllableTrack(of cue: SubtitleCue) -> SyllableTrack? {
        guard let karaoke = cue.karaoke, karaoke.fits(cue.editedText), cue.endMs > cue.startMs else { return nil }
        return SyllableTrack(line: cue.uid, karaoke: karaoke, startMs: cue.startMs, endMs: cue.endMs, isLocked: cue.cueLocks.isTimingLocked)
    }

    func syllableActions(of cue: SubtitleCue, undoManager: UndoManager?) -> SyllableActions {
        let uid = cue.uid
        return SyllableActions(
            play: { [weak self] span in if let self, let cue = fetchCue(uid: uid) { toggleAudioClip(for: cue, window: span) } },
            commit: { [weak self, weak undoManager] new, old, name in self?.setSyllables(new, from: old, of: uid, name: name, undoManager: undoManager) },
            splitLine: { [weak self, weak undoManager] in self?.splitKaraokeLine(uid, beforeSyllable: $0, undoManager: undoManager) }
        )
    }

    /// Keeps what someone did to the syllables of a line by hand, in one step. Its text and times stay.
    /// - Parameter old: What was changed. A line that has other syllables by now keeps those.
    @discardableResult
    func setSyllables(_ karaoke: CueKaraoke, from old: CueKaraoke, of uid: UUID, name: String, undoManager: UndoManager?) -> Bool {
        guard flushPendingCueEdits(), let cue = fetchCue(uid: uid), cue.karaoke == old, karaoke != old, karaoke.fits(cue.editedText) else { return false }
        guard !cue.cueLocks.isTimingLocked else {
            reportTool("The timing of this line is locked", on: [uid])
            return false
        }
        let changed = changeCues([uid], name: name, respectsTextLock: false, undoManager: undoManager) { $0.karaoke = karaoke }.changed > 0
        if changed { karaokeTimingReview.clearSuspectFlag(forCue: uid) }
        return changed
    }
}
