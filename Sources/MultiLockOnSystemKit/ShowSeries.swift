import Foundation

// MARK: - 18e Openings and endings of a series

/// Some episodes in a row: `1-13`, only `14`, or `1139-` for a song that is still in use.
public struct EpisodeSpan: Codable, Hashable, Sendable {
    public var first: Int
    /// Nil while the song is still in use.
    public var last: Int?

    public init(first: Int, last: Int?) {
        self.first = first
        self.last = last
    }

    public func contains(_ episode: Int) -> Bool { episode >= first && last.map { episode <= $0 } ?? true }

    /// Reads `eps 1-12, 14-25`, `ep 13` and `eps 1139-`. Anything without a number has no spans.
    public static func parse(_ text: String?) -> [EpisodeSpan] {
        (text ?? "").matches(of: /(\d+)(\s*[-–—~]\s*(\d+)?)?/).compactMap { match in
            guard let first = Int(match.output.1) else { return nil }
            guard match.output.2 != nil else { return EpisodeSpan(first: first, last: first) }
            guard let last = match.output.3.flatMap({ Int($0) }) else { return EpisodeSpan(first: first, last: nil) }
            return EpisodeSpan(first: min(first, last), last: max(first, last))
        }
    }

    /// `eps 1-13`, or `ep 14` for a single one.
    public static func summary(_ spans: [EpisodeSpan]) -> String {
        guard !spans.isEmpty else { return "" }
        let parts = spans.map { span in
            span.last.map { $0 == span.first ? "\(span.first)" : "\(span.first)–\($0)" } ?? "\(span.first)–"
        }
        let isOne = spans.count == 1 && spans[0].first == spans[0].last
        return "\(isOne ? "ep" : "eps") \(parts.joined(separator: ", "))"
    }
}

/// Keep the pasted text verbatim, including blank stanza separators.
public struct ThemeLyrics: Codable, Hashable, Sendable {
    public var japaneseLyrics: String
    public var romajiLyrics: String
    public var englishLyrics: String

    public init(japaneseLyrics: String = "", romajiLyrics: String = "", englishLyrics: String = "") {
        self.japaneseLyrics = japaneseLyrics
        self.romajiLyrics = romajiLyrics
        self.englishLyrics = englishLyrics
    }

    public var isEmpty: Bool {
        [japaneseLyrics, romajiLyrics, englishLyrics].allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}

/// One opening or ending as MyAnimeList lists it. The episodes are a hint: they can be missing, or count differently than the
/// files do.
public struct AnimeTheme: Codable, Hashable, Sendable {
    public var title: String
    public var artist: String?
    public var episodes: [EpisodeSpan]

    public var japaneseLyrics: String
    public var romajiLyrics: String
    public var englishLyrics: String
    /// 21n (S-178): Optional per-song karaoke auto-apply toggle. Nil/false by default and omitted on encode when false
    /// so legacy JSON stays byte-identical and migrations decode safely.
    public var applyAutomatically: Bool?

    public var lyrics: ThemeLyrics {
        get { ThemeLyrics(japaneseLyrics: japaneseLyrics, romajiLyrics: romajiLyrics, englishLyrics: englishLyrics) }
        set { (japaneseLyrics, romajiLyrics, englishLyrics) = (newValue.japaneseLyrics, newValue.romajiLyrics, newValue.englishLyrics) }
    }

