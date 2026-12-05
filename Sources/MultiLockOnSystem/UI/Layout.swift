import CoreGraphics

/// Standard layout metrics on the 4 pt grid for windows, columns, sheets, and cards.
enum LayoutMetric {
    static let sidebarMin: CGFloat = 200
    static let sidebarIdeal: CGFloat = 220
    static let sidebarMax: CGFloat = 240

    static let inspectorMin: CGFloat = 240
    static let inspectorIdeal: CGFloat = 280
    static let inspectorMax: CGFloat = 340

    static let settingsWidth: CGFloat = 520
    static let settingsMaxHeight: CGFloat = 640

    static let windowMinWidth: CGFloat = 880
    static let windowMinHeight: CGFloat = 560
    static let windowDefaultWidth: CGFloat = 1160
    static let windowDefaultHeight: CGFloat = 760

    static let sheetCompact: CGFloat = 360
    static let sheetRegular: CGFloat = 480
    static let sheetWide: CGFloat = 640

    static let previewWellHeight: CGFloat = 152
    static let previewSidebarWidth: CGFloat = 128
    static let videoCanvasMaxHeight: CGFloat = 312
    static let styleSampleThumbWidth: CGFloat = 200
    static let styleSampleThumbHeight: CGFloat = 44
    static let styleSamplePopoverWidth: CGFloat = 420
    static let presetListWidth: CGFloat = 256
    static let glossaryCategoryWidth: CGFloat = 120
    static let logViewerHeight: CGFloat = 160
    static let iconPreviewSize: CGFloat = 64
}
