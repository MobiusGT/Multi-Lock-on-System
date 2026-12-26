import CoreGraphics
import Foundation
import Testing
@testable import MultiLockOnSystemKit

/// 19l: words that belong to somebody. No preset and no icon of the app may have one in its name.
enum OwnedWords {
    static let all = [
        "pokémon", "pokemon", "poké", "pokeball", "master ball", "dragon ball", "saiyan", "kamehameha", "naruto", "sharingan", "rasengan", "one piece", "bleach", "bankai", "demon slayer", "kimetsu",
        "nichirin", "breathing", "jujutsu", "sukuna", "domain expansion", "gundam", "newtype", "beam saber", "lightsaber", "zaku", "evangelion", "eva", "nerv", "sailor", "moon prism", "precure", "cardcaptor",
        "sakura card", "madoka", "sword art", "aincrad", "re:zero", "konosuba", "love live", "idolmaster", "bang dream", "hatsune", "miku", "vocaloid", "attack on titan", "titan", "one punch", "my hero",
        "hunter x", "nen", "stand", "jojo", "death note", "fullmetal", "ghibli", "totoro", "digimon", "yu-gi-oh", "beyblade", "macross", "valkyrie", "akira", "cowboy bebop", "zelda", "triforce", "mario",
        "final fantasy", "materia", "dragon quest", "nintendo", "sega", "playstation", "crunchyroll", "funimation", "aniplex", "toei", "shueisha", "bandai", "shonen jump", "star wars", "marvel",
        // 20b
        "plasma wings of light", "orbital funnel", "mega-particle", "mega particle", "beam rifle", "positron cannon", "silver instinct", "ultra instinct",
    ]

    /// Whole words only, so `Standby` is no `stand`, and neither is the notice of a TV station (T95 **Please Stand By**).
    static func found(in name: String) -> [String] {
        let exact = name.lowercased(), words = (" " + exact.map { $0.isLetter || $0.isNumber ? String($0) : " " }.joined() + " ").replacing(" please stand by ", with: " ")
        return all.filter { word in words.contains(" \(word) ") || (word.contains { !$0.isLetter } && exact.contains(word)) }
    }
}

@Suite("19l Icons of the app")
struct KaraokeBuiltInIconTests {
    private static let icons = CompositeVectorIcon.builtIn + CompositeVectorIcon.settings

    @Test("There are more than 20, each with a name of its own that belongs to nobody else") func names() {
        #expect(CompositeVectorIcon.builtIn.count == 23 && CompositeVectorIcon.settings.count == 11 && Set(Self.icons.map(\.name)).count == Self.icons.count)
        for icon in Self.icons { #expect(!icon.name.isEmpty && OwnedWords.found(in: icon.name) == []) }
        #expect(OwnedWords.found(in: "Sakura Card Trick") == ["sakura card"] && OwnedWords.found(in: "Standby") == [] && OwnedWords.found(in: "EVA-01") == ["eva"])
        #expect(CompositeVectorIcon.builtIn.count { $0.layers.count > 1 } >= 20)
    }

    @Test("Each fills its box, stands in the middle of it, and stays within the limits", arguments: icons)
    func bounds(_ icon: CompositeVectorIcon) throws {
        let box = icon.layers.reduce(CGRect.null) { $0.union($1.path.boundingBoxOfPath) }
        // Curves stay a little inside of their points, and pixel art has whole squares.
        #expect((180...201).contains(max(box.width, box.height)) && abs(box.midX) <= 1 && abs(box.midY) <= 1, "\(box)")
        #expect(icon.layers.count <= CompositeVectorIcon.maxLayers && icon.vertexCount <= CompositeVectorIcon.maxVertices)
        #expect(icon.layers.allSatisfy { $0.colorHex.isEmpty || ASSExporter.assColorCode(fromHex: $0.colorHex) != nil } && icon.layers.allSatisfy { (0.1...1).contains($0.opacity) })
        #expect(try JSONDecoder().decode(CompositeVectorIcon.self, from: JSONEncoder().encode(icon)) == icon)
        #expect(icon.script.components(separatedBy: "Dialogue:").count - 1 == icon.layers.count)
    }
}

@Suite("19l The bouncing guide")
struct KaraokeBouncingGuideTests {
    private static let everything = KaraokeGuideMotion(squashes: true, spins: true, flashes: true, wobbles: true, pushesDown: true)

