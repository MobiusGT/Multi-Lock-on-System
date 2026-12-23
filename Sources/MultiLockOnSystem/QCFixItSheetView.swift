import MultiLockOnSystemKit
import SwiftUI

// MARK: - 12-18 Strictly Manual QC Fix-It

/// A snapshot of one workspace's cues, taken only when the user clicks **Review Auto-Fixes…**.
struct QCFixItRequest: Identifiable {
    let id = UUID()
    let workspace: String
    let source: CueRewriteSource
    let inputs: [SubtitleQCCueInput]
    var globalTimingOffsetMs = 0
}

/// Counts fixable QC findings off the main actor for the **Review Auto-Fixes…** entry points.
/// Counting never changes a cue.
enum QCFixItCounter {
    @concurrent
    nonisolated static func count(_ inputs: [SubtitleQCCueInput], globalTimingOffsetMs: Int = 0) async -> Int {
        SubtitleQCFixEngine.proposals(for: inputs, globalTimingOffsetMs: globalTimingOffsetMs).count
    }
}

/// Toolbar entry shared by Flagged Review and Sub Compare. Hosts show it only while fixes exist.
struct QCFixItToolbarButton: View {
    let fixableCount: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Review Auto-Fixes…", systemImage: "wand.and.sparkles")
        }
        .help("Preview \(fixableCount) mechanical QC \(fixableCount == 1 ? "fix" : "fixes"). Nothing changes until you apply.")
        .accessibilityLabel("Review \(fixableCount) Auto-Fixes")
    }
}

private enum QCFixFilter: Hashable {
    case all
    case kind(SubtitleQCFixKind)
}

/// Diff preview for `SubtitleQCFixEngine`. Proposals are computed off the main actor when the sheet
/// opens and nothing is written until **Apply Selected**, which hands every checked proposal to the
/// host in one call so it commits one `⌘Z` step.
struct QCFixItSheetView: View {
    @Environment(\.dismiss) private var dismiss

    let request: QCFixItRequest
    let onApply: ([SubtitleQCFixProposal]) -> Void

    @State private var proposals: [SubtitleQCFixProposal] = []
    @State private var skippedLockedCount = 0
    @State private var selection: Set<String> = []
    @State private var filter: QCFixFilter = .all
    @State private var isComputing = true

    private static let listMaxHeight: CGFloat = 360

    private var presentKinds: [SubtitleQCFixKind] {
        SubtitleQCFixKind.allCases.filter { kind in proposals.contains { $0.kind == kind } }
    }

    private var visibleKinds: [SubtitleQCFixKind] {
        switch filter {
        case .all: presentKinds
        case let .kind(kind): presentKinds.filter { $0 == kind }
        }
    }

