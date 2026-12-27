import CryptoKit
import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("20l Line Transitions")
struct Milestone20lKitTests {
    @Test("All 579 earlier presets and their exported scripts retain the bytes of 41c892f, but for the five that 20n fixed")
    func parity() throws {
        let presets = PreQAFixes.others(579)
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
    typealias Kind = KaraokeWholeLineTransition
    static let batch = Array(Kind.allCases[26..<86])
    static let shows = KaraokePresetCategory.transitionPack.presets

    @Test("Nine genres follow the legacy transitions, with a shelf of 20")
    func catalog() throws {
        let genres = Kind.Group.allCases[3..<12]
        #expect(genres.map(\.kinds.count) == [6, 7, 7, 6, 6, 10, 4, 6, 8])
        #expect(Kind.Group.allCases.prefix(12).flatMap(\.kinds) == Array(Kind.allCases.prefix(86)))
        #expect(Self.batch.compactMap(\.number) == Array(1...60))
        #expect(KaraokePresetCategory.allCases[51] == .transitionPack && KaraokePresetCategory.allCases.count == 53)
        #expect(KaraokePreviewSample.version == 25 && Self.shows.count == 20)
        let all = KaraokeAnimationPreset.curated
        #expect(all.count == 619 && Array(all[579..<599]) == Self.shows)
        #expect(Set(all.map(\.animation)).count == 619 && Set(all.map(\.name)).count == 619)
        let cuts = Self.shows.compactMap(\.animation.lineTransition)
        #expect(Set(cuts.compactMap(\.entryTransition?.group) + cuts.compactMap(\.exitTransition?.group)) == Set(genres))
        let unknown = Data(#"{"entryTransition":"unknown","exitTransition":"filmLeader"}"#.utf8)
        let config = try JSONDecoder().decode(KaraokeLineTransitionConfig.self, from: unknown)
        #expect(config.entryTransition == .none && config.exitTransition == .filmLeader)
    }

    static func animation(_ kind: Kind, lead: Int = 600) -> KaraokeAnimation {
        .init(choreography: .init(entrance: nil, leadInMs: lead, leadOutMs: lead, transition: .init(entry: kind, exit: kind, durationMs: 600)))
    }

    private func portable(_ animation: KaraokeAnimation) {
        let line = Song.karaoke(animation)
        for (w, h) in [(1280, 720), (1920, 1080), (3840, 2160)] {
            let script = Song.script(line, width: w, height: h)
            #expect(script == Song.script(line, width: w, height: h))
            #expect(PlayerRules.problems(script, width: w, height: h).isEmpty)
            let rows = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init)
            #expect(rows.count < KaraokeEventBudget.playbackWarningThreshold)
            #expect(rows.contains { $0.isShape && $0.start < 100 } && rows.contains { $0.isShape && $0.end > 400 })
            #expect(rows.allSatisfy { !$0.isShape || $0.text.contains("\\an5") })
            let bad = rows.filter { row in
                let times = row.numbers("move").flatMap { $0.dropFirst(4) } + row.numbers("fad").flatMap { $0 }
                let changes = PlayerRules.changes(row.text).flatMap { $0.split(separator: ",").prefix(2).compactMap { Double($0) } }
                return (times + changes).contains { $0.truncatingRemainder(dividingBy: 10) != 0 }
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
            #expect(!events.isEmpty && events.flatMap { Song.problems($0, end: 100 + cs) }.isEmpty)
            #expect(events.flatMap { PlayerRules.problems($0) }.isEmpty)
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
            let rules = events.flatMap { PlayerRules.problems($0) + Song.problems($0, start: 40, end: 560) }
            let paths = art.flatMap(Sung.problems)
            #expect(rules.isEmpty && paths.isEmpty, "\(kind) \(layout) \((rules + paths).first ?? "")")
        }
    }

    @Test("Search finds every T number without displaying query-only shorthand", arguments: batch)
    func search(_ kind: Kind) throws {
        let number = try #require(kind.number)
        let key = "t\(number)"
        let results = KaraokeSearchEngine.search(query: key, in: Milestone20cKitTests.effects)
        let result = try #require(results.first { $0.item.id == "transition." + kind.rawValue })
        #expect(result.item.groupTitle == "Transitions & Handoffs")
        #expect(!result.item.keywords.contains(key))
        #expect(OwnedWords.found(in: result.item.title).isEmpty && OwnedWords.found(in: result.matchedTag ?? "").isEmpty)
    }

    @Test("A line with hundreds of words shares the budget with particles and a scene")
    func budget() {
        var animation = Self.animation(.bladeRain)
        animation.particles = .init(density: 1)
        animation.scene = .init(.amberBarrierGrid)
        let syllables = Array(repeating: KaraokeSyllable(text: "la ", romaji: "la ", durationCs: 5), count: 420)
        let text = String(repeating: "la ", count: syllables.count)
        let line = KaraokeLine(index: 0, startMs: 1_000, endMs: 22_000, text: text, romaji: text, syllables: syllables)
        var config = KaraokeRenderConfig()
        config.animation = animation
        let events = KaraokeEngine.script(KaraokeDocument(lines: [line]), config: config)
            .split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init)
        #expect(events.count <= KaraokeEventBudget.hardEventCeiling && events.contains { !$0.isShape })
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

    @Test("Clocks, dates and countdowns draw the marks themselves")
    func counts() {
        for kind in [Kind.filmLeader, .selfDestruct, .midnightStrike, .calendarTear] {
            let events = Song.events(Song.karaoke(Self.animation(kind)))
            #expect(!events.contains { $0.text.contains("\\fn") || (!$0.isShape && $0.letters.contains(where: \.isNumber)) })
            if kind == .midnightStrike {
                #expect(events.filter { $0.isShape && $0.letters == IconicShape.tile }.count == 26)
            } else {
                let digit = KaraokeHandoffShape.centeredDigit(kind == .calendarTear ? 5 : 3)
                // Each calendar page holds, then moves. A countdown digit has one exposure.
                let copies = events.filter { $0.isShape && $0.letters == digit }
                #expect(copies.count == (kind == .calendarTear ? 4 : 2))
                if kind != .calendarTear {
                    let numbers = events.filter(\.isShape).sorted { $0.start < $1.start }.compactMap { event in
                        (1...3).first { KaraokeHandoffShape.centeredDigit($0) == event.letters }
                    }
                    #expect(numbers == [3, 2, 1, 3, 2, 1])
                }
            }
            if kind == .selfDestruct {
                let flashes = events.filter { $0.isShape && $0.letters == IconicShape.tile }
                #expect(flashes.count == 2 && flashes.allSatisfy { $0.end - $0.start <= 8 })
            }
        }
    }
}
