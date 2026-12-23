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

    var body: some View {
        Button(action: tag.toggle) {
            Label(
                tag.isSign ? "Marked as Sign" : "Mark as Sign",
                systemImage: tag.isSign ? "signpost.right.fill" : "signpost.right"
            )
            .font(.caption2.weight(tag.isSign ? .semibold : .regular))
            .foregroundStyle(tag.isSign ? Surface.sign : .secondary)
            .padding(.horizontal, Space.sm)
            .padding(.vertical, 2)
            .background(tag.isSign ? Surface.signFill : Color.clear, in: Capsule())
            .overlay(Capsule().strokeBorder(tag.isSign ? Surface.sign : Surface.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .disabled(tag.isLocked)
        .accessibilityAddTraits(tag.isSign ? .isSelected : [])
        .help(
            tag.isLocked ? "Unlock the text to change the sign tag"
                : tag.isSign ? "Remove the sign tag and its comment"
                : "Tag on-screen text with a comment. It exports with a plain “sign” style in .ass, for typesetting in Aegisub"
        )
    }
}

/// The note of a tagged sign. It is saved when the typing ends, as one undo step.
struct SignCommentField: View {
    let tag: SignTag
    @State private var draft = ""
    @FocusState private var isEditing: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Label("Sign Comment", systemImage: "text.bubble")
                .font(.caption.weight(.medium))
                .foregroundStyle(Surface.sign)
                .fixedSize()
            TextField("Sign: store plaque", text: $draft)
                .textFieldStyle(.roundedBorder)
                .font(.callout)
                .focused($isEditing)
                .disabled(tag.isLocked)
                .help("A note for the typesetter. It goes into .ass as a Comment line above the sign")
        }
        .onChange(of: tag.comment, initial: true) { draft = tag.comment }
        .onSubmit(save)
        .onChange(of: isEditing) { if !isEditing { save() } }
        .onDisappear(perform: save)
    }

    private func save() {
        if draft != tag.comment { tag.setComment(draft) }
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
    init?(_ findings: [SubtitleHygieneFinding], of cue: SubtitleCue, model: AppModel, undoManager: UndoManager?, isTight: Bool = false) {
        guard !findings.isEmpty else { return nil }
        let uid = cue.uid
        self.init(
            findings: findings, suggestion: SubtitleHygieneEngine.fix(for: SubtitleQCCueInput(record: cue))?.updatedText,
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
            if let result {
                Label(result.message, systemImage: result.fixed > 0 ? "checkmark.circle.fill" : "lock.fill")
                    .font(.caption)
                    .foregroundStyle(result.fixed > 0 ? Surface.success : .secondary)
                    .fixedSize()
                    .transition(.opacity)
            }
            if report.dismissedCount > 0 {
                Button("Restore \(report.dismissedCount) Dismissed", systemImage: "arrow.uturn.backward", action: restore)
                    .buttonStyle(.borderless)
                    .fixedSize()
                    .help("Show the dismissed punctuation and spacing warnings of this episode again")
            }
            Button {
                result = fixAll()
            } label: {
                Label(
                    report.fixableCount > 0 ? "Auto-Fix Hygiene (\(report.fixableCount))" : "Auto-Fix Hygiene",
                    systemImage: "wand.and.sparkles"
                )
                .monospacedDigit()
            }
            .fixedSize()
            .disabled(report.fixableCount + report.lockedCount == 0)
            .help(
                report.fixableCount + report.lockedCount == 0
                    ? "No punctuation or spacing to fix"
                    : "Fix extra spaces, doubled marks, broken ellipses and quotes in every line at once (undo with ⌘Z). Words never change. Dismissed warnings and locked text stay as they are"
            )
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

/// The hygiene warnings of STT Compare. Checking every line happens off the main actor.
@Observable
final class CueHygieneIndex {
    private var reports: [UUID: SubtitleHygieneReport] = [:]

    func refresh(_ cues: [SubtitleCue]) async {
        let next = await Self.reports(for: Dictionary(grouping: cues, by: \.jobUID).mapValues { $0.map(SubtitleQCCueInput.init(record:)) })
        if !Task.isCancelled, next != reports { reports = next }
    }

    /// What **Auto-Fix Hygiene** can do in one episode.
    func report(for jobUID: UUID?) -> SubtitleHygieneReport {
        jobUID.flatMap { reports[$0] } ?? SubtitleHygieneReport()
    }

    /// The warnings to show for a line. A new one waits for the next `refresh`, so nothing flickers while someone types.
    /// One that was fixed or dismissed is gone at once.
    func findings(for cue: SubtitleCue) -> [SubtitleHygieneFinding] {
        guard let known = reports[cue.jobUID]?.findings[cue.uid] else { return [] }
        return SubtitleHygieneEngine.findings(for: SubtitleQCCueInput(record: cue))
            .filter { finding in known.contains { $0.rule == finding.rule } }
    }

    @concurrent
    nonisolated private static func reports(for episodes: [UUID: [SubtitleQCCueInput]]) async -> [UUID: SubtitleHygieneReport] {
        episodes.mapValues(SubtitleHygieneEngine.report)
    }
}
