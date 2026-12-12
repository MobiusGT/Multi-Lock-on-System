import MultiLockOnSystemKit
import SwiftUI

/// Inline Find & Replace bar (`⌥⌘F`) shared between `Flagged Review` and `STT Compare`.
/// Supports case-sensitive and whole-word toggles, live match count across the active job's cues,
/// single-cue Replace, and atomic `⌘Z`-undoable Replace All.
struct FindReplaceBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    let jobUID: UUID?
    let cues: [SubtitleCue]
    let textsByJob: [UUID: [String]]

    @State private var lastSummary: String? = nil

    private var options: FindReplaceOptions {
        FindReplaceOptions(
            caseSensitive: model.findCaseSensitive,
            wholeWord: model.findWholeWord
        )
    }

    @State private var matchCount = 0

    private nonisolated struct MatchRequest: Equatable, Sendable {
        let query: String
        let caseSensitive: Bool
        let wholeWord: Bool
        let texts: [String]
    }

    private var selectedCueMatches: Bool {
        guard !model.findQuery.isEmpty,
              let uid = model.selectedCueUID,
              let cue = cues.first(where: { $0.uid == uid && $0.jobUID == jobUID })
        else { return false }
        return FindReplaceEngine.countMatches(in: [cue.editedText], query: model.findQuery, options: options) > 0
    }

    var body: some View {
        @Bindable var model = model
        let request = MatchRequest(
            query: model.findQuery, caseSensitive: model.findCaseSensitive, wholeWord: model.findWholeWord,
            texts: model.findQuery.isEmpty ? [] : (jobUID.flatMap { textsByJob[$0] } ?? [])
        )

        HStack(spacing: Space.sm) {
            TextField("Find in episode cues…", text: $model.findQuery)
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 144, idealWidth: 184, maxWidth: 240)
                .accessibilityLabel("Find text in episode cues")
                .help("Search text across all cues in the active episode")

            TextField("Replace with…", text: $model.replaceQuery)
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 144, idealWidth: 184, maxWidth: 240)
                .accessibilityLabel("Replacement text")
                .help("Replacement text (literal characters, regex metacharacters safely escaped)")

            optionTogglePill(
                title: "Aa",
                isOn: $model.findCaseSensitive,
                accessibilityLabel: "Case Sensitive",
                help: "Match exact letter casing"
            )

            optionTogglePill(
                title: "Word",
                isOn: $model.findWholeWord,
                accessibilityLabel: "Whole Word",
                help: "Match whole words only"
            )

            Text(model.findQuery.isEmpty ? "Enter query" : "\(matchCount) \(matchCount == 1 ? "match" : "matches")")
                .font(.caption.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(matchCount > 0 ? Palette.accentText : .secondary)
                .padding(.horizontal, Space.sm)
                .padding(.vertical, Space.xs)
                .background(
                    matchCount > 0 ? Palette.accentSoft : Surface.card,
                    in: Capsule()
                )
                .fixedSize()

            Button("Replace") {
                replaceCurrentOrNext()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(model.findQuery.isEmpty || matchCount == 0)
            .help("Replace matches in the selected cue (or jump to the next matching cue) — undoable with ⌘Z")

            Button("Replace All") {
                replaceAll()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(jobUID == nil || model.findQuery.isEmpty || matchCount == 0)
            .help("Replace all \(matchCount) matches across this episode in one atomic ⌘Z undo action")

            if let lastSummary {
                Text(lastSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: Space.xs)

            Button {
                model.showFindReplaceBar = false
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Close Find and Replace")
            .help("Hide Find & Replace bar (⌥⌘F)")
        }
        .padding(.horizontal, Space.margin)
        .padding(.vertical, Space.sm)
        .background(Surface.card)
        .task(id: request) {
            matchCount = 0
            guard !request.query.isEmpty else { return }
            do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
            let count = await BackgroundIO.run {
                FindReplaceEngine.countMatches(
                    in: request.texts, query: request.query,
                    options: FindReplaceOptions(caseSensitive: request.caseSensitive, wholeWord: request.wholeWord)
                )
            }
            if !Task.isCancelled { matchCount = count }
        }
        .onChange(of: model.findQuery) { _, _ in
            lastSummary = nil
        }
    }

    private func optionTogglePill(
        title: String,
        isOn: Binding<Bool>,
        accessibilityLabel: String,
        help: String
    ) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            Text(title)
                .font(.caption.weight(isOn.wrappedValue ? .semibold : .regular))
                .foregroundStyle(isOn.wrappedValue ? Palette.accentText : .secondary)
                .padding(.horizontal, Space.sm)
                .padding(.vertical, Space.xs)
                .background(
                    isOn.wrappedValue ? Palette.accentSoft : Surface.card,
                    in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .strokeBorder(isOn.wrappedValue ? Palette.accent : Surface.hairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .kitMotion(.snappy, value: isOn.wrappedValue)
        .accessibilityLabel(accessibilityLabel)
        .help(help)
    }

    private func replaceCurrentOrNext() {
        let query = model.findQuery
        let replacement = model.replaceQuery
        guard !query.isEmpty else { return }

        if selectedCueMatches, let uid = model.selectedCueUID {
            let count = model.replaceInCue(
                uid: uid,
                query: query,
                replacement: replacement,
                options: options,
                undoManager: undoManager
            )
            if count > 0 {
                lastSummary = "Replaced \(count) in cue"
            }
        }

        // Advance to next cue with a remaining match
        let matching = cues.filter {
            $0.jobUID == jobUID && FindReplaceEngine.countMatches(in: [$0.editedText], query: query, options: options) > 0
        }
        if let currentUID = model.selectedCueUID,
           let idx = matching.firstIndex(where: { $0.uid == currentUID }),
           idx + 1 < matching.count
        {
            model.selectedCueUID = matching[idx + 1].uid
        } else if let first = matching.first {
            model.selectedCueUID = first.uid
        }
    }

    private func replaceAll() {
        guard let jobUID else { return }
        let result = model.replaceAllInJob(
            jobUID: jobUID,
            query: model.findQuery,
            replacement: model.replaceQuery,
            options: options,
            undoManager: undoManager
        )
        if result.totalReplacements > 0 {
            lastSummary = "Replaced \(result.totalReplacements) across \(result.cuesModified) \(result.cuesModified == 1 ? "cue" : "cues")"
        }
    }
}
