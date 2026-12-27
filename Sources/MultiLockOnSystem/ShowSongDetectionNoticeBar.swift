import MultiLockOnSystemKit
import SwiftUI

// MARK: - 21n (S-178) Non-Intrusive Post-Extraction Song Detection Banner

/// Stacked cleanly above `ActivityBar` alongside `SeasonSongNotice` and `NoiseNoticeBar`.
/// Observes only `subReviewTools.showSongs` (never `Models.swift` progress state).
struct ShowSongDetectionNoticeBar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        let banners = model.subReviewTools.showSongs.activeBanners(for: model.selectedJobUID)
        VStack(spacing: Space.xs) {
            ForEach(banners) { banner in
                bannerCard(banner)
            }
        }
        .kitGlassContainer(spacing: Space.sm)
        .kitMotion(.smooth, value: banners)
    }

    private func bannerCard(_ banner: ShowSongAutoBanner) -> some View {
        let isOtherEpisode = banner.jobUID != model.selectedJobUID
        let headline = isOtherEpisode ? "\(banner.jobTitle) · \(banner.headline)" : banner.headline

        return HStack(spacing: Space.md) {
            Image(systemName: symbol(for: banner.kind))
                .font(.callout.weight(.semibold))
                .foregroundStyle(tone(for: banner.kind).foreground)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) { // grid: ok tight title/detail stack
                HStack(spacing: Space.xs) {
                    Text(headline)
                        .font(.callout.weight(.medium))
                        .lineLimit(2)
                        .help(headline)
                    if case .applied(let songs, _, _, _) = banner.kind, let precision = songs.first?.precision {
                        StatusBadge(
                            title: precision.label,
                            symbol: precision == .exact ? "checkmark.seal" : "waveform",
                            tone: precision == .exact ? .ready : .warning
                        )
                        .fixedSize()
                    }
                }
                if let detail = banner.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: Space.sm)

            actions(for: banner)
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.sm)
        .kitGlassPanel(cornerRadius: Radius.lg)
        .kitGlassTransition()
        .padding(.horizontal, Space.lg)
        .padding(.bottom, Space.sm)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func actions(for banner: ShowSongAutoBanner) -> some View {
        HStack(spacing: Space.sm) {
            switch banner.kind {
            case .applied(_, let pendingKaraoke, _, _):
                if !pendingKaraoke.isEmpty {
                    Button("Add Karaoke") {
                        model.applyBannerKaraoke(bannerID: banner.id, for: banner.jobUID, undoManager: undoManager)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .fixedSize()
                    .help("Apply saved karaoke timing, style, effects, and Song Block in one ⌘Z step")
                }
                Button("Undo") {
                    model.undoShowSongBanner(bannerID: banner.id, for: banner.jobUID, undoManager: undoManager)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .help("Restore original cues, Song Blocks, and Karaoke state in one ⌘Z step")
                Button("Dismiss") {
                    model.dismissShowSongBanner(bannerID: banner.id, for: banner.jobUID)
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .fixedSize()
                .help("Keep the applied song and hide this banner")

            case .review:
                Button("Review") {
                    model.reviewShowSongBanner(banner)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .fixedSize()
                .help("Open Fix OP/ED preview to inspect matched sections, offset, and changes before applying")
                Button("Dismiss") {
                    model.dismissShowSongBanner(bannerID: banner.id, for: banner.jobUID)
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .fixedSize()
                .help("Hide this match suggestion without changing anything")
            }
        }
    }

    private func symbol(for kind: ShowSongAutoBanner.Kind) -> String {
        switch kind {
        case .applied: "music.note.list"
        case .review: "waveform"
        }
    }

    private func tone(for kind: ShowSongAutoBanner.Kind) -> StatusTone {
        switch kind {
        case .applied:
            return .ready
        case .review(let songs):
            return songs.contains(where: { $0.precision == .approximate }) ? .warning : .info
        }
    }
}
