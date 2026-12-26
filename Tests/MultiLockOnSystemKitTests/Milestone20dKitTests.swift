import CryptoKit
import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("20d Guide movements")
struct Milestone20dKitTests {
    @Test("The first 459 curated presets still encode exactly as at 334d67d")
    func legacyBytes() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let bytes = try encoder.encode(Array(KaraokeAnimationPreset.curated.prefix(459)))
        #expect(Data(SHA256.hash(data: bytes)).base64EncodedString() == "d1bToYmr88KkgoqOlxXzqDDa0Zdivpi54j8GDHaLsGc=")
    }
}

extension Milestone20dKitTests {
    typealias Movement = KaraokeGuideMovement
    static let movements = Movement.activeCases
    static let showcases = KaraokePresetCategory.guideMovements.presets

    private func animation(_ movement: Movement, _ icon: CompositeVectorIcon? = nil) -> KaraokeAnimation {
        KaraokeAnimation(fillEffect: .bouncingBallGuide, guideIcon: icon, guideMotion: .init(movement: movement))
    }

    @Test("Stable identifiers, omission for Classic, and harmless unknown styles")
    func storage() throws {
        #expect(Movement.Category.allCases.map { $0.movements.count } == [1, 16, 16])
        #expect(Movement.Category.allCases.flatMap(\.movements) == Movement.allCases)
        #expect(KaraokePresetCategory.allCases.last == .guideMovements && KaraokePreviewSample.version == 11)
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        for raw in ["{}", #"{"movement":"futurePath"}"#, #"{"movement":false}"#] {
            let guide = try decoder.decode(KaraokeGuideMotion.self, from: Data(raw.utf8))
            #expect(guide == .plain)
            #expect(try !String(decoding: encoder.encode(guide), as: UTF8.self).contains("movement"))
        }
        #expect(try decoder.decode(Movement.self, from: Data(#""futurePath""#.utf8)) == .classicHop)
        let scripts = Set(Self.movements.map { Song.script(Song.karaoke(animation($0))) })
        #expect(scripts.count == 32)
    }

