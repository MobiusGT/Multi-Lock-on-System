import MultiLockOnSystemKit
import SwiftUI

// MARK: - 12-13 Smart Rewrap… (strictly manual)

/// A snapshot of one workspace's cues, taken only when the user clicks **Smart Rewrap…**.
struct SmartRewrapRequest: Identifiable {
    let id = UUID()
    let workspace: String
    let inputs: [SubtitleRewrapInput]
    /// The Extraction Job the inputs came from (Flagged Review and STT Compare).
    var jobUID: UUID? = nil
    /// Nil when the workspace can merge flash fragments, else why it can't.
    var mergeUnavailableReason: String? = nil
    /// 12-21b optional ASS style profile enabling CoreText rendered pixel-width hints & balancing.
    var assStyleProfile: ShowPresetASSStyleProfile? = nil
    var playResX: Int = ShowPresetASSStyleProfile.referencePlayResX
    var playResY: Int = ShowPresetASSStyleProfile.referencePlayResY
}

/// Toolbar button shared by Flagged Review, STT Compare, Sub Compare and Timing Fixer.
struct SmartRewrapToolbarButton: View {
    let isDisabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Smart Rewrap…", systemImage: "text.line.first.and.arrowtriangle.forward")
        }
        .disabled(isDisabled)
        .help("Preview line-break fixes for long, three-line or unbalanced dialogue. Nothing changes until you apply.")
    }
}

/// Diff preview for `SubtitleRewrapper`. Proposals are computed off the main actor when the sheet
/// opens (and when the merge option changes) and nothing is written until **Apply Selected**,
/// which hands every checked proposal to the host in one call so it commits one `⌘Z` step.
struct SmartRewrapSheetView: View {
    @Environment(\.dismiss) private var dismiss

    let request: SmartRewrapRequest
    let onApply: ([SubtitleRewrapProposal]) -> Void

    @State private var mergeFragments = false
    @State private var proposals: [SubtitleRewrapProposal] = []
    @State private var skippedLockedCount: Int = 0
    @State private var selection: Set<UUID> = []
    @State private var isComputing = true

    private static let listMaxHeight: CGFloat = 360

    private var selectedProposals: [SubtitleRewrapProposal] {
        proposals.filter { selection.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            header
            mergeOption
            content
            footer
        }
        .padding(Space.xl)
        .frame(width: LayoutMetric.sheetWide)
        .gridArea("smart-rewrap-sheet")
        .noInitialFocus()
        .task(id: mergeFragments) { await recompute() }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Image(systemName: "text.line.first.and.arrowtriangle.forward")
                .font(.headline)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Smart Rewrap")
                    .font(.headline)
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: Space.sm)
            InfoPopoverButton(
                title: "Smart Rewrap",
                message: "Moves line breaks only: no word is added, dropped or changed.\n\n• Lines over 42 visible characters, cues with more than two lines and lopsided two-line splits get a bottom-heavy break at a natural pause.\n• ASS override tags stay attached to their words and don't count toward line length.\n• Signs, typesetting, positioned or moving events, drawings and dash dialogue are never touched.\n• Nothing runs automatically. Checked changes apply together as one ⌘Z undo step."
            )
        }
        .gridProbe("smart-rewrap-header", area: "smart-rewrap-sheet")
    }

    private var summary: String {
        if isComputing { return "Checking \(request.workspace)…" }
        let count = proposals.count
        let base = count == 1 ? "1 proposed change in \(request.workspace)" : "\(count) proposed changes in \(request.workspace)"
        if skippedLockedCount > 0 {
            return "\(base) · \(skippedLockedCount) locked skipped"
        }
        return base
    }

    private var mergeOption: some View {
        Toggle("Also propose merging < 500 ms same-speaker fragments", isOn: $mergeFragments)
            .toggleStyle(.checkbox)
            .font(.callout)
            .disabled(request.mergeUnavailableReason != nil || isComputing)
            .help(request.mergeUnavailableReason
                ?? "Join a flash line under 500 ms with its same-zone, same-speaker neighbor when the gap is 120 ms or less and the result fits two lines at 22 CPS or less")
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if isComputing {
            HStack(spacing: Space.sm) {
                ProgressView()
                    .controlSize(.small)
                Text("Measuring line lengths and reading speed…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if proposals.isEmpty {
            emptyState
        } else {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    Button("Select All") { selection = Set(proposals.map(\.id)) }
                        .disabled(selection.count == proposals.count)
                        .help("Check every proposed change")
                    Button("Select None") { selection = [] }
                        .disabled(selection.isEmpty)
                        .help("Uncheck every proposed change")
                    Spacer()
                    Text("\(selection.count) of \(proposals.count) selected")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .controlSize(.small)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Space.sm) {
                        ForEach(proposals) { proposal in
                            SmartRewrapProposalRow(proposal: proposal, isSelected: binding(for: proposal.id))
                        }
                    }
                }
                .frame(maxHeight: Self.listMaxHeight)
            }
            .gridProbe("smart-rewrap-list", area: "smart-rewrap-sheet")
        }
    }

    private var emptyState: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Image(systemName: "checkmark.circle")
                .foregroundStyle(Surface.success)
                .accessibilityHidden(true)
            Text("All dialogue lines already meet line-break targets")
                .font(.callout)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .background(Surface.successFill, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func binding(for id: UUID) -> Binding<Bool> {
        Binding(
            get: { selection.contains(id) },
            set: { isOn in
                if isOn { selection.insert(id) } else { selection.remove(id) }
            }
        )
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: Space.sm) {
            Spacer()
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .help("Close without changing any line (Esc)")
            Button("Apply Selected") {
                let chosen = selectedProposals
                dismiss()
                onApply(chosen)
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(isComputing || selection.isEmpty)
            .help("Apply the checked changes as one ⌘Z undo step (Return)")
        }
        .gridProbe("smart-rewrap-footer", area: "smart-rewrap-sheet")
    }

    // MARK: Engine

    private func recompute() async {
        isComputing = true
        let options = SubtitleRewrapOptions(
            mergeShortSameZoneFragments: mergeFragments,
            assStyleProfile: request.assStyleProfile,
            playResX: request.playResX,
            playResY: request.playResY
        )
        let inputs = request.inputs
        guard let result = try? await SubtitleRewrapper.proposalsWithLockReport(inputs, options: options),
              !Task.isCancelled else { return }
        proposals = result.proposals
        skippedLockedCount = result.skippedLockedCount
        selection = Set(result.proposals.map(\.id))
        isComputing = false
    }
}

