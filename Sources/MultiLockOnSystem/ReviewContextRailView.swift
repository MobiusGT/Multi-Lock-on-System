import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI

// MARK: - 12-21b Surrounding-Cue Context Rail

/// Lightweight value snapshot of one cue/row in the surrounding dialogue neighborhood.
struct ReviewContextRailCue: Identifiable, Equatable, Sendable {
    let id: UUID
    let index: Int
    let startMs: Int
    let endMs: Int
    let text: String
    let speakerLabel: String
    let locks: CueLockFlags
    let isSelected: Bool

    /// Returns up to `radius` cues before and `radius` cues after `selectedID` (default 2 previous + active + 2 next).
    static func neighborhood(
        around selectedID: UUID?,
        in items: [ReviewContextRailCue],
        radius: Int = 2
    ) -> [ReviewContextRailCue] {
        guard !items.isEmpty else { return [] }
        let safeRadius = max(1, radius)
        guard let selectedID,
              let center = items.firstIndex(where: { $0.id == selectedID })
        else {
            return Array(items.prefix(safeRadius * 2 + 1))
        }
        let lower = max(0, center - safeRadius)
        let upper = min(items.count - 1, center + safeRadius)
        return (lower...upper).map { idx in
            let item = items[idx]
            return ReviewContextRailCue(
                id: item.id,
                index: item.index,
                startMs: item.startMs,
                endMs: item.endMs,
                text: item.text,
                speakerLabel: item.speakerLabel,
                locks: item.locks,
                isSelected: item.id == selectedID
            )
        }
    }
}

