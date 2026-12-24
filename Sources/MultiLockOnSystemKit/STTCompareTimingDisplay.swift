import Foundation

/// 18o: whether STT Compare shows and edits the times of a line as time codes or as frame numbers.
public enum STTCompareTimingDisplay: String, CaseIterable, Identifiable, Sendable {
    case time
    case frames

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .time: "Time"
        case .frames: "Frames"
        }
    }

    public static let defaultsKey = "sttCompare.timingDisplay"

    /// The saved choice. A nil store keeps tests, snapshots and the self-test on **Time**.
    public static func load(from defaults: UserDefaults?) -> Self {
        defaults?.string(forKey: defaultsKey).flatMap(Self.init) ?? .time
    }

    public func save(to defaults: UserDefaults?) { defaults?.set(rawValue, forKey: Self.defaultsKey) }
}
