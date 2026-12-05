import AppKit
import MultiLockOnSystemKit
import Observation

/// Manages dynamic Dock icon switching between the bundled dark green standby
/// Liquid Glass icon (`NSApp.applicationIconImage = nil`) and the masked
/// orange/yellow/red active lock-on Dock icon (`AppIconActiveDock.png`).
@Observable
final class AppIconController {
    static let shared = AppIconController()

    private static let modeDefaultsKey = "appearance.dockIconMode"

    var mode: DockIconMode {
        didSet {
            if !Store.isOverridden {
                UserDefaults.standard.set(mode.rawValue, forKey: Self.modeDefaultsKey)
            }
            applyCurrentIcon()
        }
    }

    var isExtracting: Bool = false {
        didSet { applyCurrentIcon() }
    }

    private(set) var isAppRunning: Bool = true
    private(set) var activeState: DockIconState = .standby

    @ObservationIgnored
    lazy var activeDockImage: NSImage? = loadBundledIcon(
        primaryName: "AppIconActiveDock",
        primaryExtension: "png",
        fallbackName: "AppIconActiveDock",
        fallbackExtension: "icns"
    )

    @ObservationIgnored
    lazy var standbyPreviewImage: NSImage? = loadBundledIcon(
        primaryName: "AppIconStandbyPreview",
        primaryExtension: "png",
        fallbackName: "AppIcon",
        fallbackExtension: "icns"
    )

    private init() {
        let stored = UserDefaults.standard.string(forKey: Self.modeDefaultsKey)
        self.mode = stored.flatMap(DockIconMode.init(rawValue:)) ?? DockIconMode.defaultMode
    }

    var resolvedState: DockIconState {
        DockIconPolicy.resolvedState(
            mode: mode,
            isAppRunning: isAppRunning,
            isExtracting: isExtracting
        )
    }

    func setMode(_ newMode: DockIconMode, undoManager: UndoManager?) {
        let previous = mode
        guard previous != newMode else { return }
        mode = newMode
        undoManager?.registerUndo(withTarget: self) { controller in
            controller.setMode(previous, undoManager: undoManager)
        }
        undoManager?.setActionName("Change Dock Icon Mode")
    }

    /// Applies the active or standby icon to NSApplication according to current state.
    func applyCurrentIcon() {
        let target = resolvedState
        activeState = target
        guard NSApp != nil else { return }
        switch target {
        case .active:
            if let image = activeDockImage {
                NSApp.applicationIconImage = image
            } else {
                NSApp.applicationIconImage = nil
            }
        case .standby:
            NSApp.applicationIconImage = nil
        }
    }

    /// Always resets NSApp.applicationIconImage to nil on termination so macOS
    /// cleanly restores the dark green standby Liquid Glass icon in the Dock.
    func resetForTermination() {
        isAppRunning = false
        activeState = .standby
        if NSApp != nil {
            NSApp.applicationIconImage = nil
        }
    }

    private func loadBundledIcon(
        primaryName: String,
        primaryExtension: String,
        fallbackName: String,
        fallbackExtension: String
    ) -> NSImage? {
        if let url = Bundle.main.url(forResource: primaryName, withExtension: primaryExtension),
           let image = NSImage(contentsOf: url) {
            return image
        }
        if let url = Bundle.main.url(forResource: fallbackName, withExtension: fallbackExtension),
           let image = NSImage(contentsOf: url) {
            return image
        }
        return nil
    }
}
