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

    /// One press on a region. The start rectangle never changes, so each update is measured from mouse-down.
    private struct ActiveDrag: Equatable {
        let region: OverlayRegionSelection
        let part: CaptureZoneHitTester.Part
        let startRect: NormalizedRect
        var liveRect: NormalizedRect
        var hasMoved = false
    }

    private static let canvasSpace = "captureZoneCanvas"
    /// Pointer travel that turns a click into a drag.
    private static let dragThreshold: CGFloat = 2

    @State private var hovered: CaptureZoneHitTester.Hit? = nil
    /// Live geometry stays in the view until release. The preset is written once, in `.onEnded`.
    @State private var activeDrag: ActiveDrag? = nil
    @GestureState private var isPressing = false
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
            .allowsHitTesting(false)
            .overlay {
                pointerLayer(canvasSize: size)
            }
            .coordinateSpace(.named(Self.canvasSpace))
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
        if let activeDrag, activeDrag.region == region {
            return activeDrag.liveRect
        }
        return fallback.clamped()
    }

    /// Region box in canvas points. Drawing and hit testing share it.
    private func boxFrame(for rect: NormalizedRect, canvasSize: CGSize) -> CGRect {
        let width = max(1, canvasSize.width)
        let height = max(1, canvasSize.height)
        return CGRect(
            x: rect.x * width,
            y: rect.y * height,
            width: max(KitMetric.handleHitSize, rect.width * width),
            height: max(KitMetric.handleHitSize, rect.height * height)
        )
    }

    private func hit(at point: CGPoint, canvasSize: CGSize) -> CaptureZoneHitTester.Hit? {
        CaptureZoneHitTester.hit(
            at: point,
            frames: regionFrames(canvasSize: canvasSize),
            selected: orderedRegions.firstIndex(of: effectiveSelection),
            handleSize: KitMetric.handleHitSize
        )
    }

    private func regionFrames(canvasSize: CGSize) -> [CGRect] {
        orderedRegions.map {
            boxFrame(for: displayedRect(for: $0, fallback: currentStoredRect(for: $0)), canvasSize: canvasSize)
        }
    }

    /// The only view that takes pointer input. Its shape is limited to the boxes and handle pads, so clicks
    /// elsewhere still reach the frame stage below.
    private func pointerLayer(canvasSize: CGSize) -> some View {
        Color.clear
            .contentShape(RegionHitShape(frames: regionFrames(canvasSize: canvasSize), pad: KitMetric.handleHitSize / 2))
            .onContinuousHover(coordinateSpace: .named(Self.canvasSpace)) { phase in
                let next: CaptureZoneHitTester.Hit? = switch phase {
                case .active(let point): hit(at: point, canvasSize: canvasSize)
                case .ended: nil
                }
                if hovered != next { hovered = next }
            }
            .gesture(regionGesture(canvasSize: canvasSize))
            .onChange(of: isPressing) { _, pressing in
                // A cancelled gesture never calls `.onEnded`. Drop its draft without saving.
                if !pressing { activeDrag = nil }
            }
            .pointerStyle(pointerStyle)
            .help(pointerHelp)
            .accessibilityHidden(true)
    }

    private var pointerStyle: PointerStyle? {
        guard let part = activeDrag?.part ?? hovered?.part else { return nil }
        return switch part {
        case .body: activeDrag == nil ? .grabIdle : .grabActive
        case .corner(.topLeft): .frameResize(position: .topLeading)
        case .corner(.topRight): .frameResize(position: .topTrailing)
        case .corner(.bottomLeft): .frameResize(position: .bottomLeading)
        case .corner(.bottomRight): .frameResize(position: .bottomTrailing)
        }
    }

    private var pointerHelp: String {
        guard let hovered, orderedRegions.indices.contains(hovered.index) else { return "" }
        let title = regionTitle(orderedRegions[hovered.index])
        return hovered.part == .body ? "Drag to move \(title)" : "Drag corner to resize \(title)"
    }

    /// One gesture in the fixed canvas space moves or resizes whichever region is under the pointer at mouse-down.
    private func regionGesture(canvasSize: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.canvasSpace))
            .updating($isPressing) { _, pressing, _ in pressing = true }
            .onChanged { value in
                if activeDrag == nil {
                    guard let hit = hit(at: value.startLocation, canvasSize: canvasSize) else { return }
                    let region = orderedRegions[hit.index]
                    let start = currentStoredRect(for: region).clamped()
                    selection = region
                    isOverlayFocused = true
                    activeDrag = ActiveDrag(region: region, part: hit.part, startRect: start, liveRect: start)
                }
                guard var drag = activeDrag else { return }
                let travel = value.translation
                if !drag.hasMoved {
                    guard hypot(travel.width, travel.height) >= Self.dragThreshold else { return }
                    drag.hasMoved = true
                }
                drag.liveRect = CaptureZoneHitTester.rect(
                    from: drag.startRect, part: drag.part, translation: travel, canvas: canvasSize
                )
                if drag != activeDrag { activeDrag = drag }
            }
            .onEnded { value in
                guard let drag = activeDrag else { return }
                activeDrag = nil
                guard drag.hasMoved else { return }
                commit(
                    CaptureZoneHitTester.rect(
                        from: drag.startRect, part: drag.part, translation: value.translation, canvas: canvasSize
                    ),
                    for: drag.region
                )
            }
    }

    private func partState(for region: OverlayRegionSelection) -> KitPartState {
        if let forcedState {
            if region == .bottomZone {
                return forcedState
            }
            return forcedState == .disabled ? .disabled : .rest
        }
        if effectiveDisabled { return .disabled }
        if let activeDrag, activeDrag.region == region, activeDrag.hasMoved { return .dragging }
        if isOverlayFocused && effectiveSelection == region { return .focused }
        if effectiveSelection == region { return .selected }
        if let hovered, orderedRegions.indices.contains(hovered.index), orderedRegions[hovered.index] == region { return .hover }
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
        let box = boxFrame(for: rect, canvasSize: canvasSize)
        let pixelRect = CropFilterBuilder.codedPixelRect(
            for: rect,
            codedWidth: codedWidth,
            codedHeight: codedHeight
        )

        return regionVisualBox(
            region: region,
            title: title,
            state: state,
            pixelRect: pixelRect,
            strokeColor: strokeColor,
            fillColor: fillColor,
            isDashed: isDashed,
            isHatched: isHatched,
            boxW: box.width,
            boxH: box.height
        )
        .frame(width: box.width, height: box.height)
        // Accessibility goes before `.position`, which would stretch the element over the whole canvas.
        .modifier(
            OverlayRegionAccessibilityModifier(
                title: title,
                pixelRect: pixelRect,
                isSelected: effectiveSelection == region,
                canRemoveMask: {
                    if case .exclusionMask = region { return true }
                    return false
                }(),
                onSelect: {
                    selection = region
                    isOverlayFocused = true
                },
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
        .position(x: box.midX, y: box.midY) // grid: ok normalized video region coordinates
    }

    private func regionVisualBox(
        region: OverlayRegionSelection,
        title: String,
        state: KitPartState,
        pixelRect: PixelRect,
        strokeColor: Color,
        fillColor: Color,
        isDashed: Bool,
        isHatched: Bool,
        boxW: CGFloat,
        boxH: CGFloat
    ) -> some View {
        let strokeWidth: CGFloat = (state == .rest || state == .disabled) ? 1.5 : 2.0
        let dashPattern: [CGFloat] = isDashed ? [6, 4] : (showStyleSampleHighlight && region == effectiveSelection ? [4, 3] : [])
        let showHandles = state == .hover || state == .selected || state == .dragging || state == .focused

        return ZStack(alignment: .topLeading) {
            Rectangle().fill(fillColor)

            if isHatched {
                DiagonalHatchPattern(color: strokeColor.opacity(differentiateWithoutColor ? 0.65 : 0.45))
                    .clipped()
            }

            Rectangle()
                .stroke(strokeColor, style: StrokeStyle(lineWidth: strokeWidth, dash: dashPattern))

            if state == .focused {
                Rectangle()
                    .strokeBorder(Palette.accent, lineWidth: 2)
                    .padding(-Space.xs)
            }

            scrimCaptionPill(
                title: title,
                pixelSummary: state == .dragging ? pixelRect.summary : nil,
                strokeColor: strokeColor
            )

            if showHandles {
                cornerHandlesOverlay(color: strokeColor, boxW: boxW, boxH: boxH)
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
    }

    private func cornerHandlesOverlay(color: Color, boxW: CGFloat, boxH: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            cornerHandle(color: color)
                .position(x: 0, y: 0) // grid: ok corner handle in normalized video space
            cornerHandle(color: color)
                .position(x: boxW, y: 0) // grid: ok corner handle in normalized video space
            cornerHandle(color: color)
                .position(x: 0, y: boxH) // grid: ok corner handle in normalized video space
            cornerHandle(color: color)
                .position(x: boxW, y: boxH) // grid: ok corner handle in normalized video space
        }
    }

    private func cornerHandle(color: Color) -> some View {
        Rectangle()
            .fill(KitInk.handleFill)
            .frame(width: KitMetric.handleSize, height: KitMetric.handleSize)
            .overlay(Rectangle().strokeBorder(color, lineWidth: 2))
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

/// Union of every region box and its corner handle pads.
private nonisolated struct RegionHitShape: Shape {
    let frames: [CGRect]
    let pad: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for frame in frames {
            path.addRect(frame)
            for corner in [
                CGPoint(x: frame.minX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.minY),
                CGPoint(x: frame.minX, y: frame.maxY), CGPoint(x: frame.maxX, y: frame.maxY),
            ] {
                path.addRect(CGRect(x: corner.x - pad, y: corner.y - pad, width: pad * 2, height: pad * 2))
            }
        }
        return path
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
    let onSelect: () -> Void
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
            .accessibilityAction { onSelect() }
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
