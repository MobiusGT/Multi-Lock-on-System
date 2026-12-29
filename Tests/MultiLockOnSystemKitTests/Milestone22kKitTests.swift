import CryptoKit
import Foundation
import Testing
@testable import MultiLockOnSystemKit

struct Milestone22kKitTests {
    typealias Codec = KaraokePackCodec
    typealias Movement = KaraokePackMovement
    typealias Trail = KaraokePackTrail
    typealias Store = KaraokePackStore

    private var starter: URL {
        URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Resources/karaoke_packs/starter-pack.mlspack")
    }

    @Test("619 sorted JSON and ASS preview pairs captured from 48bda40 before 22k")
    func parity() throws {
        func sha(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let presets = KaraokeAnimationPreset.curated
        #expect(presets.count == 619)
        var hashes = ""
        for preset in presets {
            let json = try encoder.encode(preset)
            let script = Data(KaraokePreviewSample(preset).script.utf8)
            hashes += "\(sha(json)) \(sha(script))\n"
        }
        #expect(sha(Data(hashes.utf8)) == "5845725a821b0337612c958cbfee8a3dd53fd75a7a7fa0a074ded50a964b38df")
    }

    @Test func starterPack() throws {
        let pack = try Codec.read(starter, isBundled: true)
        #expect(pack.manifest == (try Codec.readManifest(starter, isBundled: true)))
        #expect(pack.manifest.slotCounts == [.movement: 3, .trail: 3, .recipe: 2])
        #expect(pack.changes.isEmpty && pack.manifest.isBundled)
        let text = try String(contentsOf: starter, encoding: .utf8)
        #expect(OwnedWords.found(in: text).isEmpty && text.contains("CC0"))
        let copy = try Codec.decode(Codec.encode(pack))
        #expect(!copy.manifest.isBundled)
        #expect(copy.movements == pack.movements && copy.trails == pack.trails && copy.recipes == pack.recipes)
    }

    @Test func hostileItems() throws {
        let source = try Data(contentsOf: starter)
        var json = try #require(JSONSerialization.jsonObject(with: source) as? [String: Any])
        var moves = try #require(json["movements"] as? [[String: Any]])
        moves[0]["peakLift"] = 600
        moves[0]["title"] = "A{\\pos(1,1)}\nB"
        moves[0]["keywords"] = ["wind\u{2028}\\{}"]
        moves[0]["lua"] = "untrustedPayload"
        moves[1]["curveProfile"] = "future"
        json["movements"] = moves
        var trails = try #require(json["trails"] as? [[String: Any]])
        trails[0]["primaryColorHex"] = "{\\blur50}"
        trails[0]["blur"] = 400
        trails[1]["stampShape"] = "font"
        json["trails"] = trails
        let recipes = try #require(json["recipes"] as? [Any])
        json["recipes"] = [false, NSNull(), ["tags": "\\pos(1,1)"]] + recipes
        let pack = try Codec.decode(JSONSerialization.data(withJSONObject: json))
        #expect(pack.movements.count == 2 && pack.trails.count == 2 && pack.recipes.count == 2)
        #expect(pack.movements[0].peakLift == 64 && pack.movements[0].title == "Apos(1,1)B")
        #expect(pack.movements[0].keywords == ["wind"])
        #expect(pack.trails[0].blur == 10 && pack.trails[0].primaryColorHex == "#FFFFFF")
        #expect(pack.changes.count >= 7)
        let clean = String(decoding: try Codec.encode(pack), as: UTF8.self)
        #expect(!clean.contains("untrustedPayload") && !clean.contains("\\pos"))
        json["movements"] = Array(repeating: false, count: 2_496)
        let tooMany = try JSONSerialization.data(withJSONObject: json)
        #expect(throws: KaraokePackError.tooManyItems) { try Codec.decode(tooMany) }
        json["schemaVersion"] = 2
        let newer = try JSONSerialization.data(withJSONObject: json)
        #expect(throws: KaraokePackError.unsupportedVersion) { try Codec.decode(newer) }
        #expect(throws: KaraokePackError.invalid) { try Codec.decode(Data([0xFF])) }
        #expect(throws: KaraokePackError.tooLarge) { try Codec.decode(Data(count: 8 * 1_048_576 + 1)) }
    }

    @Test func limits() throws {
        let keys = Array(repeating: Movement.Keyframe(time: -1, progress: 8, lift: 150, tiltDeg: -990), count: 20)
        let move = Movement(id: "a", title: "b", peakLift: .nan, lateralDrift: -400, oscillations: 12, tiltPeakDeg: 900,
            yawTurns: 8, squashX: 0, squashY: 3, hangBias: 1, midAlpha: -1, segments: 80, accentColorHex: "red", keyframes: keys).clamped()
        #expect(move.peakLift == 0 && move.lateralDrift == -28 && move.oscillations == 6 && move.tiltPeakDeg == 720)
        #expect(move.yawTurns == 4 && move.squashX == 0.55 && move.squashY == 1.65 && move.hangBias == 0.35)
        #expect(move.midAlpha == 0 && move.segments == 14 && move.accentColorHex == nil)
        #expect(move.keyframes?.count == 16 && move.keyframes?.first == .init(time: 0, progress: 1.5, lift: 64, tiltDeg: -720))
        let trail = Trail(id: "a", title: "b", secondaryColorHex: "unknown", widthPx: -1, blur: .infinity, opacity: -1,
            density: 88, tailScale: 90, driftSpeedPx: 99, driftVerticalPx: -99, waveAmplitudePx: 88, waveCycles: 80, spinDeg: -450).clamped()
        #expect(trail.secondaryColorHex == nil && trail.widthPx == 1 && trail.blur == 0 && trail.opacity == 0.15)
        #expect(trail.density == 10 && trail.tailScale == 1.5 && trail.driftSpeedPx == 36 && trail.driftVerticalPx == -28)
        #expect(trail.waveAmplitudePx == 14 && trail.waveCycles == 6 && trail.spinDeg == -360 && !trail.allowSystemFontFallback)
        var pack = KaraokePackDocument(manifest: .init(id: "kit", name: "Kit"),
            movements: (0..<2_500).map { Movement(id: "m\($0)", title: "Hop") })
        let data = try Codec.encode(pack)
        #expect(try Codec.decode(data).movements.count == 2_500)
        pack.trails.append(trail)
        #expect(throws: KaraokePackError.tooManyItems) { try Codec.encode(pack) }
    }

    private func scratch() throws -> URL {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func files() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let link = dir.appending(path: "link.mlspack")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: starter)
        #expect(throws: KaraokePackError.unsafeFile) { try Codec.read(link) }
        #expect(throws: KaraokePackError.unsafeFile) { try Codec.readManifest(link) }
        let big = dir.appending(path: "large.mlspack")
        try Data(count: Codec.maxBytes + 1).write(to: big)
        #expect(throws: KaraokePackError.tooLarge) { try Codec.readManifest(big) }
        #expect(throws: KaraokePackError.tooLarge) { try Codec.read(big) }
    }