    private enum CodingKeys: String, CodingKey {
        case title, artist, episodes, japaneseLyrics, romajiLyrics, englishLyrics, applyAutomatically
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let autoApply = (try? c.decodeIfPresent(Bool.self, forKey: .applyAutomatically)).flatMap { $0 ? true : nil }
        try self.init(
            title: c.decode(String.self, forKey: .title), artist: c.decodeIfPresent(String.self, forKey: .artist),
            episodes: c.decodeIfPresent([EpisodeSpan].self, forKey: .episodes) ?? [],
            japaneseLyrics: c.decodeIfPresent(String.self, forKey: .japaneseLyrics) ?? "",
            romajiLyrics: c.decodeIfPresent(String.self, forKey: .romajiLyrics) ?? "",
            englishLyrics: c.decodeIfPresent(String.self, forKey: .englishLyrics) ?? "",
            applyAutomatically: autoApply
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(title, forKey: .title)
        try c.encodeIfPresent(artist, forKey: .artist)
        try c.encode(episodes, forKey: .episodes)
        try c.encode(japaneseLyrics, forKey: .japaneseLyrics)
        try c.encode(romajiLyrics, forKey: .romajiLyrics)
        try c.encode(englishLyrics, forKey: .englishLyrics)
        if applyAutomatically == true {
            try c.encode(true, forKey: .applyAutomatically)
        }
    }

    public init(
        title: String, artist: String? = nil, episodes: [EpisodeSpan] = [],
        japaneseLyrics: String = "", romajiLyrics: String = "", englishLyrics: String = "",
        applyAutomatically: Bool? = nil
    ) {
        self.japaneseLyrics = japaneseLyrics
        self.romajiLyrics = romajiLyrics
        self.englishLyrics = englishLyrics
        self.title = title
        self.artist = artist
        self.episodes = episodes
        self.applyAutomatically = applyAutomatically == true ? true : nil
    }

