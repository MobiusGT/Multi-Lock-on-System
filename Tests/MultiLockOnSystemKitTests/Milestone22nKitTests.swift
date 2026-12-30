import CryptoKit
import Foundation
import Testing
@testable import MultiLockOnSystemKit

struct Milestone22nKitTests {
    typealias Trail = KaraokePackTrail
    private static let directory = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Resources/karaoke_packs", directoryHint: .isDirectory)
    private static let file = directory.appending(path: "trail-mega-pack.mlspack")
    private static let pack = Result { try KaraokePackCodec.read(file, isBundled: true) }
    private static let id = "mls.mega.trails"

    @Test func catalog() throws {
        let document = try Self.pack.get()
        #expect(try Data(contentsOf: Self.file).count < 8_000_000)
        #expect(document.changes == [])
        #expect(document.manifest == KaraokePackManifest(
            id: Self.id, name: "Trail Mega-Pack", version: "1.0", author: "Multi Lock-on System",
            notes: "1,361 original CC0 Flash-style guide trails (R81–R1444).",
            slotCounts: [.movement: 0, .trail: 1_361, .recipe: 0], isBundled: true))
        let trails = document.trails
        let expected = (81...1_444).filter { ![434, 1_061, 1_130].contains($0) }.map { "r\($0)" }
        #expect(trails.count == 1_361 && Set(trails.map(\.id)).count == trails.count)
        #expect(trails.map(\.id) == expected)
        // Computed directly from catalog_master.json. CI needs only the bundled pack.
        let labels = trails.map { "\($0.id)|\($0.title)|\($0.groupTitle)\n" }.joined()
        let digest = SHA256.hash(data: Data(labels.utf8)).map { String(format: "%02x", $0) }.joined()
        #expect(digest == "792fc07848f3f0a40689e563092c6d0a3c17e5a719f4375d26f21392442f51dc")
        #expect(Set(trails.map(\.groupTitle)).count == 11)
        #expect(Set(trails.map(\.themeBucket)) == [.action, .mecha, .magic, .festival, .nature, .food, .animals, .music, .gaming])
        #expect(Trail.RenderStyle.allCases.count == 18 && Trail.StampShape.allCases.count == 20)
        #expect(Set(trails.map(\.renderStyle)) == Set(Trail.RenderStyle.allCases))
        // Other styles use fixed contours or continuous bands regardless of stampShape.
        #expect(Set(trails.filter(Self.usesStamp).map(\.stampShape)) == Set(Trail.StampShape.allCases))
        let themes = ["Comedy & Slice of Life": "Food & Cozy", "Horror & Supernatural": "Magical & Fantasy"]
        for trail in trails {
            #expect(trail.themeBucket.rawValue == themes[trail.groupTitle, default: trail.groupTitle], "\(trail.id)")
            let genres = trail.groupTitle.lowercased().components(separatedBy: " & ")
            let style = trail.renderStyle.rawValue.replacing(/([A-Z])/, with: { " " + $0.output.1 }).lowercased()
            #expect(Set(genres + [style]).isSubset(of: trail.keywords), "\(trail.id)")
            #expect(trail.searchAliases.contains(trail.id) && trail.searchAliases.count > 1, "\(trail.id)")
            #expect(trail.help.count > 10 && trail.help.hasSuffix(".") && !trail.help.contains("Differentiate from"), "\(trail.id)")
            #expect(trail == trail.clamped() && !trail.allowSystemFontFallback, "\(trail.id)")
        }
        let fields = Set(trails.flatMap { [$0.title, $0.help, $0.groupTitle] + $0.keywords })
        for field in fields { #expect(OwnedWords.found(in: field).isEmpty, "\(field)") }
    }

    private static func usesStamp(_ trail: Trail) -> Bool {
        trail.renderStyle == .stampTrail || trail.renderStyle == .landingMarkers
    }

    @Test func lazyDiscoveryAndSearch() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = KaraokePackStore(layout: .init(baseURL: root), bundledDirectory: Self.directory)
        let clock = ContinuousClock()
        let start = clock.now
        let manifests = try await store.discover()
        let scan = start.duration(to: clock.now)
        #expect(Set(manifests.filter(\.isBundled).map(\.id)) == [Self.id, "mls.mega.movements", "mls.mega.guides", "mls.starter", "mls.bundled.handoff-mega-pack", "mls.bundled.sungfx-mega-pack", "mls.bundled.transition-mega-pack"])
        #expect(await store.loadedPackCount == 0)
        let decodeStart = clock.now
        let pack = try await store.document(for: Self.id)
        let decode = decodeStart.duration(to: clock.now)
        #expect(pack.trails.count == 1_361)
        #expect(await store.loadedPackCount == 1)
        let unfiltered = try await store.search("", in: .trail)
        #expect(unfiltered.count == 1_364 && unfiltered.allSatisfy { $0.matchedTag == nil && $0.score == 0 })
        #expect(await store.loadedPackCount == 2)
        let indexStart = clock.now
        let first = try await store.search("r81", in: .trail)
        let initial = indexStart.duration(to: clock.now)
        #expect(first.first?.item.title == "Burning Footprints")
        let aliasStart = clock.now
        let matches = try await store.search("fire force", in: .trail)
        let warm = aliasStart.duration(to: clock.now)
        print("22n discovery \(scan), trail decode \(decode), first indexed query after decode \(initial), warm alias \(warm)")
        let hit = try #require(matches.first { $0.id.hasSuffix(":trail:r81") })
        guard case .trail(let trail) = hit.item.value else { Issue.record("Wrong slot"); return }
        #expect(trail.searchAliases.contains("fire force"))
        let visible = [trail.title, trail.help, trail.groupTitle, hit.item.subtitle, hit.matchedTag ?? ""].joined(separator: " ")
        #expect(!visible.localizedCaseInsensitiveContains("fire force"))
        #expect(OwnedWords.found(in: visible).isEmpty)
        #expect(try await store.search("r1444", in: .trail).first?.item.title == "Neck-Ring Shades")
        #expect(try await store.search("", in: .trail).map(\.id) == unfiltered.map(\.id))
        #expect(await store.loadedPackCount == 2)
    }

    @Test("The 619 curated JSON/ASS pairs still match the pre-pack SHA-256 baseline")
    func parity() throws {
        try Milestone22kKitTests().parity()
    }

    private func script(_ trail: Trail, vertical: Bool) -> String {
        var animation = KaraokeAnimation()
        animation.setGuidePackTrail(trail)
        let words = ["あ", "い", "う", "え", "お"]
        let line = KaraokeLine(index: 0, startMs: 1_000, endMs: 4_000, text: words.joined(), romaji: "",
            syllables: words.map { KaraokeSyllable(text: $0, romaji: "", durationCs: 50) }, leadCs: 20)
        var config = KaraokeRenderConfig()
        config.layout = vertical ? .verticalRight : .classicFansub
        config.videoWidth = 1_280
        config.videoHeight = 720
        config.showTranslation = false
        config.showRomaji = false
        config.showRuby = false
        config.glowColorHex = "#FF00FF"
        config.glowSize = 5
        config.animation = animation
        return KaraokeEngine.script(.init(lines: [line]), config: config)
    }

    private static let pairs = [("r169", "r463"), ("r682", "r683"), ("r959", "r960")]

    @Test(arguments: Self.pairs, [false, true])
    func distinctTrails(pair: (String, String), vertical: Bool) throws {
        let trails = try Self.pack.get().trails
        let a = try #require(trails.first { $0.id == pair.0 })
        let b = try #require(trails.first { $0.id == pair.1 })
        #expect(a.stampShape != b.stampShape && a.primaryColorHex != b.primaryColorHex)
        #expect(!a.landingBurst && b.landingBurst)
        switch a.id {
        case "r169":
            #expect(a.renderStyle == .dottedBeads && a.driftVerticalPx == 0)
            #expect(b.loose && b.driftVerticalPx < -15)
        case "r682":
            #expect(a.stampShape == .square && a.opacity < 0.5)
            #expect(b.stampShape == .hexagon && abs(b.spinDeg) > 180)
        default:
            #expect(a.stampShape == .square && a.spinDeg == 0 && a.driftVerticalPx > 0)
            #expect(b.renderStyle == .bubbleWake && b.taperTail && b.tailScale > 1)
        }
        #expect(script(a, vertical: vertical) != script(b, vertical: vertical))
    }

    @Test(arguments: [false, true])
    func playerRules(vertical: Bool) throws {
        let trails = try Self.pack.get().trails
        var ids = Set(Self.pairs.flatMap { [$0.0, $0.1] } + ["r1444"])
        func cover<T: Hashable>(_ key: KeyPath<Trail, T>, in sample: [Trail]) {
            var seen = Set<T>()
            for trail in sample where seen.insert(trail[keyPath: key]).inserted { ids.insert(trail.id) }
        }
        cover(\.renderStyle, in: trails)
        cover(\.stampShape, in: trails.filter(Self.usesStamp))
        cover(\.groupTitle, in: trails)
        for trail in trails where ids.contains(trail.id) {
            let ass = script(trail, vertical: vertical)
            #expect(ass == script(trail, vertical: vertical), "\(trail.id) unstable dice")
            var publicOnly = trail
            publicOnly.searchAliases = []
            #expect(ass == script(publicOnly, vertical: vertical), "\(trail.id) leaked search metadata")
            #expect(PlayerRules.problems(ass, width: 1_280, height: 720) == [], "\(trail.id)")
            let lines = ass.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
            try #require(lines.allSatisfy { $0.contains(#/^Dialogue: \d+,\d+:\d\d:\d\d\.\d\d,\d+:\d\d:\d\d\.\d\d,/#) }, "\(trail.id)")
            let events = lines.map(ScriptEvent.init)
            #expect(events.count <= KaraokeEventBudget.hardEventCeiling)
            #expect(events.allSatisfy { Song.problems($0, end: 400).isEmpty }, "\(trail.id)")
            let shapes = events.filter(\.isShape)
            let guide = try #require(shapes.map(\.layer).max())
            let wake = shapes.filter { $0.layer != guide }
            try #require(!wake.isEmpty, "\(trail.id)")
            if trail.drawsParticles {
                let text = events.filter { !$0.isShape }
                #expect(!text.isEmpty)
                #expect(text.allSatisfy { $0.layer > KaraokeLayerOrder.particles })
                let loose = wake.filter { trail.loose || $0.numbers("clip").isEmpty }
                #expect(!loose.isEmpty && loose.allSatisfy { $0.layer == KaraokeLayerOrder.particles }, "\(trail.id)")
            }
            try checkClips(trail, vertical: vertical)
        }
    }

    // Follow the emitted rectangles through a straight leg, reversal and perpendicular drop.
    // Quantized waypoints keep the reference independent of the trail's segment partition.
    private func checkClips(_ trail: Trail, vertical: Bool) throws {
        let animator = KaraokeLineAnimator(animation: .init(), fill: .kf, durationCs: 260, box: .zero, isVertical: vertical,
                                           canvas: CGSize(width: 1_280, height: 720), fontSize: 40)
        let start = CGPoint(x: 160, y: 200), end = vertical ? CGPoint(x: 160, y: 360) : CGPoint(x: 320, y: 200)
        var hop = KaraokeGuideHopArc(hopIndex: 0, startCs: 20, endCs: 220, from: start, to: end,
                                     contactFrom: start, contactTo: end, apexHeight: 0, isVertical: vertical)
        let movement = KaraokePackMovement(id: "zig", title: "Zig", keyframes: [
            .init(time: 0.25, progress: 0.75, lift: 0), .init(time: 0.5, progress: 0.25, lift: 0),
            .init(time: 0.75, progress: 0.25, lift: -60)
        ])
        hop.path = movement.frames(hop, unit: 1, slots: 14, spin: 0) { _, _ in 0 }
        let events = trail.draw(hop, animator: animator, layer: 3, limit: 50)
        let markers = events.filter { $0.startCs == hop.endCs }
        #expect(markers.count == (trail.renderStyle == .landingMarkers || trail.landingBurst ? 1 : 0))
        #expect(markers.allSatisfy { $0.text.contains(#"\an5\pos("#) })
        if trail.landingBurst { #expect(markers.first?.layer == KaraokeLayerOrder.particles) }
        if trail.renderStyle == .landingMarkers {
            #expect(events.count == 1)
            return
        }
        var directions = Set<Int>()
        for event in events where event.startCs != hop.endCs {
            let share = Double(event.startCs - hop.startCs) / Double(hop.length)
            // A stamp placed exactly on a turn has a static clip on the incoming leg.
            // A growing stroke at that same instant follows the outgoing leg.
            let growth = event.text.firstMatch(of: /\\t\(0,(\d+),\\clip/).flatMap { Int($0.output.1) } ?? 0
            let legShare = share + Double(growth) / Double(20 * hop.length)
            let segment = try #require(hop.segmentContaining(share: legShare, unit: 1))
            let drift = trail.drift(on: segment, unit: 1), v = segment.travelUnit
            #expect(drift.dx * v.dx + drift.dy * v.dy <= 0.0001)
            let clips = event.text.matches(of: /\\clip\(([-\d,]+)\)/).map { $0.output.1.split(separator: ",").compactMap { Double($0) } }
            let first = try #require(clips.first), last = try #require(clips.last)
            try #require(first.count == 4 && last.count == 4)
            let index: Int = switch segment.clipAxis {
            case .xPositive: 2
            case .xNegative: 0
            case .yPositive: 3
            case .yNegative: 1
            }
            directions.insert(index)
            let follows = (0...growth).allSatisfy { ms in
                let t = Double(ms) / Double(max(1, growth))
                let edge = first[index] + (last[index] - first[index]) * t
                let guide = hop.point(at: share + Double(ms) / Double(10 * hop.length))
                let pos = index.isMultiple(of: 2) ? guide.x : guide.y
                return index >= 2 ? edge <= pos + 0.0001 : edge >= pos - 0.0001
            }
            #expect(follows, "\(trail.id) ahead at \(event.startCs) cs")
        }
        #expect(directions.count >= 3, "\(trail.id)")
    }
}
