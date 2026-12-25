import CoreGraphics
import Foundation
import Testing
@testable import MultiLockOnSystemKit

/// 19n: gradients in every direction, both ways, that flow, and that go where the letters go.
@Suite("19n Gradient directions and movement")
struct KaraokeGradientMotionTests {
    private static let red = "&H0000FF&", blue = "&HFF0000&", stops = ["#FF0000", "#0000FF"], usual = KaraokeEffectAmount()

    private static func colors(_ tag: String, _ text: String) -> [String] { text.components(separatedBy: "\\\(tag)").dropFirst().map { String($0.prefix(9)) } }

    /// The color of a band of the whole line, from the top one to the bottom one.
    private static func bands(_ gradient: KaraokeGradientConfig, _ tag: String = "1c") -> [String] {
        Song.events(Song.karaoke(KaraokeAnimation(gradient: gradient))).sorted { ($0.numbers("clip").first?[1] ?? 0) < ($1.numbers("clip").first?[1] ?? 0) }.compactMap { colors(tag, $0.text).first }
    }

    // MARK: Directions

    @Test("Every direction runs both ways, for the letters, the next ones, the outline or both, with two to five colors", arguments: GradientMode.allCases, GradientTarget.allCases)
    func directions(_ mode: GradientMode, _ target: GradientTarget) {
        let all = ["#FF0000", "#FFFF00", "#00FF00", "#00FFFF", "#0000FF"]
        for count in 2...5 {
            let still = KaraokeGradientConfig(stops: Array(all.prefix(count)), target: target, mode: mode)
            var flipped = still
            flipped.flip()
            for fill in [KaraokeTagStyle.k, .kf, .ko] {
                for gradient in [still, flipped] {
                    let animation = KaraokeAnimation(beats: [.hop: Self.usual], gradient: gradient), script = Song.script(Song.karaoke(animation, fill))
                    #expect(PlayerRules.problems(script, width: 1_920, height: 1_080) == [] && Song.events(Song.karaoke(animation, fill)).allSatisfy { Song.problems($0, end: 400) == [] })
                }
            }
            // The same bands with the colors the other way round.
            if mode == .vertical {
                let tag = target == .secondary ? "2c" : target == .outline ? "3c" : "1c"
                #expect(Self.bands(still, tag) == Self.bands(flipped, tag).reversed() && Self.bands(still, tag).first == Self.red)
            }
            flipped.flip()
            #expect(flipped == still)
        }
    }

    @Test("Along the line, a flipped gradient starts with its last color") func alongTheLine() {
        func letters(_ isReversed: Bool, _ mode: GradientMode) -> [String] {
            Song.events(Song.karaoke(KaraokeAnimation(gradient: .init(stops: Self.stops, mode: mode, isReversed: isReversed)))).flatMap { Self.colors("1c", $0.text) }
        }
        #expect(letters(false, .perCharacterStep) == letters(true, .perCharacterStep).reversed() && letters(true, .perCharacterStep).first == Self.blue)
        #expect(letters(true, .horizontalPerSyllable).prefix(2) == [Self.blue, Self.red])
    }

    @Test("The next letters have the colors until they are sung") func next() {
        let events = Song.events(Song.karaoke(KaraokeAnimation(gradient: .init(stops: Self.stops, target: .secondary))))
        #expect(events.count == 8 && events.allSatisfy { $0.text.contains("\\2c") && $0.text.contains("\\kf28") } && Set(events.flatMap { Self.colors("2c", $0.text) }).count == 8)
    }

    @Test("Corner to corner and in a wave, every letter has bands of its own") func corners() {
        for mode in [GradientMode.diagonal, .wave] {
            let events = Song.events(Song.karaoke(KaraokeAnimation(gradient: .init(stops: Self.stops, mode: mode))))
            #expect(events.count == 5 && events.allSatisfy { Set(Self.colors("1c", $0.text)).count > 6 && $0.numbers("clip").count == 1 }, "\(mode)")
        }
    }

    @Test("No parts of a line push each other away: at the same time and in the same layer, all of them have a place") func places() {
        for preset in KaraokeAnimationPreset.builtIn {
            for fill in preset.fill.map({ [$0] }) ?? KaraokeTagStyle.allCases {
                // libass moves a text that is on top of another one, unless it has a place or something in it changes.
                let loose = Song.events(Song.karaoke(preset.animation, fill)).filter { event in !["\\pos(", "\\move(", "\\t("].contains { event.text.contains($0) } }
                for (place, event) in loose.enumerated() {
                    #expect(!loose[(place + 1)...].contains { $0.layer == event.layer && $0.start < event.end && event.start < $0.end }, "\(preset.name) \(fill): \(event.text.prefix(120))")
                }
            }
        }
    }

    // MARK: Flow