    @Test func library() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = ProjectStorageLayout(baseURL: root)
        let bundle = root.appending(path: "bundle", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: starter, to: bundle.appending(path: starter.lastPathComponent))
        let store = Store(layout: layout, bundledDirectory: bundle)
        let list = try await store.discover()
        let bundled = try #require(list.first)
        #expect(bundled.isBundled && list.count == 1)
        #expect(try await store.isEnabled(bundled.id))
        #expect(await store.loadedPackCount == 0)
        try await store.setEnabled(false, for: bundled.id)
        let reopened = Store(layout: layout, bundledDirectory: bundle)
        #expect(try await reopened.searchItems(for: .movement).isEmpty)
        #expect(await reopened.loadedPackCount == 0)
        try await reopened.setEnabled(true, for: bundled.id)
        for query in ["skipping-stone", "Skipping Stone", "Harbor Flights", "Nature", "pebble", "shorebound"] {
            let results = try await reopened.search(query, in: .movement)
            #expect(results.contains { $0.item.title == "Skipping Stone" })
            #expect(results.allSatisfy { ![$0.item.title, $0.item.subtitle, $0.item.groupTitle, $0.matchedTag ?? ""].contains("shorebound") })
        }
        #expect(await reopened.loadedPackCount == 1)
        #expect(try await reopened.search("glasscord", in: .trail).first?.item.title == "Reef Braid")
        #expect(try await reopened.search("briny", in: .recipe).first?.item.title == "Salt Crystals")
        await #expect(throws: KaraokePackError.unavailable) { try await reopened.delete(bundled.id) }
        await #expect(throws: KaraokePackError.duplicateID) { try await reopened.install(starter) }
        var user = try Codec.read(starter)
        user.manifest.id = "../../outside"
        let url = root.appending(path: "user.mlspack")
        try Codec.encode(user).write(to: url)
        try await reopened.install(url)
        let installed = try await reopened.discover()
        #expect(installed.map(\.isBundled) == [true, false])
        let items = try await reopened.searchItems(for: .movement)
        #expect(items.count == 6 && Set(items.map(\.id)).count == 6)
        try await reopened.setEnabled(false, for: user.manifest.id)
        let fresh = Store(layout: layout, bundledDirectory: bundle)
        #expect(try await fresh.searchItems(for: .movement).count == 3)
        try await fresh.delete(user.manifest.id)
        #expect(try await fresh.discover() == list)
        let dir = root.appending(path: "karaoke_presets/packs")
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["state.json"])
    }

    @Test func storeLimits() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = Store(layout: .init(baseURL: root), bundledDirectory: nil)
        let dir = root.appending(path: "karaoke_presets/packs")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appending(path: "big.mlspack")
        try Data().write(to: file)
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 64 * 1_048_576)
        try handle.close()
        await #expect(throws: KaraokePackError.storeFull) { try await store.install(starter) }
        try FileManager.default.removeItem(at: file)
        for i in 0..<64 { try Data().write(to: dir.appending(path: "\(i).mlspack")) }
        await #expect(throws: KaraokePackError.storeFull) { try await store.install(starter) }
    }

    @Test func sharing() throws {
        var animation = KaraokeAnimation()
        animation.setGuidePackMovement(.init(id: "m", title: "Swing", curveProfile: .pendulumSwing))
        animation.setGuidePackTrail(.init(id: "t", title: "Mist", blur: 5))
        #expect(animation.hasGuide && animation.guideMotion?.movement == .classicHop && animation.guideMotion?.trackKind == KaraokeGuideTrackKind.none)
        let preset = KaraokeAnimationPreset(name: "Swing", animation: animation)
        let bytes = try KaraokeGATXCodec.encode(.init(preset))
        let doc = try KaraokeGATXCodec.decode(bytes)
        #expect(doc.presets == [preset] && doc.changes.isEmpty)
        let edited = String(decoding: bytes, as: UTF8.self)
            .replacing(#/"peakLift"\s*:\s*24/#, with: #""peakLift":102"#)
            .replacing(#/"blur"\s*:\s*5/#, with: #""blur":500"#)
        let result = try KaraokeGATXCodec.decode(Data(edited.utf8))
        let guide = try #require(result.presets.first?.animation.guideMotion)
        #expect(guide.packMovement?.peakLift == 64 && guide.packTrail?.blur == 10)
        #expect(result.changes.contains { $0.contains("packTrail.blur") && $0.contains("packMovement.peakLift") })
        animation.guideMotion?.packTrail?.blur = 99
        let exported = try KaraokeGATXCodec.encode(.init(KaraokeAnimationPreset(name: "Test", animation: animation)))
        #expect(try KaraokeGATXCodec.decode(exported).changes.isEmpty)
        animation.setGuide(\.movement, .classicHop)
        animation.setGuideTrack(.glowingCometRibbon)
        #expect(animation.guideMotion?.packMovement == nil && animation.guideMotion?.packTrail == nil)
    }
}

extension Milestone22kKitTests {
    private func render(_ animation: KaraokeAnimation, vertical: Bool) -> String {
        if !vertical {
            let style = KaraokeStyle(glowHex: "#223355", glowSize: 5)
            return Song.script(Song.karaoke(animation, style: style), width: 1_280, height: 720)
        }
        let words = ["あ", "い", "う", "え", "お"]
        let line = KaraokeLine(index: 0, startMs: 1_000, endMs: 4_000, text: words.joined(), romaji: "", translation: "",
            syllables: words.map { KaraokeSyllable(text: $0, romaji: "", durationCs: 40) }, leadCs: 20)
        var config = KaraokeRenderConfig()
        config.layout = .verticalRight
        config.videoWidth = 1_280
        config.videoHeight = 720
        config.showTranslation = false
        config.showRomaji = false
        config.showRuby = false
        config.animation = animation
        return KaraokeEngine.script(.init(lines: [line]), config: config)
    }

    private func check(_ animation: KaraokeAnimation) {
        for vertical in [false, true] {
            let script = render(animation, vertical: vertical)
            #expect(script == render(animation, vertical: vertical))
            #expect(!script.contains("hiddenAlias"))
            #expect(PlayerRules.problems(script, width: 1_280, height: 720).isEmpty)
            let events = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init)
            #expect(events.allSatisfy { Song.problems($0, end: 400).isEmpty })
            #expect(events.contains { $0.isShape })
            if animation.drawsParticles() {
                #expect(events.contains { $0.isShape && $0.layer == KaraokeLayerOrder.particles })
                #expect(events.filter { !$0.isShape }.allSatisfy { $0.layer > KaraokeLayerOrder.particles })
            }
            if let trail = animation.guideMotion?.packTrail {
                let wake = events.filter { $0.isShape && $0.text.contains(#"\1c&H563412&"#) }
                #expect(!wake.isEmpty)
                #expect(wake.allSatisfy { $0.text.contains("\\fad(0,\(($0.end - $0.start) * 10))") })
                if trail.renderStyle != .landingMarkers {
                    #expect(wake.allSatisfy { !$0.numbers("clip").isEmpty && $0.numbers("clip").allSatisfy { $0.count == 4 } })
                }
            }
        }
    }

    @Test(arguments: Movement.CurveProfile.allCases)
    func profiles(_ curve: Movement.CurveProfile) throws {
        let index = try #require(Movement.CurveProfile.allCases.firstIndex(of: curve))
        let modes = Movement.CompanionMode.allCases, props = Movement.PropAccent.allCases
        var animation = KaraokeAnimation()
        animation.setGuidePackMovement(.init(id: "m", title: "Flight", searchAliases: ["hiddenAlias"], curveProfile: curve,
            companionMode: modes[index % modes.count], propAccent: props[index % props.count], lateralDrift: -5, tiltPeakDeg: 35,
            yawTurns: 1, squashX: 1.25, squashY: 0.7, hangBias: 0.15, midAlpha: 80))
        check(animation)
    }

    @Test(arguments: Trail.RenderStyle.allCases)
    func styles(_ style: Trail.RenderStyle) {
        var animation = KaraokeAnimation()
        animation.setGuidePackMovement(.init(id: "m", title: "Flight", curveProfile: .figureEight))
        animation.setGuidePackTrail(.init(id: "t", title: "Wake", searchAliases: ["hiddenAlias"], renderStyle: style,
            primaryColorHex: "#123456", blur: 10, driftSpeedPx: 36, driftVerticalPx: -28, spinDeg: 270))
        check(animation)
    }

    @Test func glyphs() throws {
        #expect(Movement.CurveProfile.allCases.count == 20 && Trail.RenderStyle.allCases.count == 18)
        let drawings = try Trail.StampShape.allCases.map { shape in
            let contours = shape.contours(.zero, radius: 16, angle: 0.3)
            return try #require(KaraokeLineAnimator.placedDrawing(contours)).drawing
        }
        #expect(Set(drawings).count == 20)
    }

    @Test func denseLine() throws {
        let icon = try #require(KaraokeSearchCatalog.icons.map(\.value).max { $0.layers.count < $1.layers.count })
        var animation = KaraokeAnimation(guideIcon: icon, customRecipes: KaraokeCustomEffectRecipe.starterTemplates)
        animation.setGuidePackMovement(.init(id: "m", title: "Dense", curveProfile: .spiralOrbit,
            companionMode: .twinOrbit, propAccent: .landingSparks, segments: 14))
        animation.setGuidePackTrail(.init(id: "t", title: "Wake", renderStyle: .prismSpectrum, density: 10, landingBurst: true))
        let line = CueKaraoke(syllables: (0..<160).map { _ in .init(text: "a", durationCs: 20) },
                              style: KaraokeStyle(fontSize: 20).animated(animation))
        let events = Song.events(line, end: 33_000)
        #expect(events.count <= 5_000 && events.contains { $0.isShape && $0.start > 3_000 })
    }

    @Test(arguments: [true, false], [Trail.RenderStyle.ribbon, .sparkleWake])
    func leadingEdge(vertical: Bool, style: Trail.RenderStyle) throws {
        let animator = KaraokeLineAnimator(animation: .init(), fill: .kf, durationCs: 160, box: .zero, isVertical: vertical,
                                            canvas: CGSize(width: 1_280, height: 720), fontSize: 40)
        let trail = Trail(id: "wake", title: "Wake", renderStyle: style, density: 10, driftSpeedPx: 4, driftVerticalPx: 28)
        // Each path has four straight legs, a reversal and a drop perpendicular to the row or column.
        let start = CGPoint(x: 160, y: 200), end = vertical ? CGPoint(x: 160, y: 360) : CGPoint(x: 320, y: 200)
        var hop = KaraokeGuideHopArc(hopIndex: 0, startCs: 20, endCs: 120, from: start, to: end,
                                     contactFrom: start, contactTo: end, apexHeight: 0, isVertical: vertical)
        let movement = Movement(id: "zig", title: "Zig", keyframes: [
            .init(time: 0.25, progress: 0.75, lift: 0), .init(time: 0.5, progress: 0.25, lift: 0),
            .init(time: 0.75, progress: 0.25, lift: 60)
        ])
        hop.path = movement.frames(hop, unit: 1, slots: 14, spin: 0) { _, _ in 0 }
        #expect(hop.path.count == 5 && hop.path.first?.point == start && hop.path.last?.point == end)
        let events = trail.draw(hop, animator: animator, layer: 1, limit: 20)
        #expect(events.count == 10)
        var directions = Set<Int>()
        for event in events {
            let share = Double(event.startCs - hop.startCs) / Double(hop.length)
            let segment = try #require(hop.segmentContaining(share: share + 0.00001, unit: 1))
            let drift = trail.drift(on: segment, unit: 1)
            let v = segment.travelUnit
            #expect(drift.dx * v.dx + drift.dy * v.dy <= 0)
            let clips = event.text.matches(of: /\\clip\(([-\d,]+)\)/).map { $0.output.1.split(separator: ",").compactMap { Double($0) } }
            let first = try #require(clips.first), last = try #require(clips.last)
            let index: Int = switch segment.clipAxis {
            case .xPositive: 2
            case .xNegative: 0
            case .yPositive: 3
            case .yNegative: 1
            }
            directions.insert(index)
            let growth = event.text.firstMatch(of: /\\t\(0,(\d+),\\clip/).flatMap { Int($0.output.1) } ?? 0
            for ms in 0...growth {
                let t = Double(ms) / Double(max(1, growth))
                let edge = first[index] + (last[index] - first[index]) * t
                let guide = hop.point(at: share + Double(ms) / Double(10 * hop.length))
                let pos = index.isMultiple(of: 2) ? guide.x : guide.y
                #expect(index >= 2 ? edge <= pos + 0.0001 : edge >= pos - 0.0001)
            }
        }
        #expect(directions.count >= 3)
    }
}
