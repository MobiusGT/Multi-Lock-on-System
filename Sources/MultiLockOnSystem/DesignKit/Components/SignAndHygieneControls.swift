import MultiLockOnSystemKit
import SwiftUI

// MARK: - 18b Signs

/// Says that a line is on-screen text. Violet, so it never reads as the blue **Top** badge, which only says where a line sits.
struct SignBadge: View {
    let comment: String

    var body: some View {
        StatusBadge(title: "Sign", symbol: "signpost.right.fill", tone: .sign)
            .fixedSize()
            .help((comment.isEmpty ? "" : "\(comment)\n") + "On-screen text. It uses the plain sign style in .ass")
    }
}

/// The sign tag of one line and its note.
struct SignTag {
    let isSign: Bool
    let comment: String
    let isLocked: Bool
    let toggle: @MainActor () -> Void
    let setComment: @MainActor (String) -> Void
}

extension SignTag {
    init(_ cue: SubtitleCue, model: AppModel, undoManager: UndoManager?) {
        let uid = cue.uid, isSign = cue.isTaggedSign
        self.init(
            isSign: isSign, comment: cue.signComment, isLocked: !cue.cueLocks.canMutateText,
            toggle: { model.setCueSign(!isSign, uid: uid, undoManager: undoManager) },
            setComment: { model.setSignComment($0, uid: uid, undoManager: undoManager) }
        )
    }
}

struct SignTagButton: View {
    let tag: SignTag
    /// 18p: only the symbol, everywhere but in **Detailed**.
    var isCompact = false

    var body: some View {
        let title = tag.isSign ? "Marked as Sign" : "Mark as Sign"
        Button(action: tag.toggle) {
            if isCompact {
                LineMarkToggle(mark: .sign(comment: ""), isOn: tag.isSign)
            } else {
                Label(title, systemImage: tag.isSign ? "signpost.right.fill" : "signpost.right")
                    .font(.caption2.weight(tag.isSign ? .semibold : .regular))
                    .foregroundStyle(tag.isSign ? Surface.sign : .secondary)
                    .padding(.horizontal, Space.sm)
                    .padding(.vertical, 2)
                    .background(tag.isSign ? Surface.signFill : Surface.control, in: Capsule())
                    .overlay(Capsule().strokeBorder(tag.isSign ? Surface.sign : Surface.hairline, lineWidth: 1))
            }
        }
        .buttonStyle(.plain)
        .fixedSize()
        .disabled(tag.isLocked)
        .accessibilityLabel(title)
        .accessibilityAddTraits(tag.isSign ? .isSelected : [])
        .help(
            tag.isLocked ? "Unlock the text to change the sign tag"
                : isCompact ? tag.isSign ? "Remove Sign Tag" : "Mark as Sign — onscreen text / typesetting"
                : tag.isSign ? "Remove the sign tag and its comment"
                : "Tag on-screen text with a comment. It exports with a plain “sign” style in .ass, for typesetting in Aegisub"
        )
    }
}

/// The note of a tagged sign. It is saved when the typing ends, as one undo step.
struct SignCommentField: View {
    let tag: SignTag
    /// The line that the note belongs to, where the same box shows one line after another.
    var line: UUID? = nil
    /// What was typed, and for which line.
    @State private var draft: Draft?
    @FocusState private var isEditing: Bool

    private struct Draft {
        let line: UUID?
        let tag: SignTag
        var text: String
    }

    private var text: String {
        if let draft, draft.line == line { draft.text } else { tag.comment }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Label("Sign Comment", systemImage: "text.bubble")
                .font(.caption.weight(.medium))
                .foregroundStyle(Surface.sign)
                .fixedSize()
            // A text box also reports the text that it was given.
            TextField("Sign: store plaque", text: Binding { text } set: { if $0 != text { draft = Draft(line: line, tag: tag, text: $0) } })
                .textFieldStyle(.roundedBorder)
                .font(.callout)
                .focused($isEditing)
                .disabled(tag.isLocked)
                .help("A note for the typesetter. It goes into .ass as a Comment line above the sign")
        }
        .onChange(of: tag.comment) { if draft?.line == line { draft = nil } }
        .onChange(of: line) { save() }
        .onSubmit(save)
        .onChange(of: isEditing) { if !isEditing { save() } }
        .onDisappear(perform: save)
    }

    private func save() {
        guard let draft else { return }
        self.draft = nil
        if draft.text != draft.tag.comment { draft.tag.setComment(draft.text) }
    }
}