    @Test("Colors flow through the bands and the letters, and are the still ones at first", arguments: GradientMode.allCases) func flow(_ mode: GradientMode) {
        for target in GradientTarget.allCases {
            let still = KaraokeGradientConfig(.rainbow, target: target, mode: mode)
            var flowing = still
            flowing.flowSeconds = 1
            for animation in [KaraokeAnimation(), KaraokeAnimation(beats: [.pop: Self.usual])] {
                func events(_ gradient: KaraokeGradientConfig) -> [ScriptEvent] {
                    var animation = animation
                    animation.gradient = gradient
                    return Song.events(Song.karaoke(animation, .k))
                }
                let tag = target == .secondary ? "2c" : target == .outline ? "3c" : "1c", moving = events(flowing)
                #expect(moving.count == events(still).count && moving == events(flowing) && moving.allSatisfy { Song.problems($0, end: 400) == [] })
                // In an event of its own, a syllable that comes next has them as its first color.
                let flows = moving.flatMap { $0.text.components(separatedBy: "\\t(").dropFirst() }.contains { $0.contains("\\\(tag)&H") || target == .secondary && $0.contains("\\1c&H") }
                #expect(flows, "\(mode) \(target)")
                #expect(Self.colors(tag, moving.first?.text ?? "").first == Self.colors(tag, events(still).first?.text ?? "").first, "\(mode) \(target)")
            }
            // A slow one has fewer steps than a fast one.
            var slow = flowing
            slow.flowSeconds = 8
            func steps(_ gradient: KaraokeGradientConfig) -> Int { Song.script(Song.karaoke(KaraokeAnimation(gradient: gradient))).count(of: "\\t(") }
            #expect(steps(slow) < steps(flowing) && steps(slow) > 0, "\(mode) \(target)")
        }
    }

    // MARK: Movement

    @Test("Bands rise and fall with letters that jump, in the same time and just as far") func lockstep() throws {
        for (beats, isUpDown) in [([KaraokeBeatEffect.hop: Self.usual], true), ([.typeJumpHold: Self.usual], true)] {
            func moving(_ isSynced: Bool) -> [ScriptEvent] {
                Song.events(Song.karaoke(KaraokeAnimation(beats: beats, gradient: .init(.fire, isMotionSynced: isSynced)), .k)).filter { !$0.numbers("move").isEmpty }
            }
            let synced = moving(true)
            #expect(!synced.isEmpty && isUpDown)
            var checked = 0
            for event in synced where event.numbers("clip").count >= 2 {
                let move = event.numbers("move")[0], clips = event.numbers("clip"), away = move[3] - move[1]
                let inner = clips.indices.dropFirst().filter { _ in clips[0][1] > 0 && clips[0][3] < 1_080 }
                for place in inner.prefix(1) {
                    #expect(abs(clips[place][1] - clips[0][1] - away) <= 1 && abs(clips[place][3] - clips[0][3] - away) <= 1, "\(event.text)")
                    checked += 1
                }
                if move.count == 6, let times = event.text.firstMatch(of: /\\t\((\d+),(\d+),(?:[\d.]+,)?\\clip/) { #expect(Double(times.output.1) == move[4] && Double(times.output.2) == move[5], "\(event.text)") }
            }
            #expect(checked > 6, "\(checked)")
            // Without it, the bands stay where they are, as before.
            #expect(moving(false).allSatisfy { !$0.text.contains(#/\\t\([^()]*\\clip\(/#) })
        }
    }

    @Test("Letters that turn have one color, so no straight edge cuts them", arguments: [
        KaraokeAnimation(beats: [.spin3D: usual]), KaraokeAnimation(beats: [.pendulumSwing: usual]), KaraokeAnimation(beats: [.tilt: usual]), KaraokeAnimation(popReturn: .init(.tiltPop)),
        KaraokeAnimation(signatures: [.init(.carouselOrbit3D)]), KaraokeAnimation(signatures: [.init(.doubleFlipVanish720)]), KaraokeAnimation(signatures: [.init(.dominoWaveFlip, isOn: true)]),
    ])
    func turning(_ animation: KaraokeAnimation) {
        for mode in [GradientMode.vertical, .diagonal, .wave] {
            var synced = animation, free = animation
            synced.gradient = .init(.sunset, mode: mode, isMotionSynced: true)
            free.gradient = .init(.sunset, mode: mode)
            func cut(_ animation: KaraokeAnimation) -> Int {
                Song.events(Song.karaoke(animation, .k)).count { event in
                    let turns = event.text.matches(of: /\\fr[xyz](-?[\d.]+)/).contains { (Double($0.output.1) ?? 0).truncatingRemainder(dividingBy: 360) != 0 || $0.output.1.contains("360") || $0.output.1.contains("720") }
                    return turns && event.numbers("clip").contains { $0[0] > 0 || $0[1] > 0 || $0[2] < 1_920 || $0[3] < 1_080 }
                }
            }
            #expect(cut(synced) == 0 && cut(free) > 0, "\(mode) \(animation)")
            // The colors run together before a turn and apart again after it.
            #expect(Song.events(Song.karaoke(synced, .k)).contains { $0.text.contains(#/\\t\([^()]*\\1c&H/#) })
        }
    }

    // MARK: Storage

    @Test("A gradient of before is the same text as before, and has none of the new things") func storage() throws {
        let old = KaraokeGradientConfig(.sunset, isUltra: true), data = try JSONEncoder().encode(old)
        #expect(!String(decoding: data, as: UTF8.self).contains(#/isReversed|flowSeconds|isMotionSynced/#))
        #expect(try JSONDecoder().decode(KaraokeGradientConfig.self, from: data) == old)
        let new = KaraokeGradientConfig(.ice, target: .secondary, mode: .wave, isReversed: true, flowSeconds: 1.5, isMotionSynced: true)
        #expect(try JSONDecoder().decode(KaraokeGradientConfig.self, from: JSONEncoder().encode(new)) == new)
        let odd = try JSONDecoder().decode(KaraokeGradientConfig.self, from: Data(##"{"stops":["#FF0000","#0000FF"],"target":"fill","mode":"vertical","flowSeconds":900,"isReversed":7}"##.utf8))
        #expect(odd.flowSeconds == 8 && !odd.isReversed && !odd.isMotionSynced)
    }
}
