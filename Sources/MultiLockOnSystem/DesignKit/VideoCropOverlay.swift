import MultiLockOnSystemKit
import SwiftUI

/// Currently selected interactive region inside `VideoCropOverlay`.
enum OverlayRegionSelection: Equatable, Hashable, Sendable {
    case bottomZone
    case topZone
    case exclusionMask(UUID)
}

/// DesignKit Part 1 of 3 (`design/KIT.md`):
/// Interactive normalized (`0.0...1.0`) overlay drawn directly over the aspect-fitted video frame
/// for configuring the Bottom Include Zone, optional Top (`\an8`) Include Zone, and 0–N red
/// diagonally hatched Exclusion Masks.
struct VideoCropOverlay: View {
    @Environment(\.kitForcedState) private var forcedState
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    let bottomZone: NormalizedRect
    let hasTopZone: Bool
    let topZone: NormalizedRect
    let exclusionMasks: [ExclusionMask]
    let codedWidth: Int
    let codedHeight: Int
    @Binding var selection: OverlayRegionSelection
    var showStyleSampleHighlight: Bool = false

    let onCommitBottomZone: (NormalizedRect) -> Void
    let onCommitTopZone: (NormalizedRect) -> Void
    let onCommitExclusionMask: (UUID, NormalizedRect) -> Void
    let onToggleTopZone: () -> Void
    let onAddExclusionMask: () -> Void
    let onRemoveExclusionMask: (UUID) -> Void

    @State private var hoveredRegion: OverlayRegionSelection? = nil
    @State private var activeDragRegion: OverlayRegionSelection? = nil
    @State private var activeDragStartRect: NormalizedRect? = nil
    @State private var liveDraftRect: NormalizedRect? = nil
    @FocusState private var isOverlayFocused: Bool

    private var effectiveDisabled: Bool {
        forcedState == .disabled || !isEnabled
    }

    private var effectiveSelection: OverlayRegionSelection {
        switch selection {
        case .bottomZone:
            return .bottomZone
        case .topZone:
            return hasTopZone ? .topZone : .bottomZone
        case .exclusionMask(let id):
            return exclusionMasks.contains(where: { $0.id == id }) ? .exclusionMask(id) : .bottomZone
        }
    }

    private var orderedRegions: [OverlayRegionSelection] {
        var list: [OverlayRegionSelection] = [.bottomZone]
        if hasTopZone {
            list.append(.topZone)
        }
        list.append(contentsOf: exclusionMasks.map { .exclusionMask($0.id) })
        return list
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack(alignment: .topLeading) {
                // Bottom Include Zone (solid green)
                regionLayer(
                    region: .bottomZone,
                    title: "Bottom",
                    rect: displayedRect(for: .bottomZone, fallback: bottomZone),
                    strokeColor: KitInk.bottomZone,
                    fillColor: KitInk.bottomZoneFill,
                    isDashed: false,
                    isHatched: false,
                    canvasSize: size
                )

                // Optional Top (\an8) Include Zone (dashed sky blue)
                if hasTopZone {
                    regionLayer(
                        region: .topZone,
                        title: "Top (\\an8)",
                        rect: displayedRect(for: .topZone, fallback: topZone),
                        strokeColor: KitInk.topZone,
                        fillColor: KitInk.topZoneFill,
                        isDashed: true,
                        isHatched: false,
                        canvasSize: size
                    )
                }

                // 0–N Red Diagonally Hatched Exclusion Masks
                ForEach(Array(exclusionMasks.enumerated()), id: \.element.id) { index, mask in
                    let region = OverlayRegionSelection.exclusionMask(mask.id)
                    let caption = mask.label.isEmpty ? "Mask \(index + 1)" : mask.label
                    regionLayer(
                        region: region,
                        title: caption,
                        rect: displayedRect(for: region, fallback: mask.rect),
                        strokeColor: KitInk.exclusionMask,
                        fillColor: KitInk.exclusionMaskFill,
                        isDashed: false,
                        isHatched: true,
                        canvasSize: size
                    )
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
        .opacity(effectiveDisabled ? 0.40 : 1.0)
        .allowsHitTesting(!effectiveDisabled && forcedState == nil)
        .focusable(!effectiveDisabled && forcedState == nil)
        .focusEffectDisabled()
        .focused($isOverlayFocused)
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow, .tab]) { press in
            handleKeyPress(press)
        }
    }

