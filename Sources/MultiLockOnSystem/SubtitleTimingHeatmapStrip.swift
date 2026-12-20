import MultiLockOnSystemKit
import SwiftUI

// MARK: - 12-21a Subtitle Timing Heatmap Strip (DesignKit Semantic Tokens Only)

/// Compact interactive timing heatmap strip rendering CPS pressure, duration anomalies,
/// overlap density, and cue density across either a full episode (`SubtitleCoverageInspectorSheetView`)
/// or the live `WaveformViewport` inside `MagneticTimelineView`.
struct SubtitleTimingHeatmapStrip: View {
    let report: TimingHeatmapReport
    /// Optional viewport window (when hosted inside `MagneticTimelineView`). Nil renders full `[0, report.durationMs]`.
    var viewport: WaveformViewport? = nil
    var stripHeight: CGFloat = 12
    var onSeek: (Int) -> Void

    @State private var hoveredBucket: TimingHeatmapBucket? = nil

    private var visibleRangeMs: (start: Int, end: Int) {
        if let viewport {
            return (viewport.startMs, max(viewport.startMs + 1, viewport.endMs))
        }
        return (0, max(1, report.durationMs))
    }

    private var visibleBuckets: [TimingHeatmapBucket] {
        let range = visibleRangeMs
        return report.buckets.filter { $0.endMs > range.start && $0.startMs < range.end }
    }

    private var activeTooltip: String {
        if let bucket = hoveredBucket {
            return bucket.tooltipSummary
        }
        let peak = report.peakBucket.map { String(format: "Peak %.1f CPS", $0.peakCPS) } ?? "No timing hotspots"
        return "Timing Heatmap (\(report.metricMode.title)): \(report.criticalBucketCount) critical, \(report.hotBucketCount) hot buckets · \(peak). Click to seek."
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
        GeometryReader { geo in
            let size = geo.size
            let range = visibleRangeMs
            let span = Double(max(1, range.end - range.start))

            Canvas { context, canvasSize in
                let width = Double(canvasSize.width)
                guard width > 1 else { return }

                for bucket in visibleBuckets {
                    let x0 = CGFloat(max(0.0, (Double(bucket.startMs - range.start) / span) * width))
                    let x1 = CGFloat(min(width, (Double(bucket.endMs - range.start) / span) * width))
                    let w = max(1, x1 - x0)
                    let rect = CGRect(x: x0, y: 0, width: w, height: canvasSize.height)
                    context.fill(Path(rect), with: .color(Self.fillColor(for: bucket)))
                }

                if let hovered = hoveredBucket, hovered.endMs > range.start, hovered.startMs < range.end {
                    let x0 = CGFloat(max(0.0, (Double(hovered.startMs - range.start) / span) * width))
                    let x1 = CGFloat(min(width, (Double(hovered.endMs - range.start) / span) * width))
                    let rect = CGRect(x: x0, y: 0, width: max(2, x1 - x0), height: canvasSize.height)
                    context.stroke(Path(rect), with: .color(Palette.accent), lineWidth: 1)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let point):
                    hoveredBucket = bucket(atX: Double(point.x), width: Double(size.width))
                case .ended:
                    hoveredBucket = nil
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onEnded { value in
                        let width = Double(size.width)
                        guard width > 1 else { return }
                        if let bucket = bucket(atX: Double(value.location.x), width: width) {
                            onSeek(bucket.midpointMs)
                        } else {
                            let frac = min(1.0, max(0.0, Double(value.location.x) / width))
                            let ms = range.start + Int((frac * span).rounded())
                            onSeek(ms)
                        }
                    }
            )
        }
        .frame(height: stripHeight)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
        .clipShape(shape)
        .help(activeTooltip)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Subtitle Timing Heatmap")
        .accessibilityValue(activeTooltip)
        .accessibilityHint("Click or activate to jump to timing hotspots.")
        .accessibilityAction {
            if let peak = report.peakBucket {
                onSeek(peak.midpointMs)
            }
        }
    }

    private func bucket(atX x: Double, width: Double) -> TimingHeatmapBucket? {
        guard width > 1 else { return nil }
        let range = visibleRangeMs
        let frac = min(1.0, max(0.0, x / width))
        let targetMs = range.start + Int((frac * Double(max(1, range.end - range.start))).rounded())
        return visibleBuckets.first { targetMs >= $0.startMs && targetMs <= $0.endMs }
            ?? visibleBuckets.min { abs($0.midpointMs - targetMs) < abs($1.midpointMs - targetMs) }
    }

    static func fillColor(for bucket: TimingHeatmapBucket) -> Color {
        switch bucket.severity {
        case .calm:
            if bucket.cueCount == 0 {
                return Surface.card
            }
            return Surface.infoFill.opacity(0.65)
        case .elevated:
            return Surface.info.opacity(0.45 + bucket.score * 0.25)
        case .hot:
            return Surface.warning.opacity(0.65 + (bucket.score - 0.55) * 0.6)
        case .critical:
            return Surface.danger.opacity(0.85)
        }
    }
}
