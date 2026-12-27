import CryptoKit
import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("20m Stylized Line Transitions")
struct Milestone20mKitTests {
    typealias Kind = KaraokeWholeLineTransition
    static let batch = Array(Kind.allCases[86..<127])
    static let shows = KaraokePresetCategory.stylizedTransitions.presets

    @Test("All 599 earlier presets and their exported scripts retain the bytes of 763a87a, but for those that 20n fixed")
    func parity() throws {
        let presets = PreQAFixes.others(599)
        #expect(presets.count == 574)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var scripts = SHA256()
        for preset in presets {
            scripts.update(data: Data(Song.script(Song.karaoke(preset.animation, preset.fill ?? .kf)).utf8))
        }
        let scriptHash = Data(scripts.finalize()).base64EncodedString()
        let presetHash = Data(SHA256.hash(data: try encoder.encode(presets))).base64EncodedString()
        // Updated in 21h (S-172) for presets with guide trails and in 21i (S-173) for presets with particles; all others remain byte-identical.
        #expect(scriptHash == "NvcOGjiu4qdcdT139vBQxRYJnnvSICeccQuS652uiAQ=")
        #expect(presetHash == "7MoPZOOI/y2NxOEEhBqNIbrI0XyqOE8zuj1a3gXt55o=")
    }

    @Test("Four genres follow the first twelve, with one final shelf of 20")
    func catalog() throws {
        let genres = Kind.Group.allCases.suffix(4)
        #expect(Kind.allCases.count == 127 && Kind.Group.allCases.count == 16)
        #expect(genres.map(\.rawValue) == ["Title Cards & Cinema", "Doors & Worlds", "Cards & Action", "Stage & Flourish"])
        #expect(genres.map(\.kinds.count) == [11, 11, 12, 7])
        #expect(Set(genres.flatMap(\.kinds)) == Set(Self.batch) && Set(Kind.Group.allCases.flatMap(\.kinds)).count == 127)
        #expect(Self.batch.compactMap(\.number) == Array(61...101))
        #expect(Self.batch.allSatisfy(\.isStylized) && Kind.allCases.prefix(86).allSatisfy { !$0.isStylized })
        #expect(Self.batch.allSatisfy { OwnedWords.found(in: $0.title).isEmpty } && Set(Kind.allCases.map(\.title)).count == 127)
        #expect(KaraokePresetCategory.allCases.last == .stylizedTransitions && KaraokePresetCategory.allCases.count == 53)
        #expect(KaraokePreviewSample.version == 25 && Self.shows.count == 20)
        let all = KaraokeAnimationPreset.curated
        #expect(all.count == 619 && Array(all.suffix(20)) == Self.shows)
        #expect(Set(all.map(\.animation)).count == 619 && Set(all.map(\.name)).count == 619)
        let cuts = Self.shows.compactMap(\.animation.lineTransition), used = cuts.compactMap(\.entryTransition) + cuts.compactMap(\.exitTransition)
        #expect(cuts.count == 20 && used.allSatisfy(\.isStylized) && Set(used.map(\.group)) == Set(genres))
        let unknown = Data(#"{"entryTransition":"batchThree","exitTransition":"truthGate"}"#.utf8)
        let config = try JSONDecoder().decode(KaraokeLineTransitionConfig.self, from: unknown)
        #expect(config.entryTransition == .none && config.exitTransition == .truthGate)
    }

    static func animation(_ kind: Kind, lead: Int = 600) -> KaraokeAnimation { Milestone20lKitTests.animation(kind, lead: lead) }

    private func portable(_ animation: KaraokeAnimation) {
        let line = Song.karaoke(animation)
        for (w, h) in [(1280, 720), (1920, 1080), (3840, 2160)] {
            let script = Song.script(line, width: w, height: h)
            #expect(script == Song.script(line, width: w, height: h))
            #expect(PlayerRules.problems(script, width: w, height: h).isEmpty)
            let rows = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init)
            #expect(rows.count < KaraokeEventBudget.playbackWarningThreshold)
            #expect(rows.contains { $0.isShape && $0.start < 100 } && rows.contains { $0.isShape && $0.end > 400 })
            let wrong = rows.filter(\.isShape).flatMap(Sung.problems)
            #expect(wrong.isEmpty, "\(wrong.first ?? "")")
            let bad = rows.filter { row in
                let changes = PlayerRules.changes(row.text), blurs = row.text.matches(of: /\\blur([\d.]+)/).compactMap { Double($0.output.1) }
                let times = row.numbers("move").flatMap { $0.dropFirst(4) } + row.numbers("fad").flatMap(\.self) + changes.flatMap { $0.split(separator: ",").prefix(2).compactMap { Double($0) } }
                return times.contains { $0.truncatingRemainder(dividingBy: 10) != 0 } || changes.contains { $0.contains("clip(m") } || blurs.contains { $0 > 10 }
            }
            #expect(bad.isEmpty, "\(bad.first?.text ?? "")")
        }
    }

