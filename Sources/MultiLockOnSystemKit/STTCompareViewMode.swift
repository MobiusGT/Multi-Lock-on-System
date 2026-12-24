import Foundation

/// 18m: how STT Compare shows its lines. One picker replaces **List | Gallery** and **4-Layer Cards | Compact Split Table**.
public enum STTCompareViewMode: String, CaseIterable, Identifiable, Sendable {
    /// Every line as a card with four layers.
    case detailed
    /// Every line as two rows of a table.
    case compact
    /// One large frame with its line, above a filmstrip.
    case gallery
    /// The video, the waveform with an editor, and a dense list, like Aegisub.
    case classic

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .detailed: "Detailed"
        case .compact: "Compact"
        case .gallery: "Gallery"
        case .classic: "Classic"
        }
    }

    public var help: String {
        switch self {
        case .detailed: "Detailed — 4-Layer Cards"
        case .compact: "Compact — Split Table"
        case .gallery: "Gallery — Frame Filmstrip"
        case .classic: "Classic — Video, Waveform & List"
        }
    }

    /// 18q: the segment of the picker. Gallery has the symbol that Finder has for it.
    public var symbol: String {
        switch self {
        case .detailed: "rectangle.grid.1x2"
        case .compact: "tablecells"
        case .gallery: "squares.below.rectangle"
        case .classic: "uiwindow.split.2x1"
        }
    }

    /// Whether every line has a row that can be scrolled to.
    public var hasRows: Bool { self != .gallery }
    /// Whether the video waits at the active line, with an editor beside it.
    public var showsVideo: Bool { self == .gallery || self == .classic }
}

// MARK: - The saved choice

extension STTCompareViewMode {
    public static let defaultsKey = "sttCompare.viewMode"
    /// What the two pickers before 18m would have been saved as.
    static let legacyViewKey = "sttCompareMode"
    static let legacyLayoutKey = "sttCompareLayout"

    /// The mode that shows what the two old pickers did: `list` or `gallery`, and `cards` or `split_table`. Anything unknown is
    /// **Detailed**, which is what STT Compare opened with.
    public init(legacyView: String?, legacyLayout: String?) {
        switch (legacyView, legacyLayout) {
        case ("gallery", _): self = .gallery
        case ("list", "split_table"), ("list", "splitTable"), ("list", "table"): self = .compact
        case (nil, "split_table"), (nil, "splitTable"), (nil, "table"): self = .compact
        default: self = .detailed
        }
    }

    /// The saved mode. Without one, the choices of the old pickers count once and are then replaced by the new one. A nil store
    /// keeps tests, snapshots and the self-test on the default.
    public static func load(from defaults: UserDefaults?) -> Self {
        guard let defaults else { return .detailed }
        if let raw = defaults.string(forKey: defaultsKey) { return Self(rawValue: raw) ?? .detailed }
        let view = defaults.string(forKey: legacyViewKey), layout = defaults.string(forKey: legacyLayoutKey)
        let mode = Self(legacyView: view, legacyLayout: layout)
        guard view != nil || layout != nil else { return mode }
        mode.save(to: defaults)
        return mode
    }

    public func save(to defaults: UserDefaults?) {
        guard let defaults else { return }
        defaults.set(rawValue, forKey: Self.defaultsKey)
        defaults.removeObject(forKey: Self.legacyViewKey)
        defaults.removeObject(forKey: Self.legacyLayoutKey)
    }
}
