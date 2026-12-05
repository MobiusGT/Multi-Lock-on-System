import CoreGraphics

/// Corner radius tokens shared across all views and DesignKit parts.
/// Keep inner radii concentric: inner = max(outer - padding, Radius.xs).
enum Radius {
    static let xs: CGFloat = 6
    static let sm: CGFloat = 8
    static let row: CGFloat = 10
    static let md: CGFloat = 12
    static let lg: CGFloat = 18
    static let xl: CGFloat = 26
}
