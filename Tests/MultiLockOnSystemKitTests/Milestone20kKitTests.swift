import CryptoKit
import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("20k Stylized Sung FX")
struct Milestone20kKitTests {
    @Test("All 559 earlier presets and their exported scripts retain the bytes of 0e687c2, but for the five that 20n fixed")
    func parity() throws {
        let presets = PreQAFixes.others(559)
        #expect(presets.count == 554)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var scripts = SHA256()
        for preset in presets {
            scripts.update(data: Data(Song.script(Song.karaoke(preset.animation, preset.fill ?? .kf)).utf8))
        }
        let scriptHash = Data(scripts.finalize()).base64EncodedString()
        let presetHash = Data(SHA256.hash(data: try encoder.encode(presets))).base64EncodedString()
        // Updated in 21h (S-172) for presets with guide trails and in 21i (S-173) for presets with particles; all others remain byte-identical.
        #expect(scriptHash == "DBd3mCjmrmVTsiEwzQ8FDfGGy2DomYManEyIk5QgRKk=")
        #expect(presetHash == "iNJVMXKmszMVBv1RSK4LkLPh8da7/7H++bJwEdO5W1M=")
    }

    typealias Kind = KaraokeSungFXKind
    static let batch = Array(Kind.allCases.dropFirst(60))
    static let shows = KaraokePresetCategory.stylizedSungFX.presets

    @Test("Four genres are appended in order and the explicit 21 spectacles share the stage")
    func catalog() {
        let families = Kind.Family.allCases.suffix(4)
        #expect(families.map(\.title) == ["Shonen & Action", "Mecha & Sci-Fi", "Magic & Fantasy", "Mood, Drama & Comedy"])
        #expect(families.map(\.kinds.count) == [28, 13, 10, 17])
        #expect(families.flatMap(\.kinds) == Self.batch && Self.batch.map(\.number) == Array(61...128))
        let all = KaraokeAnimation(sungFX: Self.batch.reversed().map { .init($0) })
        #expect(all.syllableSungFX.count == 47 && all.staged?.eventBudget == 300)
        #expect(all.staged?.effects.map(\.kind.number) == [72, 74, 78, 86, 87, 89, 90, 101, 102, 103, 104, 105, 107, 108, 112, 113, 114, 115, 119, 121, 124])
        #expect(KaraokePresetCategory.allCases.count == 53 && KaraokePresetCategory.allCases[50] == .stylizedSungFX)
        #expect(KaraokePreviewSample.version == 25 && Self.shows.count == 20)
        #expect(KaraokeAnimationPreset.curated.count == 619 && Array(KaraokeAnimationPreset.curated[559..<579]) == Self.shows)
        for family in families {
            let kinds = Self.shows.flatMap(\.animation.sungFX).map(\.kind).filter { $0.family == family }
            #expect(kinds.contains(where: \.isLineWide) && kinds.contains { !$0.isLineWide })
        }
    }

    @Test("Showcases are searchable, shareable and portable without a sound envelope", arguments: shows)
    func showcases(_ preset: KaraokeAnimationPreset) throws {
        #expect(preset.animation.audioReactive == nil && !preset.animation.needsSound && preset.palette != nil)
        #expect(OwnedWords.found(in: preset.name).isEmpty)
        let data = try KaraokeGATXCodec.encode(.init(preset))
        #expect(try KaraokeGATXCodec.decode(data).presets == [preset])
        let hits = KaraokeSearchEngine.search(query: preset.name, in: Milestone20cKitTests.presets)
        #expect(hits.first?.item.title == preset.name)
        let line = Song.karaoke(preset.animation, preset.fill ?? .kf)
        #expect(Song.events(line).count < KaraokeEventBudget.playbackWarningThreshold)
        for (w, h) in [(1280, 720), (1920, 1080), (3840, 2160)] {
            #expect(PlayerRules.problems(Song.script(line, width: w, height: h), width: w, height: h).isEmpty)
        }
        #expect(PlayerRules.problems(KaraokePreviewSample(preset).script, width: 1280, height: 720).isEmpty)
    }

    @Test("Adding a second vocalist to a spectacle does not draw a second set", arguments: batch.filter(\.isLineWide))
    func singers(_ kind: Kind) async throws {
        var counts: [Int] = []
        for both in [false, true] {
            var block = try Duet.song()
            block.cast = Duet.cast(block) { cast in
                cast.profiles[0].style.animation = both ? Sung.animation(kind) : KaraokeAnimation(beats: [.pop: .init()])
                cast.profiles[1].style.animation = Sung.animation(kind)
                cast.assign([cast.profiles[1].id], toSyllables: [3, 4], of: block.lines[0].id)
            }
            block = try await ImportedKaraokeBlockEngine.reapply(block).block
            let rows = block.effects.filter { $0.actor == "Aki" }
            let shapes = rows.filter { $0.text.contains(#"\p1}"#) }, text = rows.filter { !$0.text.contains(#"\p1}"#) }
            #expect((1...300).contains(shapes.count) && Set(shapes.map(\.style)).count == 1 && shapes.allSatisfy { $0.layer == 0 })
            #expect(Set(text.map(\.style)).count == 2 && text.allSatisfy { $0.layer > 0 })
            counts.append(shapes.count)
        }
        #expect(counts[0] == counts[1], "\(kind)")
    }

    @Test("Countdown numerals are the H19 vector digits and fabric uses a fixed rectangular clip")
    func details() {
        let numbers = Song.events(Song.karaoke(Sung.animation(.countingDownBySeven))).filter(\.isShape)
        for value in [1000, 993, 986, 979] {
            let path = SungShape.number(value, digits: String(value).count).path
            #expect(numbers.contains { $0.text.contains(path) })
        }
        for layout in [KaraokeLayoutMode.classicFansub, .verticalLeft, .verticalRight] {
            let fabric = Sung.page(Sung.animation(.stillPatternFabric), layout, isFull: false).filter(\.isShape)
            #expect(!fabric.isEmpty && fabric.allSatisfy { $0.text.contains(#/\\clip\(-?\d+,-?\d+,-?\d+,-?\d+\)/#) && $0.text.contains("\\pos(") })
        }
    }
}
