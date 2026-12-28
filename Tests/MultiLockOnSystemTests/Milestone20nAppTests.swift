import CoreGraphics
import Foundation
@testable import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI
import Testing
@testable import MultiLockOnSystem

/// 20n: what libass makes of the drawings that were wrong.
@Suite("20n Fixed drawings in libass", .serialized)
struct Milestone20nRenderTests {
    typealias Transition = KaraokeWholeLineTransition

    /// A square picture, so a quarter turn around its middle stays in it.
    static let side = 640

    /// The whole picture, with one number for each pixel.
    struct Picture {
        var pixels = [UInt32](repeating: 0, count: Milestone20nRenderTests.side * Milestone20nRenderTests.side)
        private static func alpha(_ pixel: UInt32) -> Int { Int(pixel >> 24) }
        var ink: Int { pixels.withUnsafeBufferPointer { all in all.reduce(0) { $1 >> 24 > 40 ? $0 + 1 : $0 } } }

        /// Where something is drawn, in the pixels of the picture.
        var box: CGRect {
            let side = Milestone20nRenderTests.side, drawn = pixels.indices.filter { pixels[$0] >> 24 > 40 }
            guard let top = drawn.first, let bottom = drawn.last else { return .null }
            let columns = drawn.map { $0 % side }, left = columns.min() ?? 0, right = columns.max() ?? 0
            return CGRect(x: left, y: top / side, width: right - left + 1, height: bottom / side - top / side + 1)
        }

        /// How many pixels someone sees a difference in. With `turned` the other picture is a quarter turn clockwise of this one.
        func differs(from other: Self, turned: Bool = false) -> Int {
            let side = Milestone20nRenderTests.side
            func value(_ pixel: UInt32, _ part: UInt32) -> Int { Int(pixel >> (8 * part) & 255) * Self.alpha(pixel) / 255 }
            return pixels.withUnsafeBufferPointer { mine in
                other.pixels.withUnsafeBufferPointer { others in
                    var count = 0
                    for place in 0..<side * side {
                        let one = mine[place], two = others[turned ? (place % side) * side + side - 1 - place / side : place]
                        guard one != two else { continue }
                        var off = abs(Self.alpha(one) - Self.alpha(two))
                        for part in UInt32(0)..<3 { off += abs(value(one, part) - value(two, part)) }
                        guard off > 200 || abs(Self.alpha(one) - Self.alpha(two)) > 100 else { continue }
                        // The edge of a thin line may be a pixel away.
                        let x = place % side, y = place / side, alpha = Self.alpha(one)
                        let isNear = x > 0 && y > 0 && x < side - 1 && y < side - 1 && [-1, 0, 1].contains { dy in [-1, 0, 1].contains { dx in
                            let there = turned ? (x + dx) * side + side - 1 - y - dy : place + dy * side + dx
                            return abs(Self.alpha(others[there]) - alpha) < 50 && (alpha < 50 || (UInt32(0)..<3).allSatisfy { abs(value(others[there], $0) - value(one, $0)) < 60 })
                        } }
                        if !isNear { count += 1 }
                    }
                    return count
                }
            }
        }
    }

    static func header(_ width: Int, _ height: Int) -> String {
        """
        [Script Info]
        ScriptType: v4.00+
        PlayResX: \(width)
        PlayResY: \(height)
        LayoutResX: \(width)
        LayoutResY: \(height)
        ScaledBorderAndShadow: yes
        WrapStyle: 2

        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: A,Arial,50,&H00FFFFFF,&H00FFFFFF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,0,0,5,0,0,0,1

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text

        """
    }

    static func script(_ events: [KaraokeAnimatedEvent]) -> String {
        header(side, side) + events.map { "Dialogue: \($0.layer),\(ASSExporter.formatTimestamp($0.startCs * 10)),\(ASSExporter.formatTimestamp($0.endCs * 10)),A,,0,0,0,,\($0.text)" }.joined(separator: "\n") + "\n"
    }