    private func animation(_ motion: KaraokeGuideMotion?, icon: CompositeVectorIcon? = nil) -> KaraokeAnimation {
        KaraokeAnimation(fillEffect: .bouncingBallGuide, guideIcon: icon, guideMotion: motion)
    }

    private func events(_ motion: KaraokeGuideMotion?, icon: CompositeVectorIcon? = nil, fill: KaraokeTagStyle = .kf) -> [ScriptEvent] {
        Song.events(Song.karaoke(animation(motion, icon: icon), fill))
    }

    @Test("Without an option the guide is what it was, and only a guide presses syllables down") func off() {
        for icon in [nil, CompositeVectorIcon.catPaw] { #expect(events(nil, icon: icon) == events(.plain, icon: icon)) }
        #expect(!animation(nil).splitsSyllables && !animation(.init(squashes: true)).splitsSyllables && animation(.init(pushesDown: true)).splitsSyllables)
        var other = KaraokeAnimation.none
        other.guideMotion = Self.everything
        #expect(Song.script(Song.karaoke(other)) == Song.script(Song.karaoke(.none)))
    }

    /// How far below its place each syllable is at a time of its event. `\frz` turns it around a point far to its left.
    private func depth(_ event: ScriptEvent, at ms: Double) throws -> Double {
        let origin = try #require(event.numbers("org").first), place = try #require((event.numbers("pos") + event.numbers("move")).first), reach = place[0] - origin[0]
        var angle = 0.0
        for change in event.text.matches(of: /\\frz(-?[\d.]+)/).prefix(1) where !event.text[..<change.range.lowerBound].contains("\\t(") { angle = Double(change.output.1)! }
        for step in event.text.matches(of: /\\t\((\d+),(\d+)[^()]*?\\frz(-?[\d.]+)/) {
            let (from, to, end) = (Double(step.output.1)!, Double(step.output.2)!, Double(step.output.3)!)
            if ms >= to { angle = end } else if ms > from { angle += (end - angle) * (ms - from) / (to - from) }
        }
        return -sin(angle * .pi / 180) * reach
    }

    @Test("A syllable goes down as the guide lands, flattens a little, and is back before the next one", arguments: [KaraokeTagStyle.k, .kf, .ko])
    func pushDown(_ fill: KaraokeTagStyle) throws {
        let sung = events(.init(pushesDown: true), fill: fill).filter { !$0.isShape && !$0.numbers("org").isEmpty }
        #expect(sung.count >= 7, "\(sung.count)")
        // 28 hundredths each, and a quarter of that on the ground: 7. The font has 72 pixels at 1080 lines.
        for event in sung.prefix(7) {
            let depths = try stride(from: 0.0, through: Double(event.end - event.start) * 10, by: 10).map { try depth(event, at: $0) }, deepest = try #require(depths.max()), place = try #require(depths.firstIndex(of: deepest)), last = try #require(depths.last)
            #expect(deepest > 5 && deepest < 20, "\(deepest)")
            #expect(place <= 7 && abs(depths[0]) < 0.5 && abs(last) < 0.5, "Down at once and back at the end: \(depths)")
            #expect(depths.contains { $0 < 0 }, "It springs up a little")
            #expect(event.text.contains("\\fscy"))
        }
        // The ones that are not sung now stand still.
        #expect(events(nil, fill: fill).allSatisfy { $0.numbers("org").isEmpty })
    }

    @Test("Each part adds what it says: size, turns, a light and a wobble with stars") func parts() {
        let plain = events(.init(pushesDown: true), icon: .captureCapsule).filter(\.isShape)
        let squash = events(.init(squashes: true), icon: .captureCapsule).filter(\.isShape), spin = events(.init(spins: true), icon: .captureCapsule).filter(\.isShape)
        let flash = events(.init(flashes: true, pushesDown: true), icon: .captureCapsule).filter(\.isShape), wobble = events(.init(wobbles: true, pushesDown: true), icon: .captureCapsule).filter(\.isShape)
        #expect(plain.allSatisfy { !$0.text.contains("\\frz") && !$0.text.contains(#/\\t\([^)]*\\fscx/#) })
        #expect(squash.count { $0.text.contains(#/\\t\(0,\d+,\\fscx[\d.]+\\fscy[\d.]+\)/#) } >= 7 * 2)
        #expect(spin.contains { $0.text.contains("\\frz-360)") })
        #expect(flash.count == plain.count + 7 && flash.count { $0.text.contains("\\1c&HFFFFFF&\\1a&H30&") } == 7)
        #expect(wobble.contains { $0.text.contains("\\frz18)") && $0.text.contains("\\frz-18)") } && wobble.count { $0.text.contains("\\1c&H5ED7FF&") } == 3)
    }

    @Test("The guide flies along a curve that is highest in the middle, with all layers of its icon at one place") func way() throws {
        let icon = CompositeVectorIcon.catPaw, shapes = events(.init(spins: true, opticalHitboxEnabled: false), icon: icon).filter(\.isShape)
        #expect(shapes.count.isMultiple(of: icon.layers.count))
        let moves = shapes.compactMap { $0.numbers("move").first?.prefix(4) }, first = stride(from: 0, to: moves.count, by: icon.layers.count).map { Array(moves[$0]) }
        #expect(moves.count == shapes.count && first.flatMap { move in Array(repeating: move, count: icon.layers.count) } == moves.map(Array.init))
        // The first hop starts at its first syllable, so its parts are the ones after the way in.
        let hop = first.dropFirst().prefix { $0[0] < first[1][0] + 200 }, heights = hop.prefix(4).map { $0[1] } + [hop.prefix(4).last![3]]
        #expect(heights.count >= 4 && heights.min()! < heights[0] - 20 && abs(heights[0] - heights.last!) < 1, "\(heights)")
        for (one, next) in zip(first, first.dropFirst()) { #expect(abs(one[2] - next[0]) < 0.02 && abs(one[3] - next[1]) < 0.02, "It never jumps") }
    }

    @Test("Any icon with every option stays within the limits at any size, also on a line with very many syllables", arguments: CompositeVectorIcon.builtIn)
    func limits(_ icon: CompositeVectorIcon) throws {
        let long = try #require(CueKaraoke(evenly: "itsuka kitto kimi to futari de mita ano hoshizora no shita de mou ichido aeru to shinjite iru kara", durationMs: 9_000, tagStyle: .kf, style: KaraokeStyle().animated(animation(Self.everything, icon: icon))))
        for (karaoke, end) in [(Song.karaoke(animation(Self.everything, icon: icon)), 4_000), (Song.karaoke(animation(Self.everything, icon: icon), lead: 0), 1_100), (long, 10_000)] {
            for (width, height) in [(1_280, 720), (3_840, 2_160)] {
                let events = Song.events(karaoke, end: end, width: width, height: height)
                #expect(events.count <= KaraokeAnimation.maxEventsPerLine && events.contains(where: \.isShape))
                for event in events { #expect(Song.problems(event, end: end / 10) == [], "\(event)") }
                #expect(events == Song.events(karaoke, end: end, width: width, height: height))
            }
        }
    }

    @Test("The options are kept in a preset and in a .gatx file, and a file of before has none") func stored() throws {
        let animation = animation(.init(squashes: true, pushesDown: true), icon: .penlight), data = try JSONEncoder().encode(animation)
        #expect(try JSONDecoder().decode(KaraokeAnimation.self, from: data) == animation)
        let older = try JSONEncoder().encode(self.animation(nil)), read = try JSONDecoder().decode(KaraokeAnimation.self, from: older)
        #expect(!String(decoding: older, as: UTF8.self).contains("guideMotion") && read.guideMotion == nil)
        #expect(try JSONDecoder().decode(KaraokeGuideMotion.self, from: Data("{\"spins\": true, \"flashes\": 4}".utf8)) == .init(spins: true, opticalHitboxEnabled: false))
        let preset = KaraokeAnimationPreset(name: "Mine", fill: .kf, animation: animation), file = try KaraokeGATXCodec.encode(.init(preset))
        #expect(try KaraokeGATXCodec.decode(file).presets.first?.animation == animation)
    }
}