    /// Reads one line such as `1: "Sample Song" by Sample Singer (eps 1-13)`. The number, the artist and the episodes can all be
    /// missing, and titles and artists have parentheses of their own.
    public init?(listed line: String) {
        var text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if let number = text.prefixMatch(of: /#?\d+\s*:\s*/) { text.removeSubrange(number.range) }
        var episodes: [EpisodeSpan] = []
        if let range = text.matches(of: /\((?:eps?|episodes?)\b\.?[^()]*\)/.ignoresCase()).last {
            episodes = EpisodeSpan.parse(String(text[range.range]))
            text = String(text[..<range.range.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        var title = text, artist: String?
        if let quoted = text.wholeMatch(of: /["“](.+)["”]\s+by\s+(.+)/) {
            (title, artist) = (String(quoted.output.1), String(quoted.output.2))
        } else if let quoted = text.wholeMatch(of: /["“](.+)["”]/) {
            title = String(quoted.output.1)
        }
        title = title.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return nil }
        self.init(title: title, artist: artist?.trimmingCharacters(in: .whitespaces), episodes: episodes)
    }
}

/// Every opening and ending of an anime. The first one on screen is number 1, whatever order the service lists them in.
public struct AnimeThemes: Codable, Equatable, Sendable {
    public private(set) var openings: [AnimeTheme]
    public private(set) var endings: [AnimeTheme]

    public init(openings: [AnimeTheme] = [], endings: [AnimeTheme] = []) {
        self.openings = Self.inOrder(openings)
        self.endings = Self.inOrder(endings)
    }

    public var isEmpty: Bool { openings.isEmpty && endings.isEmpty }

    public func themes(_ section: SongSection) -> [AnimeTheme] {
        switch section {
        case .none: []
        case .op: openings
        case .ed: endings
        }
    }

    public subscript(slot: ThemeSlot) -> AnimeTheme? {
        let list = themes(slot.section)
        guard slot.isValid, slot.number <= list.count else { return nil }
        return list[slot.number - 1]
    }

    /// Episodes can have a manually chosen slot even when there is no listing.
    public mutating func setLyrics(_ lyrics: ThemeLyrics, for slot: ThemeSlot) {
        guard slot.isValid else { return }
        var list = themes(slot.section)
        while list.count < slot.number { list.append(AnimeTheme(title: ThemeSlot(slot.section, list.count + 1).title)) }
        list[slot.number - 1].lyrics = lyrics
        if slot.section == .op { openings = list } else { endings = list }
    }

    /// 21m: Updates title, artist, and episode spans for one slot without disturbing its lyrics.
    public mutating func setMetadata(title: String, artist: String? = nil, episodes: [EpisodeSpan], for slot: ThemeSlot) {
        guard slot.isValid else { return }
        var list = themes(slot.section)
        while list.count < slot.number { list.append(AnimeTheme(title: ThemeSlot(slot.section, list.count + 1).title)) }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        list[slot.number - 1].title = trimmedTitle.isEmpty ? slot.title : trimmedTitle
        let trimmedArtist = artist?.trimmingCharacters(in: .whitespacesAndNewlines)
        list[slot.number - 1].artist = (trimmedArtist?.isEmpty == false) ? trimmedArtist : nil
        list[slot.number - 1].episodes = episodes
        if slot.section == .op { openings = list } else { endings = list }
    }

    /// 21n (S-178): Sets or clears the per-song **Apply Automatically** karaoke switch.
    /// Turning OFF stores `nil` (omitted on encode) and never grows empty theme arrays.
    public mutating func setApplyAutomatically(_ enabled: Bool, for slot: ThemeSlot) {
        guard slot.isValid else { return }
        var list = themes(slot.section)
        if !enabled {
            guard list.indices.contains(slot.number - 1) else { return }
            list[slot.number - 1].applyAutomatically = nil
        } else {
            while list.count < slot.number { list.append(AnimeTheme(title: ThemeSlot(slot.section, list.count + 1).title)) }
            list[slot.number - 1].applyAutomatically = true
        }
        if slot.section == .op { openings = list } else { endings = list }
    }

    /// A refreshed listing can reorder songs. Only unnamed, manually created slots follow their number.
    func keepingLyrics(from saved: AnimeThemes, includingConsent: Bool = true) -> AnimeThemes {
        var result = self
        for section in [SongSection.op, .ed] {
            for (index, song) in saved.themes(section).enumerated() where !song.lyrics.isEmpty || song.applyAutomatically == true {
                let old = ThemeSlot(section, index + 1)
                let matches = themes(section).indices.filter { themes(section)[$0].title == song.title && themes(section)[$0].artist == song.artist }
                let slot = matches.count == 1 ? ThemeSlot(section, matches[0] + 1) : old
                guard let current = result[slot],
                      song.title == old.title || (current.title == song.title && current.artist == song.artist) else { continue }
                if !song.lyrics.isEmpty, current.lyrics.isEmpty {
                    result.setLyrics(song.lyrics, for: slot)
                }
                if includingConsent, song.applyAutomatically == true {
                    result.setApplyAutomatically(true, for: slot)
                }
            }
        }
        return result
    }

    private static func inOrder(_ themes: [AnimeTheme]) -> [AnimeTheme] {
        func first(_ theme: AnimeTheme) -> Int { theme.episodes.map(\.first).min() ?? .max }
        return themes.enumerated().sorted { (first($0.element), $0.offset) < (first($1.element), $1.offset) }.map(\.element)
    }
}

/// `OP2` or `ED1`: one song that several episodes share.
public struct ThemeSlot: Codable, Hashable, Sendable {
    public var section: SongSection
    public var number: Int

    var isValid: Bool { (section == .op || section == .ed) && (1...1_000).contains(number) }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        section = try values.decode(SongSection.self, forKey: .section)
        number = try values.decode(Int.self, forKey: .number)
        guard isValid else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid OP/ED slot"))
        }
    }

    public init(_ section: SongSection, _ number: Int) {
        self.section = section
        self.number = number
    }

    public var title: String { "\(section.shortTitle)\(number)" }
}

/// Which song an episode has.
public enum ThemeAssignment: Hashable, Sendable {
    case slot(ThemeSlot)
    /// Someone said that the episode has no such song.
    case none
    /// There are several songs, and nothing says which one it is.
    case unknown

    public var slot: ThemeSlot? { if case .slot(let slot) = self { slot } else { nil } }
}

/// What a person chose for one episode in place of MyAnimeList's episodes. Nil follows the list, and 0 is no song.
public struct ThemeSlotChoice: Codable, Hashable, Sendable {
    public var opening: Int?
    public var ending: Int?

