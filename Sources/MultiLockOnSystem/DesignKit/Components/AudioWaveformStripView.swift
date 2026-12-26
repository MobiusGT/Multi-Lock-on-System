import AppKit
import CoreMedia
import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI

/// Neighbor cue timing interval displayed dimmed inside `AudioWaveformStripView` to prevent accidental overlaps.
nonisolated struct WaveformNeighborSpan: Identifiable, Equatable, Sendable {
    let id: UUID
    let startMs: Int
    let endMs: Int
    let label: String
}

/// Custom DesignKit Component #5 (`design/KIT.md`):
/// Interactive mini audio waveform strip (~64 pt tall) displaying an 8–10 s audio envelope around the
/// active subtitle cue, dimmed neighbor bounds, FFmpeg shot-cut lines, live `PsychoFrame` playhead,
/// clickable scrub-to-seek, and draggable start/end handles with magnetic `±120 ms` shot-cut snapping
/// (hold Option to bypass snapping).
///
/// 12-6b: `displayMode` defaults to `.compact`, so `KitGallery` stays unchanged. Passing a
/// `detail` context (Sub Compare, and Timing Fixer since 12-13) adds the mode header and, in Detailed / Super Detailed, a zoomable
/// Peak + RMS or `vDSP` spectrogram canvas with a time ruler, hover readout, visual boost, a `4 pt`
/// drag-start threshold and the Japanese / Romaji interval lane.
struct AudioWaveformStripView: View {
    @Environment(\.kitForcedState) private var forcedState
    @Environment(\.colorScheme) private var colorScheme

    let window: AudioWaveformWindow?
    let activeStartMs: Int
    let activeEndMs: Int
    let playheadMs: Int
    let sceneCutMs: [Int]
    let neighborSpans: [WaveformNeighborSpan]
    let isLoading: Bool
    let errorMessage: String?

    let onSeek: (Int) -> Void
    let onCommitTiming: (Int, Int) -> Void

    var playbackController: PsychoFramePlayerController? = nil
    /// 18o: the handles stop only between two frames of the video, and the readout counts frames.
    var frames: VideoFrameTimeline? = nil
    var suggestedRangeMs: ClosedRange<Int>? = nil
    var onPreviewWindow: ((ClosedRange<Int>, Bool) -> Void)? = nil
    /// Puts the preview buttons on the mode picker's line in Compact mode, saving a row of height.
    var inlinesPreviewButtons = false
    /// How tall the compact strip is.
    var stripHeight: CGFloat = 64
    var displayMode: AudioWaveformDisplayMode = .compact
    var detail: WaveformDetailContext? = nil
    /// 12-12: reports the exact visible `[startMs, endMs]` axis (compact window or zoomed viewport) and,
    /// when expanded, the cached Peak + RMS window, so a `MagneticTimelineView` below stays pixel-synced.
    var onVisibleRangeChange: ((WaveformViewport, AudioWaveformDetailWindow?) -> Void)? = nil

    var navigate: ((WaveformScrollEvent) -> Void)? = nil
    @State private var panDistance: CGFloat = 0
    @State private var compactViewport: WaveformViewport?
    @GestureState private var dragging = false
    private enum DragMode: Equatable {
        case start
        case end
        case seek
    }

    @State private var dragMode: DragMode? = nil
    @State private var draftStartMs: Int? = nil
    @State private var draftEndMs: Int? = nil
    @State private var snappedCutMs: Int? = nil

    // 12-6b expanded canvas state. The viewport resets per row because hosts key the strip by row.
    @State private var viewport: WaveformViewport? = nil
    @State private var detailWindow: AudioWaveformDetailWindow? = nil
    @State private var detailRequest: DetailRequest? = nil
    @State private var detailError: String? = nil
    @State private var spectrogramTile: SpectrogramTile? = nil
    @State private var hover = WaveformHoverState()

    private static let snapThresholdMs: Int = 120
    private static let minCueDurationMs: Int = 150
    private static let handleHitRadiusPt: CGFloat = 10

    private var displayedStartMs: Int {
        draftStartMs ?? activeStartMs
    }

    private var displayedEndMs: Int {
        draftEndMs ?? activeEndMs
    }

    private var previousNeighborEndMs: Int? {
        neighborSpans
            .filter { $0.endMs <= activeStartMs + 100 }
            .map(\.endMs)
            .max()
    }

    private var nextNeighborStartMs: Int? {
        neighborSpans
            .filter { $0.startMs >= activeEndMs - 100 }
            .map(\.startMs)
            .min()
    }

    private var isDraggingHandles: Bool {
        dragMode == .start || dragMode == .end || forcedState == .dragging
    }

    private var isExpanded: Bool {
        detail != nil && displayMode.isExpanded
    }

    var body: some View {
        let lane = laneForCurrentViewport

        VStack(alignment: .leading, spacing: Space.xs) {
            if let detail {
                HStack(spacing: Space.sm) {
                    WaveformHeaderBar(
                        context: detail,
                        spanMs: currentViewport(detail).spanMs,
                        lane: lane,
                        canRecenter: isExpanded && WaveformZoom.needsRecenter(
                            currentViewport(detail), cueStartMs: activeStartMs, cueEndMs: activeEndMs
                        ),
                        onZoomStep: { zoomStep(in: $0, detail: detail) },
                        onZoomSpan: { zoom(toSpanMs: $0, detail: detail) },
                        onRecenter: { recenter(detail: detail) }
                    )
                    if showsInlinePreview { previewButtons }
                }
            }

            if isExpanded, let detail {
                expandedStrip(detail: detail, lane: lane)
            } else {
                compactStrip
            }

            if !showsInlinePreview { previewButtons }
        }
        .onChange(of: dragging) { _, active in if !active { resetDrag() } }
        .onChange(of: activeStartMs) { resetDrag() }
        .onChange(of: activeEndMs) { resetDrag() }
        .onChange(of: window?.windowStartMs) {
            if panDistance == 0 { resetDrag() }
            compactViewport = nil
        }
        .onChange(of: window?.windowEndMs) { compactViewport = nil }
        .onChange(of: visibleRangeReport, initial: true) { _, report in
            guard let report else { return }
            onVisibleRangeChange?(report.viewport, isExpanded ? detailWindow : nil)
        }
        .onDisappear { resetDrag() }
    }

    private struct VisibleRangeReport: Equatable {
        let viewport: WaveformViewport
        let windowID: UUID?
    }

    private var visibleRangeReport: VisibleRangeReport? {
        guard onVisibleRangeChange != nil else { return nil }
        if isExpanded, let detail {
            return VisibleRangeReport(viewport: currentViewport(detail), windowID: detailWindow?.id)
        }
        guard let window else { return nil }
        return VisibleRangeReport(
            viewport: WaveformViewport(startMs: window.windowStartMs, spanMs: window.durationMs), windowID: nil
        )
    }

