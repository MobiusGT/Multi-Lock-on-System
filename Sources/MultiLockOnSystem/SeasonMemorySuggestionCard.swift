import MultiLockOnSystemKit
import SwiftUI

/// Quiet, collapsible Season Translation Memory card shown in Flagged Review (`⌘3`),
/// STT Compare (`⌘4`), and Sub Compare (`⌘6`) whenever the selected cue has a non-rejected TM match.
/// Strictly opt-in: never mutates cues automatically; Apply commits in one `⌘Z` step and Dismiss
/// persists the rejection on the active Show Preset without invalidating extraction caches.
struct SeasonMemorySuggestionCard: View {
    let lookup: TranslationMemoryLookupResult
    let currentText: String
    let onApply: (String) -> Void
    let onDismiss: (TranslationMemoryMatch) -> Void

    @State private var isExpanded = true
    @State private var showDecisionHistory = false

    var body: some View {
        if let top = lookup.topMatch {
            SectionCard {
                FullRowDisclosure(
                    "Season Translation Memory",
                    collapsedTitle: collapsedTitle(for: top),
                    help: "Show or hide local Season Translation Memory suggestions and multi-episode Decision History",
                    isExpanded: $isExpanded
                ) {
                    VStack(alignment: .leading, spacing: Space.sm) {
                        headerBadges(for: top)

                        suggestionRow(top, isPrimary: true)

                        if lookup.matches.count > 1 {
                            VStack(alignment: .leading, spacing: Space.xs) {
                                Text("Other Season Variants")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                ForEach(lookup.matches.dropFirst().prefix(2)) { alt in
                                    suggestionRow(alt, isPrimary: false)
                                }
                            }
                        }

                        if !lookup.decisionHistory.isEmpty {
                            FullRowDisclosure(
                                "Decision History",
                                collapsedTitle: historyTitle,
                                help: "Review every prior season appearance of this source line to maintain consistency or intentional variation",
                                isExpanded: $showDecisionHistory
                            ) {
                                VStack(alignment: .leading, spacing: Space.xs) {
                                    if lookup.decisionHistory.hasVariation {
                                        Text("Multiple translations were used across prior episodes.")
                                            .font(.caption)
                                            .foregroundStyle(StatusTone.warning.foreground)
                                    }
                                    ForEach(lookup.decisionHistory.appearances) { appearance in
                                        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                                            Text(appearance.formattedLine)
                                                .font(.caption)
                                                .foregroundStyle(.primary)
                                                .textSelection(.enabled)
                                                .lineLimit(2)
                                            Spacer(minLength: Space.xs)
                                            if appearance.isTrustedApproved {
                                                StatusBadge(title: "Approved", symbol: "checkmark.seal", tone: .ready)
                                            }
                                            if appearance.translatedText != currentText {
                                                Button("Use") {
                                                    onApply(appearance.translatedText)
                                                }
                                                .buttonStyle(.bordered)
                                                .controlSize(.mini)
                                                .help("Apply this prior episode translation (⌘Z to undo)")
                                                .accessibilityLabel("Apply translation from \(appearance.episodeTitle)")
                                            }
                                        }
                                    }
                                }
                                .padding(.top, Space.xs)
                            }
                        }
                    }
                    .padding(.top, Space.xs)
                }
            }
            .accessibilityElement(children: .contain)
        }
    }

    private func collapsedTitle(for top: TranslationMemoryMatch) -> String {
        let pct = Int((top.similarity * 100).rounded())
        return "Season Memory · \(top.tier.title) (\(pct)%)"
    }

    private var historyTitle: String {
        let count = lookup.decisionHistory.appearances.count
        let suffix = lookup.decisionHistory.hasVariation ? " · varies" : ""
        return "Decision History (\(count) \(count == 1 ? "appearance" : "appearances")\(suffix))"
    }

    private func headerBadges(for top: TranslationMemoryMatch) -> some View {
        HStack(spacing: Space.xs) {
            StatusBadge(
                title: "\(top.tier.title) · \(Int((top.similarity * 100).rounded()))%",
                symbol: top.tier.symbolName,
                tone: top.tier == .exact ? .ready : .info
            )
            if top.entry.isTrustedApproved {
                StatusBadge(title: "Approved Pool", symbol: "checkmark.shield", tone: .ready)
                    .help("Sourced from a reviewed and verified/approved episode cue")
            }
            if top.speakerMatched {
                StatusBadge(title: "Same Speaker", symbol: "person.wave.2", tone: .info)
            }
            if top.contextMatched {
                StatusBadge(title: "Context Match", symbol: "text.alignleft", tone: .info)
            }
            if top.occurrenceCount > 1 {
                StatusBadge(title: "×\(top.occurrenceCount)", symbol: "repeat", tone: .neutral)
                    .help("Used \(top.occurrenceCount) times across prior episodes")
            }
            Spacer(minLength: 0)
            InfoPopoverButton(
                title: "Season Translation Memory",
                message: "100% local memory built from reviewed lines in this Show Preset. Applying a suggestion commits in one Command-Z undo step. Dismissing suppresses this suggestion without affecting extraction caches."
            )
        }
    }

    private func suggestionRow(_ match: TranslationMemoryMatch, isPrimary: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
        let alreadyMatches = match.entry.translatedText == currentText
        return HStack(alignment: .top, spacing: Space.sm) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(match.entry.translatedText)
                    .font(isPrimary ? .callout.weight(.medium) : .callout)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .lineLimit(3)
                Text(provenanceLine(for: match.entry))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: Space.sm)

            HStack(spacing: Space.xs) {
                Button("Apply") {
                    onApply(match.entry.translatedText)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(alreadyMatches)
                .help(alreadyMatches ? "Current subtitle already matches this suggestion" : "Replace current subtitle text with this Season Memory match (⌘Z to undo)")
                .accessibilityLabel("Apply Season Memory suggestion")

                Button("Dismiss") {
                    onDismiss(match)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Dismiss this suggestion so it stays hidden for this source line")
                .accessibilityLabel("Dismiss Season Memory suggestion")
            }
            .fixedSize()
        }
        .padding(Space.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
    }

    private func provenanceLine(for entry: TranslationMemoryEntry) -> String {
        let time = SeasonTranslationMemoryEngine.formatCompactTimestamp(entry.timestampMs)
        var parts = [entry.episodeTitle.isEmpty ? "Prior Episode" : entry.episodeTitle, time]
        if let speaker = entry.speakerLabel, !speaker.isEmpty {
            parts.append(speaker)
        }
        return parts.joined(separator: " · ")
    }
}