    public init(opening: Int? = nil, ending: Int? = nil) {
        self.opening = opening
        self.ending = ending
    }

    public subscript(section: SongSection) -> Int? {
        get { section == .op ? opening : ending }
        set { if section == .op { opening = newValue } else { ending = newValue } }
    }

    public var isEmpty: Bool { opening == nil && ending == nil }
}

// MARK: - 18e Files of a series

/// One file of a season. It stays with the series, whether it is in the Queue or not.
public struct SeriesEpisode: Codable, Equatable, Identifiable, Sendable {
    public var item: DiscoveredBatchItem
    /// From the file name, or typed by a person.
    public var number: Int?

    public init(item: DiscoveredBatchItem, number: Int? = nil) {
        self.item = item
        self.number = number ?? EpisodeNumberParser.number(in: item.displayName)
    }

    public var id: String { item.primaryPath }
    public var fileName: String { (item.primaryPath as NSString).lastPathComponent }
}

/// Finds the episode number in a file name such as `[Group] Sample Show - 01v2 [1080p].mkv` or `Sample.Show.S01E14.mkv`.
public enum EpisodeNumberParser {
    public static func number(in fileName: String) -> Int? {
        let stem = (fileName as NSString).deletingPathExtension
        // `13.5` is a recap between two episodes, not episode 13.
        var full = stem.replacing(/_/, with: " ").replacing(/(\d)\.(5)\b/) { "\($0.output.1)half" }.replacing(/\./, with: " ")
        full = full.replacing(/\b(?:19|20)\d{2}\b/, with: " ")
            .replacing(/\b(?:\d{3,4}[pi]|\d{3,4}\s?x\s?\d{3,4}|[xh]\s?26[45]|\d{1,2}\s?bits?|(?:aac|ac3|flac|dts|ddp?|opus)\s?\d(?:\s\d)?)\b/.ignoresCase(), with: " ")
        if let found = full.firstMatch(of: /\bS\d{1,2}\s?E(\d{1,4})(?!\d)/.ignoresCase())?.output.1 { return Int(found) }
        if let found = full.firstMatch(of: /(?:^|[^A-Za-z])(?:episode|ep|e|ova|oad|special|sp)\s?#?\s?(\d{1,4})(?!\d|half)/.ignoresCase())?.output.1 {
            return Int(found)
        }
        if let found = full.firstMatch(of: /第\s?(\d{1,4})\s?[話话回集]/)?.output.1 { return Int(found) }
        if let found = full.firstMatch(of: /\b\d{1,2}x(\d{2,3})\b/)?.output.1 { return Int(found) }

        // Groups, sizes and checksums stand in brackets.
        let plain = full.replacing(/\[[^\]]*\]|\([^)]*\)/, with: " ").trimmingCharacters(in: .whitespaces)
        if let found = plain.firstMatch(of: /(?:^|\s)[-–—]\s*(\d{1,4})(?:v\d)?(?=\s|$)/)?.output.1 { return Int(found) }
        if let found = plain.firstMatch(of: /#(\d{1,4})\b/)?.output.1 { return Int(found) }
        if let found = plain.prefixMatch(of: /(\d{1,4})(?:v\d)?(?=\s|$)/)?.output.1 { return Int(found) }
        if let found = plain.firstMatch(of: /\s(\d{1,3})(?:v\d)?$/)?.output.1 { return Int(found) }
        return full.firstMatch(of: /\[\s?(\d{1,3})(?:v\d)?\s?\]/).flatMap { Int($0.output.1) }
    }
}

// MARK: - 18e What a Show Preset knows about its series

/// The season behind a Show Preset: its openings and endings, its files, the clean song lines of its first episodes and the
/// spelling of its names. It never changes what an extraction stage does, so it is no part of any cache.
public struct ShowSeries: Codable, Equatable, Sendable {
    public var title: String
    public var anime: AnimeReference?
    public var themes: AnimeThemes
    public var episodes: [SeriesEpisode]
    /// By file name, so a choice stays with a file that moves.
    public var slotChoices: [String: ThemeSlotChoice]
    public var templates: [SeasonThemeTemplate]
    /// **Auto-Apply Season OP/ED**.
    public var appliesThemes: Bool
    public var nameChoices: [NameSpellingChoice]
    /// 21m (S-177): Saved karaoke bundles keyed by `ThemeSlot` (omitted on encode when empty).
    public var karaokeBundles: [ShowSongKaraokeBundle]
    /// 21m (S-177): Optional audio theme signatures keyed by `ThemeSlot` (omitted on encode when empty).
    public var audioSignatures: [ShowSongAudioSignature]

