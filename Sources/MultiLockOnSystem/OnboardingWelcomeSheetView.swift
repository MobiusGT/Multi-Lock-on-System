import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19v Layer 1 Welcome Sheet

/// Clean, scannable, skippable & replayable first-launch Welcome Sheet (`S-138`).
/// Shown automatically only when the user has zero existing projects and has not dismissed
/// onboarding; replayable anytime from **Help ▸ Welcome to Multi-Lock-on System…** or `⌘K`.
struct OnboardingWelcomeSheetView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            headerSection
            highlightsRow
            sampleEpisodeCard
            footerActions
        }
        .padding(Space.xl)
        .frame(width: LayoutMetric.sheetWide)
        .gridArea("onboarding-welcome")
        .noInitialFocus()
        .onDisappear {
            // Dismissing via Esc or sheet close counts as skipping unless the user switched straight to Field Guide.
            if !model.onboarding.hasDismissedWelcome && !model.onboarding.isFieldGuidePresented {
                model.onboarding.dismissWelcome()
            }
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(alignment: .top, spacing: Space.md) {
            ZStack {
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .fill(Palette.accentSoft)
                Image(systemName: "scope")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Palette.accentText)
            }
            .frame(width: Space.section + Space.md, height: Space.section + Space.md)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Welcome to Multi Lock-on System")
                    .font(.title2.weight(.semibold))
                Text("Native Apple Silicon subtitle extraction, review, timing, and karaoke studio — local-first, opt-in AI, zero lock-in.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: Space.sm)

            Button("Field Guide", systemImage: "book.pages") {
                model.openMLSFieldGuide()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Open the searchable MLS Field Guide covering setup, pipelines, review, karaoke, and shortcuts")
        }
        .gridProbe("welcome-header", area: "onboarding-welcome")
    }

    // MARK: - 3-Pillar Overview

    private var highlightsRow: some View {
        HStack(alignment: .top, spacing: Space.md) {
            pillarCard(
                symbol: "film.stack",
                title: "Capture & Review",
                shortcut: "⌘1–⌘4",
                detail: "Run stages 1 → 3.5 with pause/resume, cross-check local STT, and map [S01]/[S02] speakers in one ⌘Z step."
            )
            pillarCard(
                symbol: "music.note.list",
                title: "Compare & Karaoke",
                shortcut: "⌘6–⌘9",
                detail: "Diff tracks without AI, snap timing to scene cuts, and style Romaji + Japanese Song Blocks with Tap Timing."
            )
            pillarCard(
                symbol: "checkmark.shield",
                title: "Verified Export",
                shortcut: "⌘E",
                detail: "Check libass parity and font portability before export, archive to .stts, and keep rotating database backups."
            )
        }
        .gridProbe("welcome-pillars", area: "onboarding-welcome")
    }

    private func pillarCard(symbol: String, title: String, shortcut: String, detail: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        return VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.xs) {
                Image(systemName: symbol)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Palette.accentText)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(shortcut)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Space.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
    }

    // MARK: - Rooftop Signal Sample Callout

    private var sampleEpisodeCard: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        return VStack(alignment: .leading, spacing: Space.sm) {
            HStack(alignment: .center, spacing: Space.sm) {
                Label("Bundled Sample Episode: Rooftop Signal", systemImage: "sparkles")
                    .font(.headline)
                Spacer(minLength: Space.sm)
                StatusBadge(title: "100% Original · Offline", symbol: "checkmark.seal", tone: .ready)
            }

            Text("Try review, speaker mapping, QC tools, and Karaoke Studio immediately with zero video download or API key:")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            WrappingRow(spacing: Space.sm) {
                StatusBadge(title: "12 Bilingual Cues", symbol: "captions.bubble", tone: .info)
                StatusBadge(title: "MOSS [S01] / [S02] Tags", symbol: "person.wave.2", tone: .warning)
                StatusBadge(title: "2 Character Profiles", symbol: "person.2", tone: .neutral)
                StatusBadge(title: "4 Flagged QC Lines", symbol: "flag", tone: .error)
                StatusBadge(title: "Romaji + JP Song Block", symbol: "music.quarternote.3", tone: .karaoke)
            }
        }
        .padding(Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(Palette.accent.opacity(0.35), lineWidth: 1))
        .gridProbe("welcome-sample", area: "onboarding-welcome")
    }

    // MARK: - Three Clear Actions

    private var footerActions: some View {
        HStack(spacing: Space.sm) {
            Button("Skip") {
                model.onboarding.dismissWelcome()
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
            .help("Dismiss the Welcome Sheet without loading sample data (Esc). You can reopen it anytime from Help")

            Spacer(minLength: Space.sm)

            Button("Import Video / Start Project", systemImage: "plus.rectangle.on.folder") {
                model.onboarding.dismissWelcome()
                dismiss()
                model.requestAddVideoPanel()
            }
            .buttonStyle(.bordered)
            .help("Close Welcome and pick a video or subtitle file to start a new job in Capture & Queue")

            Button("Try Sample Episode (Rooftop Signal)", systemImage: "play.rectangle.on.rectangle") {
                _ = model.openOnboardingSampleEpisode(navigateToWorkspace: true)
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .help("Load the offline Rooftop Signal sample episode with MOSS [S01]/[S02] tags, Character Sheet, flagged QC cues, and a timed Karaoke Song Block")
        }
        .gridProbe("welcome-actions", area: "onboarding-welcome")
    }
}