/// Compact, toggleable Context Rail showing the surrounding dialogue neighborhood
/// (2 previous cues + active cue + 2 next cues) with speaker badge, timestamp gap,
/// independent lock indicators, and click-to-jump selection.
struct ReviewContextRailView: View {
    let items: [ReviewContextRailCue]
    let onSelect: (UUID) -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)

        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.xs) {
                Label("Context Rail", systemImage: "list.bullet.indent")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: Space.xs)
                Text("Surrounding dialogue (\(items.count))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: Space.xs) {
                ForEach(Array(items.enumerated()), id: \.element.id) { offset, item in
                    let gapLabel: String? = offset > 0 ? Self.gapSummary(previous: items[offset - 1], current: item) : nil
                    contextRow(item, gapLabel: gapLabel)
                }
            }
        }
        .padding(Space.md)
        .background(Surface.card, in: shape)
        .overlay {
            shape.strokeBorder(Surface.hairline, lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Surrounding cue context rail")
    }

    private func contextRow(_ item: ReviewContextRailCue, gapLabel: String?) -> some View {
        let rowShape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        let cleanText = SubtitleRewrapper.visibleText(item.text)
            .replacingOccurrences(of: "\n", with: " / ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return Button {
            onSelect(item.id)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                Text("#\(item.index)")
                    .font(.caption2.monospacedDigit().weight(item.isSelected ? .bold : .medium))
                    .foregroundStyle(item.isSelected ? Palette.accentText : .secondary)
                    .frame(width: 36, alignment: .leading)

                Text(WaveformTimeFormat.clock(item.startMs))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 56, alignment: .leading)

                if let gapLabel {
                    Text(gapLabel)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(gapLabel.hasPrefix("−") ? Surface.warning : .secondary)
                        .frame(width: 56, alignment: .leading)
                } else {
                    Text("—")
                        .font(.caption2)
                        .foregroundStyle(Surface.quietText)
                        .frame(width: 56, alignment: .leading)
                }

                if !item.speakerLabel.isEmpty {
                    Text(item.speakerLabel)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Palette.accentText)
                        .padding(.horizontal, Space.xs)
                        .padding(.vertical, 2)
                        .background(Palette.accentSoft, in: Capsule())
                        .lineLimit(1)
                }

                Text(cleanText.isEmpty ? "(Empty)" : cleanText)
                    .font(item.isSelected ? .callout.weight(.medium) : .caption)
                    .foregroundStyle(item.isSelected ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if !item.locks.isEmpty {
                    HStack(spacing: Space.xs) {
                        if item.locks.isTextLocked {
                            Image(systemName: "lock.doc.fill")
                                .font(.caption2)
                                .foregroundStyle(Palette.accent)
                                .help("Text locked")
                        }
                        if item.locks.isTimingLocked {
                            Image(systemName: "clock.badge.checkmark.fill")
                                .font(.caption2)
                                .foregroundStyle(Palette.accent)
                                .help("Timing locked")
                        }
                    }
                }
            }
            .padding(.horizontal, Space.sm)
            .padding(.vertical, Space.xs)
            .background(item.isSelected ? Palette.accentSoft : Surface.card, in: rowShape)
            .overlay {
                rowShape.strokeBorder(item.isSelected ? Palette.accent : Surface.hairline, lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .help(cleanText.isEmpty ? "Jump to cue #\(item.index)" : "Jump to cue #\(item.index): \(cleanText)")
        .accessibilityLabel("Cue \(item.index), \(cleanText)")
    }

    private static func gapSummary(previous: ReviewContextRailCue, current: ReviewContextRailCue) -> String {
        let gapMs = current.startMs - previous.endMs
        if gapMs < 0 {
            return "−\(abs(gapMs)) ms"
        }
        if gapMs >= 1_000 {
            return String(format: "+%.1f s", Double(gapMs) / 1_000.0)
        }
        return "+\(gapMs) ms"
    }
}

// MARK: - 12-21b Independent Per-Cue Lock Controls & Rendered-Width Overflow Pill

/// Compact icon buttons toggling independent `.text` and `.timing` (`[.startTime, .endTime]`) locks.
struct CueLockControls: View {
    let locks: CueLockFlags
    /// 18p: both buttons keep their width when they are clicked, and the help begins with what is locked. A lit lock has the color of
    /// the lock in a list, also in a window behind others, where a tint does not show.
    var isCompact = false
    let onToggleTextLock: () -> Void
    let onToggleTimingLock: () -> Void

    var body: some View {
        HStack(spacing: Space.xs) {
            Button(action: onToggleTextLock) {
                Label(
                    locks.isTextLocked ? "Unlock Text" : "Lock Text",
                    systemImage: locks.isTextLocked ? "lock.doc.fill" : "lock.open"
                )
                .labelStyle(.iconOnly)
                .modifier(LockSymbol(isCompact: isCompact, isLocked: locks.isTextLocked))
            }
            .buttonStyle(.bordered)
            .tint(locks.isTextLocked ? tint : nil)
            .controlSize(.small)
            .accessibilityLabel(locks.isTextLocked ? "Unlock cue text" : "Lock cue text")
            .help(
                locks.isTextLocked
                    ? isCompact ? "Text Locked — click to unlock" : "Text is locked against Smart Rewrap, QC Fix-It, Find & Replace, Split, and batch transforms. Click to unlock (⌘Z undoable)."
                    : "Lock cue text against batch transforms while allowing timing edits (⌘Z undoable)."
            )

            Button(action: onToggleTimingLock) {
                Label(
                    locks.isTimingLocked ? "Unlock Timing" : "Lock Timing",
                    systemImage: locks.isTimingLocked ? isCompact ? "lock.badge.clock.fill" : "clock.badge.checkmark.fill" : "clock"
                )
                .labelStyle(.iconOnly)
                .modifier(LockSymbol(isCompact: isCompact, isLocked: locks.isTimingLocked))
            }
            .buttonStyle(.bordered)
            .tint(locks.isTimingLocked ? tint : nil)
            .controlSize(.small)
            .accessibilityLabel(locks.isTimingLocked ? "Unlock cue timing" : "Lock cue timing")
            .help(
                locks.isTimingLocked
                    ? isCompact ? "Timing Locked — click to unlock" : "Timing is locked against shifts, nudges, splits, and magnetic drags. Click to unlock (⌘Z undoable)."
                    : "Lock cue start and end timing while allowing text edits (⌘Z undoable)."
            )
        }
    }

    private var tint: Color { isCompact ? Surface.warning : Palette.accent }

    private struct LockSymbol: ViewModifier {
        let isCompact: Bool
        let isLocked: Bool

        func body(content: Content) -> some View {
            if isCompact {
                content
                    .foregroundStyle(isLocked ? AnyShapeStyle(Surface.warning) : AnyShapeStyle(.primary))
                    .frame(width: Space.lg)
            } else {
                content
            }
        }
    }
}

/// Subtle warning pill shown in review inspectors whenever any line exceeds 100% of safe `PlayResX` width.
struct RenderedWidthOverflowPill: View {
    let report: RenderedCueWidthReport?

    var body: some View {
        if let report, report.exceedsRenderedWidth, let hint = report.primaryOverflowHint {
            StatusBadge(title: hint, symbol: "arrow.left.and.right.circle", tone: .warning)
                .help(
                    report.overflowHints.joined(separator: "\n")
                        + "\nMeasured with CoreText against the active Show Preset ASS Style Profile."
                )
                .accessibilityLabel("Rendered width overflow: \(hint)")
        }
    }
}

// MARK: - 12-21b Intelligent Cue Split Preview Sheet (VisualScanner Scene-Cut Assisted)

struct IntelligentCueSplitRequest: Identifiable {
    let id = UUID()
    let workspace: String
    let cue: IntelligentCueSplitInput
    let jobUID: UUID?
    let subCompareRowID: UUID?
    let mediaSource: MediaSource?
    let initialSceneCutsMs: [Int]
}

struct IntelligentCueSplitSheetView: View {
    @Environment(\.dismiss) private var dismiss

    let request: IntelligentCueSplitRequest
    let onApply: (CueSplitPreview) -> Void

    @State private var sceneCutsMs: [Int]
    @State private var isScanningSceneCuts = false
    @State private var scanError: String? = nil
    @State private var scanCompleted = false
    @State private var minPartDurationMs: Int = 500
    @State private var scanTask: Task<Void, Never>? = nil

    init(request: IntelligentCueSplitRequest, onApply: @escaping (CueSplitPreview) -> Void) {
        self.request = request
        self.onApply = onApply
        _sceneCutsMs = State(initialValue: request.initialSceneCutsMs)
    }

    private var preview: CueSplitPreview {
        IntelligentCueSplitEngine.preview(
            cue: request.cue,
            sceneCutsMs: sceneCutsMs,
            options: IntelligentCueSplitOptions(minPartDurationMs: minPartDurationMs)
        )
    }

    var body: some View {
        let currentPreview = preview
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                Image(systemName: "scissors")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Split Cue")
                        .font(.headline)
                    Text("ASS-tag & clause-safe split in \(request.workspace) — applies in one ⌘Z step.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: Space.sm)
                InfoPopoverButton(
                    title: "Intelligent Cue Splitting",
                    message: "Splits long or multi-sentence lines at natural Latin or Japanese punctuation and clause boundaries without breaking {…} ASS override tags.\n\n• Leading alignment/style tags carry onto both halves.\n• When scene cuts are present, the split snaps to a nearby cut without creating slivers under \(minPartDurationMs) ms.\n• Locked cues must be unlocked before splitting."
                )
            }
            .gridProbe("split-cue-header", area: "split-cue-sheet")

            if let mediaSource = request.mediaSource {
                HStack(spacing: Space.sm) {
                    Button {
                        runVisualScanner(for: mediaSource)
                    } label: {
                        Label(
                            isScanningSceneCuts ? "Scanning Scene Cuts…" : "Detect Scene Cuts (VisualScanner)",
                            systemImage: "film.stack"
                        )
                    }
                    .controlSize(.small)
                    .disabled(isScanningSceneCuts || currentPreview.blockedByLock)
                    .help("Scan the video off-main with PsychoFrame VisualScanner to snap the split boundary to an exact scene cut")

                    if isScanningSceneCuts {
                        ProgressView()
                            .controlSize(.small)
                    } else if !sceneCutsMs.isEmpty {
                        StatusBadge(
                            title: "\(sceneCutsMs.count) scene cuts",
                            symbol: "scissors",
                            tone: .info
                        )
                    } else if scanCompleted {
                        Text("No cuts found inside this cue")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 0)
                }
            }

            if let scanError {
                Label(scanError, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(Surface.warning)
            }

            if currentPreview.blockedByLock {
                splitNoticeBanner(
                    symbol: "lock.fill",
                    title: "Cue is Locked",
                    detail: currentPreview.blockReason ?? "Unlock text and timing before splitting this cue."
                )
            } else if let first = currentPreview.firstHalf, let second = currentPreview.secondHalf {
                VStack(alignment: .leading, spacing: Space.sm) {
                    splitCard(
                        title: "Original",
                        startMs: request.cue.startMs,
                        endMs: request.cue.endMs,
                        text: request.cue.text,
                        accent: false
                    )

                    if let cutMs = currentPreview.snappedToSceneCutMs {
                        StatusBadge(
                            title: "Snapped to scene cut at \(SubtitleCue.formatMs(cutMs))",
                            symbol: "scissors",
                            tone: .ready
                        )
                    }

                    HStack(alignment: .top, spacing: Space.sm) {
                        splitCard(
                            title: "Part 1",
                            startMs: first.startMs,
                            endMs: first.endMs,
                            text: first.text,
                            accent: true
                        )
                        splitCard(
                            title: "Part 2",
                            startMs: second.startMs,
                            endMs: second.endMs,
                            text: second.text,
                            accent: true
                        )
                    }
                }
                .gridProbe("split-cue-preview", area: "split-cue-sheet")
            } else {
                splitNoticeBanner(
                    symbol: "exclamationmark.triangle",
                    title: "Cannot Split Cue",
                    detail: currentPreview.blockReason ?? "This cue cannot be split cleanly."
                )
            }

            HStack(spacing: Space.sm) {
                Spacer(minLength: 0)
                Button("Cancel") {
                    scanTask?.cancel()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Split Cue") {
                    let chosen = preview
                    scanTask?.cancel()
                    dismiss()
                    onApply(chosen)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!currentPreview.canApply)
                .help("Apply this split in one atomic ⌘Z undo step")
            }
            .gridProbe("split-cue-footer", area: "split-cue-sheet")
        }
        .padding(Space.xl)
        .frame(width: LayoutMetric.sheetWide)
        .gridArea("split-cue-sheet")
        .noInitialFocus()
        .onDisappear { scanTask?.cancel() }
    }

    private func splitNoticeBanner(symbol: String, title: String, detail: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        return HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Image(systemName: symbol)
                .foregroundStyle(Surface.warning)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(Space.md)
        .background(Surface.warningFill, in: shape)
        .overlay {
            shape.strokeBorder(Surface.warning.opacity(0.35), lineWidth: 1)
        }
    }

    private func splitCard(title: String, startMs: Int, endMs: Int, text: String, accent: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        return VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.xs) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent ? Palette.accentText : .secondary)
                Spacer(minLength: Space.xs)
                Text("\(SubtitleCue.formatMs(startMs)) → \(SubtitleCue.formatMs(endMs)) (\(max(0, endMs - startMs)) ms)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text(text)
                .font(.callout.monospaced())
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(Space.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.card, in: shape)
        .overlay {
            shape.strokeBorder(accent ? Palette.accent : Surface.hairline, lineWidth: 1)
        }
    }

    private func runVisualScanner(for source: MediaSource) {
        scanTask?.cancel()
        isScanningSceneCuts = true
        scanError = nil
        scanTask = Task {
            do {
                let cuts = try await Self.scanSceneCutsMs(source: source)
                guard !Task.isCancelled else { return }
                sceneCutsMs = cuts
                scanCompleted = true
                isScanningSceneCuts = false
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                scanError = error.localizedDescription
                isScanningSceneCuts = false
            }
        }
    }

    @concurrent
    private nonisolated static func scanSceneCutsMs(source: MediaSource) async throws -> [Int] {
        let extractor = FrameExtractor(configuration: FrameExtractorConfiguration(source: source))
        let result = try await extractor.scanVisualFeatures(workingHeight: 240, threshold: 0.25)
        try Task.checkCancellation()
        return result.sceneCuts.map { marker in
            let den = Double(marker.pts.timebase.den)
            guard den > 0 else { return 0 }
            let sec = (Double(marker.pts.rawPTS) * Double(marker.pts.timebase.num)) / den
            return max(0, Int((sec * 1_000.0).rounded()))
        }
    }
}