    static func pictures(_ script: String, at times: [Double]) async throws -> [Picture] {
        let request = ASSBitmapRasterizationRequest(
            script: .string(script), canvasSize: VideoSize(width: side, height: side), times: .seconds(times), configuration: PsychoFramePlayerController.makeBatchInspectionConfiguration()
        )
        var found: [Picture] = []
        for try await frame in PsychoFrameTools.rasterizeASSBitmaps(request) {
            var picture = Picture()
            let left = Int(frame.placementRect.minX), top = Int(frame.placementRect.minY)
            frame.rgbaData.withUnsafeBytes { raw in
                for y in 0..<frame.height { for x in 0..<frame.width { picture.pixels[(top + y) * side + left + x] = raw.loadUnaligned(fromByteOffset: y * frame.bytesPerRow + x * 4, as: UInt32.self) } }
            }
            found.append(picture)
        }
        return found
    }

    /// Seven syllables of 0.3 s around the middle of the picture, 0.6 s after its start.
    static func shapes(_ animation: KaraokeAnimation, isVertical: Bool) -> [KaraokeAnimatedEvent] {
        let middle = Double(side) / 2, long = CGRect(x: middle - 210, y: middle - 30, width: 420, height: 60)
        let box = isVertical ? CGRect(x: middle - 30, y: middle - 210, width: 60, height: 420) : long
        let syllables = (0..<7).map { KaraokeTimedText(text: "a", startCs: 60 + 30 * $0, endCs: 90 + 30 * $0) }
        let pieces = syllables.enumerated().map { place, syllable in
            let along = middle + 60 * Double(place - 3)
            return KaraokeLineLayout.Piece(text: "a", startCs: syllable.startCs, endCs: syllable.endCs, center: isVertical ? CGPoint(x: middle, y: along) : CGPoint(x: along, y: middle), length: 60)
        }
        var animator = KaraokeLineAnimator(animation: animation, fill: .kf, durationCs: 330, box: box, canvas: CGSize(width: side, height: side), fontSize: 50, seed: 7)
        animator.isVertical = isVertical
        let look = KaraokeLineAnimator.Look(colors: KaraokeLineAnimator.colors(sung: "&HF7C35E&", next: "&HFFFFFF&", outline: "&H000000&", glow: ""), outline: 2, shadow: 0, blur: 0, layer: 0)
        return animator.events(syllables, layout: KaraokeLineLayout(pieces: pieces, box: box, rows: [box]), anchor: .init(point: CGPoint(x: middle, y: middle), isFixed: true), looks: [look])
            .flatMap(\.self).filter { $0.text.contains("\\p1}") }
    }

    /// Whether the drawings of a column are those of a row, turned with it.
    static func turns(_ animation: KaraokeAnimation, at times: [Double], _ name: String) async throws {
        let rows = try await pictures(script(shapes(animation, isVertical: false)), at: times), columns = try await pictures(script(shapes(animation, isVertical: true)), at: times)
        #expect(rows.count == times.count && columns.count == times.count && rows.count { $0.ink > 60 } >= times.count / 2, "\(name): \(rows.map(\.ink))")
        for (time, (row, column)) in zip(times, zip(rows, columns)) {
            let off = row.differs(from: column, turned: true)
            #expect(off <= max(40, row.ink / 12), "\(name) at \(time): \(off) of \(row.ink) pixels")
        }
    }

    static func whole(_ kind: Transition) -> KaraokeAnimation { KaraokeAnimation(choreography: .init(entrance: nil, transition: .init(entry: kind, exit: kind, durationMs: 600))) }

    // MARK: D-05, D-06

    @Test("D-05, D-06: Pivots, digits and bands of a column are those of a row, turned with it", arguments: Transition.allCases.filter { [4, 17, 18, 25, 38, 41, 43, 55].contains($0.number) })
    func pivots(_ kind: Transition) async throws {
        try await Self.turns(Self.whole(kind), at: [0.09, 0.21, 0.33, 0.45, 2.85, 2.97, 3.09, 3.21], kind.title)
    }

    @Test("D-06: The middle of a digit is on its point, in rows and in columns", arguments: [4, 18]) func digits(_ number: Int) async throws {
        let kind = try #require(Transition.allCases.first { $0.number == number }), drawings = (1...3).map(KaraokeHandoffShape.centeredDigit)
        for isVertical in [false, true] {
            let digits = Self.shapes(Self.whole(kind), isVertical: isVertical).filter { event in drawings.contains { event.text.contains("}\($0){") } && event.text.contains("\\pos(") }
            #expect(digits.contains { $0.text.contains("}\(drawings[0]){") }, "There is a 1")
            for digit in digits.prefix(3) {
                let point = try #require(digit.text.firstMatch(of: /\\pos\(([\d.]+),([\d.]+)\)/)), x = try #require(Double(point.output.1)), y = try #require(Double(point.output.2))
                let box = try #require(try await Self.pictures(Self.script([digit]), at: [Double(digit.startCs + digit.endCs) / 200]).first).box
                #expect(abs(box.midX - x) <= 2 && abs(box.midY - y) <= 2, "\(kind) \(isVertical): \(box) around \(x), \(y)")
            }
        }
    }