    private func displayedRect(for region: OverlayRegionSelection, fallback: NormalizedRect) -> NormalizedRect {
        if activeDragRegion == region, let draft = liveDraftRect {
            return draft
        }
        return fallback.clamped()
    }

    private func partState(for region: OverlayRegionSelection) -> KitPartState {
        if let forcedState {
            if region == .bottomZone {
                return forcedState
            }
            return forcedState == .disabled ? .disabled : .rest
        }
        if effectiveDisabled { return .disabled }
        if activeDragRegion == region { return .dragging }
        if isOverlayFocused && effectiveSelection == region { return .focused }
        if effectiveSelection == region { return .selected }
        if hoveredRegion == region { return .hover }
        return .rest
    }

    private func regionLayer(
        region: OverlayRegionSelection,
        title: String,
        rect: NormalizedRect,
        strokeColor: Color,
        fillColor: Color,
        isDashed: Bool,
        isHatched: Bool,
        canvasSize: CGSize
    ) -> some View {
        let state = partState(for: region)
        let frameW = max(1, canvasSize.width)
        let frameH = max(1, canvasSize.height)
        let boxX = rect.x * frameW
        let boxY = rect.y * frameH
        let boxW = max(KitMetric.handleHitSize, rect.width * frameW)
        let boxH = max(KitMetric.handleHitSize, rect.height * frameH)
        let pixelRect = CropFilterBuilder.codedPixelRect(
            for: rect,
            codedWidth: codedWidth,
            codedHeight: codedHeight
        )

        return regionVisualBox(
            region: region,
            title: title,
            rect: rect,
            state: state,
            pixelRect: pixelRect,
            strokeColor: strokeColor,
            fillColor: fillColor,
            isDashed: isDashed,
            isHatched: isHatched,
            boxW: boxW,
            boxH: boxH,
            canvasSize: canvasSize
        )
        .frame(width: boxW, height: boxH)
        .position(x: boxX + boxW / 2.0, y: boxY + boxH / 2.0) // grid: ok normalized video region coordinates
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering {
                hoveredRegion = region
            } else if hoveredRegion == region {
                hoveredRegion = nil
            }
        }
        .gesture(moveGesture(for: region, currentRect: rect, canvasSize: canvasSize))
        .onTapGesture {
            selection = region
            isOverlayFocused = true
        }
        .modifier(
            OverlayRegionAccessibilityModifier(
                title: title,
                pixelRect: pixelRect,
                isSelected: effectiveSelection == region,
                canRemoveMask: {
                    if case .exclusionMask = region { return true }
                    return false
                }(),
                onNudge: { dx, dy in nudge(region: region, dxPixels: dx, dyPixels: dy) },
                onResize: { dw, dh in resizeRegion(region, dwPixels: dw, dhPixels: dh) },
                onToggleTopZone: onToggleTopZone,
                onAddExclusionMask: onAddExclusionMask,
                onRemoveExclusionMask: {
                    if case .exclusionMask(let id) = region {
                        onRemoveExclusionMask(id)
                    }
                }
            )
        )
    }

    private func regionVisualBox(
        region: OverlayRegionSelection,
        title: String,
        rect: NormalizedRect,
        state: KitPartState,
        pixelRect: PixelRect,
        strokeColor: Color,
        fillColor: Color,
        isDashed: Bool,
        isHatched: Bool,
        boxW: CGFloat,
        boxH: CGFloat,
        canvasSize: CGSize
    ) -> some View {
        let strokeWidth: CGFloat = (state == .rest || state == .disabled) ? 1.5 : 2.0
        let dashPattern: [CGFloat] = isDashed ? [6, 4] : (showStyleSampleHighlight && region == effectiveSelection ? [4, 3] : [])
        let showHandles = state == .hover || state == .selected || state == .dragging || state == .focused

        return ZStack(alignment: .topLeading) {
            Rectangle().fill(fillColor)

            if isHatched {
                DiagonalHatchPattern(color: strokeColor.opacity(differentiateWithoutColor ? 0.65 : 0.45))
                    .clipped()
                    .allowsHitTesting(false)
            }

            Rectangle()
                .stroke(strokeColor, style: StrokeStyle(lineWidth: strokeWidth, dash: dashPattern))

            if state == .focused {
                Rectangle()
                    .strokeBorder(Palette.accent, lineWidth: 2)
                    .padding(-Space.xs)
                    .allowsHitTesting(false)
            }

            scrimCaptionPill(
                title: title,
                pixelSummary: state == .dragging ? pixelRect.summary : nil,
                strokeColor: strokeColor
            )

            if showHandles {
                cornerHandlesOverlay(
                    region: region,
                    baseRect: rect,
                    color: strokeColor,
                    boxW: boxW,
                    boxH: boxH,
                    canvasSize: canvasSize
                )
            }
        }
    }

    private func scrimCaptionPill(
        title: String,
        pixelSummary: String?,
        strokeColor: Color
    ) -> some View {
        HStack(spacing: Space.xs) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(KitInk.scrimText)
                .lineLimit(1)
            if let pixelSummary {
                Text(pixelSummary)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(KitInk.scrimText.opacity(0.9))
                    .lineLimit(1)
            }
        }
        .fixedSize()
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xs)
        .background(KitInk.scrim, in: Capsule(style: .continuous))
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(strokeColor.opacity(0.85), lineWidth: 1)
        )
        .padding(Space.xs)
        .allowsHitTesting(false)
    }

    private func cornerHandlesOverlay(
        region: OverlayRegionSelection,
        baseRect: NormalizedRect,
        color: Color,
        boxW: CGFloat,
        boxH: CGFloat,
        canvasSize: CGSize
    ) -> some View {
        ZStack(alignment: .topLeading) {
            cornerHandle(.topLeft, region: region, baseRect: baseRect, color: color, canvasSize: canvasSize)
                .position(x: 0, y: 0) // grid: ok corner handle in normalized video space
            cornerHandle(.topRight, region: region, baseRect: baseRect, color: color, canvasSize: canvasSize)
                .position(x: boxW, y: 0) // grid: ok corner handle in normalized video space
            cornerHandle(.bottomLeft, region: region, baseRect: baseRect, color: color, canvasSize: canvasSize)
                .position(x: 0, y: boxH) // grid: ok corner handle in normalized video space
            cornerHandle(.bottomRight, region: region, baseRect: baseRect, color: color, canvasSize: canvasSize)
                .position(x: boxW, y: boxH) // grid: ok corner handle in normalized video space
        }
    }

    private func cornerHandle(
        _ corner: ResizeCorner,
        region: OverlayRegionSelection,
        baseRect: NormalizedRect,
        color: Color,
        canvasSize: CGSize
    ) -> some View {
        Rectangle()
            .fill(KitInk.handleFill)
            .frame(width: KitMetric.handleSize, height: KitMetric.handleSize)
            .overlay(Rectangle().strokeBorder(color, lineWidth: 2))
            .frame(width: KitMetric.handleHitSize, height: KitMetric.handleHitSize)
            .contentShape(Rectangle())
            .gesture(resizeGesture(for: region, corner: corner, currentRect: baseRect, canvasSize: canvasSize))
            .help("Drag corner to resize \(regionTitle(region))")
    }

    private func moveGesture(
        for region: OverlayRegionSelection,
        currentRect: NormalizedRect,
        canvasSize: CGSize
    ) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                if activeDragRegion != region {
                    selection = region
                    isOverlayFocused = true
                    activeDragRegion = region
                    activeDragStartRect = currentRect
                }
                let start = activeDragStartRect ?? currentRect
                let dx = Double(value.translation.width) / max(1.0, Double(canvasSize.width))
                let dy = Double(value.translation.height) / max(1.0, Double(canvasSize.height))
                liveDraftRect = start.moved(dx: dx, dy: dy)
            }
            .onEnded { value in
                let start = activeDragStartRect ?? currentRect
                let dx = Double(value.translation.width) / max(1.0, Double(canvasSize.width))
                let dy = Double(value.translation.height) / max(1.0, Double(canvasSize.height))
                let finalRect = start.moved(dx: dx, dy: dy)
                activeDragRegion = nil
                activeDragStartRect = nil
                liveDraftRect = nil
                commit(finalRect, for: region)
            }
    }

    private func resizeGesture(
        for region: OverlayRegionSelection,
        corner: ResizeCorner,
        currentRect: NormalizedRect,
        canvasSize: CGSize
    ) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                if activeDragRegion != region {
                    selection = region
                    isOverlayFocused = true
                    activeDragRegion = region
                    activeDragStartRect = currentRect
                }
                let start = activeDragStartRect ?? currentRect
                let dx = Double(value.translation.width) / max(1.0, Double(canvasSize.width))
                let dy = Double(value.translation.height) / max(1.0, Double(canvasSize.height))
                liveDraftRect = start.resized(corner: corner, dx: dx, dy: dy)
            }
            .onEnded { value in
                let start = activeDragStartRect ?? currentRect
                let dx = Double(value.translation.width) / max(1.0, Double(canvasSize.width))
                let dy = Double(value.translation.height) / max(1.0, Double(canvasSize.height))
                let finalRect = start.resized(corner: corner, dx: dx, dy: dy)
                activeDragRegion = nil
                activeDragStartRect = nil
                liveDraftRect = nil
                commit(finalRect, for: region)
            }
    }

    private func handleKeyPress(_ press: KeyPress) -> KeyPress.Result {
        if press.key == .tab {
            let regions = orderedRegions
            guard let idx = regions.firstIndex(of: effectiveSelection), regions.count > 1 else {
                return .ignored
            }
            let nextIdx = press.modifiers.contains(.shift)
                ? (idx - 1 + regions.count) % regions.count
                : (idx + 1) % regions.count
            selection = regions[nextIdx]
            return .handled
        }

        let stepPx = press.modifiers.contains(.shift) ? 16 : 4
        let isResize = press.modifiers.contains(.option)

        switch press.key {
        case .upArrow:
            isResize
                ? resizeRegion(effectiveSelection, dwPixels: 0, dhPixels: stepPx)
                : nudge(region: effectiveSelection, dxPixels: 0, dyPixels: -stepPx)
            return .handled
        case .downArrow:
            isResize
                ? resizeRegion(effectiveSelection, dwPixels: 0, dhPixels: -stepPx)
                : nudge(region: effectiveSelection, dxPixels: 0, dyPixels: stepPx)
            return .handled
        case .leftArrow:
            isResize
                ? resizeRegion(effectiveSelection, dwPixels: -stepPx, dhPixels: 0)
                : nudge(region: effectiveSelection, dxPixels: -stepPx, dyPixels: 0)
            return .handled
        case .rightArrow:
            isResize
                ? resizeRegion(effectiveSelection, dwPixels: stepPx, dhPixels: 0)
                : nudge(region: effectiveSelection, dxPixels: stepPx, dyPixels: 0)
            return .handled
        default:
            return .ignored
        }
    }

    private func nudge(region: OverlayRegionSelection, dxPixels: Int, dyPixels: Int) {
        let base = currentStoredRect(for: region)
        let dx = Double(dxPixels) / Double(max(1, codedWidth))
        let dy = Double(dyPixels) / Double(max(1, codedHeight))
        commit(base.moved(dx: dx, dy: dy), for: region)
    }

    private func resizeRegion(_ region: OverlayRegionSelection, dwPixels: Int, dhPixels: Int) {
        let base = currentStoredRect(for: region)
        let dw = Double(dwPixels) / Double(max(1, codedWidth))
        let dh = Double(dhPixels) / Double(max(1, codedHeight))
        commit(base.resized(dw: dw, dh: dh), for: region)
    }

    private func currentStoredRect(for region: OverlayRegionSelection) -> NormalizedRect {
        switch region {
        case .bottomZone:
            return bottomZone
        case .topZone:
            return topZone
        case .exclusionMask(let id):
            return exclusionMasks.first(where: { $0.id == id })?.rect ?? .defaultExclusionMask
        }
    }

    private func commit(_ rect: NormalizedRect, for region: OverlayRegionSelection) {
        let clamped = rect.clamped()
        switch region {
        case .bottomZone:
            onCommitBottomZone(clamped)
        case .topZone:
            onCommitTopZone(clamped)
        case .exclusionMask(let id):
            onCommitExclusionMask(id, clamped)
        }
    }

    private func regionTitle(_ region: OverlayRegionSelection) -> String {
        switch region {
        case .bottomZone: "Bottom Zone"
        case .topZone: "Top Zone"
        case .exclusionMask: "Exclusion Mask"
        }
    }
}