// MARK: - Proposal Row

private struct SmartRewrapProposalRow: View {
    let proposal: SubtitleRewrapProposal
    @Binding var isSelected: Bool

    var body: some View {
        HStack(alignment: .top, spacing: Space.sm) {
            Toggle("Apply this change", isOn: $isSelected)
                .toggleStyle(.checkbox)
                .labelsHidden()
                .help(isSelected ? "Leave this cue unchanged" : "Apply this change")

            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.xs) {
                    Text(WaveformTimeFormat.clock(proposal.startMs))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    ForEach(proposal.reasons) { reason in
                        StatusBadge(
                            title: reason.rawValue,
                            symbol: reason == .mergeFlash ? "arrow.triangle.merge" : "text.alignleft",
                            tone: reason == .mergeFlash ? .info : .warning
                        )
                        .help(reason.help)
                    }
                }

                HStack(alignment: .top, spacing: Space.md) {
                    column("Before", texts: proposal.originalTexts, metrics: proposal.before, isAfter: false)
                    Image(systemName: "arrow.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, Space.lg)
                        .accessibilityHidden(true)
                    column("After", texts: [proposal.proposedText], metrics: proposal.after, isAfter: true)
                }
            }
        }
        .padding(Space.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                .strokeBorder(isSelected ? Palette.accent : Surface.hairline, lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
    }

    private func column(_ title: String, texts: [String], metrics: SubtitleRewrapMetrics, isAfter: Bool) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(Array(texts.enumerated()), id: \.offset) { _, text in
                Text(SubtitleRewrapper.visibleText(text))
                    .font(.callout.monospaced())
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            HStack(spacing: Space.xs) {
                metricBadge("\(metrics.maxLineLength) max", symbol: "ruler", isOver: metrics.maxLineLength > 42, isAfter: isAfter)
                    .help("Longest line in visible characters (target 42 or fewer)")
                metricBadge(
                    "\(metrics.charactersPerSecond.formatted(.number.precision(.fractionLength(1)))) CPS",
                    symbol: "gauge.with.needle", isOver: metrics.charactersPerSecond > 22, isAfter: isAfter
                )
                .help("Reading speed in characters per second")
                if let util = metrics.maxWidthUtilizationFraction {
                    let pct = Int((util * 100).rounded())
                    metricBadge("\(pct)% width", symbol: "arrow.left.and.right", isOver: util > 1.0, isAfter: isAfter)
                        .help(metrics.renderedWidthOverflowHint ?? "CoreText rendered pixel width vs. safe PlayResX width")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func metricBadge(_ title: String, symbol: String, isOver: Bool, isAfter: Bool) -> some View {
        StatusBadge(title: title, symbol: symbol, tone: isOver ? .warning : (isAfter ? .ready : .neutral))
    }
}
