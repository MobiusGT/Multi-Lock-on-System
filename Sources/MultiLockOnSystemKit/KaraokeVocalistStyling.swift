import Foundation

// MARK: - 19j Several vocalists in one song

/// What a vocalist does in a song.
public enum KaraokeVocalistRole: String, CaseIterable, Codable, Sendable {
    case lead, duet, backing
    /// Everyone together.
    case chorus

    public var title: String {
        switch self {
        case .lead: "Lead"
        case .duet: "Duet"
        case .backing: "Backing"
        case .chorus: "Chorus"
        }
    }
}

/// A sign in front of the lines of a vocalist, for people who can't tell the colors apart.
public enum KaraokeVocalistSymbol: String, CaseIterable, Codable, Sendable {
    case diamond, heart, spade, club, circle, triangle

    public var text: String {
        switch self {
        case .diamond: "♦"
        case .heart: "♥"
        case .spade: "♠"
        case .club: "♣"
        case .circle: "●"
        case .triangle: "▲"
        }
    }
}

/// How one vocalist of a song looks: a font, colors, a gradient and five slots of effects, or a template of their own.
public struct KaraokeVocalistStyleProfile: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    /// `Vocalist A`, or the name of a character.
    public var name: String
    /// The entry of the Character Sheet that it is for. Nil for a slot without one.
    public var characterID: UUID?
    /// 19s: preserved canonical MOSS speaker tag (e.g. `"[S01]"`) for re-mapping without losing origin.
    public var sourceSpeakerTag: String?
    public var role: KaraokeVocalistRole
    public var symbol: KaraokeVocalistSymbol?
    /// With the gradient, the slots and the choreography in its `animation`.
    public var style: KaraokeStyle
    public var fill: KaraokeTagStyle
    /// `code` and `template` lines of Aegisub. They draw the lines that this vocalist sings alone. Empty for the slots of `style`.
    public var templates: [KaraokeScriptEvent]

    public init(
        id: UUID = UUID(), name: String, characterID: UUID? = nil, sourceSpeakerTag: String? = nil, role: KaraokeVocalistRole = .lead, symbol: KaraokeVocalistSymbol? = nil, style: KaraokeStyle = KaraokeStyle(),
        fill: KaraokeTagStyle = .kf, templates: [KaraokeScriptEvent] = []
    ) {
        (self.id, self.name, self.characterID, self.sourceSpeakerTag, self.role, self.symbol) = (id, name, characterID, sourceSpeakerTag, role, symbol)
        (self.style, self.fill, self.templates) = (style, fill, templates)
    }

    private enum CodingKeys: String, CodingKey { case id, name, characterID, sourceSpeakerTag, role, symbol, style, fill, templates }

    /// What this version does not know has its usual value.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<Value: Decodable>(_ key: CodingKeys) -> Value? { try? c.decodeIfPresent(Value.self, forKey: key) }
        self.init(
            id: read(.id) ?? UUID(), name: read(.name) ?? "", characterID: read(.characterID), sourceSpeakerTag: read(.sourceSpeakerTag), role: read(.role) ?? .lead, symbol: read(.symbol),
            style: read(.style) ?? KaraokeStyle(), fill: read(.fill) ?? .kf, templates: read(.templates) ?? []
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(characterID, forKey: .characterID)
        try c.encodeIfPresent(sourceSpeakerTag, forKey: .sourceSpeakerTag)
        try c.encode(role, forKey: .role)
        try c.encodeIfPresent(symbol, forKey: .symbol)
        try c.encode(style, forKey: .style)
        try c.encode(fill, forKey: .fill)
        if !templates.isEmpty { try c.encode(templates, forKey: .templates) }
    }

    // MARK: Slots

    /// Colors that also people with a color vision deficiency can tell apart (Okabe and Ito).
    static let safeHues: [(sung: String, outline: String)] = [
        ("#56B4E9", "#0B2436"), ("#E69F00", "#3A2500"), ("#009E73", "#04261C"), ("#F0E442", "#3A3600"), ("#CC79A7", "#3A1A2B"), ("#D55E00", "#331600"),
    ]

    /// The next slot of a song: `Vocalist A`, `Vocalist B`, …, with a color and a sign that no other one has yet.
    public static func next(in profiles: [Self], role: KaraokeVocalistRole = .lead, name: String = "", characterID: UUID? = nil, base: KaraokeStyle = KaraokeStyle()) -> Self {
        let names = Set(profiles.map(\.name)), used = Set(profiles.map { $0.style.primaryHex.uppercased() }), signs = Set(profiles.compactMap(\.symbol))
        let usual: [String] = switch role {
        case .lead, .duet: "ABCDEFGHIJKLMNOPQRSTUVWXYZ".map { "Vocalist \($0)" }
        case .backing: ["Backing"] + (2...99).map { "Backing \($0)" }
        case .chorus: ["Chorus"] + (2...99).map { "Chorus \($0)" }
        }
        let hue = safeHues.first { !used.contains($0.sung) } ?? safeHues[profiles.count % safeHues.count]
        var style = base
        (style.primaryHex, style.outlineHex) = (hue.sung, hue.outline)
        if style.hasGlow { style.glowHex = hue.sung }
        style.name = name.isEmpty ? usual.first { !names.contains($0) } ?? "Vocalist" : name
        return Self(name: style.name, characterID: characterID, role: role, symbol: KaraokeVocalistSymbol.allCases.first { !signs.contains($0) }, style: style)
    }
}

