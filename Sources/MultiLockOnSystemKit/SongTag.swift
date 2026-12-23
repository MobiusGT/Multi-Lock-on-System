import Foundation

// MARK: - 18d Opening, ending and karaoke tags

/// The song a line belongs to. A line is in the opening or in the ending, never in both.
public enum SongSection: String, CaseIterable, Codable, Hashable, Sendable {
    case none, op, ed

    /// `OP` and `ED`, as on their buttons. Empty for no song.
    public var shortTitle: String {
        switch self {
        case .none: ""
        case .op: "OP"
        case .ed: "ED"
        }
    }
}

/// The song tag of one line, made of two switches: the section, and whether the line is karaoke. Without karaoke, a line of
/// a song is its translation.
public struct SongTag: Codable, Equatable, Hashable, Sendable {
    public var section: SongSection
    public var isKaraoke: Bool

    public init(section: SongSection = .none, isKaraoke: Bool = false) {
        self.section = section
        self.isKaraoke = isKaraoke
    }

    /// A section that a newer version wrote reads as none.
    public init(sectionRaw: String?, isKaraoke: Bool?) {
        self.init(section: sectionRaw.flatMap(SongSection.init(rawValue:)) ?? .none, isKaraoke: isKaraoke ?? false)
    }

    public var isEmpty: Bool { section == .none && !isKaraoke }

    /// What the badge says, which is also the name of the style in `.ass`. Nil without a tag.
    public var label: String? {
        switch (section, isKaraoke) {
        case (.op, true): "Opening Karaoke"
        case (.op, false): "Opening Translation"
        case (.ed, true): "Ending Karaoke"
        case (.ed, false): "Ending Translation"
        case (.none, true): "Karaoke"
        case (.none, false): nil
        }
    }

    /// Puts the line in a section, or takes it out when it is in that one already.
    public mutating func toggle(_ section: SongSection) {
        self.section = self.section == section ? .none : section
    }
}