    @Test("D-06: The gold bands are on the head of the mallet") func bands() async throws {
        let mallet = try #require(Transition.allCases.first { $0.number == 55 }), shapes = Self.shapes(Self.whole(mallet), isVertical: false)
        // Whatever stands beside the wood is a band that lost its place.
        for time in [0.21, 0.33] {
            let live = shapes.filter { Double($0.startCs) <= time * 100 && Double($0.endCs) > time * 100 && $0.text.contains("\\org(") }, wood = live.filter { $0.text.contains("&H2761AF&") }
            let all = try await Self.pictures(Self.script(live), at: [time])[0], bare = try await Self.pictures(Self.script(wood), at: [time])[0]
            #expect(!wood.isEmpty && wood.count < live.count && bare.ink > 200 && all.differs(from: bare) > 40)
            #expect(all.ink <= bare.ink * 21 / 20, "\(all.ink) \(bare.ink)")
        }
    }

    // MARK: D-08, D-09, D-03

    static func trail(_ track: KaraokeGuideTrackKind, width: Double = 6) -> KaraokeAnimation { KaraokeAnimation(fillEffect: .bouncingBallGuide, guideMotion: .init(opticalHitboxEnabled: false, trackKind: track, trackWidthPx: width)) }

    @Test("D-08: Trails that grow, drip and fall do so along a column too", arguments: [KaraokeGuideTrackKind.mossAndMushrooms, .drippingShadow, .fallingDominoes, .iceWallSurge])
    func trails(_ track: KaraokeGuideTrackKind) async throws {
        // The drawings that change, alone, soon after each of them came and just before it goes.
        func changing(_ isVertical: Bool) -> [KaraokeAnimatedEvent] {
            Self.shapes(Self.trail(track, width: 16), isVertical: isVertical).filter { $0.text.contains("\\t(") }.map { event in
                KaraokeAnimatedEvent(startCs: event.startCs, endCs: event.endCs, layer: event.layer, text: event.text.replacing(/\\fad\(\d+,\d+\)/, with: ""))
            }
        }
        let row = changing(false), column = changing(true)
        let moments = row.prefix(4).flatMap { [$0.startCs + 4, $0.startCs + 9, $0.endCs - 3] }, times = Set(moments).sorted().map { Double($0) / 100 }
        #expect(!times.isEmpty && row.count == column.count)
        let rows = try await Self.pictures(Self.script(row), at: times), columns = try await Self.pictures(Self.script(column), at: times)
        for (one, other) in zip(rows, columns) {
            let off = one.differs(from: other, turned: true)
            #expect(one.ink > 10 && off <= max(6, one.ink / 25), "\(track.title): \(off) of \(one.ink) pixels")
        }
    }

