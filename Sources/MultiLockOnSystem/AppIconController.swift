import AppKit
import MultiLockOnSystemKit
import Observation

/// Manages automatic Dock icon switching:
/// - Closed or idle -> bundled dark green standby Liquid Glass icon (`NSApp.applicationIconImage = nil`)
/// - Active extraction running -> masked orange/yellow/red lock-on icon (`AppIconActiveDock.png`)
@Observable
final class AppIconController {
    static let shared = AppIconController()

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

    private init() {}

    var resolvedState: DockIconState {
        DockIconPolicy.resolvedState(
            isAppRunning: isAppRunning,
            isExtracting: isExtracting
        )
    }

    func applyCurrentIcon() {
        let target = resolvedState
        activeState = target
        guard NSApp != nil else { return }
        switch target {
        case .active:
            NSApp.applicationIconImage = activeDockImage
        case .standby:
            NSApp.applicationIconImage = nil
        }
    }

    /// Always clears the runtime Dock override on termination so macOS cleanly
    /// displays the bundled dark green standby Liquid Glass icon.
    func resetForTermination() {
        isAppRunning = false
        isExtracting = false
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
