import MultiLockOnSystemKit
import SwiftUI

// MARK: - 20n-QA2 A video as wide as its picture, with tools beside it

/// Puts the video of a player in a place with the shape of its picture, other tools in the rest of the row, and the controls below both.
/// It works out the sizes while SwiftUI lays the page out, so no view has to read them.
nonisolated struct PlayerStageLayout: Layout {
    enum Part { case video, tools, controls }

    struct Key: LayoutValueKey { static let defaultValue = Part.controls }

    let solver: KaraokeStageSolver
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? LayoutMetric.compactPageWidth, layout = solver.layout(width: width)
        return CGSize(width: width, height: layout.size.height + spacing + controlsHeight(subviews, width))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let layout = solver.layout(width: bounds.width)
        for view in subviews {
            let place = switch view[Key.self] {
            case .video: layout.video
            case .tools: layout.tools
            case .controls: CGRect(x: 0, y: layout.size.height + spacing, width: bounds.width, height: controlsHeight(subviews, bounds.width))
            }
            view.place(at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY), proposal: ProposedViewSize(place.size))
        }
    }

    private func controlsHeight(_ subviews: Subviews, _ width: CGFloat) -> CGFloat {
        subviews.first { $0[Key.self] == .controls }?.sizeThatFits(ProposedViewSize(width: width, height: nil)).height.rounded(.up) ?? 0
    }
}
