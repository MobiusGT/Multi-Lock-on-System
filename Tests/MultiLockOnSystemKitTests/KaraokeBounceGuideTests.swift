import CoreGraphics
import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("19q Guides for the genres of anime")
struct KaraokeBounceGuideTests {
    private static let icons = CompositeVectorIcon.bounceGuides

    @Test("There are 31 with names that belong to nobody else, in five themes, and the 23 of before are untouched") func names() {
        #expect(Self.icons.count == 31 && KaraokeGuideTheme.allCases.count == 5 && KaraokeGuideTheme.allCases.flatMap(\.icons) == Self.icons)
        let all = CompositeVectorIcon.builtIn + CompositeVectorIcon.settings + Self.icons
        #expect(CompositeVectorIcon.builtIn.count == 23 && Set(all.map(\.name)).count == all.count)
        #expect(CompositeVectorIcon.builtIn.allSatisfy { $0.layers.allSatisfy { $0.partLabel == nil } })
        for icon in Self.icons {
            #expect(!icon.name.isEmpty && OwnedWords.found(in: icon.name) == [], "\(icon.name)")
            for part in icon.parts { #expect(OwnedWords.found(in: part.label) == [], "\(icon.name): \(part.label)") }
        }
        for theme in KaraokeGuideTheme.allCases { #expect(!theme.title.isEmpty && OwnedWords.found(in: theme.title) == []) }
    }

    @Test("Each stays within the limits, fills its box, and has a name for every part", arguments: icons) func limits(_ icon: CompositeVectorIcon) throws {
        #expect((3...CompositeVectorIcon.maxLayers).contains(icon.layers.count) && icon.vertexCount <= CompositeVectorIcon.maxVertices, "\(icon.layers.count), \(icon.vertexCount)")
        let box = icon.layers.reduce(CGRect.null) { $0.union($1.path.boundingBoxOfPath) }
        #expect((180...201).contains(max(box.width, box.height)) && abs(box.midX) <= 1.5 && abs(box.midY) <= 1.5, "\(box)")
        #expect(icon.layers.allSatisfy { $0.partLabel != nil && ASSExporter.assColorCode(fromHex: $0.colorHex) != nil && (0.1...1).contains($0.opacity) })
        // Part of the way under another limit: everything comes back, and all layers become events.
        #expect(try JSONDecoder().decode(CompositeVectorIcon.self, from: JSONEncoder().encode(icon)) == icon)
        #expect(CompositeVectorIcon(name: icon.name, layers: icon.layers) == icon && icon.script.count(of: "Dialogue:") == icon.layers.count)
        #expect((2...CompositeVectorIcon.maxLayers).contains(icon.parts.count) && Set(icon.parts.map(\.label)).count == icon.parts.count)
    }

    @Test("Each guides a line within the limits of a line and the rules of mpv", arguments: icons) func guides(_ icon: CompositeVectorIcon) {
        let motion = KaraokeGuideMotion(squashes: true, spins: true, flashes: true, wobbles: true, pushesDown: true)
        for motion in [motion, .init()] {
            let script = Song.script(Song.karaoke(KaraokeAnimation(fillEffect: .bouncingBallGuide, guideIcon: icon, guideMotion: motion)), width: 1_280, height: 720)
            #expect(PlayerRules.problems(script, width: 1_280, height: 720) == [])
            for color in icon.colors { #expect(script.contains("\\1c" + (ASSExporter.assColorCode(fromHex: color) ?? "?")), "\(color)") }
        }
    }

    // MARK: Colors of parts

    private func animation(_ icon: CompositeVectorIcon) -> KaraokeAnimation { KaraokeAnimation(fillEffect: .bouncingBallGuide, guideIcon: icon, guideMotion: .init()) }

    @Test("A color of a part reaches all of its layers and nothing else, and the icon stays as it is") func paints() throws {
        let icon = try #require(Self.icons.first { $0.parts.count >= 3 }), part = icon.parts[1]
        var animation = animation(icon)
        animation.setGuideColor("#0A0B0C", ofPart: part.label)
        #expect(animation.guideMotion?.guidePartColorOverrides == [part.label: ASSColor(red: 0x0A, green: 0x0B, blue: 0x0C)] && animation.guideIcon == icon)
        let painted = try #require(animation.paintedGuide)
        for place in icon.layers.indices { #expect(painted.layers[place].colorHex == (icon.layers[place].partLabel == part.label ? "#0A0B0C" : icon.layers[place].colorHex)) }
        #expect(zip(painted.layers, icon.layers).allSatisfy { $0.drawing == $1.drawing && $0.opacity == $1.opacity })
        let before = Song.script(Song.karaoke(self.animation(icon))), after = Song.script(Song.karaoke(animation))
        #expect(after.contains("\\1c&H0C0B0A&") && !before.contains("\\1c&H0C0B0A&") && after.count(of: "Dialogue:") == before.count(of: "Dialogue:"))
        #expect(PlayerRules.problems(after, width: 1_920, height: 1_080) == [])
        animation.resetGuideColors()
        #expect(animation == self.animation(icon) && Song.script(Song.karaoke(animation)) == before)
    }

    @Test("The color of before is no change, a wrong name or color does nothing, and another icon has its own colors") func edges() throws {
        let icon = Self.icons[0], part = icon.parts[0], usual = animation(icon)
        var animation = usual
        animation.setGuideColor("#112233", ofPart: part.label)
        #expect(animation != usual)
        animation.setGuideColor(part.colorHex, ofPart: part.label)
        #expect(animation == usual)
        animation.setGuideColor("#112233", ofPart: "Nobody")
        animation.setGuideColor("red", ofPart: part.label)
        #expect(animation == usual)
        animation.setGuideColor("#112233", ofPart: part.label)
        animation.setGuideIcon(Self.icons[1])
        #expect(animation == self.animation(Self.icons[1]))
        // Without anything else the guide of before has nothing left to keep.
        var older = KaraokeAnimation(fillEffect: .bouncingBallGuide, guideIcon: icon)
        older.setGuideColor("#112233", ofPart: part.label)
        #expect(older.guideMotion?.opticalHitboxEnabled == false && older.needsInk == false)
        older.resetGuideColors()
        #expect(older.guideMotion == nil)
    }

    @Test("Layers of an imported picture have parts by number") func numbered() {
        let paw = CompositeVectorIcon.catPaw
        #expect(paw.parts.map(\.label) == paw.layers.indices.map { "Layer \($0 + 1)" } && paw.painted(["Layer 1": .solidBlack]).layers[0].colorHex == "#000000")
        #expect(paw.painted([:]) == paw && paw.painted(["Layer 99": .solidBlack]) == paw)
    }

    @Test("Colors and names of parts travel in a .gatx file, and a file that someone edited can't break them") func file() throws {
        var animation = animation(try #require(Self.icons.last))
        for (place, part) in (animation.guideIcon?.parts ?? []).enumerated() { animation.setGuideColor("#0000\(String(format: "%02X", 16 + place))", ofPart: part.label) }
        animation.setGuide(\.contactOffsetPx, 2.5)
        let preset = KaraokeAnimationPreset(name: "Mine", fill: .kf, animation: animation), data = try KaraokeGATXCodec.encode(.init(preset)), read = try KaraokeGATXCodec.decode(data)
        #expect(read.presets.first?.animation == animation && read.changes.isEmpty && (animation.guideMotion?.guidePartColorOverrides.count ?? 0) >= 3)
        #expect(try KaraokeGATXCodec.encode(read) == data, "The same preset is the same file")

        let many = (0..<40).map { "\"\($0)\": \"&H00FFFFFF\"" }.joined(separator: ","), long = String(repeating: "x", count: 500)
        let motion = try JSONDecoder().decode(KaraokeGuideMotion.self, from: Data("{\"guidePartColorOverrides\": {\(many), \"\(long)\": 4, \"\": \"&H00FFFFFF\"}}".utf8))
        #expect(motion.guidePartColorOverrides.count <= CompositeVectorIcon.maxLayers && motion.guidePartColorOverrides.keys.allSatisfy { !$0.isEmpty && $0.count <= CompositeVectorIcon.maxPartLabel })
    }

    @Test("A preset of before is the same file as before") func older() throws {
        let icon = CompositeVectorIcon.catPaw, text = String(decoding: try JSONEncoder().encode(icon), as: UTF8.self)
        #expect(!text.contains("partLabel"))
        let motion = KaraokeGuideMotion(pushesDown: true, opticalHitboxEnabled: false), stored = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(motion)) as? [String: Any])
        #expect(Set(stored.keys) == ["squashes", "spins", "flashes", "wobbles", "pushesDown"])
    }

    // MARK: Choosing the guide

    @Test("A guide that someone just chose lands on the ink, takes nothing along when it goes, and leaves Syllable Fill untouched") func choosing() {
        var animation = KaraokeAnimation(fillEffect: .verticalGradient)
        animation.setGuideEnabled(true)
        #expect(animation.hasGuide && animation.fillEffect == .verticalGradient && animation.guideMotion == .init())
        animation.setGuideEnabled(false)
        #expect(!animation.hasGuide && animation.fillEffect == .verticalGradient && animation.guideMotion == nil && animation.guideIcon == nil)
        // A legacy line that already has a guide keeps its untouched motion when enabled again.
        animation = KaraokeAnimation(fillEffect: .bouncingBallGuide)
        animation.setGuideEnabled(true)
        #expect(animation.hasGuide && animation.fillEffect == nil && animation.guideMotion == nil)
    }
}