    public static let empty = ShowSeries()
    public var isEmpty: Bool { self == .empty }

    public init(
        title: String = "", anime: AnimeReference? = nil, themes: AnimeThemes = AnimeThemes(), episodes: [SeriesEpisode] = [],
        slotChoices: [String: ThemeSlotChoice] = [:], templates: [SeasonThemeTemplate] = [], appliesThemes: Bool = true,
        nameChoices: [NameSpellingChoice] = [], karaokeBundles: [ShowSongKaraokeBundle] = [],
        audioSignatures: [ShowSongAudioSignature] = []
    ) {
        self.title = title
        self.anime = anime
        self.themes = themes
        self.episodes = episodes
        self.slotChoices = slotChoices
        self.templates = templates
        self.appliesThemes = appliesThemes
        self.nameChoices = nameChoices
        self.karaokeBundles = karaokeBundles
        self.audioSignatures = audioSignatures
    }

    private enum CodingKeys: String, CodingKey {
        case title, anime, themes, episodes, slotChoices, templates, appliesThemes, nameChoices, karaokeBundles, audioSignatures
    }

    /// Everything may be missing, so a file from another version still opens.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        anime = try c.decodeIfPresent(AnimeReference.self, forKey: .anime)
        themes = try c.decodeIfPresent(AnimeThemes.self, forKey: .themes) ?? AnimeThemes()
        episodes = try c.decodeIfPresent([SeriesEpisode].self, forKey: .episodes) ?? []
        slotChoices = try c.decodeIfPresent([String: ThemeSlotChoice].self, forKey: .slotChoices) ?? [:]
        templates = try c.decodeIfPresent([SeasonThemeTemplate].self, forKey: .templates) ?? []
        appliesThemes = try c.decodeIfPresent(Bool.self, forKey: .appliesThemes) ?? true
        nameChoices = try c.decodeIfPresent([NameSpellingChoice].self, forKey: .nameChoices) ?? []
        karaokeBundles = try c.decodeIfPresent([ShowSongKaraokeBundle].self, forKey: .karaokeBundles) ?? []
        audioSignatures = try c.decodeIfPresent([ShowSongAudioSignature].self, forKey: .audioSignatures) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(title, forKey: .title)
        try c.encodeIfPresent(anime, forKey: .anime)
        try c.encode(themes, forKey: .themes)
        try c.encode(episodes, forKey: .episodes)
        try c.encode(slotChoices, forKey: .slotChoices)
        try c.encode(templates, forKey: .templates)
        try c.encode(appliesThemes, forKey: .appliesThemes)
        try c.encode(nameChoices, forKey: .nameChoices)
        // Omit new 21m collections when empty so existing ShowSeries JSON stays byte-identical.
        if !karaokeBundles.isEmpty { try c.encode(karaokeBundles, forKey: .karaokeBundles) }
        if !audioSignatures.isEmpty { try c.encode(audioSignatures, forKey: .audioSignatures) }
    }

    // MARK: Songs