/// Who sings a line.
public struct KaraokeVocalistAssignment: Codable, Equatable, Hashable, Sendable {
    /// The whole line. More than one of them sing it together. Empty leaves it in the look of the song.
    public var singers: [UUID]
    /// Syllables of others, by their place in the line.
    public var syllables: [Int: [UUID]]

    public init(singers: [UUID] = [], syllables: [Int: [UUID]] = [:]) { (self.singers, self.syllables) = (singers, syllables) }

    public var isEmpty: Bool { singers.isEmpty && syllables.values.allSatisfy(\.isEmpty) }

    public func singers(ofSyllable place: Int) -> [UUID] { syllables[place] ?? singers }

    private struct Entry: Codable {
        var syllable: Int
        var singers: [UUID]
    }

    private enum CodingKeys: String, CodingKey { case singers, syllables }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let own = (try? c.decodeIfPresent([Entry].self, forKey: .syllables)) ?? []
        self.init(singers: (try? c.decodeIfPresent([UUID].self, forKey: .singers)) ?? [], syllables: Dictionary(own.map { ($0.syllable, $0.singers) }) { first, _ in first })
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(singers, forKey: .singers)
        // In an order, so the same song is always the same file.
        if !syllables.isEmpty { try c.encode(syllables.sorted { $0.key < $1.key }.map { Entry(syllable: $0.key, singers: $0.value) }, forKey: .syllables) }
    }
}

/// How something looks that several vocalists sing together.
public enum KaraokeUnisonLook: String, CaseIterable, Codable, Sendable {
    /// A gradient of all of their colors.
    case splitColors
    /// The style of the vocalist whose role is Chorus.
    case chorusStyle
}

/// The vocalists of a song, and who sings what.
public struct KaraokeVocalistCast: Codable, Equatable, Sendable {
    public static let maxProfiles = 12
    public static let leadRange = 0...2_000

    public var profiles: [KaraokeVocalistStyleProfile]
    /// By the `id` of the line.
    public var assignments: [UUID: KaraokeVocalistAssignment]
    public var unison: KaraokeUnisonLook
    /// Whether lines that are sung at the same time get rows of their own.
    public var hasLanes: Bool
    /// With rows: how long a line can be read before and after it is sung, in milliseconds. Lines of one row never overlap.
    public var leadInMs: Int
    public var leadOutMs: Int
    public var showsSymbols: Bool