    @Test("Every movement works on every icon, including layered custom art", arguments: movements)
    func icons(_ movement: Movement) throws {
        let paths = ["m -80 -20 l 0 -20 0 20 -80 20", "m 0 -40 l 80 -40 80 40 0 40"]
        let custom = try #require(CompositeVectorIcon(name: "Two Tiles", layers: paths.enumerated().compactMap { i, path in
            .init(drawing: path, colorHex: i == 0 ? "#60F0BA" : "#5500EE", opacity: i == 0 ? 0.8 : 1)
        }))
        let icons = KaraokeSearchCatalog.icons.map(\.value)
        #expect(icons.count == 146)
        for icon in icons + [custom] {
            let style = KaraokeStyle().animated(animation(movement, icon))
            let cue = CueKaraoke(leadCs: 0, syllables: [.init(text: "ha", durationCs: 8), .init(text: "na", durationCs: 24)], style: style)
            let events = Song.events(cue, end: 1_320, width: 1_280, height: 720)
            let first = events.filter { $0.start == 100 && $0.isShape }
            #expect(first.count >= icon.layers.count && events.count <= 5_000, "\(movement) / \(icon.name)")
        }
        var animation = animation(movement, custom)
        animation.setGuideTrack(.glowingCometRibbon)
        animation.setBounceImpact(.starburstSparks)
        animation.setGuide(\.pushesDown, true)
        animation.setGuide(\.squashes, true)
        try check(.init(name: movement.title, fill: .kf, animation: animation))
    }

    private func check(_ preset: KaraokeAnimationPreset) throws {
        let data = try KaraokeGATXCodec.encode(.init(preset))
        let file = try KaraokeGATXCodec.decode(data)
        #expect(file.changes.isEmpty)
        let decoded = try #require(file.presets.first)
        #expect(decoded.animation == preset.animation && decoded.name == preset.name && decoded.palette == preset.palette)
        #expect(preset.animation.audioReactive == nil && OwnedWords.found(in: preset.name).isEmpty)
        let cue = Song.karaoke(preset.animation, preset.fill ?? .kf)
        let script = Song.script(cue)
        #expect(script == Song.script(cue))
        #expect(PlayerRules.problems(script, width: 1_920, height: 1_080).isEmpty, "\(preset.name)")
        let events = Song.events(cue)
        #expect(events.contains(where: \.isShape) && events.allSatisfy { Song.problems($0, end: 400).isEmpty })
        #expect(PlayerRules.problems(KaraokePreviewSample(preset).script, width: 1_280, height: 720).isEmpty)
    }

    @Test("Sixteen original cards keep their artwork, palette and search metadata")
    func presets() throws {
        let all = KaraokeAnimationPreset.curated
        #expect(all.count == 475 && Array(all.suffix(16)) == Self.showcases)
        #expect(Set(Self.showcases.compactMap { $0.animation.guideMotion?.movement }).count == 16)
        #expect(Self.showcases.count { $0.animation.guideIcon != nil } == 15)
        for preset in Self.showcases {
            let item = try #require(KaraokeSearchCatalog.presets.first { $0.title == preset.name })
            let motion = try #require(preset.animation.guideMotion)
            #expect(item.keywords.contains(motion.movement.title) && preset.palette != nil)
            try check(preset)
        }
    }

    @Test("Misspellings and shorthand find movements without leaking into labels")
    func search() {
        let effects = KaraokeSearchCatalog.effects, index = KaraokeSearchIndex(effects)
        for (i, kind) in Self.movements.enumerated() {
            let id = "movement." + kind.rawValue
            let matches = KaraokeSearchEngine.search(query: "m\(i + 1)", in: index)
            #expect(matches.contains { $0.item.id == id }, "\(kind)")
            #expect(matches.allSatisfy { $0.matchedTag.map { KaraokeSearchTheme(rawValue: $0) != nil } ?? true })
        }
        for (query, title) in [("skatebord", "Skateboard"), ("quadspin", "Quad Jump"), ("fig8", "Figure-Eight Weave"), ("dualhook", "Wire and Gas")] {
            #expect(KaraokeSearchEngine.search(query: query, in: index).contains { $0.item.title == title }, "\(query)")
        }
    }

    @Test("Hover keeps five pixels above the optical landing, including negative offsets")
    func hover() throws {
        for icon in [nil, CompositeVectorIcon.catPaw] {
            func heights(_ kind: Movement, offset: Double) throws -> [Double] {
                var value = animation(kind, icon)
                value.setGuide(\.contactOffsetPx, offset)
                let events = Song.events(Song.karaoke(value), width: 1_280, height: 720)
                return try (0..<7).map { i in
                    let first = try #require(events.first { $0.start == 160 + i * 28 && $0.isShape })
                    return try #require((first.numbers("move") + first.numbers("pos")).first)[1]
                }
            }
            let baseline = try heights(.baselineRoll, offset: 0)
            for offset in [-4.0, 0, 2] {
                let floating = try heights(.neverQuiteLands, offset: offset)
                for (base, y) in zip(baseline, floating) { #expect(abs(base - y - 5 - max(0, offset)) < 0.05) }
            }
        }
    }

    @Test("Both guides exist at once", arguments: [Movement.catch, .leapfrog, .spinningClash, .everywhereAtOnce])
    func partners(_ movement: Movement) throws {
        let events = Song.events(Song.karaoke(animation(movement)))
        let guides = events.filter { $0.isShape && $0.text.contains("\\3c&HFFFFFF&") && $0.start <= 167 && $0.end > 167 }
        #expect(guides.count >= 2)
    }

    @Test("Staircase uses stored F0 without Follow the Sound and the same tune for missing or unvoiced notes")
    func pitch() throws {
        let style = animation(.staircase)
        #expect(style.needsPitch && style.needsSound && style.audioReactive == nil)
        var line = Song.karaoke(style)
        let fallback = Song.script(line)
        let voice = (0..<KaraokeAudioAnalysis.sampleRate * 4).map { i in
            Float(sin(2 * Double.pi * (i < 32_000 ? 110 : 440) * Double(i) / 16_000))
        }
        var sound = try KaraokeAudioAnalysis.envelope(voice: voice, startMs: 8_000)
        line.sound = sound.from(8_000)
        #expect(fallback == Song.script(line))
        sound = try KaraokeAudioAnalysis.envelope(voice: voice, startMs: 8_000, includePitch: true)
        let slice = try #require(sound.line(fromMs: 8_000, toMs: 12_000))
        let low = try #require(slice.stairHeight(atMs: 800)), high = try #require(slice.stairHeight(atMs: 2_400))
        #expect(high > low)
        line.sound = try JSONDecoder().decode(KaraokeSoundEnvelope.self, from: JSONEncoder().encode(slice))
        #expect(Song.script(line) != fallback && line.sound == slice)
        sound.keepPitch(.init(startMs: 8_000, values: []))
        line.sound = sound.from(8_000)
        #expect(Song.script(line) == fallback)
    }

    @Test("Stair treads stay level over different letters, spins complete four turns and the skateboard jumps only over spaces")
    func keyframes() throws {
        func shapes(_ kind: Movement) -> [ScriptEvent] {
            let cue = CueKaraoke(leadCs: 0, syllables: ["a", "ha ", "u"].map { .init(text: $0, durationCs: 60) },
                                  style: KaraokeStyle().animated(animation(kind)))
            return Song.events(cue).filter { $0.isShape && $0.start < 220 }
        }
        let stairs = shapes(.staircase).compactMap { $0.numbers("move").first }
        #expect(stairs.count >= 8 && stairs.allSatisfy { $0[0] == $0[2] || $0[1] == $0[3] })
        let quad = shapes(.quadJump).filter { $0.start < 160 }
        #expect(quad.contains { $0.text.contains("\\fry1440") })
        let board = shapes(.skateboard)
        #expect(!board.contains { $0.start < 160 && $0.text.contains("\\frz") })
        #expect(board.contains { $0.start >= 160 && $0.text.contains("\\frz") })
        let roll = shapes(.baselineRoll)
        #expect(roll.contains { $0.text.contains("\\frz-360") })
    }

    @Test("Each track follows the selected path and leaves room for landing shapes")
    func tracks() {
        for track in KaraokeGuideTrackKind.activeCases {
            func render(_ kind: Movement) -> [ScriptEvent] {
                var value = animation(kind)
                value.setGuideTrack(track)
                value.setBounceImpact(.starburstSparks)
                return Song.events(Song.karaoke(value)).filter { $0.isShape && !$0.text.contains("\\3c&HFFFFFF&") }
            }
            let steps = render(.staircase), moon = render(.moonGravity)
            #expect(!steps.isEmpty && steps != moon, "\(track)")
            #expect(steps.allSatisfy { PlayerRules.problems($0).isEmpty })
        }
    }

    @Test("Long lines share the ceiling with tracks, push-down and impacts")
    func budget() throws {
        let icon = try #require(KaraokeSearchCatalog.icons.map(\.value).max { $0.layers.count < $1.layers.count })
        for kind in [Movement.spinningClash, .parachute, .wireAndGas, .quadJump, .leapfrog] {
            let guide = KaraokeGuideMotion(squashes: true, flashes: true, pushesDown: true, trackKind: .prismaticRainbowArc,
                                           impact: .init(.glitterSpray), movement: kind)
            let value = KaraokeAnimation(fillEffect: .bouncingBallGuide, guideIcon: icon, guideMotion: guide)
            let line = CueKaraoke(leadCs: 20, syllables: (0..<100).map { _ in .init(text: "la", durationCs: 20) },
                                  style: KaraokeStyle(fontSize: 20).animated(value))
            let events = Song.events(line, end: 22_000)
            #expect(events.count <= 5_000 && events.contains { $0.isShape && $0.start >= 2_000 })
        }
    }
}
