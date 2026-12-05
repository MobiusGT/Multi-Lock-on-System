import Foundation

/// Controls when the Dock icon switches between the dark green standby icon
/// and the orange/yellow/red active lock-on icon.
public enum DockIconMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case activeWhileRunning
    case activeDuringExtraction
    case alwaysStandby

    public static let defaultMode: DockIconMode = .activeWhileRunning

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .activeWhileRunning:
            "Active While Running"
        case .activeDuringExtraction:
            "Active During Extraction Only"
        case .alwaysStandby:
            "Always Standby"
        }
    }

    public var summary: String {
        switch self {
        case .activeWhileRunning:
            "Dark green standby when closed; switches to orange/yellow/red lock-on while the app is open."
        case .activeDuringExtraction:
            "Stays dark green while idle; switches to orange/yellow/red lock-on only while a job is extracting."
        case .alwaysStandby:
            "Always keeps the dark green standby icon in the Dock."
        }
    }
}

public enum DockIconState: String, Equatable, Sendable {
    case standby
    case active
}

/// Pure policy resolving whether the Dock should display the standby or active icon.
public enum DockIconPolicy: Sendable {
    public static func resolvedState(
        mode: DockIconMode,
        isAppRunning: Bool,
        isExtracting: Bool
    ) -> DockIconState {
        guard isAppRunning else { return .standby }
        switch mode {
        case .activeWhileRunning:
            return .active
        case .activeDuringExtraction:
            return isExtracting ? .active : .standby
        case .alwaysStandby:
            return .standby
        }
    }
}
