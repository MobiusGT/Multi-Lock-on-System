import AppKit
import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI

// MARK: - 12-12 Magnetic Timeline Lane

enum MagneticTimelineMetric {
    /// Single Bottom lane, on the 4 pt grid.
    static let singleLaneHeight: CGFloat = 60
    /// Bottom lane plus the `Top \an8` / sign lane.
    static let dualLaneHeight: CGFloat = 84
    static let topLaneHeight: CGFloat = 32
    static let blockInset: CGFloat = 4
    static let handleWidth: CGFloat = 2
    static let labelFontSize: CGFloat = 11
    static let settingsWidth: CGFloat = 260
    /// Accessibility nudge step for keyboard and VoiceOver edits.
    static let nudgeMs = 100
}

/// Where the lane reads speech-energy edges from. `window` is an already loaded detail window
/// (e.g. the strip's expanded canvas); `load` fetches one through the host's shared PCM cache.
struct MagneticSpeechSource {
    var identity: String
    var window: AudioWaveformDetailWindow? = nil
    var load: (@MainActor (WaveformViewport) async throws -> AudioWaveformDetailWindow)? = nil
}

extension MagneticSnapKind {
    /// Guide-line and pill ink for each target class.
    var guideInk: Color {
        switch self {
        case .shotCut: KitInk.exclusionMask
        case .chapter: Surface.info
        case .neighbor: Surface.success
        case .speechEdge: Palette.accent
        }
    }

    var symbol: String {
        switch self {
        case .shotCut: "scissors"
        case .chapter: "bookmark"
        case .neighbor: "arrow.left.and.right"
        case .speechEdge: "waveform"
        }
    }
}

/// Custom DesignKit Component (12-12): an interactive multi-cue timeline lane sharing the exact
/// `[startMs, endMs]` axis of the waveform above it. Click a block to select and seek, drag its edges
/// to trim, drag its middle to move it, and `⇧`-drag a shared boundary to trim both cues together.
/// Every drag starts only after `4 pt` of travel, snaps magnetically (hold `⌥` for free placement)
/// and commits once on release, so hosts register exactly one `⌘Z` step.
struct MagneticTimelineView: View {
    @Environment(\.kitForcedState) private var forcedState

    let cues: [MagneticTimelineCue]
    let viewport: WaveformViewport
    let selectedCueID: UUID?
    /// Shot cuts and chapter boundaries; speech edges and cues are filled in by the lane.
    let snapContext: MagneticSnapContext
    @Binding var settings: MagneticSnapSettings
    var speechSource: MagneticSpeechSource? = nil
    /// Timing Fixer suggested bounds, drawn as dashed ghosts under the blocks.
    var ghostRanges: [UUID: ClosedRange<Int>] = [:]
    var playbackController: PsychoFramePlayerController? = nil
    var playheadFallbackMs: Int = -1
    var title: String = "Magnetic Timeline"
    /// 12-21a optional persisted toggle for the compact Timing Heatmap strip directly above the lane.
    var showHeatmap: Binding<Bool>? = nil
    var heatmapCPSCeiling: Double = 20.0
    let onSelect: (UUID) -> Void
    let onSeek: (Int) -> Void
    let onCommit: ([MagneticCueUpdate], MagneticTimelineEditMode) -> Void

    @GestureState private var pressing = false
    @State private var session: DragSession? = nil
    @State private var speechWindow: AudioWaveformDetailWindow? = nil
    @State private var speechEdgeMs: [Int] = []
    /// 12-13: exactly one `resizeLeftRight` push is outstanding while this is true.
    @State private var edgeCursorPushed = false
    @State private var localShowHeatmap = false

    private struct DragSession {
        let hit: MagneticTimelineHit?
        let lane: MagneticTimelineLane
        let shiftAtPress: Bool
        var mode: MagneticTimelineEditMode? = nil
        var chain: (previous: MagneticTimelineCue, next: MagneticTimelineCue)? = nil
        var result: MagneticEditResult? = nil
        var isActive: Bool { mode != nil }
    }

    /// The `Top \an8` / sign lane appears only while such a cue is in view.
    private var hasTopLane: Bool {
        cues.contains { $0.lane == .top && $0.endMs > viewport.startMs && $0.startMs < viewport.endMs }
    }
    private var laneHeight: CGFloat {
        hasTopLane ? MagneticTimelineMetric.dualLaneHeight : MagneticTimelineMetric.singleLaneHeight
    }

