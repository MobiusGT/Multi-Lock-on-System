import AppKit
import SwiftUI

extension View {
    /// Opens the window with nothing focused: no focus ring and no text
    /// cursor until you click or press Tab. Shortcuts of disabled menu items stay silent there, see `QuietKeys`.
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

/// An empty view that reaches its host NSWindow to clear initial focus calmly.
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
            QuietKeys.shared.leaveShortcuts(to: window)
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

        /// AppKit asks the views of the key window, SwiftUI's shortcuts first, and only then the menu bar.
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if super.performKeyEquivalent(with: event) { return true }
            // Never swallow ⌘Z / ⇧⌘Z inside a modal sheet when an active sheet or parent undo manager can handle it.
            if window?.sheetParent != nil, SheetUndoRouter.canHandle(event: event, in: window) {
                return false
            }
            return window?.ignoresShortcut(event, in: NSApp.mainMenu) == true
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

/// Room the close, minimize and full-screen buttons take in the top corner of a window. Zero in full screen,
/// where macOS hides them.
struct WindowControlsArea: Equatable {
    /// From the window's leading edge to the end of the last button.
    var width: CGFloat = 0
    /// A row of this height at the top of the window is centered on the buttons.
    var rowHeight: CGFloat = 0
}

/// Measures the real buttons, so a bar that shares their row stays aligned in every window size and macOS version.
struct WindowControlsReader: NSViewRepresentable {
    let onChange: (WindowControlsArea) -> Void

    func makeNSView(context: Context) -> Host { Host() }

    func updateNSView(_ view: Host, context: Context) { view.onChange = onChange }

    static func dismantleNSView(_ view: Host, coordinator: ()) { view.onChange = nil }

    final class Host: NSView {
        var onChange: ((WindowControlsArea) -> Void)?
        private var last: WindowControlsArea?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self)
            last = nil
            guard let window else { return }
            for name in [NSWindow.didResizeNotification, NSWindow.didEnterFullScreenNotification,
                         NSWindow.didExitFullScreenNotification, NSWindow.didBecomeKeyNotification] {
                center.addObserver(self, selector: #selector(measure), name: name, object: window)
            }
            // Hiding the toolbar moves the buttons after this view appears.
            var moved: NSView? = window.standardWindowButton(.zoomButton)
            for _ in 0..<3 {
                guard let view = moved else { break }
                center.addObserver(self, selector: #selector(measure), name: NSView.frameDidChangeNotification, object: view)
                moved = view.superview
            }
            measure()
        }

        override func layout() {
            super.layout()
            measure()
        }

        @objc private func measure() {
            guard let window else { return }
            var area = WindowControlsArea()
            if !window.styleMask.contains(.fullScreen), let button = window.standardWindowButton(.zoomButton), !button.isHidden {
                let frame = button.convert(button.bounds, to: nil)
                area = WindowControlsArea(width: frame.maxX, rowHeight: (window.frame.height - frame.midY) * 2)
            }
            guard area != last else { return }
            last = area
            // Never changes view state in the middle of a layout pass. The run loop delivers it at once, where a task
            // could wait behind playback.
            RunLoop.main.perform(inModes: [.common]) { [weak self] in
                MainActor.assumeIsolated { self?.onChange?(area) }
            }
        }
    }
}
