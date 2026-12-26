import AppKit
import SwiftUI

// MARK: - 20n-QA2 A click outside closes the sheet

extension View {
    /// Closes the sheet that this is part of when someone clicks the window behind it, as a popover does it.
    func closesOnClickAway(_ close: @escaping @MainActor () -> Void) -> some View { background { SheetClickAwayMonitor(close: close) } }
}

/// Watches the window behind a sheet for clicks for as long as the sheet is there.
struct SheetClickAwayMonitor: NSViewRepresentable {
    let close: @MainActor () -> Void

    func makeNSView(context: Context) -> Host { Host() }

    func updateNSView(_ view: Host, context: Context) { view.close = close }

    static func dismantleNSView(_ view: Host, coordinator: ()) { view.stop() }

    /// What a press of the mouse does.
    nonisolated enum Answer: Equatable, Sendable {
        case ignore
        /// The press ends here, so it selects nothing in the window behind the sheet.
        case close
        /// The title bar can still move the window.
        case closeAndPass
    }

    /// - Parameters:
    ///   - point: Where the press is in the window behind the sheet, from its lower left corner.
    ///   - content: The part of that window below its title bar.
    ///   - isBehind: The press is on that window and not on the sheet or on any other window.
    ///   - isCovered: Another sheet or a popover is open over this sheet. The press is for that one.
    nonisolated static func answer(point: CGPoint, window: CGSize, content: CGRect, isBehind: Bool, isCovered: Bool) -> Answer {
        // The edges of a window resize it.
        guard isBehind, !isCovered, CGRect(origin: .zero, size: window).insetBy(dx: 4, dy: 4).contains(point) else { return .ignore }
        return content.contains(point) ? .close : .closeAndPass
    }

    final class Host: NSView {
        var close: @MainActor () -> Void = {}
        /// The window behind the sheet. A test puts its own here.
        var behind: NSWindow?
        private var token: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            token = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                let number = event.windowNumber, point = event.locationInWindow
                return MainActor.assumeIsolated { self?.takes(windowNumber: number, point: point) == true } ? nil : event
            }
        }

        /// Whether the press ends here.
        func takes(windowNumber: Int, point: CGPoint) -> Bool {
            guard let sheet = window, let parent = behind ?? sheet.sheetParent else { return false }
            let answer = SheetClickAwayMonitor.answer(
                point: point, window: parent.frame.size, content: parent.contentLayoutRect, isBehind: windowNumber == parent.windowNumber,
                isCovered: sheet.attachedSheet != nil || sheet.childWindows?.contains(where: \.isVisible) == true
            )
            guard answer != .ignore else { return false }
            // A text box hands over what is typed in it when it loses the focus.
            sheet.makeFirstResponder(nil)
            close()
            return answer == .close
        }

        func stop() {
            if let token { NSEvent.removeMonitor(token) }
            token = nil
        }
    }
}
