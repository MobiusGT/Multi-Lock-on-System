import SwiftUI

/// 18m: the gap between two panes, which can be dragged. A double-click puts it back where it was at first.
///
/// It only reports how far it was dragged. The view around it decides where the panes go.
struct SplitDivider: View {
    enum Movement { case leftRight, upDown }

    let movement: Movement
    let label: String
    /// The distance from where the drag began.
    let drag: @MainActor (CGFloat) -> Void
    /// The drag is over.
    let settle: @MainActor () -> Void
    let reset: @MainActor () -> Void
    @State private var isHovering = false
    @GestureState private var isDragging = false

    /// How far the arrow keys of VoiceOver move it.
    private static let step: CGFloat = 20

    var body: some View {
        let isLit = isHovering || isDragging, isUpright = movement == .leftRight
        ZStack {
            Rectangle()
                .fill(isLit ? Palette.accent : Surface.hairline)
                .frame(width: isUpright ? 1 : nil, height: isUpright ? nil : 1)
            Capsule()
                .fill(isLit ? Palette.accent : Surface.quietText)
                .frame(width: isUpright ? Space.xs : Space.section, height: isUpright ? Space.section : Space.xs)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(.rect)
        .pointerStyle(isUpright ? .columnResize : .rowResize)
        .onHover { isHovering = $0 }
        // The divider moves with the drag, so only a place that stays can measure it.
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .updating($isDragging) { _, state, _ in state = true }
                .onChanged { drag(isUpright ? $0.translation.width : $0.translation.height) }
        )
        .simultaneousGesture(TapGesture(count: 2).onEnded { reset() })
        // Also when the system ends the drag, as when the window closes.
        .onChange(of: isDragging) { if !isDragging { settle() } }
        .kitMotion(.snappy, value: isLit)
        .help("Drag to resize. Double-click to go back to the usual size")
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: drag(Self.step)
            case .decrement: drag(-Self.step)
            @unknown default: return
            }
            settle()
        }
        .accessibilityAction(named: "Reset Size") { reset() }
    }
}