    @Test("D-09: The hand of the clock turns around the middle of its dial") func hand() async throws {
        for isVertical in [false, true] {
            let hands = Self.shapes(Self.trail(.clockTicks), isVertical: isVertical).filter { $0.text.contains("\\frz-180") }, hand = try #require(hands.first)
            let pivot = try #require(hand.text.firstMatch(of: /\\org\(([\d.]+),([\d.]+)\)/)), x = try #require(Double(pivot.output.1)), y = try #require(Double(pivot.output.2))
            // The trail clip reveals the hand progressively behind the guide (21h).
            let times = [0.20, 0.45, 0.70].map { Double(hand.startCs) / 100 + $0 * Double(hand.endCs - hand.startCs) / 100 }, boxes = try await Self.pictures(Self.script([hand]), at: times).map(\.box)
            // One end of it stays in the middle, and the other one goes from the right over the bottom to the left.
            for box in boxes { #expect(!box.isNull && box.insetBy(dx: -3, dy: -3).contains(CGPoint(x: x, y: y)), "\(isVertical): \(box) \(x), \(y)") }
            #expect(boxes[0].midX > x + 2 && boxes[1].midY > y + 2 && boxes[2].midX < x, "\(isVertical): \(boxes) around \(x), \(y)")
        }
    }

    /// The contours of the drawing of an event, which is around its middle.
    private static func contours(_ event: KaraokeAnimatedEvent) -> [String] {
        guard let start = event.text.range(of: "\\p1}")?.upperBound, let end = event.text.range(of: "{\\p0}")?.lowerBound else { return [] }
        return event.text[start..<end].components(separatedBy: "m ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private static func points(_ contour: String) -> [(x: Double, y: Double)] {
        let numbers = contour.split(separator: " ").compactMap { Double($0) }
        return stride(from: 0, to: numbers.count - 1, by: 2).map { (numbers[$0], numbers[$0 + 1]) }
    }

    private static func draws(_ event: KaraokeAnimatedEvent, _ contours: [String]) -> KaraokeAnimatedEvent {
        var copy = event
        copy.text = (event.text.components(separatedBy: "\\p1}").first ?? "") + "\\p1}" + contours.map { "m " + $0 }.joined(separator: " ") + "{\\p0}"
        return copy
    }

    /// Each contour with an event of its own, so none of them can cut a hole into another one. Two specks in the corners keep it in its place.
    private static func apart(_ event: KaraokeAnimatedEvent) -> [KaraokeAnimatedEvent] {
        let all = contours(event), places = all.flatMap(points), right = places.map(\.x).max() ?? 0, bottom = places.map(\.y).max() ?? 0
        return all.map { draws(event, [$0, "0 0 l 0.5 0 0 0.5", "\(right) \(bottom) l \(right - 0.5) \(bottom) \(right) \(bottom - 0.5)"]) }
    }

    /// What it was before 20n: the last contours run the other way than the first ones.
    private static func holed(_ event: KaraokeAnimatedEvent, keeping count: Int) -> KaraokeAnimatedEvent {
        draws(event, contours(event).enumerated().map { place, contour in
            guard place >= count, let first = points(contour).last else { return contour }
            return "\(first.x) \(first.y) l " + points(contour).dropLast().reversed().map { "\($0.x) \($0.y)" }.joined(separator: " ")
        })
    }

    @Test("D-03: Nothing cuts a hole into the knob of the arm or into the rails", arguments: [(KaraokeGuideTrackKind.rubberArmStretch, "Swirled Fruit Leap", 1), (.railsIntoTheStars, "Starlight Express Crossing", 2)])
    func solid(_ track: KaraokeGuideTrackKind, _ name: String, _ keeping: Int) async throws {
        let preset = try #require(KaraokeAnimationPreset.curated.first { $0.name == name })
        #expect(preset.animation.guideMotion?.trackKind == track)
        for isVertical in [false, true] {
            // 21h draws one segment at a time. Compare every visible band and knob or pair of rails and cross-tie.
            let time = 1.05
            let trail = Self.shapes(preset.animation, isVertical: isVertical).filter {
                Double($0.startCs) <= time * 100 && Double($0.endCs) > time * 100 && Self.contours($0).count == keeping + 1 && $0.text.contains("\\fad(")
            }.map { event in
                var solid = event
                solid.text = event.text.replacing(/\\blur[\d.]+/, with: "").replacing(/\\1a&H[0-9A-F]+&/, with: "\\1a&H00&").replacing(/\\fad\(\d+,\d+\)/, with: "")
                return solid
            }
            try #require(!trail.isEmpty)
            let scripts = [trail, trail.flatMap(Self.apart), trail.map { Self.holed($0, keeping: keeping) }].map(Self.script)
            var ink: [Int] = []
            for script in scripts { ink.append(try await Self.pictures(script, at: [time])[0].ink) }
            #expect(ink[0] > 100 && ink[0] * 100 >= ink[1] * 97, "\(name) \(isVertical): \(ink)")
            #expect(ink[2] < ink[0], "\(name) \(isVertical): the other way there is a hole, \(ink)")
        }
    }

    // MARK: D-01

    static func page(_ animation: KaraokeAnimation, _ layout: KaraokeLayoutMode) -> String {
        let words = ["そ", "ら", "に", "ひ", "か", "り", "が"], line = KaraokeLine(
            index: 0, startMs: 1_000, endMs: 3_100, text: words.joined(), romaji: "", syllables: words.map { KaraokeSyllable(text: $0, romaji: "la", durationCs: 30) }
        )
        var config = KaraokeRenderConfig()
        (config.layout, config.showRomaji, config.showTranslation, config.showRuby, config.animation) = (layout, false, false, false, animation)
        return KaraokeEngine.script(KaraokeDocument(lines: [line]), config: config)
    }

    /// The same page with every drawing on the side of the letters that it belongs to, whenever it starts.
    static func sorted(_ script: String) -> String {
        func layer(_ line: Substring) -> Int { Int(line.dropFirst("Dialogue: ".count).prefix { $0 != "," }) ?? 0 }
        let lines = script.split(separator: "\n", omittingEmptySubsequences: false), events = lines.filter { $0.hasPrefix("Dialogue:") }, text = events.filter { !$0.contains("\\p1}") }.map(layer).min() ?? 0
        return lines.map { line -> String in
            guard line.hasPrefix("Dialogue:"), let comma = line.firstIndex(of: ",") else { return String(line) }
            let own = layer(line), isBehind = line.contains("\\p1}") && own <= text
            // 21i: two layers are behind the letters, the stage and the particles over it.
            return "Dialogue: \(isBehind ? own : own + 10)" + line[comma...]
        }.joined(separator: "\n")
    }

    private static func layers(_ script: String, _ name: String) async throws {
        let entry: [Double] = [0.45, 0.53, 0.61, 0.69, 0.77, 0.85, 0.93], times: [Double] = entry + entry.map { $0 + 2.6 }
        let drawn = try await KaraokeAnimeGenreRenderTests.frames(script, at: times), wanted = try await KaraokeAnimeGenreRenderTests.frames(sorted(script), at: times)
        #expect(drawn.count == times.count && drawn.contains { !$0.isEmpty }, "\(name)")
        for (time, (one, other)) in zip(times, zip(drawn, wanted)) {
            #expect(one.placementRect == other.placementRect, "\(name) at \(time)")
            guard one.rgbaData.count == other.rgbaData.count else { continue }
            var off = 0
            one.rgbaData.withUnsafeBytes { a in
                other.rgbaData.withUnsafeBytes { b in
                    for start in stride(from: 0, to: a.count, by: 4) where a.loadUnaligned(fromByteOffset: start, as: UInt32.self) != b.loadUnaligned(fromByteOffset: start, as: UInt32.self) {
                        var difference = 0
                        for part in start..<start + 4 { difference += abs(Int(a[part]) - Int(b[part])) }
                        if difference > 90 { off += 1 }
                    }
                }
            }
            #expect(off <= 40, "\(name) at \(time): \(off) pixels are on the wrong side of the letters")
        }
    }

    private static func check(_ kind: Transition) async throws {
        try await Self.layers(Self.page(KaraokeAnimation(choreography: .init(entrance: nil, leadInMs: 600, leadOutMs: 600, transition: .init(entry: kind, exit: kind, durationMs: 600))), .classicFansub), kind.title)
    }

    @Test("D-01: Every transition of the first pack is on its side of the letters", arguments: Transition.allCases.filter { $0.isPack && !$0.isStylized })
    func firstPack(_ kind: Transition) async throws { try await Self.check(kind) }

    @Test("D-01: Every transition of the second pack is on its side of the letters", arguments: Transition.allCases.filter(\.isStylized))
    func secondPack(_ kind: Transition) async throws { try await Self.check(kind) }

    @Test("D-01: Three presets show their letters and their drawings in the right order", arguments: ["Last Broadcast", "Letters from the Coast", "One More Token"], [KaraokeLayoutMode.classicFansub, .verticalRight])
    func presets(_ name: String, _ layout: KaraokeLayoutMode) async throws {
        let preset = try #require(KaraokeAnimationPreset.curated.first { $0.name == name }), script = Self.page(preset.animation, layout)
        try await Self.layers(script, name)
        let events = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }, shapes = Set(events.indices.filter { events[$0].contains("\\p1}") })
        var request = ASSBatchInspectionRequest(script: .string(script), canvasSize: KaraokeAnimeGenreRenderTests.size, times: .seconds([0.55, 0.7, 0.85, 2, 3.2, 3.35, 3.5]))
        request.configuration = PsychoFramePlayerController.makeBatchInspectionConfiguration()
        var (letters, drawings) = (0, 0)
        for try await sample in PsychoFrameTools.inspectASS(request) {
            for event in sample.events where event.visiblePixelCount > 0 { if shapes.contains(event.index) { drawings += 1 } else { letters += 1 } }
        }
        #expect(letters > 0 && drawings > 0, "\(name) \(layout): \(letters) texts and \(drawings) drawings")
    }

    @Test("Handoffs draw behind both of their lines", arguments: [KaraokeLineHandoffMode.zipper, .orbitSwap, .gearMesh, .tugOfWar, .tagTeamSwing, .otherSelf, .equalTrade, .worldlineShift, .twoBirdsOneWing])
    func handoffs(_ mode: KaraokeLineHandoffMode) async throws {
        func line(_ index: Int, _ start: Int, _ words: [String]) -> KaraokeLine {
            KaraokeLine(index: index, startMs: start, endMs: start + 2_100, text: words.joined(), romaji: "", syllables: words.map { KaraokeSyllable(text: $0, romaji: "la", durationCs: 30) })
        }
        var config = KaraokeRenderConfig()
        (config.showRomaji, config.showTranslation, config.showRuby) = (false, false, false)
        config.animation = KaraokeAnimation(choreography: .init(entrance: nil, transition: KaraokeLineTransitionConfig(handoff: mode, windowMs: 600))).varied
        let script = KaraokeEngine.script(KaraokeDocument(lines: [line(0, 1_000, ["そ", "ら", "に", "ひ", "か", "り", "が"]), line(1, 3_300, ["ひ", "か", "り", "に", "そ", "ら", "が"])]), config: config)
        try await Self.layers(script, mode.title)
    }
}

@MainActor @Suite("20n Choosers and locked chorus lines", .serialized)
struct Milestone20nAppTests {
    @Test("D-12: The three choosers get their index off the main thread, and it finds what the shared one finds") func indexes() async {
        let transitions = await KaraokeTransitionChooser.loadIndex(), tracks = await KaraokeGuideTrackChooser.loadIndex(), sung = await KaraokeSungFXChooser.loadIndex()
        #expect(transitions.items.count == KaraokeTransitionChooser.entries.count && tracks.items.count == KaraokeGuideTrackChooser.entries.count && sung.items.count == KaraokeSungFXKind.allCases.count)
        #expect(KaraokeTransitionChooser.filtered(query: "t17", genre: .all, in: transitions) == KaraokeTransitionChooser.filtered(query: "t17", genre: .all))
        #expect(KaraokeTransitionChooser.filtered(query: "t17", genre: .all, in: transitions).first?.number == 17)
        #expect(KaraokeGuideTrackChooser.filtered(query: "r46", category: .all, in: tracks) == KaraokeGuideTrackChooser.filtered(query: "r46", category: .all))
        #expect(KaraokeSungFXChooser.filtered(query: "e8", genre: .all, in: sung).first == KaraokeSungFXKind.allCases[7])
    }

