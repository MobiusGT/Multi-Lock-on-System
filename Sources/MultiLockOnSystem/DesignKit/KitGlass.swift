import SwiftUI

extension KitInk {
    /// Elevated opaque fill that replaces floating glass over content under Reduce Transparency.
    static let opaqueChrome = Color(nsColor: .controlBackgroundColor)

    /// Dimming layer under clear glass so bright video frames never wash out HUD labels. 55% keeps
    /// white caption text at 4.5:1 or better even over a pure-white frame.
    static let mediaDim = Color(
        light: 0x0B0D12,
        dark: 0x0B0D12,
        highContrastLight: 0x000000,
        highContrastDark: 0x000000,
        lightAlpha: 0.55,
        darkAlpha: 0.55,
        highContrastLightAlpha: 0.75,
        highContrastDarkAlpha: 0.75
    )
}

/// Liquid Glass for the navigation and floating control layer only: HUDs, floating bars, pills and
/// toasts. Never apply it to rows, cue lists, tables, editors, waveforms or the video canvas.
/// Apply after padding and frame, never to a control inside another glass surface, and group
/// neighbouring surfaces with `kitGlassContainer(spacing:)` so they share one sampling region.
extension View {
    /// A floating capsule: navigation pill, status pill or HUD toast.
    /// - Parameters:
    ///   - overMedia: Clear glass with a dimming layer and dark labels, for chrome floating on video.
    ///   - interactive: Only when the pill itself responds to clicks (buttons already react).
    ///   - tint: A semantic state fill such as `Palette.accentSoft` for a selected toggle, never decoration.
    func kitGlassPill(overMedia: Bool = false, interactive: Bool = false, tint: Color? = nil) -> some View {
        modifier(KitGlassSurface(shape: Capsule(), overMedia: overMedia, interactive: interactive, tint: tint))
    }

    /// A floating rounded HUD or bar panel. Defaults to the `Radius.xl` floating glass corner.
    func kitGlassPanel(
        cornerRadius: CGFloat = Radius.xl,
        overMedia: Bool = false,
        interactive: Bool = false,
        tint: Color? = nil
    ) -> some View {
        modifier(
            KitGlassSurface(
                shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
                overMedia: overMedia,
                interactive: interactive,
                tint: tint
            )
        )
    }

    /// Groups adjacent floating glass so it samples once, renders consistently and morphs together.
    /// Keep `spacing` at or below the stack spacing so neighbours share sampling without fusing.
    func kitGlassContainer(spacing: CGFloat = Space.sm) -> some View {
        GlassEffectContainer(spacing: spacing) { self }
    }

    /// Native glass push button for floating chrome. Falls back to the bordered styles under
    /// Reduce Transparency so the control keeps an opaque, high-contrast fill.
    func kitGlassButton(prominent: Bool = false) -> some View {
        modifier(KitGlassButton(prominent: prominent))
    }

    /// Glass that appears inside a `kitGlassContainer` materializes instead of fading, and settles
    /// instantly under Reduce Motion.
    func kitGlassTransition() -> some View {
        modifier(KitGlassTransition())
    }
}

/// One implementation for every floating glass shape, so the variant, legibility treatment and
/// Reduce Transparency fallback stay identical across workspaces.
private struct KitGlassSurface<S: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    let shape: S
    let overMedia: Bool
    let interactive: Bool
    let tint: Color?

    /// `.identity` keeps one view identity while Reduce Transparency swaps in the opaque fill.
    private var glass: Glass {
        guard !reduceTransparency else { return .identity }
        let base: Glass = overMedia ? .clear : .regular
        return base.tint(tint).interactive(interactive)
    }

    func body(content: Content) -> some View {
        content
            .contentShape(shape)
            .background {
                if reduceTransparency {
                    shape
                        .fill(overMedia ? KitInk.scrim : KitInk.opaqueChrome)
                        .overlay {
                            if let tint { shape.fill(tint) }
                        }
                        .overlay { shape.strokeBorder(Surface.hairline, lineWidth: 1) }
                }
            }
            .glassEffect(glass, in: shape)
            .background {
                // Sits under the clear glass, so the glass refracts dimmed video instead of raw highlights.
                if overMedia, !reduceTransparency {
                    shape.fill(KitInk.mediaDim)
                }
            }
            .environment(\.colorScheme, overMedia ? .dark : colorScheme)
    }
}

/// A floating filter or option chip: interactive glass that carries an accent tint while on,
/// so the state reads through tint, weight and the VoiceOver value rather than color alone.
struct KitGlassToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            configuration.label
                .font(.caption.weight(configuration.isOn ? .semibold : .medium))
                .foregroundStyle(configuration.isOn ? Palette.accentText : .secondary)
                .padding(.horizontal, Space.sm)
                .padding(.vertical, Space.xs)
        }
        .buttonStyle(.plain)
        .kitGlassPill(interactive: true, tint: configuration.isOn ? Palette.accentSoft : nil)
        .kitMotion(.snappy, value: configuration.isOn)
        .accessibilityAddTraits(configuration.isOn ? [.isToggle, .isSelected] : .isToggle)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}

extension ToggleStyle where Self == KitGlassToggleStyle {
    static var kitGlass: KitGlassToggleStyle { KitGlassToggleStyle() }
}

private struct KitGlassButton: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let prominent: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        switch (prominent, reduceTransparency) {
        case (true, false): content.buttonStyle(.glassProminent)
        case (true, true): content.buttonStyle(.borderedProminent)
        case (false, false): content.buttonStyle(.glass)
        case (false, true): content.buttonStyle(.bordered)
        }
    }
}

private struct KitGlassTransition: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.glassEffectTransition(reduceMotion ? .identity : .materialize)
    }
}