/// 45° diagonal hatch pattern giving Exclusion Masks an unmistakable non-color visual signature.
private struct DiagonalHatchPattern: View {
    let color: Color

    var body: some View {
        Canvas { ctx, size in
            let step = KitMetric.hatchSpacing
            var path = Path()
            let span = size.width + size.height
            var offset: CGFloat = -size.height
            while offset <= span {
                path.move(to: CGPoint(x: offset, y: 0))
                path.addLine(to: CGPoint(x: offset + size.height, y: size.height))
                offset += step
            }
            ctx.stroke(path, with: .color(color), lineWidth: 1)
        }
    }
}

private struct OverlayRegionAccessibilityModifier: ViewModifier {
    let title: String
    let pixelRect: PixelRect
    let isSelected: Bool
    let canRemoveMask: Bool
    let onNudge: (Int, Int) -> Void
    let onResize: (Int, Int) -> Void
    let onToggleTopZone: () -> Void
    let onAddExclusionMask: () -> Void
    let onRemoveExclusionMask: () -> Void

    func body(content: Content) -> some View {
        let base = content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(title) region")
            .accessibilityValue("\(pixelRect.width) by \(pixelRect.height) pixels at \(pixelRect.x), \(pixelRect.y)")
            .accessibilityAddTraits(isSelected ? [.isSelected] : [])
            .accessibilityAction(named: "Move Up") { onNudge(0, -8) }
            .accessibilityAction(named: "Move Down") { onNudge(0, 8) }
            .accessibilityAction(named: "Move Left") { onNudge(-8, 0) }
            .accessibilityAction(named: "Move Right") { onNudge(8, 0) }
            .accessibilityAction(named: "Widen") { onResize(16, 0) }
            .accessibilityAction(named: "Narrow") { onResize(-16, 0) }
            .accessibilityAction(named: "Increase Height") { onResize(0, 12) }
            .accessibilityAction(named: "Decrease Height") { onResize(0, -12) }
            .accessibilityAction(named: "Toggle Top Zone") { onToggleTopZone() }
            .accessibilityAction(named: "Add Exclusion Mask") { onAddExclusionMask() }

        if canRemoveMask {
            base.accessibilityAction(named: "Remove Exclusion Mask") { onRemoveExclusionMask() }
        } else {
            base
        }
    }
}