    /// Which opening or ending an episode has: what a person chose, else what MyAnimeList says. One song is always number 1.
    public func theme(_ section: SongSection, fileName: String, episode: Int?) -> ThemeAssignment {
        if let choice = choice(section, fileName: fileName) {
            let slot = ThemeSlot(section, choice)
            return slot.isValid ? .slot(slot) : .none
        }
        return listedTheme(section, episode: episode)
    }

    /// What a person chose, or nil to follow the list.
    public func choice(_ section: SongSection, fileName: String) -> Int? { slotChoices[Self.key(fileName)]?[section] }

    /// The same without what a person chose.
    public func listedTheme(_ section: SongSection, episode: Int?) -> ThemeAssignment {
        guard section == .op || section == .ed else { return .none }
        let listed = themes.themes(section)
        guard listed.count > 1 else { return .slot(ThemeSlot(section, 1)) }
        guard let episode, let index = listed.firstIndex(where: { $0.episodes.contains { $0.contains(episode) } }) else { return .unknown }
        guard index < 1_000 else { return .unknown }
        return .slot(ThemeSlot(section, index + 1))
    }

    public mutating func choose(_ number: Int?, for section: SongSection, fileName: String) {
        var choice = slotChoices[Self.key(fileName)] ?? ThemeSlotChoice()
        choice[section] = number
        slotChoices[Self.key(fileName)] = choice.isEmpty ? nil : choice
    }

    /// `OP` while there is one opening, and `OP1` and `OP2` when there are more.
    public func label(_ slot: ThemeSlot) -> String {
        slotNumbers(slot.section).count > 1 ? slot.title : slot.section.shortTitle
    }

    /// Every number in use: MyAnimeList's list, saved lines, saved karaoke, audio signatures, and what people chose.
    public func slotNumbers(_ section: SongSection) -> [Int] {
        guard section == .op || section == .ed else { return [] }
        var numbers = Set(1...min(1_000, max(1, themes.themes(section).count)))
        numbers.formUnion(templates.lazy.filter { $0.slot.section == section }.map(\.slot.number))
        numbers.formUnion(karaokeBundles.lazy.filter { $0.slot.section == section }.map(\.slot.number))
        numbers.formUnion(audioSignatures.lazy.filter { $0.slot.section == section }.map(\.slot.number))
        numbers.formUnion(slotChoices.values.compactMap { $0[section] }.filter { $0 > 0 })
        return numbers.filter { (1...1_000).contains($0) }.sorted()
    }

    public func template(_ slot: ThemeSlot) -> SeasonThemeTemplate? {
        guard slot.isValid else { return nil }
        return templates.first { $0.slot == slot }
    }

    public mutating func setTemplate(_ template: SeasonThemeTemplate?, for slot: ThemeSlot) {
        guard slot.isValid, template == nil || template?.slot == slot else { return }
        templates.removeAll { $0.slot == slot }
        if let template { templates.append(template) }
        templates.sort { ($0.slot.section == .op ? 0 : 1, $0.slot.number) < ($1.slot.section == .op ? 0 : 1, $1.slot.number) }
    }

    /// 21m: Saved karaoke bundle for one slot.
    public func karaokeBundle(_ slot: ThemeSlot) -> ShowSongKaraokeBundle? {
        guard slot.isValid else { return nil }
        return karaokeBundles.first { $0.slot == slot }
    }

    /// 21m: Stores or clears the saved karaoke bundle for one slot.
    public mutating func setKaraokeBundle(_ bundle: ShowSongKaraokeBundle?, for slot: ThemeSlot) {
        guard slot.isValid, bundle == nil || bundle?.slot == slot else { return }
        karaokeBundles.removeAll { $0.slot == slot }
        if let bundle, !bundle.isEmpty { karaokeBundles.append(bundle) }
        karaokeBundles.sort { ($0.slot.section == .op ? 0 : 1, $0.slot.number) < ($1.slot.section == .op ? 0 : 1, $1.slot.number) }
    }

    /// 21m: Saved audio signature for one slot.
    public func audioSignature(_ slot: ThemeSlot) -> AcousticThemeSignature? {
        guard slot.isValid else { return nil }
        return audioSignatures.first { $0.slot == slot }?.signature
    }