    private var visibleProposals: [SubtitleQCFixProposal] {
        proposals.filter { visibleKinds.contains($0.kind) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            header
            content
            footer
        }
        .padding(Space.xl)
        .frame(width: LayoutMetric.sheetWide)
        .gridArea("qc-fixit-sheet")
        .noInitialFocus()
        .task { await compute() }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Image(systemName: "wand.and.sparkles")
                .font(.headline)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Review Auto-Fixes")
                    .font(.headline)
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: Space.sm)
            InfoPopoverButton(
                title: "Review Auto-Fixes",
                message: "Mechanical fixes for QC findings. Wording never changes.\n\n• Close Italics adds a missing </i> or {\\i0} at the end of the cue.\n• Normalize JP Punctuation turns 「」『』。、！？ and ideographic spaces into English punctuation on English lines, outside {…} tags.\n• Collapse Double Spaces trims repeated spaces in visible text.\n• Four more fixes repair repeated marks, ellipses, quotes and spaces before punctuation.\n• Flip to Top (\\an8) moves the shorter of two stacked Bottom cues to the free Top zone.\n\nSigns and noise are never touched. Nothing runs automatically. Checked fixes apply together as one ⌘Z undo step."
            )
        }
        .gridProbe("qc-fixit-header", area: "qc-fixit-sheet")
    }

    private var summary: String {
        if isComputing { return "Checking \(request.workspace)…" }
        let count = proposals.count
        let base = count == 1 ? "1 proposed fix in \(request.workspace)" : "\(count) proposed fixes in \(request.workspace)"
        if skippedLockedCount > 0 {
            return "\(base) · \(skippedLockedCount) locked skipped"
        }
        return base
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if isComputing {
            HStack(spacing: Space.sm) {
                ProgressView()
                    .controlSize(.small)
                Text("Running Subtitle QC…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if proposals.isEmpty {
            emptyState
        } else {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    AdaptiveOptionPicker(
                        "Show",
                        options: [QCFixFilter.all] + presentKinds.map(QCFixFilter.kind),
                        selection: $filter,
                        help: "Show every proposed fix or one kind of fix"
                    ) { option in
                        switch option {
                        case .all: "All Fixes"
                        case let .kind(kind): kind.title
                        }
                    }
                    .fixedSize()
                    Spacer()
                    Button("Select All") { selection.formUnion(visibleProposals.map(\.id)) }
                        .disabled(visibleProposals.allSatisfy { selection.contains($0.id) })
                        .help("Check every fix shown")
                    Button("Select None") { selection.subtract(visibleProposals.map(\.id)) }
                        .disabled(!visibleProposals.contains { selection.contains($0.id) })
                        .help("Uncheck every fix shown")
                }
                .controlSize(.small)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Space.md) {
                        ForEach(visibleKinds) { kind in
                            group(kind)
                        }
                    }
                }
                .frame(maxHeight: Self.listMaxHeight)
            }
            .gridProbe("qc-fixit-list", area: "qc-fixit-sheet")
        }
    }

    private func group(_ kind: SubtitleQCFixKind) -> some View {
        let items = proposals.filter { $0.kind == kind }
        return VStack(alignment: .leading, spacing: Space.sm) {
            Label("\(kind.title) (\(items.count))", systemImage: kind.symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .help(kind.help)
            ForEach(items) { proposal in
                QCFixProposalRow(proposal: proposal, isSelected: binding(for: proposal.id))
            }
        }
    }

    private var emptyState: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Image(systemName: "checkmark.circle")
                .foregroundStyle(Surface.success)
                .accessibilityHidden(true)
            Text("No mechanical QC fixes are needed")
                .font(.callout)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .background(Surface.successFill, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func binding(for id: String) -> Binding<Bool> {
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
            if !proposals.isEmpty {
                Text("\(selection.count) of \(proposals.count) selected")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .help("Close without changing any cue (Esc)")
            Button("Apply Selected") {
                let chosen = proposals.filter { selection.contains($0.id) }
                dismiss()
                onApply(chosen)
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(isComputing || selection.isEmpty)
            .help("Apply the checked fixes as one ⌘Z undo step (Return)")
        }
        .gridProbe("qc-fixit-footer", area: "qc-fixit-sheet")
    }

    // MARK: Engine

    private func compute() async {
        isComputing = true
        let result = await Self.proposals(request.inputs, offset: request.globalTimingOffsetMs)
        guard !Task.isCancelled else { return }
        proposals = result.proposals
        skippedLockedCount = result.skippedLockedCount
        selection = Set(result.proposals.map(\.id))
        isComputing = false
    }

    @concurrent
    private nonisolated static func proposals(_ inputs: [SubtitleQCCueInput], offset: Int) async -> SubtitleQCFixProposalBatch {
        SubtitleQCFixEngine.proposalsWithLockReport(for: inputs, globalTimingOffsetMs: offset)
    }
}

// MARK: - Proposal Row

private struct QCFixProposalRow: View {
    let proposal: SubtitleQCFixProposal
    @Binding var isSelected: Bool

    var body: some View {
        HStack(alignment: .top, spacing: Space.sm) {
            Toggle("Apply this fix", isOn: $isSelected)
                .toggleStyle(.checkbox)
                .labelsHidden()
                .help(isSelected ? "Leave this cue unchanged" : "Apply this fix")

            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.xs) {
                    Text("#\(proposal.cueIndex)")
                        .font(.caption.weight(.semibold).monospacedDigit())
                    Text(WaveformTimeFormat.clock(proposal.startMs))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    StatusBadge(title: proposal.category.title, symbol: proposal.category.symbol, tone: tone)
                        .help(proposal.kind.help)
                }

                HStack(alignment: .top, spacing: Space.md) {
                    column("Before", text: proposal.beforeSummary)
                    Image(systemName: "arrow.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, Space.lg)
                        .accessibilityHidden(true)
                    column("After", text: proposal.afterSummary)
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

    private var tone: StatusTone {
        switch proposal.kind {
        case .moveToTopZone: .info
        case .normalizeJapanesePunctuation: .error
        case .repairItalics, .collapseSpaces, .removeRepeatedPunctuation, .repairEllipses, .repairQuotes,
             .removeSpacesBeforePunctuation, .addMissingSpaces: .warning
        }
    }

    private func column(_ title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.callout.monospaced())
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