    public init(
        profiles: [KaraokeVocalistStyleProfile] = [], assignments: [UUID: KaraokeVocalistAssignment] = [:], unison: KaraokeUnisonLook = .splitColors, hasLanes: Bool = false,
        leadInMs: Int = 400, leadOutMs: Int = 200, showsSymbols: Bool = false
    ) {
        func lead(_ ms: Int) -> Int { min(max(ms, Self.leadRange.lowerBound), Self.leadRange.upperBound) }
        (self.profiles, self.assignments, self.unison) = (Array(profiles.prefix(Self.maxProfiles)), assignments, unison)
        (self.hasLanes, self.leadInMs, self.leadOutMs, self.showsSymbols) = (hasLanes, lead(leadInMs), lead(leadOutMs), showsSymbols)
    }

    private struct Entry: Codable {
        var line: UUID
        var assignment: KaraokeVocalistAssignment
    }

    private enum CodingKeys: String, CodingKey { case profiles, assignments, unison, hasLanes, leadInMs, leadOutMs, showsSymbols }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<Value: Decodable>(_ key: CodingKeys) -> Value? { try? c.decodeIfPresent(Value.self, forKey: key) }
        let lines: [Entry] = read(.assignments) ?? []
        self.init(
            profiles: read(.profiles) ?? [], assignments: Dictionary(lines.map { ($0.line, $0.assignment) }) { first, _ in first }, unison: read(.unison) ?? .splitColors,
            hasLanes: read(.hasLanes) ?? false, leadInMs: read(.leadInMs) ?? 400, leadOutMs: read(.leadOutMs) ?? 200, showsSymbols: read(.showsSymbols) ?? false
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(profiles, forKey: .profiles)
        let lines = assignments.filter { !$0.value.isEmpty }.sorted { $0.key.uuidString < $1.key.uuidString }.map { Entry(line: $0.key, assignment: $0.value) }
        if !lines.isEmpty { try c.encode(lines, forKey: .assignments) }
        try c.encode(unison, forKey: .unison)
        try c.encode(hasLanes, forKey: .hasLanes)
        try c.encode(leadInMs, forKey: .leadInMs)
        try c.encode(leadOutMs, forKey: .leadOutMs)
        try c.encode(showsSymbols, forKey: .showsSymbols)
    }

    // MARK: Who sings

    public func profile(_ id: UUID) -> KaraokeVocalistStyleProfile? { profiles.first { $0.id == id } }

    /// Those who are still in the song, in the order of the song.
    public func profiles(_ singers: [UUID]) -> [KaraokeVocalistStyleProfile] { profiles.filter { singers.contains($0.id) } }

    /// Syllables in a row with the same singers.
    public struct Part: Equatable, Sendable {
        public var syllables: Range<Int>
        /// Empty for the look of the song.
        public var singers: [UUID]
    }

    /// The parts of a line, from its first syllable to its last one. A syllable that is sung on the letters of the one before it, `#` in
    /// a script, belongs to the same singers.
    public func parts(of line: UUID, _ karaoke: CueKaraoke) -> [Part] {
        guard let own = assignments[line], !own.isEmpty else { return [Part(syllables: 0..<karaoke.syllables.count, singers: [])] }
        var parts: [Part] = [], isOpen = false
        for (place, syllable) in karaoke.syllables.enumerated() {
            let singers = profiles(own.singers(ofSyllable: place)).map(\.id)
            // What is not sung goes along with the part before it, so a pause does not divide a line.
            let isSilent = syllable.joinsLast == true || syllable.text.allSatisfy(\.isWhitespace)
            if let last = parts.last, isSilent || !isOpen || last.singers == singers {
                parts[parts.count - 1].syllables = last.syllables.lowerBound..<(place + 1)
                // Before the first word there is nobody yet.
                if !isOpen, !isSilent { parts[parts.count - 1].singers = singers }
            } else {
                parts.append(Part(syllables: place..<(place + 1), singers: singers))
            }
            isOpen = isOpen || !isSilent
        }
        return parts.isEmpty ? [Part(syllables: 0..<0, singers: [])] : parts
    }

