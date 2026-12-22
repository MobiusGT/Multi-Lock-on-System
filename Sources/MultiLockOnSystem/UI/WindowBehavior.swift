import AppKit
import SwiftUI

extension View {
    /// Opens the window with nothing focused: no focus ring and no text
    /// cursor until you click or press Tab.
    func noInitialFocus() -> some View {
        background(WindowHook())
    }

    /// Sizes a Form, List, or ScrollView to its content, up to `max` points.
    /// Settings tabs grow to fit and scroll only when content exceeds `max`.
    func fitsContent(max: CGFloat = LayoutMetric.settingsMaxHeight) -> some View {
        modifier(FitsContent(max: max))
    }
}

private struct FitsContent: ViewModifier {
    var max: CGFloat
    @State private var height: CGFloat?

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentSize.height.rounded(.up)
            } action: { _, new in
                if abs(new - (height ?? 0)) >= 1 { height = new }
            }
            .frame(height: height.map { min($0, max) })
            .scrollBounceBehavior(.basedOnSize)
    }
}

/// A zero-size view that reaches its host NSWindow to clear initial focus calmly.
private struct WindowHook: NSViewRepresentable {
    func makeNSView(context: Context) -> Probe {
        Probe()
    }

    func updateNSView(_ probe: Probe, context: Context) {}

    final class Probe: NSView {
        private var reopened = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            NotificationCenter.default.removeObserver(self)
            clear(window)
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(willClose),
                name: NSWindow.willCloseNotification,
                object: window
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(didBecomeKey),
                name: NSWindow.didBecomeKeyNotification,
                object: window
            )
        }

        @objc private func willClose(_ note: Notification) {
            reopened = true
        }

        @objc private func didBecomeKey(_ note: Notification) {
            guard reopened, let window else { return }
            reopened = false
            clear(window)
        }

        private func clear(_ window: NSWindow) {
            DispatchQueue.main.async { window.makeFirstResponder(nil) }
        }
    }
}

/// Hides the window's toolbar and keeps its title bar buttons, which `toolbarVisibility` would hide too.
struct WindowToolbarHider: NSViewRepresentable {
    let isHidden: Bool

    func makeNSView(context: Context) -> Host { Host() }
    func updateNSView(_ view: Host, context: Context) { view.isToolbarHidden = isHidden }
    static func dismantleNSView(_ view: Host, coordinator: ()) { view.isToolbarHidden = false }

    final class Host: NSView {
        var isToolbarHidden = false {
            didSet { if isToolbarHidden != oldValue { apply() } }
        }

        private func apply() {
            window?.toolbar?.isVisible = !isToolbarHidden
            // The page underneath would still paint its title bar across the view that replaces it.
            window?.titlebarAppearsTransparent = isToolbarHidden
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if isToolbarHidden { apply() }
        }
    }
}