    /// 21n: Full saved `ShowSongAudioSignature` (coarse + fine reference + lyric origin offset) for one slot.
    public func audioSignatureRecord(_ slot: ThemeSlot) -> ShowSongAudioSignature? {
        guard slot.isValid else { return nil }
        return audioSignatures.first { $0.slot == slot }
    }

    /// 21m: Stores or clears the coarse audio signature for one slot.
    public mutating func setAudioSignature(_ signature: AcousticThemeSignature?, for slot: ThemeSlot) {
        guard slot.isValid else { return }
        audioSignatures.removeAll { $0.slot == slot }
        if let signature { audioSignatures.append(ShowSongAudioSignature(slot: slot, signature: signature)) }
        audioSignatures.sort { ($0.slot.section == .op ? 0 : 1, $0.slot.number) < ($1.slot.section == .op ? 0 : 1, $1.slot.number) }
    }

    /// 21n: Stores or clears a full `ShowSongAudioSignature` (preserving fine reference and lyric origin offset) for one slot.
    public mutating func setAudioSignatureRecord(_ record: ShowSongAudioSignature?, for slot: ThemeSlot) {
        guard slot.isValid else { return }
        audioSignatures.removeAll { $0.slot == slot }
        if var record {
            record.slot = slot
            audioSignatures.append(record)
        }
        audioSignatures.sort { ($0.slot.section == .op ? 0 : 1, $0.slot.number) < ($1.slot.section == .op ? 0 : 1, $1.slot.number) }
    }

    /// 21n (S-178): Whether the user turned on the per-song **Apply Automatically** switch for karaoke on `slot`.
    public func applyAutomatically(for slot: ThemeSlot) -> Bool {
        themes[slot]?.applyAutomatically == true
    }

    /// 21n (S-178): Updates the per-song **Apply Automatically** karaoke switch for `slot` (default `false`, omitted when false).
    public mutating func setApplyAutomatically(_ enabled: Bool, for slot: ThemeSlot) {
        themes.setApplyAutomatically(enabled, for: slot)
    }

    /// Saves the lines of a song. Lines that are the same keep the date they were saved.
    public mutating func replaceTemplate(with template: SeasonThemeTemplate) {
        var kept = template
        if let saved = self.template(template.slot) { kept.savedAt = saved.savedAt }
        if self.template(template.slot) != kept { setTemplate(template, for: template.slot) }
    }

    // MARK: Names

    /// Records how the series spells a name. A later decision about the same name takes the place of the old one.
    public mutating func settle(_ spelling: String, replacing other: String, keepsBoth: Bool = false) {
        func isSame(_ lhs: String, _ rhs: String) -> Bool { lhs.caseInsensitiveCompare(rhs) == .orderedSame }
        var replaced = [other]
        nameChoices.removeAll { choice in
            let names = [choice.spelling] + choice.replaced
            guard names.contains(where: { isSame($0, spelling) || isSame($0, other) }) else { return false }
            if choice.keepsBoth || keepsBoth { return names.contains { isSame($0, spelling) } && names.contains { isSame($0, other) } }
            replaced += names.filter { name in !isSame(name, spelling) && !replaced.contains { isSame($0, name) } }
            return true
        }
        nameChoices.append(NameSpellingChoice(spelling: spelling, replaced: replaced, keepsBoth: keepsBoth))
    }

    /// The name with the spelling of the series, for a cast that is imported again.
    public func settledName(_ name: String) -> String {
        nameChoices.filter { !$0.keepsBoth }.reduce(name) { name, choice in
            choice.replaced.reduce(name) { GlossarySpellcheckSupport.replacingAll($1, in: $0, with: choice.spelling) ?? $0 }
        }
    }

    // MARK: Files