    /// The look of some singers together. Nil for nobody.
    public func look(of singers: [UUID]) -> KaraokeVocalistStyleProfile? {
        let own = profiles(singers)
        guard own.count > 1 else { return own.first }
        if unison == .chorusStyle, let chorus = profiles.first(where: { $0.role == .chorus }) { return chorus }
        return Self.together(own)
    }

    /// The first of them, with the colors of all.
    public static func together(_ profiles: [KaraokeVocalistStyleProfile]) -> KaraokeVocalistStyleProfile? {
        guard var profile = profiles.first else { return nil }
        guard profiles.count > 1 else { return profile }
        func colors(_ color: (KaraokeStyle) -> String) -> [String] {
            profiles.map { color($0.style) }.filter { ASSExporter.assColorCode(fromHex: $0) != nil }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        }
        profile.name = profiles.map(\.name).joined(separator: " & ")
        (profile.characterID, profile.role, profile.symbol, profile.templates) = (nil, .chorus, nil, [])
        let sung = Array(colors(\.primaryHex).prefix(KaraokeGradientConfig.stopRange.upperBound)), edges = Array(colors(\.outlineHex).prefix(KaraokeGradientConfig.stopRange.upperBound))
        profile.style.name = profile.name
        if sung.count > 1 {
            profile.style.animation.gradient = KaraokeGradientConfig(stops: sung, outlineStops: edges.count > 1 ? edges : [], target: edges.count > 1 ? .both : .fill, mode: .horizontalLine)
        }
        return profile
    }

    /// `♦♥ `, in front of what they sing.
    func symbols(of singers: [UUID]) -> String {
        let text = profiles(singers).compactMap(\.symbol).map(\.text).joined()
        return text.isEmpty ? "" : text + " "
    }

    /// Takes a vocalist out of the song. Syllables that this one sang alone go back to the singers of their line, and whole lines to the look of the song.
    public mutating func remove(_ profile: UUID) {
        profiles.removeAll { $0.id == profile }
        for (line, assignment) in assignments {
            var own = assignment
            own.singers.removeAll { $0 == profile }
            own.syllables = own.syllables.mapValues { $0.filter { $0 != profile } }.filter { !$0.value.isEmpty && $0.value != own.singers }
            assignments[line] = own.isEmpty ? nil : own
        }
    }

    // MARK: Giving out lines

    /// Gives whole lines to some singers. Single syllables of others are gone then.
    public mutating func assign(_ singers: [UUID], to lines: some Sequence<UUID>) {
        let known = profiles(singers).map(\.id)
        for line in lines { assignments[line] = known.isEmpty ? nil : KaraokeVocalistAssignment(singers: known) }
    }

    /// Gives syllables of one line to some singers. Nobody leaves them to the singers of the line.
    public mutating func assign(_ singers: [UUID], toSyllables places: some Sequence<Int>, of line: UUID) {
        var own = assignments[line] ?? KaraokeVocalistAssignment()
        let known = profiles(singers).map(\.id)
        for place in places { own.syllables[place] = known.isEmpty || known == own.singers ? nil : known }
        assignments[line] = own.isEmpty ? nil : own
    }

