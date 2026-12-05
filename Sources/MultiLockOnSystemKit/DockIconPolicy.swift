import Foundation

public enum DockIconState: String, Equatable, Sendable {
    case standby
    case active
}

/// Pure policy resolving the Dock icon state:
/// Dark green standby when closed or open/idle; orange/yellow/red active lock-on
/// strictly while an extraction job is actively running.
public enum DockIconPolicy: Sendable {
    public static func resolvedState(
        isAppRunning: Bool,
        isExtracting: Bool
    ) -> DockIconState {
        guard isAppRunning, isExtracting else { return .standby }
        return .active
    }
}