    private var fullContext: MagneticSnapContext {
        var context = snapContext
        context.speechEdgeMs = speechEdgeMs
        context.cues = cues
        return context
    }

    private var isHeatmapEnabled: Bool {
        showHeatmap?.wrappedValue ?? localShowHeatmap
    }

    private var heatmapBinding: Binding<Bool> {
        showHeatmap ?? $localShowHeatmap
    }

    private var viewportHeatmapReport: TimingHeatmapReport {
        let inputs = cues.map { cue in
            CoverageCueInput(
                id: cue.id,
                startMs: cue.startMs,
                endMs: cue.endMs,
                text: cue.label,
                zone: cue.lane == .top ? .top : .bottom,
                isTypeset: false,
                isNoise: false
            )
        }
        let durationMs = max(viewport.endMs, cues.map(\.endMs).max() ?? 1_000)
        return SubtitleTimingHeatmapEngine.compute(
            cues: inputs,
            durationMs: durationMs,
            bucketCount: 120,
            cpsCeiling: heatmapCPSCeiling,
            metricMode: .combined
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            header
            if isHeatmapEnabled {
                SubtitleTimingHeatmapStrip(
                    report: viewportHeatmapReport,
                    viewport: viewport,
                    stripHeight: 12,
                    onSeek: onSeek
                )
            }
            lane
        }
        .onChange(of: pressing) { _, active in if !active { session = nil } }
        .onDisappear {
            session = nil
            setEdgeCursor(false)
        }
        .task(id: SpeechRequest(
            identity: speechSource?.identity, viewport: viewport, providedID: speechSource?.window?.id
        )) {
            await refreshSpeechEdges()
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: Space.sm) {
            Label(title, systemImage: "rectangle.split.3x1")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            if let active = session?.mode {
                Text(active.title)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: Space.sm)
            Toggle(isOn: heatmapBinding) {
                Label("Heatmap", systemImage: "flame")
            }
            .toggleStyle(.button)
            .help("Show or hide the compact Subtitle Timing Heatmap (CPS pressure, overlaps, and duration anomalies) above the timeline")
            .accessibilityLabel("Timing Heatmap")
            MagneticSnapSettingsButton(settings: $settings)
            InfoPopoverButton(
                title: "Magnetic Timeline",
                message: "Every cue in view is a block on the same time axis as the waveform.\n\n• Click a block to select it and seek. Click empty space to seek or audition there.\n• Drag a block's left or right edge to trim it, or its middle to move it without changing its length.\n• ⇧-drag a shared or near-touching boundary to move the previous end and next start together.\n• Edges snap to shot cuts, speech edges, neighboring cues and chapters within ±120 ms (neighbors within 150 ms). Hold ⌥ while dragging to place freely.\n• Each drag is one ⌘Z undo step. Cues on the Top (\\an8) lane never clamp against Bottom cues."
            )
        }
        .controlSize(.small)
    }

    // MARK: Lane

    private var lane: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        let active = session?.isActive == true || forcedState == .dragging
        return GeometryReader { geo in
            let size = geo.size
            canvas
                .overlay {
                    WaveformPlayhead(
                        clock: playbackController?.clock,
                        isPreviewMode: playbackController?.isPreviewMode ?? true,
                        fallback: playbackController?.isPreviewMode == true
                            ? (playbackController?.currentPlayheadMs() ?? playheadFallbackMs)
                            : playheadFallbackMs,
                        start: viewport.startMs,
                        end: viewport.endMs
                    )
                    .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
                .onContinuousHover(coordinateSpace: .local) { phase in
                    // A drag keeps its cursor until release, even if the pointer leaves the lane.
                    guard session?.isActive != true else { return }
                    switch phase {
                    case .active(let point): updateEdgeCursor(at: point, size: size)
                    case .ended: setEdgeCursor(false)
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .updating($pressing) { _, state, _ in state = true }
                        .onChanged { handleChanged($0, size: size) }
                        .onEnded { handleEnded($0, size: size) }
                )
        }
        .frame(height: laneHeight)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(active ? Palette.accent : Surface.hairline, lineWidth: active ? 1.5 : 1))
        .clipShape(shape)
        .opacity(forcedState == .disabled ? 0.5 : 1)
        .help("Click a cue to select and seek. Drag edges to trim, the middle to move, ⇧-drag a shared boundary to trim both cues. Edges snap to shot cuts, speech edges, neighbors and chapters; hold ⌥ to bypass snapping.")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(title) lane")
        .accessibilityValue(accessibilitySummary)
        .accessibilityChildren { accessibilityBlocks }
    }

