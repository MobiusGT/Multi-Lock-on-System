import AppKit
import MultiLockOnSystemKit
import SwiftUI

/// Neighbor cue timing interval displayed dimmed inside `AudioWaveformStripView` to prevent accidental overlaps.
struct WaveformNeighborSpan: Identifiable, Equatable, Sendable {
    let id: UUID
    let startMs: Int
    let endMs: Int
    let label: String
}

/// Custom DesignKit Component #5 (`design/KIT.md`):
/// Interactive mini audio waveform strip (~64 pt tall) displaying an 8–10 s audio envelope around the
/// active subtitle cue, dimmed neighbor bounds, dashed FFmpeg shot-cut markers, live `libmpv` playhead,
/// clickable scrub-to-seek, and draggable start/end handles with magnetic `±120 ms` shot-cut snapping
/// (hold Option to bypass snapping).
struct AudioWaveformStripView: View {
    @Environment(\.kitForcedState) private var forcedState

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

    private enum DragMode: Equatable {
        case start
        case end
        case seek
    }

    @State private var dragMode: DragMode? = nil
    @State private var draftStartMs: Int? = nil
    @State private var draftEndMs: Int? = nil
    @State private var snappedCutMs: Int? = nil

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

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)

        VStack(alignment: .leading, spacing: Space.xs) {
            ZStack(alignment: .top) {
                if let window {
                    GeometryReader { geo in
                        let size = geo.size
                        waveformCanvas(window: window, size: size)
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                                    .onChanged { value in
                                        handleDragChanged(value: value, width: size.width, window: window)
                                    }
                                    .onEnded { value in
                                        handleDragEnded(value: value, width: size.width, window: window)
                                    }
                            )
                    }
                    .frame(height: 64)
                } else if isLoading {
                    HStack(spacing: Space.sm) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Loading audio waveform window…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 64)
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
                    .frame(height: 64)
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
                    .frame(height: 64)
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
            .help("Drag start/end handles to adjust cue timing (snaps to red dashed shot-cut markers within ±120 ms; hold Option to bypass snapping). Click waveform to seek embedded video.")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Audio waveform timing strip")
            .accessibilityValue(accessibilitySummary)
        }
    }

    // MARK: - Live Drag Readout Pill

    private var dragReadoutPill: some View {
        let durSec = Double(max(0, displayedEndMs - displayedStartMs)) / 1000.0
        return HStack(spacing: Space.xs) {
            Text("\(SubtitleCue.formatMs(displayedStartMs)) → \(SubtitleCue.formatMs(displayedEndMs))")
                .font(.caption2.weight(.semibold).monospacedDigit())
            Text(String(format: "(%.2fs)", durSec))
                .font(.caption2.monospacedDigit())
                .opacity(0.85)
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
        let cutColor = KitInk.exclusionMask.opacity(0.8)
        let playheadColor = Surface.warning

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

            // 5. Dashed FFmpeg shot-cut markers
            for cutMs in cuts {
                let cx = xFor(ms: cutMs)
                var cutLine = Path()
                cutLine.move(to: CGPoint(x: cx, y: 0))
                cutLine.addLine(to: CGPoint(x: cx, y: h))
                let isSnappedTarget = snappedCutMs == cutMs
                context.stroke(
                    cutLine,
                    with: .color(isSnappedTarget ? KitInk.exclusionMask : cutColor),
                    style: StrokeStyle(lineWidth: isSnappedTarget ? 2.0 : 1.0, dash: [4, 3])
                )
            }

            // 6. Active Start & End handle rails + top/bottom grip tabs
            drawHandle(in: &context, x: selX0, height: h, color: dragMode == .start ? handleColor : Palette.accent, isLeading: true)
            drawHandle(in: &context, x: selX1, height: h, color: dragMode == .end ? handleColor : Palette.accent, isLeading: false)

            // 7. Live playhead hairline
            if playheadMs >= winStart && playheadMs <= window.windowEndMs {
                let px = xFor(ms: playheadMs)
                var playhead = Path()
                playhead.move(to: CGPoint(x: px, y: 0))
                playhead.addLine(to: CGPoint(x: px, y: h))
                context.stroke(playhead, with: .color(playheadColor), lineWidth: 1.5)
            }
        }
    }

    private func drawHandle(
        in context: inout GraphicsContext,
        x: CGFloat,
        height: CGFloat,
        color: Color,
        isLeading: Bool
    ) {
        var line = Path()
        line.move(to: CGPoint(x: x, y: 0))
        line.addLine(to: CGPoint(x: x, y: height))
        context.stroke(line, with: .color(color), lineWidth: 2.0)

        let tabWidth: CGFloat = 6
        let tabHeight: CGFloat = 10
        let tabX = isLeading ? x : x - tabWidth
        let topTab = CGRect(x: tabX, y: 0, width: tabWidth, height: tabHeight)
        let bottomTab = CGRect(x: tabX, y: height - tabHeight, width: tabWidth, height: tabHeight)
        context.fill(Path(roundedRect: topTab, cornerRadius: 2), with: .color(color))
        context.fill(Path(roundedRect: bottomTab, cornerRadius: 2), with: .color(color))
    }

    // MARK: - Direct Manipulation + Magnetic Shot-Cut Snapping

    private func handleDragChanged(value: DragGesture.Value, width: CGFloat, window: AudioWaveformWindow) {
        guard forcedState != .disabled, width > 1 else { return }

        if dragMode == nil {
            let startX = xPosition(forMs: activeStartMs, width: width, window: window)
            let endX = xPosition(forMs: activeEndMs, width: width, window: window)
            let startDist = abs(value.startLocation.x - startX)
            let endDist = abs(value.startLocation.x - endX)

            if startDist <= Self.handleHitRadiusPt && startDist <= endDist {
                dragMode = .start
                draftStartMs = activeStartMs
                draftEndMs = activeEndMs
            } else if endDist <= Self.handleHitRadiusPt {
                dragMode = .end
                draftStartMs = activeStartMs
                draftEndMs = activeEndMs
            } else {
                dragMode = .seek
            }
        }

        let rawMs = msPosition(forX: value.location.x, width: width, window: window)
        let bypassSnap = NSEvent.modifierFlags.contains(.option)

        switch dragMode {
        case .start:
            let (candidate, snapped) = applyShotCutSnap(rawMs, bypass: bypassSnap, window: window)
            let maxStart = (draftEndMs ?? activeEndMs) - Self.minCueDurationMs
            let minStart = max(window.windowStartMs, previousNeighborEndMs ?? 0)
            let clamped = min(max(minStart, candidate), max(minStart, maxStart))
            draftStartMs = clamped
            snappedCutMs = (snapped == clamped) ? snapped : nil

        case .end:
            let (candidate, snapped) = applyShotCutSnap(rawMs, bypass: bypassSnap, window: window)
            let minEnd = (draftStartMs ?? activeStartMs) + Self.minCueDurationMs
            let maxEnd = min(window.windowEndMs, nextNeighborStartMs ?? window.windowEndMs)
            let clamped = max(minEnd, min(candidate, max(minEnd, maxEnd)))
            draftEndMs = clamped
            snappedCutMs = (snapped == clamped) ? snapped : nil

        case .seek:
            snappedCutMs = nil

        case nil:
            break
        }
    }

    private func handleDragEnded(value: DragGesture.Value, width: CGFloat, window: AudioWaveformWindow) {
        defer {
            dragMode = nil
            draftStartMs = nil
            draftEndMs = nil
            snappedCutMs = nil
        }
        guard forcedState != .disabled, width > 1 else { return }

        switch dragMode {
        case .start, .end:
            let finalStart = draftStartMs ?? activeStartMs
            let finalEnd = draftEndMs ?? activeEndMs
            if finalStart != activeStartMs || finalEnd != activeEndMs {
                onCommitTiming(finalStart, finalEnd)
            }
        case .seek, nil:
            let targetMs = msPosition(forX: value.location.x, width: width, window: window)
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
        window: AudioWaveformWindow
    ) -> (ms: Int, snappedCut: Int?) {
        guard !bypass else { return (rawMs, nil) }
        var nearestCut: Int?
        var nearestDelta = Self.snapThresholdMs + 1
        for cut in sceneCutMs where cut >= window.windowStartMs && cut <= window.windowEndMs {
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

    private func xPosition(forMs ms: Int, width: CGFloat, window: AudioWaveformWindow) -> CGFloat {
        let frac = Double(ms - window.windowStartMs) / Double(max(1, window.durationMs))
        return CGFloat(min(max(0.0, frac), 1.0)) * width
    }

    private func msPosition(forX x: CGFloat, width: CGFloat, window: AudioWaveformWindow) -> Int {
        let frac = min(max(0.0, Double(x / max(1, width))), 1.0)
        return window.windowStartMs + Int((frac * Double(window.durationMs)).rounded())
    }
}
