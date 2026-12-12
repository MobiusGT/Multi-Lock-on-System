import SwiftUI

extension KitInk {
    static let opaqueChrome = Color(nsColor: .controlBackgroundColor)
}

extension View {
    /// A single floating navigation pill. Apply after padding, never to a row
    /// or a control that already has a glass background.
    func kitGlassPill() -> some View {
        modifier(KitGlassPill())
    }

    /// Group adjacent custom pills in a floating toolbar without adding a second surface.
    func kitGlassContainer(spacing: CGFloat = Space.sm) -> some View {
        GlassEffectContainer(spacing: spacing) { self }
    }
}

private struct KitGlassPill: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        content
            .contentShape(Capsule())
            .background {
                if reduceTransparency {
                    Capsule()
                        .fill(KitInk.opaqueChrome)
                        .overlay { Capsule().strokeBorder(Surface.hairline, lineWidth: 1) }
                }
            }
            .glassEffect(reduceTransparency ? .identity : .regular, in: Capsule())
    }
}
