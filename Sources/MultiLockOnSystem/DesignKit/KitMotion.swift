import SwiftUI

enum KitMotion {
    case snappy  // Toggles, badges and pills
    case smooth  // Disclosures, inspectors and glass morphs
    case gentle  // HUD and progress reveals

    private static let isSnapshotMode: Bool = {
        let environment = ProcessInfo.processInfo.environment
        let flag = environment["MLOS_SNAPSHOT_MODE"]?.lowercased() ?? ""
        return ["1", "true", "yes", "on"].contains(flag) || environment["APP_SNAPSHOT"]?.isEmpty == false
    }()

    func animation(reduceMotion: Bool) -> Animation? {
        guard !Self.isSnapshotMode, !reduceMotion else { return nil }
        switch self {
        case .snappy: return .snappy(duration: 0.30)
        case .smooth: return .smooth(duration: 0.36)
        case .gentle: return .smooth(duration: 0.40)
        }
    }
}

extension View {
    /// Apply to the stable parent of a transition. Spatial changes settle instantly
    /// under Reduce Motion, including glass morphs initiated by an ancestor.
    func kitMotion<Value: Equatable>(_ preset: KitMotion, value: Value) -> some View {
        modifier(KitMotionModifier(preset: preset, value: value))
    }
}

private struct KitMotionModifier<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let preset: KitMotion
    let value: Value

    func body(content: Content) -> some View {
        let animation = preset.animation(reduceMotion: reduceMotion)
        content
            .animation(animation, value: value)
            .transaction { transaction in
                if animation == nil {
                    transaction.animation = nil
                    transaction.disablesAnimations = true
                }
            }
    }
}