    @Test("Every transition is portable, shareable, deterministic and safe on short lines", arguments: batch)
    func transitions(_ kind: Kind) throws {
        let animation = Self.animation(kind)
        portable(animation)
        let preset = KaraokeAnimationPreset(name: kind.title, fill: .kf, animation: animation)
        let file = try KaraokeGATXCodec.encode(.init(preset))
        #expect(try KaraokeGATXCodec.decode(file).presets == [preset])
        let short = Self.animation(kind, lead: 0)
        for cs in [1, 2, 7, 15] {
            let one = CueKaraoke(leadCs: 0, syllables: [.init(text: "la", durationCs: cs)], tagStyle: .kf, style: KaraokeStyle().animated(short))
            let events = Song.events(one, end: 1000 + cs * 10)
            #expect(!events.isEmpty && events.flatMap { Song.problems($0, end: 100 + cs) + PlayerRules.problems($0) }.isEmpty)
        }
    }

    @Test("Columns on either edge preserve player rules, winding and timing", arguments: batch)
    func columns(_ kind: Kind) {
        let animation = Self.animation(kind)
        for layout in [KaraokeLayoutMode.verticalLeft, .verticalRight] {
            let events = Sung.page(animation, layout, isFull: false)
            #expect(events == Sung.page(animation, layout, isFull: false))
            let art = events.filter(\.isShape)
            #expect(!art.isEmpty && events.count < KaraokeEventBudget.playbackWarningThreshold)
            let found = events.flatMap { PlayerRules.problems($0) + Song.problems($0, start: 40, end: 560) } + art.flatMap(Sung.problems)
            #expect(found.isEmpty, "\(kind) \(layout) \(found.first ?? "")")
        }
    }

    @Test("Each way in and each way out draws on its own side only", arguments: batch)
    func sides(_ kind: Kind) {
        let entry = KaraokeAnimation(choreography: .init(entrance: nil, leadInMs: 600, leadOutMs: 600, transition: .init(entry: kind, durationMs: 600)))
        let exit = KaraokeAnimation(choreography: .init(entrance: nil, leadInMs: 600, leadOutMs: 600, transition: .init(exit: kind, durationMs: 600)))
        let before = Song.events(Song.karaoke(entry)).filter(\.isShape), after = Song.events(Song.karaoke(exit)).filter(\.isShape)
        // Syllables that leave a house one after the other take a little longer than the lead-in.
        let slack = kind == .everyoneBackInside ? 60 : 0
        #expect(!before.isEmpty && before.allSatisfy { $0.end <= 100 + slack })
        #expect(!after.isEmpty && after.allSatisfy { $0.start >= 400 - slack })
    }

    @Test("Search finds every T number without displaying query-only shorthand", arguments: batch)
    func search(_ kind: Kind) throws {
        let key = "t\(try #require(kind.number))"
        let result = try #require(KaraokeSearchEngine.search(query: key, in: Milestone20cKitTests.effects).first { $0.item.id == "transition." + kind.rawValue })
        #expect(result.item.groupTitle == "Transitions & Handoffs" && result.item.title == kind.title)
        #expect(!result.item.keywords.contains(key))
        #expect(OwnedWords.found(in: result.item.title).isEmpty && OwnedWords.found(in: result.matchedTag ?? "").isEmpty)
        let family = try #require(KaraokeSearchAliases.families.first { $0.triggers.first == key })
        #expect(family.triggers.count > 1)
        for alias in family.triggers.dropFirst() {
            #expect((1...2).contains(KaraokeSearchEngine.tokens(alias).count), "\(alias)")
            let found = try #require(KaraokeSearchEngine.search(query: alias, in: Milestone20cKitTests.effects).first { $0.item.id == "transition." + kind.rawValue }, "\(alias)")
            #expect(OwnedWords.found(in: found.matchedTag ?? "").isEmpty)
        }
    }

    @Test("A line scene stays behind every transition", arguments: batch)
    func layers(_ kind: Kind) {
        var animation = Self.animation(kind)
        let plain = Song.events(Song.karaoke(animation)).filter(\.isShape)
        animation.scene = .init(KaraokeLineSceneKind.allCases[0], foregroundEnabled: false)
        let events = Song.events(Song.karaoke(animation))
        #expect(events.contains { $0.isShape && $0.layer == 0 })
        #expect(events.filter { $0.isShape && $0.layer > 0 }.map(\.text) == plain.map(\.text))
    }

