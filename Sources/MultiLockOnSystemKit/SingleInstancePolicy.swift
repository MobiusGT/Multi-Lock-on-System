import Foundation

/// 18k: decides whether a launch goes on or hands over to the copy of the app that already runs, so the Dock never shows
/// two. Test runs and launches without a window always go on.
public enum SingleInstancePolicy {
    public enum LaunchKind: Equatable, Sendable {
        /// Someone opened the app: Finder, the Dock, Spotlight, `open` or the executable itself.
        case interactive
        /// A test run with a store or a bundle ID of its own.
        case isolated
        /// macOS started the app without a window, for example for a Shortcuts action.
        case automation
    }

    /// A running copy of the app, as `NSRunningApplication` describes it.
    public struct Instance: Equatable, Sendable {
        public let processID: Int32
        public let launchDate: Date?
        /// It has a Dock icon. A copy that macOS started for a Shortcuts action has none.
        public let isRegular: Bool
        public let isTerminated: Bool

        public init(processID: Int32, launchDate: Date?, isRegular: Bool = true, isTerminated: Bool = false) {
            self.processID = processID
            self.launchDate = launchDate
            self.isRegular = isRegular
            self.isTerminated = isTerminated
        }
    }

    /// `tools/isolated-app.zsh` sets this to `1`.
    public static let isolationKey = "MLS_ISOLATED_INSTANCE"

    public static func launchKind(
        environment: [String: String], arguments: [String], isRegularApp: Bool
    ) -> LaunchKind {
        let isSet = { (key: String) in !(environment[key] ?? "").isEmpty }
        if environment[isolationKey] == "1" || isSet("APP_STORE") || isSet("APP_SNAPSHOT")
            || arguments.contains("--selftest") || arguments.contains("--benchmark-24m") {
            return .isolated
        }
        return isRegularApp ? .interactive : .automation
    }

    /// The copy that a launch hands over to, or nil when it goes on. Of two copies that start together, the older one stays.
    public static func instanceToActivate(for kind: LaunchKind, current: Instance, running: [Instance]) -> Instance? {
        guard kind == .interactive else { return nil }
        return running
            .filter { $0.processID != current.processID && $0.isRegular && !$0.isTerminated && isOlder($0, than: current) }
            .min { isOlder($0, than: $1) }
    }

    private static func isOlder(_ one: Instance, than other: Instance) -> Bool {
        // A process that runs the executable itself can lack a launch date. It was there first.
        let first = one.launchDate ?? .distantPast
        let second = other.launchDate ?? .distantPast
        return first == second ? one.processID < other.processID : first < second
    }
}