    /// Keeps the singers at their moments of a line whose syllables were divided, joined or typed anew.
    mutating func follow(_ old: CueKaraoke, _ new: CueKaraoke, line: UUID) {
        guard var own = assignments[line], !own.syllables.isEmpty, old.syllables.count != new.syllables.count else { return }
        // 19k: only the pauses are others, as after a take, so every syllable is still the same one at another time.
        let places = (old.syllables.indices.filter { !old.syllables[$0].isPause }, new.syllables.indices.filter { !new.syllables[$0].isPause })
        if places.0.map({ old.syllables[$0].text }) == places.1.map({ new.syllables[$0].text }) {
            own.syllables = Dictionary(uniqueKeysWithValues: zip(places.0, places.1).compactMap { source, place in own.syllables[source].map { (place, $0) } })
            assignments[line] = own.isEmpty ? nil : own
            return
        }
        let before = old.boundaries, after = new.boundaries
        own.syllables = Dictionary(uniqueKeysWithValues: new.syllables.indices.compactMap { place in
            // The middle of the new syllable, in the times of the old ones.
            let middle = (after[place] + after[place + 1]) / 2
            guard let source = old.syllables.indices.last(where: { before[$0] <= middle }) ?? old.syllables.indices.first, let singers = own.syllables[source] else { return nil }
            return (place, singers)
        })
        assignments[line] = own.isEmpty ? nil : own
    }

    // MARK: From the names of the script

    /// Takes the singers from the `Name` field of the lines: `Aki`, or `Aki & Ren` for both. Only for lines that have nobody yet.
    /// - Returns: How many lines got one.
    @discardableResult public mutating func assignByActor(_ lines: [ImportedKaraokeLine]) -> Int {
        var count = 0
        for line in lines where assignments[line.id] == nil {
            let names = line.event.actor.split { "&+/;、・".contains($0) }.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            let singers = profiles.filter { names.contains($0.name.lowercased()) }.map(\.id)
            guard !singers.isEmpty else { continue }
            assignments[line.id] = KaraokeVocalistAssignment(singers: singers)
            count += 1
        }
        return count
    }
}

// MARK: - The rows of a duet

/// Finds rows for lines that are sung at the same time.
public enum KaraokeLaneStaging {
    public struct Line: Equatable, Sendable {
        public var startMs: Int
        public var endMs: Int
        /// The first singer, by the place in the song.
        public var singer: Int

        public init(startMs: Int, endMs: Int, singer: Int) { (self.startMs, self.endMs, self.singer) = (startMs, endMs, singer) }
    }

    public struct Place: Equatable, Sendable {
        /// 0 is the row next to the edge of the picture.
        public var lane: Int
        /// Lines that overlap, directly or through others, are one group.
        public var group: Int
    }

    /// The place of every line. Two that overlap are never on the same row, and a singer stays on one row for as long as the group goes on
    /// when it can.
    public static func places(_ lines: [Line]) -> [Place] {
        let order = lines.indices.sorted { (lines[$0].startMs, lines[$0].singer, $0) < (lines[$1].startMs, lines[$1].singer, $1) }
        var places = Array(repeating: Place(lane: 0, group: 0), count: lines.count), groups: [[Int]] = [], end = Int.min
        for line in order {
            if groups.isEmpty || lines[line].startMs >= end { groups.append([]) }
            groups[groups.count - 1].append(line)
            end = max(groups[groups.count - 1].count == 1 ? lines[line].endMs : end, lines[line].endMs)
        }
        for (number, group) in groups.enumerated() {
            let singers = Set(group.map { lines[$0].singer }).sorted()
            /// When each row is free again.
            var free: [Int] = []
            for line in group {
                let own = singers.firstIndex(of: lines[line].singer) ?? 0
                func isFree(_ lane: Int) -> Bool { lane >= free.count || free[lane] <= lines[line].startMs }
                let lane = group.count > 1 ? (isFree(own) ? own : (0...free.count).first(where: isFree) ?? free.count) : 0
                while free.count <= lane { free.append(.min) }
                free[lane] = lines[line].endMs
                places[line] = Place(lane: lane, group: number)
            }
        }
        return places
    }
}

// MARK: - Can it be read

/// Checks the colors of a song against the picture behind them, by their brightness alone. That is also what is left of them for someone
/// who sees no colors.
public enum KaraokeReadability {
    /// For large letters, as the WCAG asks for it.
    public static let minimumContrast = 3.0
    /// Two vocalists whose brightness is closer than this look alike in gray.
    public static let minimumDifference = 1.25

