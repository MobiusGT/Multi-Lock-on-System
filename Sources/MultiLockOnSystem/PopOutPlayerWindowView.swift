import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI

// MARK: - 12-21b Multi-Monitor Pop-Out Video & Theater Monitor Window

enum AppWindowID {
    static let main = "main"
    static let popOutMonitor = "mls-popout-monitor"
}

enum PopOutMonitorMode: Equatable {
    case videoPlayer(title: String, activeCueText: String?)
    case theaterQC
}

/// Dedicated macOS `Window("Video & Theater Monitor", id: "mls-popout-monitor")` scene for second-display
/// video preview and distraction-free Theater QC. Registers its player in `AppModel.playbackControllers`,
/// pauses inline players while active, and tears down cleanly on close or `.terminateLater` app quit.
struct PopOutPlayerWindowView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            switch model.popOutMonitorMode {
            case .theaterQC:
                TheaterQCView(undoManager: undoManager, isPoppedOut: true)
                    .environment(model)
            case let .videoPlayer(title, activeCueText):
                popOutVideoStage(title: title, activeCueText: activeCueText)
            case nil:
                emptyMonitorState
            }
        }
        .frame(minWidth: 640, minHeight: 400)
        .workspaceCanvas()
        // Theater QC's own bar takes the title bar's place. The plain player keeps a normal one.
        .toolbarBackgroundVisibility(model.popOutMonitorMode == .theaterQC ? .hidden : .automatic, for: .windowToolbar)
        .toolbar(removing: model.popOutMonitorMode == .theaterQC ? .title : nil)
        .noInitialFocus()
        .onAppear {
            model.isPopOutMonitorOpen = true
        }
        // The red button and ⌘W land here. After Done this has already run, and by now the monitor may be
        // opening again, so a second cleanup would leave the new window blank.
        .onDisappear {
            if model.isPopOutMonitorOpen { model.handlePopOutMonitorWindowClosed() }
        }
    }

    private func popOutVideoStage(title: String, activeCueText: String?) -> some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.sm) {
                Label(title, systemImage: "display")
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)

                StatusBadge(title: "Pop-Out Monitor", symbol: "rectangle.on.rectangle", tone: .info)

                Spacer(minLength: Space.sm)

                Button("Return to Main Window", systemImage: "arrow.down.right.and.arrow.up.left") {
                    dismiss()
                }
                .kitGlassButton()
                .controlSize(.small)
                .help("Close the pop-out monitor window and release its decoder")
            }

            PsychoFramePlayerView(
                controller: model.popOutPlayer,
                viewportHeight: nil
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let activeCueText, !activeCueText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                    Label("Active Cue", systemImage: "captions.bubble")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(SubtitleRewrapper.visibleText(activeCueText))
                        .font(.callout)
                        .lineLimit(2)
                        .textSelection(.enabled)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Space.md)
                .padding(.vertical, Space.sm)
                .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .strokeBorder(Surface.hairline, lineWidth: 1)
                }
            }
        }
        .padding(Space.lg)
    }

    private var emptyMonitorState: some View {
        ContentUnavailableView(
            "Video & Theater Monitor Ready",
            systemImage: "display",
            description: Text("Click Pop Out Monitor from Flagged Review, STT Compare, Sub Compare, or Theater QC to mirror playback onto this display.")
        )
        .padding(Space.xl)
    }
}
