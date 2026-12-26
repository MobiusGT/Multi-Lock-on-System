import Foundation
import Testing
@testable import MultiLockOnSystemKit

private func folder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "gatx-\(UUID())", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func row(_ effect: String, _ text: String, comment: Bool = true) -> KaraokeScriptEvent {
    KaraokeScriptEvent(isComment: comment, startMs: 0, endMs: 0, style: "OP", effect: effect, text: text)
}

private let vocalist = UUID()

/// One with everything that a preset can have.
private func full(_ name: String = "Aurora") -> KaraokeAnimationPreset {
    let animation = KaraokeAnimation(
        entrances: [.fade: KaraokeEffectAmount(intensity: 1.5)], beats: [.pop: KaraokeEffectAmount(speed: 2)], fillEffect: .bouncingBallGuide,
        particles: KaraokeParticleLayer(density: 0.5, primaryHex: "#FFAA00", icon: CompositeVectorIconTests.icon), gradient: KaraokeGradientConfig(stops: ["#FF0000", "#00FF00", "#0000FF", "#FFFFFF", "#000000"]),
        popOff: PopOffFallConfig(), backdrop: BehindSyllableBackdrop(icon: CompositeVectorIconTests.icon), choreography: KaraokeLineChoreography(entrance: LineTransitionSpec(.irisCircleExpand)),
        guideIcon: CompositeVectorIconTests.icon
    )
    return KaraokeAnimationPreset(
        name: name, fill: .kf, animation: animation, palette: KaraokeColorPalette(name: "Sky", sung: "#112233", next: "#FFFFFF", outline: "#000000", particle: "#ABCDEF", accent: "#FEDCBA"),
        extras: KaraokePresetExtras(
            author: "Mika", notes: "Two\nlines", tags: ["neon", "duet"], style: KaraokeStyle(name: "Round", fontName: "Avenir Next", fontSize: 60, isBold: true),
            vocalists: [KaraokeVocalistStyleProfile(id: vocalist, name: "Vocalist A", symbol: .diamond, style: KaraokeStyle(primaryHex: "#56B4E9", animation: animation), templates: [row("template syl", "!x!")])],
            templates: [row("code once", "x = 1"), row("template syl noblank", #"{\pos($center,$middle)}"#)]
        )
    )
}

private func json(_ change: (inout [String: Any]) -> Void) throws -> Data {
    var root = try #require(try JSONSerialization.jsonObject(with: KaraokeGATXCodec.encode(.init(full()))) as? [String: Any])
    change(&root)
    return try JSONSerialization.data(withJSONObject: root)
}

@Suite("Karaoke preset files") struct KaraokeGATXCodecTests {
    // MARK: There and back

    @Test("A single preset comes back whole") func single() throws {
        let document = KaraokeGATXCodec.Document(full()), data = try KaraokeGATXCodec.encode(document), text = try #require(String(validating: data, as: UTF8.self))
        #expect(text.contains(#""format" : "mls-gatx""#) && text.contains(#""schemaVersion" : 1"#) && text.contains(#""kind" : "preset""#))
        let read = try KaraokeGATXCodec.decode(data)
        #expect(read == document && read.changes.isEmpty && !read.isPack && read.library == [full()])
        #expect(try KaraokeGATXCodec.encode(read) == data, "The same preset is the same file")
    }

    @Test("A pack comes back whole, also one of every preset of the app") func pack() throws {
        let presets = [full(), full("Aurora 2")] + KaraokeAnimationPreset.builtIn
        let document = KaraokeGATXCodec.Document(name: "Everything", author: "Mika", notes: "All", isPack: true, presets: presets), read = try KaraokeGATXCodec.decode(KaraokeGATXCodec.encode(document))
        #expect(read.presets == presets && read.changes == [] && read.isPack && read.name == "Everything" && read.author == "Mika")
        #expect(read.library.allSatisfy { $0.pack == "Everything" } && document.fileName == "Everything.gatx")
        #expect(KaraokeGATXCodec.Document(name: "a/b: c?", isPack: true, presets: []).fileName == "a-b- c-.gatx" && KaraokeGATXCodec.Document(name: " .. ", isPack: true, presets: []).fileName == "Karaoke Presets.gatx")
    }

    @Test("Files are read with small and capital letters in their extension", arguments: ["gatx", "GATX", "Gatx"]) func extensions(_ kind: String) throws {
        let url = try folder().appending(path: "Preset.\(kind)")
        try KaraokeGATXCodec.write(.init(full()), to: url)
        #expect(try KaraokeGATXCodec.accepts(url) && KaraokeGATXCodec.read(url).presets == [full()])
    }

    @Test("Another file is refused by name") func otherFiles() throws {
        let url = try folder().appending(path: "Preset.json")
        try KaraokeGATXCodec.write(.init(full()), to: url)
        #expect(throws: KaraokeGATXError.notAPresetFile("Preset.json")) { try KaraokeGATXCodec.read(url) }
        let large = try folder().appending(path: "Large.gatx")
        try Data(count: KaraokeGATXCodec.maxBytes + 1).write(to: large)
        #expect(throws: KaraokeGATXError.tooLarge) { try KaraokeGATXCodec.read(large) }
    }

    // MARK: Checks

    @Test("The format and its version are checked") func version() throws {
        #expect(throws: KaraokeGATXError.newerVersion(2)) { try KaraokeGATXCodec.decode(json { $0["schemaVersion"] = 2 }) }
        for data in [try json { $0["format"] = "gatx" }, try json { $0["format"] = nil }, try json { $0["schemaVersion"] = 0 }, try json { $0["schemaVersion"] = "1" }, try json { $0["presets"] = 5 }, Data("{}".utf8), Data([0xFF, 0xFE, 0, 1]), Data()] {
            #expect(throws: KaraokeGATXError.notGATX) { try KaraokeGATXCodec.decode(data) }
        }
        #expect(throws: KaraokeGATXError.noPresets) { try KaraokeGATXCodec.decode(json { $0["presets"] = [["fill": "kf"], 7] }) }
        #expect(try KaraokeGATXCodec.decode(Data([0xEF, 0xBB, 0xBF]) + KaraokeGATXCodec.encode(.init(full()))).presets.count == 1)
    }

    @Test("Values outside of their limits are put into them, and the file says so") func clamping() throws {
        let data = try json { root in
            var presets = root["presets"] as! [[String: Any]], animation = presets[0]["animation"] as! [String: Any], particles = animation["particles"] as! [String: Any]
            (particles["density"], particles["scale"], particles["primaryHex"]) = (900, -5, "}{\\b1")
            particles["icon"] = ["name": "Huge", "layers": Array(repeating: ["drawing": "m -100 -100 l 100 -100 l 100 100 l -100 100", "colorHex": "#FF0000", "opacity": 1], count: 50)]
            (animation["particles"], animation["entrances"]) = (particles, ["fade": ["intensity": 1e9, "speed": 1], "later": ["intensity": 1, "speed": 1]])
            animation["gradient"] = ["stops": Array(repeating: "#123456", count: 40), "target": "fill", "mode": "vertical"]
            var extras = presets[0]["extras"] as! [String: Any], style = extras["style"] as! [String: Any]
            (style["fontName"], style["fontSize"], style["outlineWidth"]) = ("Arial,99,\n{\\b1}", 1e12, -4)
            extras["style"] = style
            (presets[0]["animation"], presets[0]["extras"]) = (animation, extras)
            root["presets"] = presets
        }
        let document = try KaraokeGATXCodec.decode(data), preset = document.presets[0], particles = try #require(preset.animation.particles), look = try #require(preset.extras?.style)
        #expect(particles.density == 1 && particles.scale == 0.5 && particles.primaryHex.isEmpty && particles.icon?.layers.count == 12 && particles.icon!.vertexCount <= 400)
        #expect(preset.animation.entrances == [.fade: KaraokeEffectAmount(intensity: 2)] && preset.animation.gradient?.stops.count == 5)
        #expect(look.fontName == "Arial99b1" && look.fontSize == 300 && look.outlineWidth == 0)
        #expect(document.changes.count == 1 && document.changes[0].contains("Aurora"))
        // A line with it stays below 5,000 events.
        let events = Song.events(Song.karaoke(preset.animation))
        #expect(events.count <= KaraokeAnimation.maxEventsPerLine && events.allSatisfy { Song.problems($0, start: 0, end: 500) == [] }, "\(events.count)")
    }

    @Test("Of a script only code and templates come in, without names and times") func scripts() throws {
        var preset = full()
        preset.extras?.templates += [row("karaoke", #"{\k5}la"#), row("fx", "la", comment: false), KaraokeScriptEvent(isComment: true, startMs: 5, endMs: 9, style: "OP", actor: "Me", effect: "template line", text: "x")]
        preset.extras?.vocalists[0].characterID = UUID()
        let text = String(decoding: try KaraokeGATXCodec.encode(.init(preset)), as: UTF8.self)
        #expect(!text.contains("karaoke,") && !text.contains(",fx,") && !text.contains("Me") && !text.contains("characterID"), "Nor do they go out")
        let raw = try JSONEncoder().encode(preset), body = try JSONSerialization.jsonObject(with: raw)
        let read = try KaraokeGATXCodec.decode(json { $0["presets"] = [body] }).presets[0]
        #expect(read.extras?.templates.map(\.effect) == ["code once", "template syl noblank", "template line"] && read.extras?.templates.last?.actor == "" && read.extras?.templates.last?.startMs == 0)
    }

    @Test("Lua of a file stays in the sandbox", arguments: ["os.execute('true')", "io.open('/etc/passwd')", "require('ffi')", "while true do end"]) func sandbox(_ lua: String) async throws {
        var preset = full()
        preset.extras?.templates = [row("template syl", "!\(lua)!")]
        let read = try KaraokeGATXCodec.decode(KaraokeGATXCodec.encode(.init(preset))).presets[0]
        var block = try #require(ImportedKaraokeBlockEngine.collapse(KaraokeFixture.script(events: KaraokeFixture.romaji)).blocks.first)
        block.templates = (read.extras?.templates ?? []).map { template in
            var template = template
            template.style = "OP Romaji"
            return template
        }
        let limits = KaraokeLuaLimits(time: .milliseconds(200))
        let song = block
        await #expect(throws: (any Error).self) { try await ImportedKaraokeBlockEngine.reapply(song, limits: limits) }
    }

    @Test("Presets that can't be read and too many of them cost only themselves") func partial() throws {
        let one = try JSONSerialization.jsonObject(with: JSONEncoder().encode(KaraokeAnimationPreset.curated[0]))
        let some = try KaraokeGATXCodec.decode(json { $0["presets"] = [one, ["fill": "kf"], one] })
        #expect(some.presets.map(\.name) == [KaraokeAnimationPreset.curated[0].name, KaraokeAnimationPreset.curated[0].name + " Copy"] && some.changes == ["1 preset could not be read."] && some.isPack)
        let many = try KaraokeGATXCodec.decode(json { $0["presets"] = Array(repeating: one, count: KaraokeGATXCodec.maxPresets + 10) })
        #expect(many.presets.count == KaraokeGATXCodec.maxPresets && many.changes.first?.contains("10") == true)
    }

    // MARK: Taking in

    @Test("Names that are taken: both, the new one, or the old one", arguments: KaraokePresetConflict.allCases) func conflicts(_ conflict: KaraokePresetConflict) {
        let old = [KaraokeAnimationPreset(name: "A", animation: .none), KaraokeAnimationPreset(name: "B", animation: .none)]
        let new = [full("A"), full("C"), KaraokeAnimationPreset(name: "B", animation: .none)], merge = KaraokePresetLibrary.merge(new, into: old, onConflict: conflict)
        #expect(KaraokePresetLibrary.conflicts(new, with: old) == ["A", "B"])
        switch conflict {
        case .keepBoth: #expect(merge.presets.map(\.name) == ["A", "B", "A Copy", "C"] && merge.presets[0] == old[0] && merge.added == ["A Copy", "C"] && merge.skipped == ["B"])
        case .replace: #expect(merge.presets.map(\.name) == ["A", "B", "C"] && merge.presets[0] == full("A") && merge.replaced == ["A"])
        case .skip: #expect(merge.presets.map(\.name) == ["A", "B", "C"] && merge.presets[0] == old[0] && merge.skipped == ["A", "B"])
        }
    }

    @Test("The saved presets are next to the projects, and a damaged file is put aside") func store() throws {
        let layout = ProjectStorageLayout(baseURL: try folder()), store = KaraokePresetStore(layout: layout)
        #expect(try !store.url.path.hasPrefix(layout.cacheRoot.path) && store.load() == nil)
        try store.save([full(), full("B")])
        #expect(try store.load() == [full(), full("B")])
        try store.save([])
        #expect(try store.load() == [], "None is not the same as no file")
        try Data("broken".utf8).write(to: store.url)
        #expect(throws: (any Error).self) { try store.load() }
        let files = try FileManager.default.contentsOfDirectory(atPath: store.url.deletingLastPathComponent().path)
        #expect(try files.count == 1 && files[0].contains("damaged") && store.load() == nil)
    }

    @Test("Presets of before are read as they were") func older() throws {
        let json = #"[{"name":"Mine","fill":"kf","animation":{"beats":{"pop":{"intensity":1,"speed":1}}}},{"name":"Bare"}]"#
        let presets = try JSONDecoder().decode([KaraokeAnimationPreset].self, from: Data(json.utf8))
        #expect(presets.map(\.name) == ["Mine", "Bare"] && presets.allSatisfy { $0.extras == nil && $0.pack.isEmpty })
        #expect(!String(decoding: try JSONEncoder().encode(presets), as: UTF8.self).contains("extras"))
        #expect(KaraokeAnimationPreset(name: "x", animation: .none, extras: KaraokePresetExtras()).extras == nil)
    }

    @Test("A preset with a style dresses a line, which keeps its colors and its animation") func dressing() {
        let line = KaraokeStyle(name: "Line", fontName: "Georgia", primaryHex: "#ABCDEF", animation: KaraokeAnimation(beats: [.pop: KaraokeEffectAmount()]))
        let preset = KaraokeAnimationPreset(name: "x", animation: .none, extras: KaraokePresetExtras(style: KaraokeStyle(name: "Round", fontName: "Avenir Next", fontSize: 60)))
        let dressed = preset.dressing(line)
        #expect(dressed.fontName == "Avenir Next" && dressed.fontSize == 60 && dressed.primaryHex == "#ABCDEF" && dressed.animation == line.animation)
        #expect(KaraokeAnimationPreset(name: "x", animation: .none).dressing(line) == line)
    }
}