    private func laneBand(_ lane: MagneticTimelineLane, height: CGFloat) -> (minY: CGFloat, maxY: CGFloat) {
        guard hasTopLane else { return (0, height) }
        let split = MagneticTimelineMetric.topLaneHeight
        return lane == .top ? (0, split) : (split, height)
    }

    private func laneAt(y: CGFloat) -> MagneticTimelineLane {
        hasTopLane && y < MagneticTimelineMetric.topLaneHeight ? .top : .bottom
    }

    // MARK: Canvas

    private var canvas: some View {
        let display = displayedCues
        let selected = selectedCueID
        let ghosts = ghostRanges
        let cuts = snapContext.shotCutMs.filter { viewport.contains($0) }
        let chapters = snapContext.chapterBoundaryMs.filter { viewport.contains($0) }
        let guide = session?.result.map { ($0.guideMs, $0.snap) }
        let draggedIDs = Set(session?.result?.updates.map(\.id) ?? [])
        let viewport = viewport
        let dual = hasTopLane

        return Canvas { context, size in
            let width = Double(size.width)
            guard width > 1 else { return }
            func x(_ ms: Int) -> CGFloat { CGFloat(viewport.x(forMs: ms, width: width)) }

            // 1. Lane separator.
            if dual {
                var rule = Path()
                let y = MagneticTimelineMetric.topLaneHeight
                rule.move(to: CGPoint(x: 0, y: y))
                rule.addLine(to: CGPoint(x: size.width, y: y))
                context.stroke(rule, with: .color(Surface.hairline), lineWidth: 1)
            }

            // 2. Shot cuts and chapter boundaries as faint full-height references.
            var cutPath = Path()
            for cut in cuts {
                cutPath.move(to: CGPoint(x: x(cut), y: 0))
                cutPath.addLine(to: CGPoint(x: x(cut), y: size.height))
            }
            context.stroke(cutPath, with: .color(KitInk.exclusionMask.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            var chapterPath = Path()
            for mark in chapters {
                chapterPath.move(to: CGPoint(x: x(mark), y: 0))
                chapterPath.addLine(to: CGPoint(x: x(mark), y: size.height))
            }
            context.stroke(chapterPath, with: .color(Surface.info.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))

            // 3. Suggested ghost bounds (Timing Fixer).
            for cue in display {
                guard let ghost = ghosts[cue.id] else { continue }
                let band = laneBand(cue.lane, height: size.height)
                let rect = CGRect(
                    x: x(ghost.lowerBound), y: band.minY + 2,
                    width: max(2, x(ghost.upperBound) - x(ghost.lowerBound)), height: band.maxY - band.minY - 4
                )
                context.stroke(
                    Path(roundedRect: rect, cornerRadius: Radius.xs), with: .color(Surface.success),
                    style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]) // grid: ok Canvas stroke weight, not spacing
                )
            }

            // 4. Cue blocks.
            for cue in display where cue.endMs > viewport.startMs && cue.startMs < viewport.endMs {
                let band = laneBand(cue.lane, height: size.height)
                let inset = MagneticTimelineMetric.blockInset
                let x0 = x(cue.startMs)
                let x1 = max(x0 + 2, x(cue.endMs))
                let rect = CGRect(x: x0, y: band.minY + inset, width: x1 - x0, height: band.maxY - band.minY - inset * 2)
                let shape = Path(roundedRect: rect, cornerRadius: Radius.xs)
                let isSelected = cue.id == selected
                let isDragged = draggedIDs.contains(cue.id)
                let (fill, stroke, text): (Color, Color, Color) = if isSelected {
                    (Palette.accent, Palette.accent, Palette.onAccent)
                } else if cue.isWarning {
                    (Surface.warningFill, Surface.warning, .primary)
                } else if cue.lane == .top {
                    (KitInk.topZoneFill, KitInk.topZone, .primary)
                } else {
                    (Palette.accentSoft, Surface.hairline, .primary)
                }
                context.fill(shape, with: .color(fill))
                context.stroke(shape, with: .color(isDragged ? Palette.accent : stroke), lineWidth: isDragged ? 2 : 1)

                // Edge grips on the selected or dragged block.
                if isSelected || isDragged {
                    let grip = MagneticTimelineMetric.handleWidth
                    for gx in [x0 + 2, x1 - 2 - grip] {
                        let gripRect = CGRect(x: gx, y: rect.midY - 6, width: grip, height: 12)
                        context.fill(Path(roundedRect: gripRect, cornerRadius: 1), with: .color(isSelected ? Palette.onAccent : Palette.accent))
                    }
                }

                // Truncated label inside its own block.
                let left = max(0, x0) + Space.sm
                let right = min(size.width, x1) - Space.sm
                let available = Double(right - left)
                if available > 8, let fitted = WaveformLabelFitter.fit(
                    cue.label, availableWidth: available, fontSize: Double(MagneticTimelineMetric.labelFontSize)
                ) {
                    let resolved = context.resolve(
                        Text(fitted).font(.system(size: MagneticTimelineMetric.labelFontSize)).foregroundStyle(text)
                    )
                    let measured = resolved.measure(in: CGSize(width: .greatestFiniteMagnitude, height: rect.height))
                    if Double(measured.width) <= available {
                        context.draw(resolved, at: CGPoint(x: left, y: rect.midY), anchor: .leading)
                    }
                }
            }

            // 5. Magnetic snap guide + floating pill.
            if let guide {
                let (guideMs, snap) = guide
                let gx = x(guideMs).rounded() + 0.5
                let ink: Color = snap.appliedTarget?.kind.guideInk ?? .secondary
                var line = Path()
                line.move(to: CGPoint(x: gx, y: 0))
                line.addLine(to: CGPoint(x: gx, y: size.height))
                context.stroke(line, with: .color(ink), lineWidth: snap.appliedTarget == nil ? 1 : 2)

                let label = snap.isBypassed ? "Free (⌥)" : (snap.appliedTarget?.kind.title ?? "Free")
                let pillText = context.resolve(
                    Text("\(label) · \(WaveformTimeFormat.clock(guideMs))")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(KitInk.scrimText)
                )
                let measured = pillText.measure(in: size)
                let pill = CGSize(width: measured.width + Space.md, height: measured.height + Space.xs)
                let flip = gx + Space.xs + pill.width > size.width
                let origin = CGPoint(x: flip ? gx - Space.xs - pill.width : gx + Space.xs, y: 2)
                let pillRect = CGRect(origin: origin, size: pill)
                context.fill(Path(roundedRect: pillRect, cornerRadius: pill.height / 2), with: .color(KitInk.scrim))
                if snap.appliedTarget != nil {
                    let dot = CGRect(x: pillRect.minX + 4, y: pillRect.midY - 2, width: 4, height: 4)
                    context.fill(Path(ellipseIn: dot), with: .color(ink))
                }
                context.draw(pillText, at: CGPoint(x: pillRect.midX + 2, y: pillRect.midY), anchor: .center)
            }
        }
    }

