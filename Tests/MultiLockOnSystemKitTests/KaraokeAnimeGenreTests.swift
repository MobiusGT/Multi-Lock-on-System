import CoreGraphics
import Foundation
import Testing
@testable import MultiLockOnSystemKit

/// 19l: what mpv and IINA need from a script. Both draw `.ass` with libass.
enum PlayerRules {
    static func problems(_ script: String, width: Int, height: Int) -> [String] {
        var problems: [String] = []
        for line in ["PlayResX: \(width)", "PlayResY: \(height)", "LayoutResX: \(width)", "LayoutResY: \(height)", "ScaledBorderAndShadow: yes"] where !script.contains("\n\(line)\n") { problems.append(line) }
        let events = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init)
        if events.isEmpty { problems.append("no events") }
        if events.count > KaraokeAnimation.maxEventsPerLine { problems.append("\(events.count) events") }
        for event in events { problems += self.problems(event) }
        return problems
    }

    static func problems(_ event: ScriptEvent) -> [String] {
        var problems: [String] = []
        // A shape has its anchor and its place, so it is where it belongs at every size.
        if event.isShape {
            if !event.text.contains(#/\\an[1-9]/#) { problems.append("a shape without \\an: \(event.text)") }
            if event.numbers("pos").isEmpty && event.numbers("move").isEmpty { problems.append("a shape without a place: \(event.text)") }
        }
        for change in changes(event.text) where change.contains("clip(m") || change.contains(#/clip\(\d+,m/#) { problems.append("a moving vector clip: \(change)") }
        for blur in event.text.matches(of: /\\(?:blur|be)(-?[\d.]+)/) where Double(blur.output.1).map({ !(0...10).contains($0) }) ?? true { problems.append("\(blur.output.0)") }
        return problems
    }

    /// What is inside of each `\t(…)`, with the brackets in it.
    static func changes(_ text: String) -> [Substring] {
        var found: [Substring] = [], rest = text[...]
        while let start = rest.range(of: "\\t(")?.upperBound {
            var depth = 1, end = start
            while end < rest.endIndex, depth > 0 {
                depth += rest[end] == "(" ? 1 : rest[end] == ")" ? -1 : 0
                end = rest.index(after: end)
            }
            found.append(rest[start..<end])
            rest = rest[start...]
        }
        return found
    }
}

@Suite("19l Anime genres")
struct KaraokeAnimeGenreTests {
    @Test("Ten genres bring the app to more than 200 presets, each with a name of its own that belongs to nobody else") func names() {
        let genres = KaraokePresetCategory.genres, presets = genres.flatMap(\.presets)
        #expect(genres.count == 10 && Set(genres.map(\.title)).count == 10 && Set(KaraokePresetCategory.allCases.map(\.title)).count == KaraokePresetCategory.allCases.count)
        #expect(presets.count == 78 && genres.allSatisfy { $0.presets.count >= 7 } && KaraokeAnimationPreset.curated.count == 483)
        #expect(Set(KaraokeAnimationPreset.builtIn.map(\.name)).count == KaraokeAnimationPreset.builtIn.count)
        for name in presets.map(\.name) + genres.map(\.title) { #expect(OwnedWords.found(in: name) == [], "\(name)") }
        // No two of them look the same.
        #expect(Set(presets.map(\.animation)).count == presets.count)
    }

    @Test("They use every slot, whole lines, icons and guides") func variety() {
        let animations = KaraokePresetCategory.genres.flatMap(\.presets).map(\.animation)
        #expect(animations.count { $0.choreography != nil } >= 12 && animations.count { $0.backdrop?.icon != nil } >= 15 && animations.count { $0.guideMotion != nil } >= 8)
        #expect(animations.count { $0.guideMotion?.pushesDown == true } >= 4 && animations.contains { $0.particles?.icon != nil })
        #expect(animations.contains { $0.popReturn != nil } && animations.contains { $0.glowOutline != nil } && animations.contains { $0.popOff != nil } && animations.count { $0.gradient != nil } >= 10)
    }

    @Test("Every preset keeps the rules of mpv and IINA at 720, 1080 and 2160 lines", arguments: KaraokePresetCategory.genres)
    func players(_ genre: KaraokePresetCategory) {
        for preset in genre.presets {
            for (width, height) in [(1_280, 720), (1_920, 1_080), (3_840, 2_160)] {
                for style in [KaraokeStyle(), KaraokeStyle.presets[1]] {
                    let script = Song.script(Song.karaoke(preset.animation, preset.fill ?? .kf, style: style), width: width, height: height)
                    #expect(PlayerRules.problems(script, width: width, height: height) == [], "\(preset.name)")
                }
            }
            #expect(PlayerRules.problems(KaraokePreviewSample(preset).script, width: 1_280, height: 720) == [], "\(preset.name)")
        }
    }

    @Test("The presets of before keep them too") func older() {
        for preset in KaraokeAnimationPreset.curated where KaraokePresetCategory(of: preset.name).map(KaraokePresetCategory.genres.contains) != true {
            #expect(PlayerRules.problems(Song.script(Song.karaoke(preset.animation, preset.fill ?? .kf), width: 3_840, height: 2_160), width: 3_840, height: 2_160) == [], "\(preset.name)")
        }
    }

    @Test("The rules find what breaks them") func rules() {
        func event(_ text: String) -> ScriptEvent { ScriptEvent("Dialogue: 0,0:00:01.00,0:00:02.00,Song,,0,0,0,,\(text)"[...]) }
        #expect(PlayerRules.problems(event("{\\an5\\pos(1,2)\\blur10\\clip(m 0 0 l 4 0 4 4)\\t(0,100,\\clip(0,0,4,4)\\blur4)\\p1}m 0 0 l 4 0 4 4")) == [])
        #expect(PlayerRules.problems(event("{\\p1}m 0 0 l 4 0 4 4")).count == 2)
        #expect(PlayerRules.problems(event("{\\t(0,100,\\fscx90\\clip(m 0 0 l 4 0 4 4))}a")).count == 1 && PlayerRules.problems(event("{\\t(\\iclip(2,m 0 0 l 4 0 4 4))}a")).count == 1)
        #expect(PlayerRules.problems(event("{\\blur12\\t(\\blur10.5)}a")).count == 2)
        #expect(PlayerRules.problems("Dialogue: 0,0:00:01.00,0:00:02.00,Song,,0,0,0,,a", width: 1, height: 1).count == 5)
    }

    @Test("Every preset comes back from a .gatx file as it was") func files() throws {
        let presets = KaraokePresetCategory.genres.flatMap(\.presets)
        for preset in presets {
            let back = try KaraokeGATXCodec.decode(KaraokeGATXCodec.encode(.init(preset))).presets.first
            #expect(back?.animation == preset.animation && back?.name == preset.name && back?.fill == preset.fill, "\(preset.name)")
        }
    }
}
