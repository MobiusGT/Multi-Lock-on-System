import SwiftUI

/// Specialized 4-appearance overlay & diff color tokens defined in `design/KIT.md`.
/// Every color provides Light, Dark, High-Contrast Light, and High-Contrast Dark values.
enum KitInk {
    static let bottomZone = Color(
        light: 0x16A34A,
        dark: 0x4ADE80,
        highContrastLight: 0x15803D,
        highContrastDark: 0x86EFAC
    )

    static let bottomZoneFill = Color(
        light: 0x16A34A,
        dark: 0x4ADE80,
        highContrastLight: 0x15803D,
        highContrastDark: 0x86EFAC,
        lightAlpha: 0.12,
        darkAlpha: 0.14,
        highContrastLightAlpha: 0.22,
        highContrastDarkAlpha: 0.24
    )

    static let topZone = Color(
        light: 0x0284C7,
        dark: 0x38BDF8,
        highContrastLight: 0x0369A1,
        highContrastDark: 0x7DD3FC
    )

    static let topZoneFill = Color(
        light: 0x0284C7,
        dark: 0x38BDF8,
        highContrastLight: 0x0369A1,
        highContrastDark: 0x7DD3FC,
        lightAlpha: 0.12,
        darkAlpha: 0.14,
        highContrastLightAlpha: 0.22,
        highContrastDarkAlpha: 0.24
    )

    static let exclusionMask = Color(
        light: 0xDC2626,
        dark: 0xF87171,
        highContrastLight: 0xB91C1C,
        highContrastDark: 0xFCA5A5
    )

    static let exclusionMaskFill = Color(
        light: 0xDC2626,
        dark: 0xF87171,
        highContrastLight: 0xB91C1C,
        highContrastDark: 0xFCA5A5,
        lightAlpha: 0.16,
        darkAlpha: 0.18,
        highContrastLightAlpha: 0.28,
        highContrastDarkAlpha: 0.30
    )

    static let diffRemoved = Color(
        light: 0xDC2626,
        dark: 0xF87171,
        highContrastLight: 0xB91C1C,
        highContrastDark: 0xFCA5A5,
        lightAlpha: 0.16,
        darkAlpha: 0.22,
        highContrastLightAlpha: 0.28,
        highContrastDarkAlpha: 0.34
    )

    static let diffAdded = Color(
        light: 0x16A34A,
        dark: 0x4ADE80,
        highContrastLight: 0x15803D,
        highContrastDark: 0x86EFAC,
        lightAlpha: 0.16,
        darkAlpha: 0.22,
        highContrastLightAlpha: 0.28,
        highContrastDarkAlpha: 0.34
    )

    static let scrim = Color(
        light: 0x0B0D12,
        dark: 0x0B0D12,
        highContrastLight: 0x000000,
        highContrastDark: 0x000000,
        lightAlpha: 0.80,
        darkAlpha: 0.82,
        highContrastLightAlpha: 0.94,
        highContrastDarkAlpha: 0.94
    )

    static let scrimText = Color.white
    static let handleFill = Color.white
}

/// Grid-aligned dimensions for DesignKit parts.
enum KitMetric {
    static let handleSize: CGFloat = 8
    static let handleHitSize: CGFloat = 16
    static let hatchSpacing: CGFloat = 8
    static let galleryTileHeight: CGFloat = 152
    static let galleryWindowWidth: CGFloat = 960
    static let galleryWindowHeight: CGFloat = 680
}

/// Visual interaction state previewed deterministically in `KitGallery`.
enum KitPartState: String, CaseIterable, Identifiable, Sendable {
    case rest
    case hover
    case selected
    case dragging
    case focused
    case disabled

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rest: "Rest"
        case .hover: "Hover"
        case .selected: "Selected"
        case .dragging: "Dragging"
        case .focused: "Focused"
        case .disabled: "Disabled"
        }
    }
}

private struct KitForcedStateKey: EnvironmentKey {
    static let defaultValue: KitPartState? = nil
}

extension EnvironmentValues {
    var kitForcedState: KitPartState? {
        get { self[KitForcedStateKey.self] }
        set { self[KitForcedStateKey.self] = newValue }
    }
}