// MARK: - 18b Hygiene

/// The punctuation and spacing problems of one line, right where the line is edited.
struct HygieneCallout: View {
    let findings: [SubtitleHygieneFinding]
    /// The line after **Fix**. Nil when only a person can fix it.
    let suggestion: String?
    let isLocked: Bool
    var isTight = false
    let fix: @MainActor () -> Void
    let dismiss: @MainActor () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
        HStack(alignment: .center, spacing: Space.sm) {
            Label {
                Text(findings.map(\.message).joined(separator: " · "))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Surface.warning)
            }
            .font(.caption)
            .frame(maxWidth: .infinity, alignment: .leading)

            if let suggestion {
                Button("Fix", action: fix)
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .disabled(isLocked)
                    .help(isLocked ? "Unlock the text to fix this line" : "Change this line to “\(suggestion)” (undo with ⌘Z)")
            }
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .frame(width: Space.xl, height: Space.xl)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Dismiss warning")
            .help("Hide this warning here and in Pre-Export Subtitle QC. The text stays as it is")
        }
        .controlSize(.small)
        .padding(.leading, Space.sm)
        .padding(.trailing, Space.xs)
        .padding(.vertical, isTight ? Space.xs / 2 : Space.xs)
        .background(Surface.warningFill, in: shape)
        .overlay(shape.strokeBorder(Surface.warning.opacity(0.45), lineWidth: 1))
        .accessibilityElement(children: .contain)
    }
}

extension HygieneCallout {
    /// Nil when there is nothing to show for the line.
    init?(_ warning: CueHygieneIndex.Warning?, of cue: SubtitleCue, model: AppModel, undoManager: UndoManager?, isTight: Bool = false) {
        guard let warning, !warning.findings.isEmpty else { return nil }
        let uid = cue.uid
        self.init(
            findings: warning.findings, suggestion: warning.suggestion,
            isLocked: !cue.cueLocks.canMutateText, isTight: isTight,
            fix: { model.fixHygiene(uid: uid, undoManager: undoManager) },
            dismiss: { model.dismissHygiene(uid: uid, undoManager: undoManager) }
        )
    }
}

/// **Auto-Fix Hygiene** with what it did and a way back to dismissed warnings. STT Compare and the export sheet share it.
struct HygieneFixControls: View {
    let report: SubtitleHygieneReport
    let fixAll: @MainActor () -> HygieneFixResult
    let restore: @MainActor () -> Void
    @State private var result: HygieneFixResult?

    var body: some View {
        HStack(spacing: Space.sm) {
            HygieneFixStatus(report: report, result: $result, restore: restore)
            HygieneFixButton(report: report, result: $result, fixAll: fixAll)
        }
    }
}

/// What **Auto-Fix Hygiene** did, for a few seconds, and the way back to dismissed warnings.
struct HygieneFixStatus: View {
    let report: SubtitleHygieneReport
    @Binding var result: HygieneFixResult?
    /// 18o: one short part at a time, for a small page.
    var isCompact = false
    let restore: @MainActor () -> Void

    var body: some View {
        HStack(spacing: Space.sm) {
            if let result {
                Label(result.message, systemImage: result.fixed > 0 ? "checkmark.circle.fill" : "lock.fill")
                    .font(.caption)
                    .foregroundStyle(result.fixed > 0 ? Surface.success : .secondary)
                    .fixedSize()
                    .transition(.opacity)
            }
            if report.dismissedCount > 0, !isCompact || result == nil {
                Button("Restore \(report.dismissedCount)\(isCompact ? "" : " Dismissed")", systemImage: "arrow.uturn.backward", action: restore)
                    .accessibilityLabel("Restore \(report.dismissedCount) Dismissed")
                    .buttonStyle(.borderless)
                    .fixedSize()
                    .help("Show the dismissed punctuation and spacing warnings of this episode again")
            }
        }
        .controlSize(.small)
        .kitMotion(.snappy, value: result)
        .task(id: result) {
            guard result != nil else { return }
            do { try await Task.sleep(for: .seconds(6)) } catch { return }
            result = nil
        }
    }
}