    /// Cues with the live drag result applied.
    private var displayedCues: [MagneticTimelineCue] {
        guard let updates = session?.result?.updates, !updates.isEmpty else { return cues }
        let byID = Dictionary(updates.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return cues.map { cue in
            guard let update = byID[cue.id] else { return cue }
            var moved = cue
            moved.startMs = update.startMs
            moved.endMs = update.endMs
            return moved
        }
    }

    // MARK: Gestures

    private func handleChanged(_ value: DragGesture.Value, size: CGSize) {
        guard forcedState != .disabled, size.width > 1 else { return }
        let width = Double(size.width)
        if session == nil {
            let lane = laneAt(y: value.startLocation.y)
            session = DragSession(
                hit: MagneticTimelineEngine.hit(
                    x: Double(value.startLocation.x), lane: lane, cues: cues, viewport: viewport,
                    width: width, selectedID: selectedCueID
                ),
                lane: lane,
                shiftAtPress: NSEvent.modifierFlags.contains(.shift)
            )
        }
        guard var current = session, let hit = current.hit,
              let cue = cues.first(where: { $0.id == hit.cueID }) else { return }

        if !current.isActive {
            // 4 pt drag-start threshold: a click never edits timing.
            guard hypot(value.translation.width, value.translation.height) >= WaveformDetailMetric.dragStartThreshold else { return }
            var mode = hit.mode
            if current.shiftAtPress, mode != .move {
                let edge: MagneticTimelineEngine.Edge = mode == .trimStart ? .start : .end
                if let pair = MagneticTimelineEngine.chainPair(for: cue, edge: edge, cues: cues) {
                    current.chain = pair
                    mode = .chainedBoundary
                }
            }
            current.mode = mode
        }
        guard let mode = current.mode else { return }
        current.result = MagneticTimelineEngine.solve(
            mode: mode, cue: cue, chain: current.chain,
            deltaMs: viewport.deltaMs(forPoints: Double(value.translation.width), width: width),
            context: fullContext, settings: settings,
            bypass: NSEvent.modifierFlags.contains(.option)
        )
        session = current
    }

    // MARK: Edge Cursor

    /// `resizeLeftRight` over a block's trim hit-zone, using the same hit test as a drag.
    private func updateEdgeCursor(at point: CGPoint, size: CGSize) {
        guard forcedState != .disabled, size.width > 1,
              point.x >= 0, point.y >= 0, point.x <= size.width, point.y <= size.height else {
            setEdgeCursor(false)
            return
        }
        let hit = MagneticTimelineEngine.hit(
            x: Double(point.x), lane: laneAt(y: point.y), cues: cues, viewport: viewport,
            width: Double(size.width), selectedID: selectedCueID
        )
        setEdgeCursor(hit?.mode == .trimStart || hit?.mode == .trimEnd)
    }

    /// Balanced push/pop so hover exit, drag end and disappearance never leave a stuck cursor.
    private func setEdgeCursor(_ on: Bool) {
        guard on != edgeCursorPushed else { return }
        if on { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
        edgeCursorPushed = on
    }

    private func handleEnded(_ value: DragGesture.Value, size: CGSize) {
        defer {
            session = nil
            updateEdgeCursor(at: value.location, size: size)
        }
        guard forcedState != .disabled, size.width > 1, let current = session else { return }
        if current.isActive, let mode = current.mode, let result = current.result {
            let changed = MagneticTimelineEngine.changedUpdates(result, original: cues)
            if !changed.isEmpty { onCommit(changed, mode) }
            return
        }
        if let hit = current.hit {
            onSelect(hit.cueID)
        } else {
            onSeek(viewport.ms(forX: Double(value.location.x), width: Double(size.width)))
        }
    }

    // MARK: Speech Edges

    private struct SpeechRequest: Equatable {
        let identity: String?
        let viewport: WaveformViewport
        let providedID: UUID?
    }

    /// Reuses the provided or last window while it covers the axis; otherwise asks the host's shared
    /// PCM cache once (debounced) and re-derives edges only when the window itself changes.
    private func refreshSpeechEdges() async {
        guard let source = speechSource else {
            speechWindow = nil
            speechEdgeMs = []
            return
        }
        if let current = speechWindow, current.mediaIdentity != source.identity, !Store.isOverridden {
            speechWindow = nil
            speechEdgeMs = []
        }
        var next: AudioWaveformDetailWindow?
        if let provided = source.window, provided.covers(viewport) {
            next = provided
        } else if let current = speechWindow, current.mediaIdentity == source.identity || Store.isOverridden,
                  current.covers(viewport) {
            next = current
        } else if let load = source.load {
            do {
                try await Task.sleep(for: .milliseconds(80))
                next = try await load(viewport)
            } catch {
                return
            }
        }
        guard !Task.isCancelled, let next else { return }
        guard next.id != speechWindow?.id else { return }
        let edges = await BackgroundIO.run { MagneticSpeechEdgeDetector.edges(in: next).map(\.ms) }
        guard !Task.isCancelled else { return }
        speechWindow = next
        speechEdgeMs = edges
    }

    // MARK: Accessibility

    private var visibleCues: [MagneticTimelineCue] {
        cues.filter { $0.endMs > viewport.startMs && $0.startMs < viewport.endMs }
    }

    private var accessibilitySummary: String {
        let count = visibleCues.count
        let selected = cues.first { $0.id == selectedCueID }.map {
            ", selected \(SubtitleCue.formatMs($0.startMs)) to \(SubtitleCue.formatMs($0.endMs))"
        } ?? ""
        return "\(count) \(count == 1 ? "cue" : "cues") in view\(selected)"
    }

    @ViewBuilder
    private var accessibilityBlocks: some View {
        ForEach(visibleCues) { cue in
            Rectangle()
                .accessibilityElement()
                .accessibilityLabel(cue.label.isEmpty ? "Cue" : cue.label)
                .accessibilityValue(
                    "\(cue.lane.title) lane, \(SubtitleCue.formatMs(cue.startMs)) to \(SubtitleCue.formatMs(cue.endMs))"
                        + (cue.isWarning ? ", reading speed warning" : "")
                )
                .accessibilityAddTraits(cue.id == selectedCueID ? [.isButton, .isSelected] : .isButton)
                .accessibilityHint("Select to seek. Use the actions to trim or move by 100 ms.")
                .accessibilityAction { onSelect(cue.id) }
                .accessibilityAction(named: "Trim Start Earlier") { nudge(cue, .trimStart, -MagneticTimelineMetric.nudgeMs) }
                .accessibilityAction(named: "Trim Start Later") { nudge(cue, .trimStart, MagneticTimelineMetric.nudgeMs) }
                .accessibilityAction(named: "Trim End Earlier") { nudge(cue, .trimEnd, -MagneticTimelineMetric.nudgeMs) }
                .accessibilityAction(named: "Trim End Later") { nudge(cue, .trimEnd, MagneticTimelineMetric.nudgeMs) }
                .accessibilityAction(named: "Move Earlier") { nudge(cue, .move, -MagneticTimelineMetric.nudgeMs) }
                .accessibilityAction(named: "Move Later") { nudge(cue, .move, MagneticTimelineMetric.nudgeMs) }
        }
    }

    /// Exact (unsnapped) 100 ms steps that still respect neighbor and minimum-duration clamps.
    private func nudge(_ cue: MagneticTimelineCue, _ mode: MagneticTimelineEditMode, _ deltaMs: Int) {
        let result = MagneticTimelineEngine.solve(
            mode: mode, cue: cue, deltaMs: deltaMs, context: fullContext, settings: settings, bypass: true
        )
        let changed = MagneticTimelineEngine.changedUpdates(result, original: cues)
        if !changed.isEmpty { onCommit(changed, mode) }
    }
}

// MARK: - Snap Settings Popover

/// Compact checkbox popover for the four snap classes. Hosts persist the binding in
/// `MagneticTimelinePreferences`, so every workspace shares one set of choices.
struct MagneticSnapSettingsButton: View {
    @Binding var settings: MagneticSnapSettings
    @State private var isPresented = false

    /// Checkbox order mirrors how reviewers think about targets, not tie-break priority.
    private static let order: [MagneticSnapKind] = [.shotCut, .speechEdge, .neighbor, .chapter]

    var body: some View {
        Button("Snap Settings", systemImage: "slider.horizontal.3") { isPresented.toggle() }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help("Choose which targets cue edges snap to")
            .accessibilityValue(enabledSummary)
            .popover(isPresented: $isPresented, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: Space.sm) {
                    Text("Snap To")
                        .font(.headline)
                    ForEach(Self.order) { kind in
                        Toggle(isOn: binding(for: kind)) {
                            Label(kind.settingsTitle, systemImage: kind.symbol)
                        }
                        .toggleStyle(.checkbox)
                        .help(help(for: kind))
                    }
                    Text("Hold ⌥ while dragging to place an edge freely.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(Space.lg)
                .frame(width: MagneticTimelineMetric.settingsWidth, alignment: .leading)
                .noInitialFocus()
            }
    }

    private var enabledSummary: String {
        let names = Self.order.filter { settings.isEnabled($0) }.map(\.settingsTitle)
        return names.isEmpty ? "Snapping off" : names.joined(separator: ", ")
    }

    private func binding(for kind: MagneticSnapKind) -> Binding<Bool> {
        Binding(
            get: { settings.isEnabled(kind) },
            set: { isOn in
                if isOn { settings.enabledKinds.insert(kind) } else { settings.enabledKinds.remove(kind) }
            }
        )
    }

    private func help(for kind: MagneticSnapKind) -> String {
        switch kind {
        case .shotCut: "Snap to detected scene cuts within ±120 ms"
        case .speechEdge: "Snap to speech onsets and offsets found in the waveform's RMS energy within ±120 ms"
        case .neighbor: "Snap a start to the previous cue's end, or an end to the next cue's start, on the same lane within 150 ms"
        case .chapter: "Snap to chapter starts and ends within ±120 ms"
        }
    }
}
