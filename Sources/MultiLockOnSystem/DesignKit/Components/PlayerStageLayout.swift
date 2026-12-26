import MultiLockOnSystemKit
import SwiftUI

// MARK: - 20n-QA2 / 20n-QA3 A video as wide as its picture, with tools beside it and drag dividers

/// Puts the video of a player in a place with the shape of its picture, optional Classic-style drag dividers,
/// other tools in the rest of the row, and the controls below both.
/// It works out the sizes while SwiftUI lays the page out, so no view has to read them.
nonisolated struct PlayerStageLayout: Layout {
    enum Part { case video, sideDivider, tools, bottomDivider, controls }

    struct Key: LayoutValueKey { static let defaultValue = Part.controls }

    let solver: KaraokeStageSolver
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? LayoutMetric.compactPageWidth, layout = solver.layout(width: width)
        let gap = controlsOffset(subviews, after: layout.size.height)
        return CGSize(width: width, height: gap + controlsHeight(subviews, width))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let layout = solver.layout(width: bounds.width)
        let controlsY = controlsOffset(subviews, after: layout.size.height)
        let controlsH = controlsHeight(subviews, bounds.width)
        let bottomH = bottomDividerHeight(subviews)
        for view in subviews {
            let place: CGRect = switch view[Key.self] {
            case .video: layout.video
            case .sideDivider: layout.videoDivider
            case .tools: layout.tools
            case .bottomDivider:
                bottomH > 0
                    ? CGRect(x: 0, y: layout.size.height + 4, width: bounds.width, height: bottomH)
                    : .zero
            case .controls:
                CGRect(x: 0, y: controlsY, width: bounds.width, height: controlsH)
            }
            view.place(at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY), proposal: ProposedViewSize(place.size))
        }
    }

    private func bottomDividerHeight(_ subviews: Subviews) -> CGFloat {
        subviews.contains { $0[Key.self] == .bottomDivider } ? KaraokeStageSolver.bottomDividerThickness : 0
    }

    private func controlsOffset(_ subviews: Subviews, after stageHeight: CGFloat) -> CGFloat {
        let bottomH = bottomDividerHeight(subviews)
        return bottomH > 0 ? stageHeight + 4 + bottomH + 4 : stageHeight + spacing
    }

    private func controlsHeight(_ subviews: Subviews, _ width: CGFloat) -> CGFloat {
        subviews.first { $0[Key.self] == .controls }?.sizeThatFits(ProposedViewSize(width: width, height: nil)).height.rounded(.up) ?? 0
    }
}