    @Test("The showcase presets ship with no sound binding and pass the player checks", arguments: shows)
    func showcase(_ preset: KaraokeAnimationPreset) throws {
        #expect(OwnedWords.found(in: preset.name).isEmpty && preset.palette != nil)
        #expect(preset.animation.audioReactive == nil && !preset.animation.needsSound)
        let file = try KaraokeGATXCodec.encode(.init(preset))
        #expect(try KaraokeGATXCodec.decode(file).presets == [preset])
        #expect(KaraokeSearchEngine.search(query: preset.name, in: Milestone20cKitTests.presets).first?.item.title == preset.name)
        portable(preset.animation)
        #expect(PlayerRules.problems(KaraokePreviewSample(preset).script, width: 1280, height: 720).isEmpty)
    }

    @Test("Cards, counters and stamps use the font of the track and draw everything else", arguments: [
        Kind.serifTitleCard, .flashCardCuts, .hugeLetters, .redSlabTitles, .freezeNameCard, .daysLeft, .todaysResult, .pleaseStandBy,
    ])
    func fonts(_ kind: Kind) {
        let events = Song.events(Song.karaoke(Self.animation(kind))), line = Set("soranisakuhana ")
        #expect(!events.contains { $0.text.contains("\\fn") || $0.text.contains("\\r") } && Set(events.map(\.style)).count == 1)
        // Every letter that is written is one of the line. Digits, seals and bars are drawings.
        #expect(events.filter { !$0.isShape }.allSatisfy { Set($0.letters).isSubset(of: line) })
    }

    @Test("The counter runs 3, 2, 1 before the line and after it")
    func counter() {
        let digits = (1...3).map { SungShape.number($0, digits: 2).path }
        let shown = Song.events(Song.karaoke(Self.animation(.daysLeft))).filter(\.isShape).sorted { $0.start < $1.start }.compactMap { digits.firstIndex(of: $0.letters) }
        #expect(shown.map { $0 + 1 } == [3, 2, 1, 3, 2, 1])
    }

    @Test("The impact is white for at most 80 ms", arguments: [100, 300, 600, 1_500])
    func whiteout(_ lengthMs: Int) {
        let animation = KaraokeAnimation(choreography: .init(entrance: nil, leadInMs: lengthMs, leadOutMs: lengthMs, transition: .init(entry: .fallingColony, exit: .fallingColony, durationMs: lengthMs)))
        for (w, h) in [(1280, 720), (3840, 2160)] {
            let flashes = Song.events(Song.karaoke(animation), width: w, height: h).filter { $0.isShape && $0.letters == IconicShape.tile }
            #expect(flashes.count == 2 && flashes.allSatisfy { $0.end - $0.start <= 8 })
        }
    }

    /// Eleven lines of a song. Their words deal the order, so a chorus looks the same each time.
    private func lines(_ kind: Kind) -> [[String]] {
        ["sora", "hana", "umi", "kaze", "hoshi", "yume", "kumo", "ame", "yuki", "mori", "tsuki"].map { word in
            let line = CueKaraoke(leadCs: 60, syllables: [word + " ", "ni ", "utau"].map { .init(text: $0, durationCs: 60) }, tagStyle: .kf, style: KaraokeStyle().animated(Self.animation(kind)))
            // Without its places, so a longer word alone is no difference.
            return Song.events(line).filter(\.isShape).map { event in kind == .threeMachineCombine ? "\(event.start) \(event.letters)" : event.text.matches(of: /\\1c&H\w+&|\\frz-?[\d.]+/).map { String($0.output) }.joined() }
        }
    }

    @Test("Machines and loops differ from line to line, and never from export to export", arguments: [Kind.threeMachineCombine, .endlessLoop])
    func variation(_ kind: Kind) {
        let first = lines(kind)
        #expect(first == lines(kind) && Set(first).count >= 3, "\(Set(first).count)")
    }

    @Test("Everyone Back Inside sends each syllable out of the house on its own way")
    func house() {
        let events = Song.events(Song.karaoke(Self.animation(.everyoneBackInside)))
        let early = events.filter { !$0.isShape && $0.start < 100 }
        #expect(Set(early.map(\.letters).filter { !$0.isEmpty }).count == 7)
    }

    @Test("A stylized cut leaves the shapes of a busy line inside of its budget")
    func budget() {
        var animation = Self.animation(.fourColorDoorDial)
        animation.particles = .init(density: 1)
        animation.scene = .init(.amberBarrierGrid)
        let syllables = Array(repeating: KaraokeSyllable(text: "la ", romaji: "la ", durationCs: 5), count: 420), text = String(repeating: "la ", count: 420)
        var config = KaraokeRenderConfig()
        config.animation = animation
        let events = KaraokeEngine.script(KaraokeDocument(lines: [KaraokeLine(index: 0, startMs: 1_000, endMs: 22_000, text: text, romaji: text, syllables: syllables)]), config: config)
            .split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init)
        #expect(events.count <= KaraokeEventBudget.hardEventCeiling && events.contains { !$0.isShape })
    }
}