    @Test("A choreography of a song never changes a chorus line with locked text, and one step takes it back") func chorus() async throws {
        let studio = try Studio(), model = studio.model, episode = studio.job.uid
        defer { studio.close() }
        let song = try await studio.makeSong(), plain = KaraokeLineChoreography(entrance: .init(.slide, direction: .left), staging: .alternateSides)
        await studio.work { model.setSongChoreography(plain, chorus: nil, for: song.id, of: episode, undoManager: studio.undo) }
        let lines = song.lines.map(\.id)
        for line in [lines[1], lines[2]] { await studio.work { model.setChorus(.usualChorus, line: line, in: song.id, of: episode, undoManager: studio.undo) } }
        let before = try #require(studio.songs.first)
        #expect(before.lineChoreographyOverrides.count == 2)

        studio.cues[1].cueLocks = .text
        await studio.work { model.setSongChoreography(plain, chorus: KaraokeLineChoreography(entrance: .init(.flip3D)), for: song.id, of: episode, undoManager: studio.undo) }
        let after = try #require(studio.songs.first)
        #expect(after.lineChoreographyOverrides[lines[1]] == before.lineChoreographyOverrides[lines[1]] && after.lineChoreographyOverrides[lines[2]]?.entrance?.effect == .flip3D)
        #expect(studio.undo.undoActionName == "Song Choreography")
        studio.undo.undo()
        #expect(studio.songs.first == before)
        // As the button of the line does.
        #expect(!model.setChorus(nil, line: lines[1], in: song.id, of: episode, undoManager: studio.undo) && studio.shelf.message?.isError == true)
    }
}