    /// From 0 for black to 1 for white, as the WCAG counts it.
    public static func luminance(_ hex: String) -> Double? {
        CharacterDialogueStyleOverride.parseColor(hex).map { luminance(red: Double($0.red) / 255, green: Double($0.green) / 255, blue: Double($0.blue) / 255) }
    }

    static func luminance(red: Double, green: Double, blue: Double) -> Double {
        func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// From 1 for the same brightness to 21 for black on white.
    public static func contrast(_ one: Double, _ other: Double) -> Double { (max(one, other) + 0.05) / (min(one, other) + 0.05) }

    /// A gray with the brightness of a color.
    public static func gray(_ hex: String) -> String? {
        luminance(hex).map { value in
            let shown = value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055
            return String(format: "#%1$02X%1$02X%1$02X", Int((255 * min(1, max(0, shown))).rounded()))
        }
    }

    /// The brightness of a part of a picture.
    /// - Parameter bgra: Four bytes for each pixel, row after row.
    public static func averageLuminance(bgra: [UInt8]) -> Double? {
        guard bgra.count >= 4 else { return nil }
        // A few thousand pixels say as much as all of them.
        let step = max(1, bgra.count / 4 / 20_000) * 4
        var sum = 0.0, count = 0.0
        for place in stride(from: 0, to: bgra.count - 3, by: step) {
            sum += luminance(red: Double(bgra[place + 2]) / 255, green: Double(bgra[place + 1]) / 255, blue: Double(bgra[place]) / 255)
            count += 1
        }
        return sum / count
    }

    public struct Finding: Identifiable, Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            /// Neither the letters nor their edge stand out from the picture.
            case faint
            /// The same brightness as another vocalist, and no sign to tell them apart.
            case alike(String)
        }

        public var profile: UUID
        public var name: String
        public var kind: Kind
        /// How far apart they are.
        public var contrast: Double

        public var id: String { "\(profile) \(kind)" }

        public var message: String {
            let ratio = contrast.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "en_US")))
            return switch kind {
            case .faint: "\(name) is hard to read on this picture (contrast \(ratio) of \(Int(KaraokeReadability.minimumContrast))). Use a darker outline or lighter letters."
            case .alike(let other): "\(name) and \(other) look alike without color. Turn on symbols or make one of them lighter."
            }
        }
    }

    /// The contrast of letters with what is around them: their edge if they have one that can be seen, or else the picture.
    public static func contrast(of style: KaraokeStyle, frame: Double) -> Double {
        let letters = [style.primaryHex, style.secondaryHex].compactMap { luminance($0) }
        // An edge that is too thin does not carry the letters.
        let edge = style.outlineWidth >= 1 ? luminance(style.outlineHex) : nil
        return letters.map { letter in max(contrast(letter, frame), edge.map { contrast(letter, $0) } ?? 1) }.min() ?? 1
    }

    /// What is hard to read or to tell apart.
    /// - Parameter frame: The brightness of the picture behind the text. Nil checks against black, a middle gray and white.
    public static func findings(for cast: KaraokeVocalistCast, frame: Double? = nil) -> [Finding] {
        let frames: [Double] = frame.map { [$0] } ?? [0, 0.2, 1]
        var findings = cast.profiles.compactMap { profile -> Finding? in
            let worst = frames.map { (frame: Double) -> Double in contrast(of: profile.style, frame: frame) }.min() ?? 1
            return worst < minimumContrast ? Finding(profile: profile.id, name: profile.name, kind: .faint, contrast: worst) : nil
        }
        for (place, one) in cast.profiles.enumerated() {
            for other in cast.profiles[(place + 1)...] {
                guard !cast.showsSymbols || one.symbol == nil || one.symbol == other.symbol, let a = luminance(one.style.primaryHex), let b = luminance(other.style.primaryHex) else { continue }
                let difference = contrast(a, b)
                if difference < minimumDifference { findings.append(Finding(profile: one.id, name: one.name, kind: .alike(other.name), contrast: difference)) }
            }
        }
        return findings
    }
}