    /// The file behind a path. A moved file is still found by its name.
    public func episode(atPath path: String) -> SeriesEpisode? {
        let name = Self.key((path as NSString).lastPathComponent)
        return episodes.first { $0.item.primaryPath == path } ?? episodes.first { Self.key($0.fileName) == name }
    }

    /// Adds files and keeps the ones that are there, with the numbers people typed. Episode order, then name.
    public mutating func addEpisodes(_ added: [SeriesEpisode]) {
        var known = Set(episodes.map(\.id))
        episodes += added.filter { known.insert($0.id).inserted }
        sortEpisodes()
    }

    public mutating func sortEpisodes() {
        episodes.sort {
            if $0.number != $1.number { return ($0.number ?? .max) < ($1.number ?? .max) }
            return BatchFolderScanner.naturalCompare($0.item.displayName, $1.item.displayName)
        }
    }

    // MARK: Sharing

    /// Without the files, whose folders belong to this Mac. This is what a shared Show Preset or season bundle has.
    public var portable: ShowSeries {
        var copy = self
        copy.episodes = []
        return copy
    }

    /// `portable`, or nil when nothing is left to share.
    public var shared: ShowSeries? {
        let copy = portable
        return copy.isEmpty ? nil : copy
    }

    /// What a person just set up wins, and the saved lines, names and files of this series stay.
    public func adopting(_ setup: ShowSeries) -> ShowSeries {
        var next = self
        if !setup.title.isEmpty { next.title = setup.title }
        if let anime = setup.anime { next.anime = anime }
        if anime != nil && anime != next.anime {
            next.themes = setup.themes
        } else if !setup.themes.isEmpty {
            next.themes = setup.themes.keepingLyrics(from: themes)
        }
        let known = Set(setup.episodes.map(\.id))
        next.episodes = setup.episodes + next.episodes.filter { !known.contains($0.id) }
        next.sortEpisodes()
        next.slotChoices.merge(setup.slotChoices) { _, chosen in chosen }
        next.appliesThemes = setup.appliesThemes
        return next
    }

    /// Season Carryover keeps what is here and adds what is missing.
    public func mergingCarryover(from other: ShowSeries) -> ShowSeries {
        var merged = self
        if merged.title.isEmpty { merged.title = other.title }
        if merged.anime == nil { merged.anime = other.anime }
        if merged.themes.isEmpty { merged.themes = other.themes }
        else if merged.anime == other.anime { merged.themes = merged.themes.keepingLyrics(from: other.themes, includingConsent: false) }
        merged.addEpisodes(other.episodes)
        merged.slotChoices.merge(other.slotChoices) { mine, _ in mine }
        for template in other.templates where merged.template(template.slot) == nil { merged.setTemplate(template, for: template.slot) }
        for bundle in other.karaokeBundles where merged.karaokeBundle(bundle.slot) == nil { merged.setKaraokeBundle(bundle, for: bundle.slot) }
        for sig in other.audioSignatures where merged.audioSignatureRecord(sig.slot) == nil { merged.setAudioSignatureRecord(sig, for: sig.slot) }
        for section in [SongSection.op, .ed] {
            for (idx, theme) in other.themes.themes(section).enumerated() where theme.applyAutomatically == true {
                let slot = ThemeSlot(section, idx + 1)
                // Consent follows a newly imported song only. Even a locally disabled switch is a choice.
                if themes[slot] != nil || template(slot) != nil || karaokeBundle(slot) != nil || audioSignatureRecord(slot) != nil {
                    merged.setApplyAutomatically(applyAutomatically(for: slot), for: slot)
                } else if let imported = merged.themes[slot], imported.title == theme.title, imported.artist == theme.artist {
                    merged.setApplyAutomatically(true, for: slot)
                }
            }
        }
        let known = Set(merged.nameChoices.map { $0.spelling.lowercased() })
        merged.nameChoices += other.nameChoices.filter { !known.contains($0.spelling.lowercased()) }
        return merged
    }

    static func key(_ fileName: String) -> String { fileName.precomposedStringWithCanonicalMapping.lowercased() }
}