struct HygieneFixButton: View {
    let report: SubtitleHygieneReport
    @Binding var result: HygieneFixResult?
    let fixAll: @MainActor () -> HygieneFixResult

    var body: some View {
        Button {
            result = fixAll()
        } label: {
            Label(
                report.fixableCount > 0 ? "Auto-Fix Hygiene (\(report.fixableCount))" : "Auto-Fix Hygiene",
                systemImage: "wand.and.sparkles"
            )
            .monospacedDigit()
        }
        .controlSize(.small)
        .fixedSize()
        .disabled(report.fixableCount + report.lockedCount == 0)
        .help(
            report.fixableCount + report.lockedCount == 0
                ? "No punctuation or spacing to fix"
                : "Fix extra spaces, doubled marks, broken ellipses and quotes in every line at once (undo with ⌘Z). Words never change. Dismissed warnings and locked text stay as they are"
        )
    }
}

/// The hygiene warnings of STT Compare. Checking every line happens off the main actor, and a row only reads the result.
@Observable
final class CueHygieneIndex {
    /// What is wrong with a line, and the line after **Fix**. That one is nil when only a person can fix it.
    nonisolated struct Warning: Equatable {
        let findings: [SubtitleHygieneFinding]
        let suggestion: String?

        init(_ cue: SubtitleQCCueInput) {
            findings = SubtitleHygieneEngine.findings(for: cue)
            suggestion = findings.isEmpty ? nil : SubtitleHygieneEngine.fix(for: cue)?.updatedText
        }

        fileprivate init(findings: [SubtitleHygieneFinding], suggestion: String?) {
            (self.findings, self.suggestion) = (findings, suggestion)
        }
    }

    private var reports: [UUID: SubtitleHygieneReport] = [:]
    /// The warnings of a line as it was when it was checked.
    @ObservationIgnored private var known: [UUID: (cue: SubtitleQCCueInput, warning: Warning)] = [:]

    func refresh(_ cues: [SubtitleCue]) async {
        let episodes = Dictionary(grouping: cues, by: \.jobUID).mapValues { $0.map(SubtitleQCCueInput.init(record:)) }
        let (next, warnings) = await Self.reports(for: episodes)
        guard !Task.isCancelled else { return }
        for cue in episodes.values.joined() { known[cue.id] = warnings[cue.id].map { (cue, $0) } }
        if next != reports { reports = next }
    }

    /// What **Auto-Fix Hygiene** can do in one episode.
    func report(for jobUID: UUID?) -> SubtitleHygieneReport {
        jobUID.flatMap { reports[$0] } ?? SubtitleHygieneReport()
    }

    /// The warnings to show for a line. A new one waits for the next `refresh`, so nothing flickers while someone types.
    /// One that was fixed or dismissed is gone at once.
    func warning(for cue: SubtitleCue) -> Warning? {
        guard let reported = reports[cue.jobUID]?.findings[cue.uid] else { return nil }
        let input = SubtitleQCCueInput(record: cue)
        if known[cue.uid]?.cue != input { known[cue.uid] = (input, Warning(input)) }
        guard let warning = known[cue.uid]?.warning, warning.findings != reported else { return known[cue.uid]?.warning }
        let findings = warning.findings.filter { finding in reported.contains { $0.rule == finding.rule } }
        return findings.isEmpty ? nil : Warning(findings: findings, suggestion: warning.suggestion)
    }

    func findings(for cue: SubtitleCue) -> [SubtitleHygieneFinding] { warning(for: cue)?.findings ?? [] }

    @concurrent
    nonisolated private static func reports(
        for episodes: [UUID: [SubtitleQCCueInput]]
    ) async -> ([UUID: SubtitleHygieneReport], [UUID: Warning]) {
        let reports = episodes.mapValues(SubtitleHygieneEngine.report)
        let warnings = episodes.flatMap { uid, cues in
            cues.filter { reports[uid]?.findings[$0.id] != nil }.map { ($0.id, Warning($0)) }
        }
        return (reports, Dictionary(warnings, uniquingKeysWith: { first, _ in first }))
    }
}