    /// The S-041 compact strip, unchanged for `KitGallery` and Sub Compare / Timing Fixer Compact mode.
    // Standalone strips can explore the loaded audio. Paired strips hand
    // navigation to their parent, which requests new audio beyond this range.
    private func moveCompact(_ event: WaveformScrollEvent) -> Bool {
        guard let window, navigate == nil else { return false }
        let start = window.windowStartMs, end = window.windowEndMs
        let available = end - start
        guard available > WaveformZoom.minSpanMs else { return false }
        let full = WaveformViewport(startMs: start, spanMs: available)
        let next = event.applying(to: compactViewport ?? full, duration: end)
        compactViewport = next.spanMs >= available ? nil
            : WaveformViewport(startMs: max(start, next.startMs), spanMs: next.spanMs)
        return true
    }

    private var compactStrip: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)

        return ZStack(alignment: .top) {
            if let source = window {
                let window = compactViewport.map { source.displaying($0) } ?? source
                GeometryReader { geo in
                    let size = geo.size
                    waveformCanvas(window: window, size: size)
                        .overlay {
                            WaveformPlayhead(
                                clock: playbackController?.clock,
                                isPreviewMode: playbackController?.isPreviewMode ?? true,
                                fallback: playbackController?.isPreviewMode == true
                                    ? (playbackController?.currentPlayheadMs() ?? playheadMs)
                                    : playheadMs,
                                start: window.windowStartMs,
                                end: window.windowEndMs
                            )
                            .allowsHitTesting(false)
                        }
                        .contentShape(Rectangle())
                        .background {
                            if navigate == nil { WaveformScrollMonitor(onEvent: moveCompact) }
                        }
                        .gesture(
                            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                                .updating($dragging) { _, state, _ in state = true }
                                .onChanged { value in
                                    handleDragChanged(value: value, width: size.width, window: window)
                                }
                                .onEnded { value in
                                    handleDragEnded(value: value, width: size.width, window: window)
                                }
                        )
                }
                .frame(height: stripHeight)
            } else if isLoading {
                HStack(spacing: Space.sm) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Loading audio waveform window…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: stripHeight)
            } else if let errorMessage {
                HStack(spacing: Space.xs) {
                    Image(systemName: "waveform.slash")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity)
                .frame(height: stripHeight)
            } else {
                HStack(spacing: Space.xs) {
                    Image(systemName: "waveform")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Attach video or transcribe audio to display the interactive waveform strip")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: stripHeight)
            }

            if isDraggingHandles {
                dragReadoutPill
                    .padding(.top, Space.xs)
                    .allowsHitTesting(false)
            }
        }
        .background(Surface.card, in: shape)
        .overlay(
            shape.strokeBorder(
                isDraggingHandles ? Palette.accent : Surface.hairline,
                lineWidth: isDraggingHandles ? 1.5 : 1
            )
        )
        .clipShape(shape)
        .opacity(forcedState == .disabled ? 0.5 : 1.0)
        .help("Drag start/end handles to adjust cue timing (snaps to red shot-cut lines within ±120 ms; hold Option to bypass snapping). Click waveform to seek embedded video.")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Audio waveform timing strip")
        .accessibilityValue(accessibilitySummary)
    }

    private var showsInlinePreview: Bool {
        inlinesPreviewButtons && detail != nil && !isExpanded
    }

    @ViewBuilder
    private var previewButtons: some View {
        if let onPreviewWindow {
            HStack(spacing: Space.sm) {
                previewButton("Original", range: activeStartMs...max(activeStartMs, activeEndMs),
                              suggested: false, action: onPreviewWindow)
                if let suggestedRangeMs {
                    previewButton("Suggested", range: suggestedRangeMs, suggested: true, action: onPreviewWindow)
                        .tint(Surface.success)
                }
            }
            .controlSize(.small)
        }
    }

    private func previewButton(
        _ title: String, range: ClosedRange<Int>, suggested: Bool,
        action: @escaping (ClosedRange<Int>, Bool) -> Void
    ) -> some View {
        Button(title, systemImage: "play.fill") {
            let preview = SubtitleTimingAuditEngine.previewWindow(rangeMs: range)
            action(preview.startMs...preview.endMs, suggested)
        }
        .help("Preview \(title.lowercased()) timing with 1.5 seconds of pre-roll")
    }

    private func resetDrag() {
        panDistance = 0
        dragMode = nil
        draftStartMs = nil
        draftEndMs = nil
        snappedCutMs = nil
    }

    // MARK: - Live Drag Readout Pill

    private var dragReadoutPill: some View {
        let durSec = Double(max(0, displayedEndMs - displayedStartMs)) / 1000.0
        return HStack(spacing: Space.xs) {
            Text(frames?.snapRange(startMs: displayedStartMs, endMs: displayedEndMs).label
                ?? "\(SubtitleCue.formatMs(displayedStartMs)) → \(SubtitleCue.formatMs(displayedEndMs))")
                .font(.caption2.weight(.semibold).monospacedDigit())
            if frames == nil {
                Text(String(format: "(%.2fs)", durSec))
                    .font(.caption2.monospacedDigit())
                    .opacity(0.85)
            }
            if snappedCutMs != nil {
                Label("Shot Cut", systemImage: "scissors")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(KitInk.exclusionMask)
            }
        }
        .foregroundStyle(KitInk.scrimText)
        .padding(.horizontal, Space.sm)
        .padding(.vertical, 2)
        .background(KitInk.scrim, in: Capsule())
    }

    private var accessibilitySummary: String {
        let cutCount = visibleSceneCuts(in: window).count
        let cutsText = cutCount > 0 ? ", \(cutCount) shot cuts visible" : ""
        if let range = frames?.snapRange(startMs: displayedStartMs, endMs: displayedEndMs) { return "Active cue \(range.spokenLabel)\(cutsText)" }
        return "Active cue \(SubtitleCue.formatMs(displayedStartMs)) to \(SubtitleCue.formatMs(displayedEndMs))\(cutsText)"
    }

    // MARK: - Canvas Rendering (Zero Raw Color Literals)

    private func waveformCanvas(window: AudioWaveformWindow, size: CGSize) -> some View {
        let winStart = window.windowStartMs
        let winDur = max(1, window.durationMs)
        let selStart = displayedStartMs
        let selEnd = displayedEndMs
        let cuts = visibleSceneCuts(in: window)
        let barColorOutside = Surface.hairline
        let barColorInside = Palette.accent
        let selectionFill = Palette.accentSoft
        let handleColor = snappedCutMs != nil ? KitInk.exclusionMask : Palette.accent
        let neighborFill = Surface.hairline.opacity(0.35)

        return Canvas { context, canvasSize in
            let w = max(1, canvasSize.width)
            let h = max(1, canvasSize.height)
            let midY = h / 2.0

            func xFor(ms: Int) -> CGFloat {
                let frac = Double(ms - winStart) / Double(winDur)
                return CGFloat(min(max(0.0, frac), 1.0)) * w
            }

            // 1. Center baseline
            var baseline = Path()
            baseline.move(to: CGPoint(x: 0, y: midY))
            baseline.addLine(to: CGPoint(x: w, y: midY))
            context.stroke(baseline, with: .color(Surface.hairline.opacity(0.6)), lineWidth: 1)

            // 2. Dimmed neighbor cue spans (visual overlap guard)
            for span in neighborSpans {
                guard span.endMs > winStart && span.startMs < window.windowEndMs else { continue }
                let x0 = xFor(ms: span.startMs)
                let x1 = xFor(ms: span.endMs)
                let rect = CGRect(x: x0, y: 0, width: max(2, x1 - x0), height: h)
                context.fill(Path(rect), with: .color(neighborFill))
                var topEdge = Path()
                topEdge.move(to: CGPoint(x: x0, y: 1))
                topEdge.addLine(to: CGPoint(x: x1, y: 1))
                context.stroke(topEdge, with: .color(Surface.hairline), lineWidth: 1)
            }

            // 3. Active cue translucent selection span
            let selX0 = xFor(ms: selStart)
            let selX1 = max(selX0 + 2, xFor(ms: selEnd))
            let selRect = CGRect(x: selX0, y: 0, width: selX1 - selX0, height: h)
            context.fill(Path(selRect), with: .color(selectionFill))

            // 4. Centered amplitude bars
            let peaks = window.peaks
            if !peaks.isEmpty {
                let step = w / CGFloat(peaks.count)
                let barWidth = max(1.5, min(3.0, step * 0.72))
                let maxBarHalfHeight = (h - 12.0) / 2.0

                for (idx, amp) in peaks.enumerated() {
                    let cx = (CGFloat(idx) + 0.5) * step
                    let halfH = max(1.5, CGFloat(min(1.0, max(0.0, amp))) * maxBarHalfHeight)
                    let barRect = CGRect(
                        x: cx - barWidth / 2.0,
                        y: midY - halfH,
                        width: barWidth,
                        height: halfH * 2.0
                    )
                    let insideActive = cx >= selX0 && cx <= selX1
                    context.fill(
                        Path(roundedRect: barRect, cornerRadius: barWidth / 2.0),
                        with: .color(insideActive ? barColorInside : barColorOutside)
                    )
                }
            }

            // 5. FFmpeg shot cuts, as in the spectrogram. The one that a handle snaps to is thicker.
            SceneCutTicks.draw(cuts.map(xFor), in: context, height: h)
            if let snappedCutMs, cuts.contains(snappedCutMs) {
                SceneCutTicks.draw([xFor(ms: snappedCutMs) + 1], in: context, height: h)
            }

            // 6. Active Start & End handle rails + top/bottom grip tabs
            if selStart >= winStart && selStart <= window.windowEndMs { drawHandle(in: &context, x: selX0, height: h, color: dragMode == .start ? handleColor : Palette.accent, isLeading: true) }
            if selEnd >= winStart && selEnd <= window.windowEndMs { drawHandle(in: &context, x: selX1, height: h, color: dragMode == .end ? handleColor : Palette.accent, isLeading: false) }

            if let suggestedRangeMs {
                let left = xFor(ms: suggestedRangeMs.lowerBound).rounded()
                let right = xFor(ms: suggestedRangeMs.upperBound).rounded()
                if right > left {
                    let ghost = CGRect(x: left, y: h - Space.sm, width: right - left, height: Space.xs)
                    context.fill(Path(ghost), with: .color(Surface.success))
                }
            }
        }
    }

    private func drawHandle(
        in context: inout GraphicsContext,
        x: CGFloat,
        height: CGFloat,
        color: Color,
        isLeading: Bool,
        top: CGFloat = 0
    ) {
        var line = Path()
        line.move(to: CGPoint(x: x, y: top))
        line.addLine(to: CGPoint(x: x, y: top + height))
        context.stroke(line, with: .color(color), lineWidth: 2.0)

        let tabWidth: CGFloat = 6
        let tabHeight: CGFloat = 10
        let tabX = isLeading ? x : x - tabWidth
        let topTab = CGRect(x: tabX, y: top, width: tabWidth, height: tabHeight)
        let bottomTab = CGRect(x: tabX, y: top + height - tabHeight, width: tabWidth, height: tabHeight)
        context.fill(Path(roundedRect: topTab, cornerRadius: 2), with: .color(color))
        context.fill(Path(roundedRect: bottomTab, cornerRadius: 2), with: .color(color))
    }

    // MARK: - Direct Manipulation + Magnetic Shot-Cut Snapping

    /// The time span a gesture maps onto: the compact window, or the expanded viewport.
    private struct TimeFrame {
        let startMs: Int
        let endMs: Int
        var durationMs: Int { max(1, endMs - startMs) }

        init(window: AudioWaveformWindow) {
            startMs = window.windowStartMs
            endMs = window.windowEndMs
        }

        init(viewport: WaveformViewport) {
            startMs = viewport.startMs
            endMs = viewport.endMs
        }
    }

    private func handleDragChanged(value: DragGesture.Value, width: CGFloat, window: AudioWaveformWindow) {
        handleDragChanged(value: value, width: width, frame: TimeFrame(window: window), dragThreshold: 0)
    }

    private func handleDragEnded(value: DragGesture.Value, width: CGFloat, window: AudioWaveformWindow) {
        handleDragEnded(value: value, width: width, frame: TimeFrame(window: window))
    }

    /// `dragThreshold > 0` (expanded modes) keeps a press near a boundary as a click-to-seek until the
    /// pointer travels that far, so seeking never nudges timing by accident.
    private func handleDragChanged(value: DragGesture.Value, width: CGFloat, frame: TimeFrame, dragThreshold: CGFloat) {
        guard forcedState != .disabled, width > 1 else { return }

        if dragMode == nil {
            let startX = xPosition(forMs: activeStartMs, width: width, frame: frame)
            let endX = xPosition(forMs: activeEndMs, width: width, frame: frame)
            let startDist = abs(value.startLocation.x - startX)
            let endDist = abs(value.startLocation.x - endX)
            let travelled = hypot(value.translation.width, value.translation.height)

            if activeStartMs >= frame.startMs, activeStartMs <= frame.endMs, startDist <= Self.handleHitRadiusPt && startDist <= endDist {
                guard travelled >= dragThreshold else { return }
                dragMode = .start
                draftStartMs = activeStartMs
                draftEndMs = activeEndMs
            } else if activeEndMs >= frame.startMs, activeEndMs <= frame.endMs, endDist <= Self.handleHitRadiusPt {
                guard travelled >= dragThreshold else { return }
                dragMode = .end
                draftStartMs = activeStartMs
                draftEndMs = activeEndMs
            } else {
                dragMode = .seek
            }
        }

        let rawMs = msPosition(forX: value.location.x, width: width, frame: frame)
        let bypassSnap = NSEvent.modifierFlags.contains(.option)

        switch dragMode {
        case .start:
            let (candidate, snapped) = applyShotCutSnap(rawMs, bypass: bypassSnap, frame: frame)
            let minStart = max(frame.startMs, previousNeighborEndMs ?? 0)
            if let frames {
                guard let start = frames.draggedStart(toMs: candidate, floorMs: minStart, endMs: draftEndMs ?? activeEndMs) else { return }
                draftStartMs = start
                snappedCutMs = snapped == start ? snapped : nil
                return
            }
            let maxStart = (draftEndMs ?? activeEndMs) - Self.minCueDurationMs
            guard minStart <= maxStart else { return }
            let clamped = min(max(minStart, candidate), maxStart)
            draftStartMs = clamped
            snappedCutMs = (snapped == clamped) ? snapped : nil

        case .end:
            let (candidate, snapped) = applyShotCutSnap(rawMs, bypass: bypassSnap, frame: frame)
            let maxEnd = min(frame.endMs, nextNeighborStartMs ?? frame.endMs)
            if let frames {
                guard let end = frames.draggedEnd(toMs: candidate, startMs: draftStartMs ?? activeStartMs, ceilingMs: maxEnd) else { return }
                draftEndMs = end
                snappedCutMs = snapped == end ? snapped : nil
                return
            }
            let minEnd = (draftStartMs ?? activeStartMs) + Self.minCueDurationMs
            guard minEnd <= maxEnd else { return }
            let clamped = max(minEnd, min(candidate, maxEnd))
            draftEndMs = clamped
            snappedCutMs = (snapped == clamped) ? snapped : nil

        case .seek:
            snappedCutMs = nil
            let distance = value.translation.width
            guard panDistance != 0 || abs(distance) >= Space.xs else { return }
            let event = WaveformScrollEvent.pan(points: panDistance - distance, width: width)
            if let navigate { navigate(event) }
            else if let detail, isExpanded {
                setViewport(event.applying(to: currentViewport(detail), duration: detail.mediaDurationMs), detail: detail)
            } else if !moveCompact(event) { return }
            panDistance = distance

        case nil:
            break
        }
    }

    private func handleDragEnded(value: DragGesture.Value, width: CGFloat, frame: TimeFrame) {
        defer { resetDrag() }
        guard forcedState != .disabled, width > 1 else { return }

        switch dragMode {
        case .start, .end:
            let finalStart = draftStartMs ?? activeStartMs
            let finalEnd = draftEndMs ?? activeEndMs
            if finalStart != activeStartMs || finalEnd != activeEndMs {
                onCommitTiming(finalStart, finalEnd)
            }
        case .seek, nil:
            guard panDistance == 0 else { return }
            let targetMs = msPosition(forX: value.location.x, width: width, frame: frame)
            onSeek(targetMs)
        }
    }

    private func visibleSceneCuts(in window: AudioWaveformWindow?) -> [Int] {
        guard let window else { return [] }
        return sceneCutMs.filter { $0 >= window.windowStartMs && $0 <= window.windowEndMs }
    }

    private func applyShotCutSnap(
        _ rawMs: Int,
        bypass: Bool,
        frame: TimeFrame
    ) -> (ms: Int, snappedCut: Int?) {
        guard !bypass else { return (rawMs, nil) }
        var nearestCut: Int?
        var nearestDelta = Self.snapThresholdMs + 1
        for cut in sceneCutMs where cut >= frame.startMs && cut <= frame.endMs {
            let delta = abs(cut - rawMs)
            if delta <= Self.snapThresholdMs && delta < nearestDelta {
                nearestDelta = delta
                nearestCut = cut
            }
        }
        if let nearestCut {
            return (nearestCut, nearestCut)
        }
        return (rawMs, nil)
    }

    private func xPosition(forMs ms: Int, width: CGFloat, frame: TimeFrame) -> CGFloat {
        let frac = Double(ms - frame.startMs) / Double(frame.durationMs)
        return CGFloat(min(max(0.0, frac), 1.0)) * width
    }

    private func msPosition(forX x: CGFloat, width: CGFloat, frame: TimeFrame) -> Int {
        let frac = min(max(0.0, Double(x / max(1, width))), 1.0)
        return frame.startMs + Int((frac * Double(frame.durationMs)).rounded())
    }

    // MARK: - 12-6b Expanded Canvas (Detailed & Super Detailed)

    private struct DetailRequest: Equatable {
        let viewport: WaveformViewport
        let identity: String
        let cover: ClosedRange<Int>
    }

    private struct SpectrogramRequest: Equatable {
        let windowID: UUID?
        let boostStep: Int
        let colorScheme: ColorScheme
        let isSpectrum: Bool
    }

    private var laneForCurrentViewport: WaveformTranscriptLane? {
        guard let detail, isExpanded, displayMode.showsIntervalLane else { return nil }
        return detail.intervalLane(currentViewport(detail), detail.script.wrappedValue)
    }

    private func currentViewport(_ detail: WaveformDetailContext) -> WaveformViewport {
        viewport ?? WaveformZoom.centered(
            on: activeStartMs + max(0, activeEndMs - activeStartMs) / 2,
            spanMs: detail.zoomSpanMs.wrappedValue,
            mediaDurationMs: detail.mediaDurationMs
        )
    }

    private func setViewport(_ next: WaveformViewport, detail: WaveformDetailContext) {
        guard next != viewport else { return }
        viewport = next
        if detail.zoomSpanMs.wrappedValue != next.spanMs { detail.zoomSpanMs.wrappedValue = next.spanMs }
        requestDetailIfNeeded(for: next, detail: detail)
    }

    /// Zoom and pan inside the cached padded window downsample in memory; only leaving it (or a
    /// pending fetch's cover) asks for a new window.
    private func requestDetailIfNeeded(for viewport: WaveformViewport, detail: WaveformDetailContext) {
        if let detailWindow, detailWindow.mediaIdentity == detail.mediaIdentity || Store.isOverridden,
           detailWindow.covers(viewport) { return }
        if let detailRequest, detailRequest.identity == detail.mediaIdentity,
           detailRequest.cover.contains(viewport.startMs), detailRequest.cover.contains(viewport.endMs) { return }
        let range = WaveformZoom.paddedCacheRange(for: viewport, mediaDurationMs: detail.mediaDurationMs)
        detailRequest = DetailRequest(viewport: viewport, identity: detail.mediaIdentity, cover: range.startMs...range.endMs)
    }

    private func zoomAnchor(_ viewport: WaveformViewport) -> Int {
        let live = playbackController.flatMap { $0.isPlaying ? $0.currentPlayheadMs() : nil }
        return WaveformZoom.controlAnchor(cueStartMs: activeStartMs, cueEndMs: activeEndMs, playheadMs: live, viewport: viewport)
    }

    private func zoomStep(in zoomIn: Bool, detail: WaveformDetailContext) {
        let current = currentViewport(detail)
        zoom(toSpanMs: WaveformZoom.steppedSpan(from: current.spanMs, zoomIn: zoomIn), detail: detail)
    }

    private func zoom(toSpanMs span: Int, detail: WaveformDetailContext) {
        let current = currentViewport(detail)
        setViewport(
            WaveformZoom.zoom(current, toSpanMs: span, anchorMs: zoomAnchor(current), mediaDurationMs: detail.mediaDurationMs),
            detail: detail
        )
    }

    private func recenter(detail: WaveformDetailContext) {
        let current = currentViewport(detail)
        setViewport(
            WaveformZoom.centered(
                on: activeStartMs + max(0, activeEndMs - activeStartMs) / 2,
                spanMs: current.spanMs, mediaDurationMs: detail.mediaDurationMs
            ),
            detail: detail
        )
    }

    private func handleScroll(_ event: WaveformScrollEvent, detail: WaveformDetailContext) -> Bool {
        guard forcedState != .disabled, dragMode == nil else { return false }
        setViewport(event.applying(to: currentViewport(detail), duration: detail.mediaDurationMs), detail: detail)
        return true
    }

    private func expandedStrip(detail: WaveformDetailContext, lane: WaveformTranscriptLane?) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        let current = currentViewport(detail)
        let style = detail.rendererStyle.wrappedValue
        let boost = WaveformVisualBoost.clamp(detail.boost.wrappedValue)

        return VStack(spacing: 0) {
            ZStack(alignment: .top) {
                GeometryReader { geo in
                    let size = geo.size
                    expandedCanvas(viewport: current, style: style, boost: boost)
                        .overlay {
                            WaveformPlayhead(
                                clock: playbackController?.clock,
                                isPreviewMode: playbackController?.isPreviewMode ?? true,
                                fallback: playbackController?.isPreviewMode == true
                                    ? (playbackController?.currentPlayheadMs() ?? playheadMs)
                                    : playheadMs,
                                start: current.startMs,
                                end: current.endMs
                            )
                            .allowsHitTesting(false)
                        }
                        .overlay { WaveformHoverReadout(hover: hover, viewport: current) }
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location): hover.location = location
                            case .ended: hover.location = nil
                            }
                        }
                        .background(WaveformScrollMonitor { handleScroll($0, detail: detail) })
                        .gesture(
                            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                                .updating($dragging) { _, state, _ in state = true }
                                .onChanged { value in
                                    handleDragChanged(
                                        value: value, width: size.width, frame: TimeFrame(viewport: current),
                                        dragThreshold: WaveformDetailMetric.dragStartThreshold
                                    )
                                }
                                .onEnded { value in
                                    handleDragEnded(value: value, width: size.width, frame: TimeFrame(viewport: current))
                                }
                        )
                }
                .frame(height: WaveformDetailMetric.canvasHeight)

                expandedStatusOverlay(style: style)

                if isDraggingHandles {
                    dragReadoutPill
                        .padding(.top, WaveformDetailMetric.rulerHeight + Space.xs)
                        .allowsHitTesting(false)
                }
            }
            .help("Drag start/end handles to re-time (4 pt drag threshold, ±120 ms shot-cut snapping, hold Option to bypass). Click to seek. Scroll sideways to pan; ⌘-scroll or pinch to zoom at the pointer.")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(style == .spectrogram ? "Audio spectrogram timing strip" : "Detailed audio waveform timing strip")
            .accessibilityValue(accessibilitySummary + ", \(WaveformHeaderBar.seconds(current.spanMs)) visible")

            if displayMode.showsIntervalLane, let lane {
                Rectangle()
                    .fill(Surface.hairline)
                    .frame(height: 1)
                WaveformIntervalLaneView(
                    lane: lane, viewport: current, script: detail.script.wrappedValue,
                    activeStartMs: displayedStartMs, activeEndMs: displayedEndMs,
                    onSelect: { detail.onAuditionInterval($0) }
                )
            }
        }
        .background(Surface.card, in: shape)
        .overlay(
            shape.strokeBorder(
                isDraggingHandles ? Palette.accent : Surface.hairline,
                lineWidth: isDraggingHandles ? 1.5 : 1
            )
        )
        .clipShape(shape)
        .opacity(forcedState == .disabled ? 0.5 : 1.0)
        .onAppear {
            if detailWindow == nil, let cached = detail.cachedWindow(current) {
                detailWindow = cached
                spectrogramTile = detail.tileCache.tile(for: tileKey(window: cached, boost: boost))
            }
            requestDetailIfNeeded(for: current, detail: detail)
        }
        .onChange(of: detail.mediaIdentity) {
            detailWindow = nil
            spectrogramTile = nil
            detailRequest = nil
            requestDetailIfNeeded(for: currentViewport(detail), detail: detail)
        }
        .task(id: detailRequest) { await loadDetail(detail: detail) }
        .task(id: SpectrogramRequest(
            windowID: detailWindow?.id, boostStep: Int((boost * 20).rounded()),
            colorScheme: colorScheme, isSpectrum: style == .spectrogram
        )) {
            await loadSpectrogramTile(detail: detail, boost: boost)
        }
    }

    @ViewBuilder
    private func expandedStatusOverlay(style: AudioWaveformRendererStyle) -> some View {
        if detailWindow == nil {
            HStack(spacing: Space.xs) {
                if let detailError {
                    Image(systemName: "waveform.slash")
                    Text(detailError).lineLimit(1).truncationMode(.tail)
                } else {
                    ProgressView().controlSize(.small)
                    Text("Loading detailed audio…")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .frame(height: WaveformDetailMetric.canvasHeight)
            .allowsHitTesting(false)
        } else if style == .spectrogram, detailWindow?.hasPCM == false {
            Text("Spectrum needs PCM audio. Showing the waveform.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.top, WaveformDetailMetric.rulerHeight + Space.xs)
                .allowsHitTesting(false)
        }
    }

    private func loadDetail(detail: WaveformDetailContext) async {
        guard let request = detailRequest else { return }
        if detailWindow != nil {
            // Coalesce slider and scroll bursts; the old window keeps drawing meanwhile (no flicker).
            do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
        }
        do {
            let loaded = try await detail.loadWindow(request.viewport)
            guard !Task.isCancelled else { return }
            detailWindow = loaded
            detailError = nil
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            detailError = error.localizedDescription
        }
    }

    private func tileKey(window: AudioWaveformDetailWindow, boost: Double) -> SpectrogramTileCache.Key {
        SpectrogramTileCache.Key(frameID: window.id, boostStep: Int((boost * 20).rounded()), colorScheme: colorScheme)
    }

    private func loadSpectrogramTile(detail: WaveformDetailContext, boost: Double) async {
        guard detail.rendererStyle.wrappedValue == .spectrogram, let window = detailWindow, window.hasPCM else { return }
        let key = tileKey(window: window, boost: boost)
        if let cached = detail.tileCache.tile(for: key) {
            spectrogramTile = cached
            return
        }
        let stops = WaveformSpectrumPalette.stops(for: colorScheme)
        do {
            let frame = try await detail.loadSpectrogram(window)
            guard !Task.isCancelled else { return }
            let image = await BackgroundIO.run {
                SpectrogramImageRenderer.makeImage(frame: frame, stops: stops, boost: boost).map(RenderedSpectrogram.init)
            }
            guard !Task.isCancelled, let image else { return }
            let tile = SpectrogramTile(image: image.image, startMs: frame.startMs, endMs: frame.endMs)
            detail.tileCache.insert(tile, for: key)
            spectrogramTile = tile
        } catch {
            return
        }
    }

    /// Ruler, muted neighbours, two-tone Peak + RMS bars or the spectrogram tile, active cue highlight,
    /// shot cuts and `2 pt` boundary rails, all on the viewport transform.
    private func expandedCanvas(
        viewport: WaveformViewport,
        style: AudioWaveformRendererStyle,
        boost: Double
    ) -> some View {
        let window = detailWindow
        let wantsSpectrum = style == .spectrogram && window?.hasPCM == true
        let tile = wantsSpectrum ? spectrogramTile : nil
        let selStart = displayedStartMs
        let selEnd = displayedEndMs
        let cuts = sceneCutMs.filter { viewport.contains($0) }
        let handleColor = snappedCutMs != nil ? KitInk.exclusionMask : Palette.accent
        let neighbors = neighborSpans
        let suggested = suggestedRangeMs
        let snapped = snappedCutMs
        let mode = dragMode

        return Canvas { context, canvasSize in
            let w = max(1, canvasSize.width)
            let h = max(1, canvasSize.height)
            let ruler = WaveformDetailMetric.rulerHeight
            let wave = CGRect(x: 0, y: ruler, width: w, height: max(1, h - ruler))
            func x(_ ms: Int) -> CGFloat { CGFloat(viewport.x(forMs: ms, width: Double(w))) }

            // 1. Ruler band + ticks; faint major gridlines through the canvas.
            context.fill(Path(CGRect(x: 0, y: 0, width: w, height: ruler)), with: .color(Surface.hairline.opacity(0.35)))
            var minor = Path()
            var major = Path()
            var grid = Path()
            for tick in WaveformRuler.ticks(for: viewport, width: Double(w)) {
                let tx = x(tick.ms).rounded() + 0.5
                if tick.isMajor {
                    major.move(to: CGPoint(x: tx, y: ruler - 6))
                    major.addLine(to: CGPoint(x: tx, y: ruler))
                    grid.move(to: CGPoint(x: tx, y: ruler))
                    grid.addLine(to: CGPoint(x: tx, y: h))
                } else {
                    minor.move(to: CGPoint(x: tx, y: ruler - 3))
                    minor.addLine(to: CGPoint(x: tx, y: ruler))
                }
                if let label = tick.label {
                    let text = context.resolve(Text(label).font(.caption2.monospacedDigit()).foregroundStyle(.secondary))
                    context.draw(text, at: CGPoint(x: tx + 2, y: 1), anchor: .topLeading)
                }
            }
            context.stroke(minor, with: .color(Surface.hairline), lineWidth: 1)
            context.stroke(major, with: .style(.secondary), lineWidth: 1)
            context.stroke(grid, with: .color(Surface.hairline.opacity(0.5)), lineWidth: 1)

            var waveContext = context
            waveContext.clip(to: Path(wave))

            // 2. Spectrogram tile underneath everything else, placed on the same transform.
            if let tile {
                let x0 = x(tile.startMs)
                let x1 = x(tile.endMs)
                if x1 > x0 {
                    waveContext.draw(
                        Image(decorative: tile.image, scale: 1).interpolation(.medium),
                        in: CGRect(x: x0, y: wave.minY, width: x1 - x0, height: wave.height)
                    )
                }
            }

            // 3. Muted neighbour cues.
            for span in neighbors where span.endMs > viewport.startMs && span.startMs < viewport.endMs {
                let x0 = x(span.startMs)
                let x1 = x(span.endMs)
                let rect = CGRect(x: x0, y: wave.minY, width: max(2, x1 - x0), height: wave.height)
                waveContext.fill(Path(rect), with: .color(tile == nil ? Surface.hairline.opacity(0.35) : Surface.card.opacity(0.55)))
            }

            // 4. Active cue highlight.
            let selX0 = x(selStart)
            let selX1 = max(selX0 + 2, x(selEnd))
            waveContext.fill(
                Path(CGRect(x: selX0, y: wave.minY, width: selX1 - selX0, height: wave.height)),
                with: .color(Palette.accentSoft)
            )

            // 5. Mirrored two-tone Peak (outer) + RMS (inner) columns.
            // While the first spectrogram tile renders, keep the canvas quiet instead of flashing bars.
            if !wantsSpectrum, let window {
                let midY = wave.midY
                var baseline = Path()
                baseline.move(to: CGPoint(x: 0, y: midY))
                baseline.addLine(to: CGPoint(x: w, y: midY))
                waveContext.stroke(baseline, with: .color(Surface.hairline.opacity(0.6)), lineWidth: 1)

                let step = WaveformDetailMetric.columnWidth
                let count = max(1, Int((w / step).rounded(.up)))
                let columns = window.columns(viewStartMs: viewport.startMs, viewEndMs: viewport.endMs, count: count)
                let maxHalf = max(1, wave.height / 2 - 4)
                var peakOut = Path(), rmsOut = Path(), peakIn = Path(), rmsIn = Path()
                for (index, column) in columns.enumerated() {
                    let cx = CGFloat(index) * step
                    let inside = cx + step / 2 >= selX0 && cx + step / 2 <= selX1
                    let peak = CGFloat(WaveformVisualBoost.apply(column.peak, boost: boost)) * maxHalf
                    let rms = CGFloat(WaveformVisualBoost.apply(column.rms, boost: boost)) * maxHalf
                    if peak > 0 {
                        let rect = CGRect(x: cx, y: midY - max(0.5, peak), width: step, height: max(1, peak * 2))
                        if inside { peakIn.addRect(rect) } else { peakOut.addRect(rect) }
                    }
                    if rms > 0 {
                        let rect = CGRect(x: cx, y: midY - max(0.5, rms), width: step, height: max(1, rms * 2))
                        if inside { rmsIn.addRect(rect) } else { rmsOut.addRect(rect) }
                    }
                }
                waveContext.fill(peakOut, with: .color(Palette.accent.opacity(0.22)))
                waveContext.fill(rmsOut, with: .color(Palette.accent.opacity(0.5)))
                waveContext.fill(peakIn, with: .color(Palette.accent.opacity(0.5)))
                waveContext.fill(rmsIn, with: .color(Palette.accent))
            }

            // 6. Shot cuts. The one that a handle snaps to is thicker.
            SceneCutTicks.draw(cuts.map(x), in: waveContext, height: h)
            if let snapped, cuts.contains(snapped) { SceneCutTicks.draw([x(snapped) + 1], in: waveContext, height: h) }

            // 7. Crisp 2 pt Start / End rails with grips.
            drawHandle(in: &waveContext, x: selX0, height: wave.height, color: mode == .start ? handleColor : Palette.accent,
                       isLeading: true, top: wave.minY)
            drawHandle(in: &waveContext, x: selX1, height: wave.height, color: mode == .end ? handleColor : Palette.accent,
                       isLeading: false, top: wave.minY)

            if let suggested {
                let left = x(suggested.lowerBound).rounded()
                let right = x(suggested.upperBound).rounded()
                if right > left {
                    let ghost = CGRect(x: left, y: wave.maxY - Space.sm, width: right - left, height: Space.xs)
                    waveContext.fill(Path(ghost), with: .color(Surface.success))
                }
            }
        }
    }
}

/// `CGImage` is immutable once created; this box carries it back from the render executor.
private struct RenderedSpectrogram: @unchecked Sendable {
    let image: CGImage
}

/// Leaf-isolated playhead view: only this hairline subscribes to `PlaybackClock` ticks.
/// Shared with `MagneticTimelineView` so both lanes draw the same live playhead.
struct WaveformPlayhead: View {
    let clock: PlaybackClock?
    let isPreviewMode: Bool
    let fallback: Int
    let start: Int
    let end: Int

    @State private var liveMs: Int? = nil

    var body: some View {
        let position = (!isPreviewMode ? liveMs : nil) ?? fallback
        Canvas { context, size in
            guard position >= start, position <= end, end > start else { return }
            let x = size.width * CGFloat(position - start) / CGFloat(end - start)
            var rail = Path()
            rail.move(to: CGPoint(x: x, y: 0))
            rail.addLine(to: CGPoint(x: x, y: size.height))
            context.stroke(rail, with: .color(Surface.warning), lineWidth: 1.5) // grid: ok Canvas stroke weight, not spacing
        }
        .task(id: clock.map(ObjectIdentifier.init)) {
            guard !isPreviewMode, let clock else {
                liveMs = nil
                return
            }
            for await time in clock.ticks(every: .milliseconds(33)) {
                if time.seconds.isFinite, time.seconds >= 0 {
                    liveMs = Int((time.seconds * 1000.0).rounded())
                }
            }
        }
    }
}

/// Only the selected cue requests audio, and only when the reviewer opens the strip.
///
/// 18m: **Classic** in STT Compare always shows it above the editor. There a click moves the video, and the strip shows where
/// the video is.
struct CueWaveformPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let cue: SubtitleCue
    let neighbors: [WaveformNeighborSpan]
    var stripHeight: CGFloat = 64
    var showsPreview = true
    /// 18o: follows **Time | Frames** of STT Compare. Other pages have only times.
    var showsFrames = false
    /// The video that the strip belongs to. Nil plays the audio of the line instead.
    var player: PsychoFramePlayerController? = nil
    var seek: (@MainActor (Int) -> Void)? = nil
    /// 19d: the scene cuts of the video, in Sub Review.
    var sceneCutMs: [Int] = []
    /// 19d: the spectrogram below the waveform, for the same time. Nil leaves it out.
    var spectrogramHeight: CGFloat? = nil
    var showsWaveform = true
    @State private var axis: WaveformViewport?
    @State private var mediaDuration: Int?
    @State private var window: AudioWaveformWindow?
    /// The line of `window`. While its times change, its last waveform stays in sight.
    @State private var shownCue: UUID?
    @State private var failure: String?
    @State private var cache = AudioWaveformWindowCache(capacity: 8)
    @State private var cachedPeaksKey: String?
    @State private var cachedPeaks: AudioWaveformPeaks?
    @State private var cachedProbeStartTime: RationalTime?
    @State private var cachedDurationMs: Int?
    /// 19d-3b: a divider that is dragged moves in the waveform and in the spectrogram.
    @State private var drag = SyllableDrag()

    var body: some View {
        let start = cue.startMs
        let end = max(start + 1, cue.endMs)
        let frames = showsFrames && model.sttCompareTimingDisplay == .frames ? model.episodeFrames(of: cue.jobUID).timeline : nil
        let range = AudioWaveformExtractor.computeWindowRange(cueStartMs: start, cueEndMs: end, mediaDurationMs: mediaDuration)
        let view = axis ?? WaveformViewport(startMs: range.startMs, spanMs: range.endMs - range.startMs)
        let navigate: (WaveformScrollEvent) -> Void = { event in
            axis = event.applying(to: axis ?? view, duration: mediaDuration)
        }
        VStack(spacing: Space.xs) {
            if showsWaveform {
                strip(start: start, end: end, frames: frames, window: window?.displaying(view), navigate: navigate)
            }
            if let spectrogramHeight {
                CueSpectrogramPanel(
                    cue: cue, neighbors: neighbors, height: spectrogramHeight,
                    window: view, navigate: navigate, drag: showsWaveform ? drag : nil
                )
                .gridProbe("cue-spectrogram", area: "", edge: "=cue-spectrogram")
            }
        }
        .background(WaveformScrollMonitor { event in navigate(event); return true })
        .onChange(of: cue.uid, initial: true) {
            axis = nil
            let seconds = model.fetchJob(uid: cue.jobUID)?.durationSeconds ?? 0
            mediaDuration = seconds > 0 ? Int(seconds * 1_000) : nil
        }
        .task(id: Request(id: cue.uid, start: view.startMs / 4_000, end: view.endMs / 4_000,
                          revision: model.cacheRevision, isDry: model.karaokePipeline.showsDryStem, visible: showsWaveform)) {
            guard showsWaveform else { return }
            let first = view.startMs / 4_000 * 4_000
            let last = (view.endMs / 4_000 + 1) * 4_000
            await load(start: max(0, first - 4_000), end: last + 4_000)
        }
    }

    private func strip(start: Int, end: Int, frames: VideoFrameTimeline?, window: AudioWaveformWindow?,
                       navigate: @escaping (WaveformScrollEvent) -> Void) -> some View {
        AudioWaveformStripView(
            window: window, activeStartMs: start, activeEndMs: end, playheadMs: -1,
            sceneCutMs: sceneCutMs, neighborSpans: neighbors, isLoading: window == nil && failure == nil,
            errorMessage: failure,
            onSeek: { ms in
                if let seek { seek(ms) } else { model.toggleAudioClip(for: cue, window: ms...max(ms + 1000, end)) }
            },
            onCommitTiming: { newStart, newEnd in
                guard start == cue.startMs, end == cue.endMs else { return }
                if frames != nil {
                    let edge = newStart != start ? CueEdge.start : .end
                    return model.dropFrameEdge(edge, atMs: edge == .start ? newStart : newEnd, of: cue.uid, undoManager: undoManager)
                }
                model.nudgeCueTiming(
                    uid: cue.uid, deltaStartMs: newStart - start, deltaEndMs: newEnd - end, undoManager: undoManager
                )
            },
            playbackController: player,
            frames: frames,
            onPreviewWindow: showsPreview ? { range, _ in model.toggleAudioClip(for: cue, window: range) } : nil,
            stripHeight: stripHeight, navigate: navigate
        )
        .overlay(alignment: .top) {
            if let window, let track = model.syllableTrack(of: cue) {
                SyllableOverlay(
                    track: track, viewport: WaveformViewport(startMs: window.windowStartMs, spanMs: window.durationMs), drag: drag,
                    actions: model.syllableActions(of: cue, undoManager: undoManager), keepsLineHandles: true
                )
                .frame(height: stripHeight)
            }
        }
        .id(cue.uid)
    }

    private func load(start: Int, end: Int) async {
        if shownCue != cue.uid { window = nil }
        shownCue = cue.uid
        failure = nil
        let range = AudioWaveformExtractor.computeWindowRange(
            cueStartMs: start, cueEndMs: end, mediaDurationMs: cachedDurationMs
        )
        if Store.isOverridden {
            window = AudioWaveformWindow.syntheticPreview(windowStartMs: range.startMs, windowEndMs: range.endMs)
            return
        }
        do {
            let job = model.fetchJob(uid: cue.jobUID)
            // 19d-3b: the voice alone, if someone wants to see that one and it is there.
            let stem = (job?.selectedAudioTrackIndex ?? 0) == 0 ? await model.dryVocalStem(of: cue.jobUID) : nil
            let wav = stem ?? model.stageCache.stage15AudioURL(for: cue.jobUID)
            let cached = await BackgroundIO.run { AudioTrackExtractor.isValidWaveFile(at: wav) }
            try Task.checkCancellation()
            let video: URL? = job.flatMap { $0.sourcePath.isEmpty ? nil : URL(fileURLWithPath: $0.sourcePath) }
            let audioOrdinal = max(0, job?.selectedAudioTrackIndex ?? 0)

            // A whole-episode overview has too few buckets for a syllable.
            // Prefer the high-resolution slice when the decoder is available.
            let ffmpeg = model.dependencies.probes[.ffmpeg]?.executablePath
            if !cached, ffmpeg == nil, let video {
                let key = "\(video.path)#\(audioOrdinal)"
                if cachedPeaksKey == key, let peaks = cachedPeaks {
                    window = PsychoFrameWaveformSlicer.sliceWindow(
                        from: peaks,
                        probeStartTime: cachedProbeStartTime,
                        mediaDurationMs: cachedDurationMs,
                        windowStartMs: range.startMs,
                        windowEndMs: range.endMs
                    )
                    return
                }
                let probe = try await PsychoFrameTools.probe(.file(video))
                try Task.checkCancellation()
                if let targetStream = probe.audioTracks.dropFirst(audioOrdinal).first?.streamIndex
                    ?? probe.audioTracks.first?.streamIndex
                {
                    let peaks = try await PsychoFrameTools.extractWaveformPeaks(
                        from: .file(video),
                        trackIndex: targetStream,
                        bucketCount: 2_400
                    )
                    try Task.checkCancellation()
                    let durationSec = probe.duration.map { PsychoFrameWaveformSlicer.seconds(from: $0) } ?? 0
                    let durMs = durationSec > 0 ? Int((durationSec * 1000.0).rounded()) : nil
                    cachedPeaksKey = key
                    cachedPeaks = peaks
                    cachedProbeStartTime = probe.startTime
                    cachedDurationMs = durMs
                    let bounded = AudioWaveformExtractor.computeWindowRange(
                        cueStartMs: start, cueEndMs: end, mediaDurationMs: durMs
                    )
                    window = PsychoFrameWaveformSlicer.sliceWindow(
                        from: peaks,
                        probeStartTime: probe.startTime,
                        mediaDurationMs: durMs,
                        windowStartMs: bounded.startMs,
                        windowEndMs: bounded.endMs
                    )
                    return
                }
            }

            let loaded = try await cache.loadWindow(
                cachedWavURL: cached ? wav : nil, videoURL: video,
                audioTrackIndex: audioOrdinal,
                ffmpegPath: ffmpeg,
                cueStartMs: start, cueEndMs: end, mediaDurationMs: mediaDuration, bucketCount: 4_096
            )
            if !Task.isCancelled { window = loaded }
        } catch is CancellationError {
            return
        } catch {
            if !Task.isCancelled { (window, failure) = (nil, error.localizedDescription) }
        }
    }

    private struct Request: Equatable {
        let id: UUID
        let start: Int
        let end: Int
        let revision: Int
        /// 19d-3b: the voice alone.
        let isDry: Bool
        let visible: Bool
    }
}
