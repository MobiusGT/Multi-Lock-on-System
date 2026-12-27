import Foundation
@testable import MultiLockOnSystem
@testable import MultiLockOnSystemKit
import PsychoFrame
import Testing

/// 21i: libass draws a line whole and in parts, and the parts put together by hand must give the same picture.
@Suite("21i (S-173) • libass draws the text and its glow over the particles", .serialized)
struct Milestone21iRenderTests {
    private static let size = VideoSize(width: 1_280, height: 720)
    /// While a syllable lands, a moment later, and in the middle of others.
    private static let times: [Double] = [1.3, 1.36, 1.46, 1.6, 1.76, 1.9, 2.06]

    /// Green letters with a green outline in a magenta glow. No effect here has these two colors.
    private static func script(_ animation: KaraokeAnimation, glow: Double = 10) -> String {
        let karaoke = CueKaraoke(
            leadCs: 20, syllables: ["so ", "ra ", "ni ", "ha ", "na"].map { .init(text: $0, durationCs: 30) }, tagStyle: .kf,
            style: KaraokeStyle(isBold: true, primaryHex: "#00FF00", secondaryHex: "#00FF00", outlineHex: "#00FF00", glowHex: "#FF00FF", shadowDepth: 0, glowSize: glow, animation: animation)
        )
        return ASSExporter.render(
            [ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 3_200, text: karaoke.text, karaoke: karaoke)], options: SubtitleExportOptions(videoWidth: size.width, videoHeight: size.height)
        )
    }

    /// 花 with its reading, Romaji and a translation, all in the same colors.
    private static func page(_ animation: KaraokeAnimation, _ layout: KaraokeLayoutMode) -> String {
        let words = ["は", "な", "が", "さ", "く"]
        let line = KaraokeLine(
            index: 0, startMs: 1_000, endMs: 3_000, text: "花がさく", romaji: "ha na ga sa ku", translation: "Flowers in bloom",
            syllables: words.enumerated().map { KaraokeSyllable(text: $1, romaji: "la", durationCs: 30, rubyIndex: $0 < 2 ? 0 : nil) },
            rubySpans: [KaraokeRubySpan(base: "花", reading: "はな", firstSyllable: 0, syllableCount: 2)]
        )
        var config = KaraokeRenderConfig()
        (config.layout, config.animation, config.tagStyle, config.japaneseFontName) = (layout, animation, .kf, "Hiragino Sans")
        (config.highlightColorHex, config.baseColorHex, config.outlineColorHex, config.glowColorHex, config.glowSize) = ("#00FF00", "#00FF00", "#00FF00", "#FF00FF", 10)
        return KaraokeEngine.script(KaraokeDocument(lines: [line]), config: config)
    }

    // MARK: - Pictures

    private struct Event {
        var line: String
        var layer: Int { Int(line.dropFirst("Dialogue: ".count).prefix { $0 != "," }) ?? 0 }
        var isShape: Bool { line.contains(#"\p1}"#) }
        func moved(to layer: Int) -> String { "Dialogue: \(layer)" + line[line.firstIndex(of: ",")!...] }
    }

    private static func events(_ script: String) -> [Event] { script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map { Event(line: String($0)) } }

    /// The script with only some of its events, or with other ones.
    private static func with(_ script: String, _ change: (Event) -> String?) -> String {
        script.split(separator: "\n", omittingEmptySubsequences: false).compactMap { $0.hasPrefix("Dialogue:") ? change(Event(line: String($0))) : String($0) }.joined(separator: "\n") + "\n"
    }

    /// Whole canvases, premultiplied RGBA.
    private static func pictures(_ script: String, at times: [Double] = times) async throws -> [[UInt8]] {
        let request = ASSBitmapRasterizationRequest(
            script: .string(script), canvasSize: size, times: .seconds(times), configuration: PsychoFramePlayerController.makeBatchInspectionConfiguration()
        )
        var found: [[UInt8]] = []
        for try await frame in PsychoFrameTools.rasterizeASSBitmaps(request) {
            var canvas = [UInt8](repeating: 0, count: size.width * size.height * 4)
            if !frame.isEmpty {
                let (left, top) = (Int(frame.placementRect.minX), Int(frame.placementRect.minY))
                frame.rgbaData.withUnsafeBytes { raw in
                    for y in 0..<frame.height {
                        for x in 0..<frame.width * 4 { canvas[(top + y) * size.width * 4 + left * 4 + x] = raw[y * frame.bytesPerRow + x] }
                    }
                }
            }
            found.append(canvas)
        }
        return found
    }

    /// `upper` over `lower`.
    private static func over(_ upper: [UInt8], _ lower: [UInt8]) -> [UInt8] {
        var all = lower
        for start in stride(from: 0, to: upper.count, by: 4) where upper[start + 3] > 0 {
            let rest = 255 - Int(upper[start + 3])
            for part in start..<start + 4 { all[part] = UInt8(min(255, Int(upper[part]) + (Int(lower[part]) * rest + 127) / 255)) }
        }
        return all
    }

    private static func difference(_ one: [UInt8], _ other: [UInt8], at start: Int) -> Int { (0..<4).map { abs(Int(one[start + $0]) - Int(other[start + $0])) }.max() ?? 0 }

    /// What one effect shows.
    private struct Count {
        /// Pixels of letters and of the glow with a particle at the same place.
        var letters = 0, glow = 0
        /// Those that are not what the text over the particles gives.
        var wrongLetters = 0, wrongGlow = 0
        /// The same with the particles moved in front of the text, as before 21i.
        var oldLetters = 0, oldGlow = 0
        /// Letters that were not green any more.
        var stained = 0
    }

    /// Only the particles and the texts of a script, so the guide does not hide what is looked at.
    private static func count(_ script: String) async throws -> Count {
        func isBit(_ event: Event) -> Bool { event.isShape && event.layer == KaraokeLayerOrder.particles }
        async let whole = pictures(with(script) { isBit($0) || !$0.isShape ? $0.line : nil })
        async let text = pictures(with(script) { $0.isShape ? nil : $0.line })
        async let bits = pictures(with(script) { isBit($0) ? $0.line : nil })
        async let old = pictures(with(script) { isBit($0) ? $0.moved(to: 9) : $0.isShape ? nil : $0.line })
        var sum = Count()
        for (whole, (text, (bits, old))) in zip(try await whole, zip(try await text, zip(try await bits, try await old))) {
            let wanted = over(text, bits)
            for start in stride(from: 0, to: whole.count, by: 4) where bits[start + 3] >= 60 && text[start + 3] >= 60 {
                let isWrong = difference(whole, wanted, at: start) > 12, isOld = difference(old, wanted, at: start) > 12
                if text[start + 3] >= 250, text[start + 1] >= 250, text[start] < 6 {
                    sum.letters += 1
                    if isWrong { sum.wrongLetters += 1 }
                    if isOld { sum.oldLetters += 1 }
                    if whole[start] > 12 || whole[start + 1] < 243 || whole[start + 2] > 12 { sum.stained += 1 }
                } else if text[start] > text[start + 1] {
                    sum.glow += 1
                    if isWrong { sum.wrongGlow += 1 }
                    if isOld { sum.oldGlow += 1 }
                }
            }
        }
        return sum
    }

    private static func check(_ script: String, _ name: String) async throws {
        let all = events(script), text = all.filter { !$0.isShape }
        #expect(!text.isEmpty && text.allSatisfy { $0.layer > KaraokeLayerOrder.particles }, "\(name)")
        let found = try await count(script)
        #expect(found.letters + found.glow > 0, "\(name) has no particle behind the text")
        #expect(found.wrongLetters == 0 && found.wrongGlow == 0 && found.stained == 0, "\(name): \(found)")
        // The same picture with the old order is another one, so the numbers above say something.
        #expect(found.oldLetters + found.oldGlow > 0, "\(name): \(found)")
    }

    // MARK: - Behind the text

    @Test("Particles of every shape, with bokeh and bubbles, are behind the letters and the glow", arguments: KaraokeParticleShape.allCases)
    func particles(_ shape: KaraokeParticleShape) async throws {
        try await Self.check(Self.script(KaraokeAnimation(particles: .init(shape: shape, density: 1, scale: 1.5)).varied), "\(shape)")
    }

    @Test("The debris of every landing is behind the letters and the glow", arguments: KaraokeBounceImpactKind.allCases.filter { $0 != .none })
    func landings(_ kind: KaraokeBounceImpactKind) async throws {
        try await Self.check(Self.script(KaraokeAnimation(hasGuide: true, guideMotion: .init(impact: .init(kind, intensity: .dramatic))).varied), "\(kind)")
    }

    @Test("Loose bits of food, animal, themed and sung effects are behind the letters and the glow", arguments: [
        KaraokeAnimation(foodAnimalFX: [.init(.rainbowSprinklesFrostingPop)]), KaraokeAnimation(foodAnimalFX: [.init(.bobaPearlBounceTeaSplash)]), KaraokeAnimation(thematicFX: [.init(.eightBitCoinCollectBounce)]),
        KaraokeAnimation(signatures: [.init(.elementalForce, element: .sakuraTempest)]), KaraokeAnimation(sungFX: [.init(.weightlessRubble)]), KaraokeAnimation(sungFX: [.init(.delayedCut)]),
    ])
    func effects(_ animation: KaraokeAnimation) async throws {
        try await Self.check(Self.script(animation.varied), "\(animation.foodAnimalFX) \(animation.thematicFX) \(animation.signatures) \(animation.sungFX)")
    }

    @Test("Ruby, Romaji, the translation and columns are over the particles too", arguments: [KaraokeLayoutMode.classicFansub, .verticalRight, .verticalLeft], [KaraokeParticleShape.bokeh, .bubble, .sparkle])
    func pages(_ layout: KaraokeLayoutMode, _ shape: KaraokeParticleShape) async throws {
        for scene in [nil, KaraokeLineScene(.starlitNightSky)] {
            try await Self.check(Self.page(KaraokeAnimation(particles: .init(shape: shape, density: 1, scale: 2), scene: scene).varied, layout), "\(layout) \(shape) \(scene == nil ? "alone" : "in a scene")")
        }
    }

    @Test("libass sees particles and texts at the same time") func inspected() async throws {
        let script = Self.script(KaraokeAnimation(particles: .init(shape: .bokeh, density: 1), hasGuide: true, guideMotion: .init(impact: .init(.starburstSparks))).varied), all = Self.events(script)
        let bits = Set(all.indices.filter { all[$0].isShape && all[$0].layer == KaraokeLayerOrder.particles }), text = Set(all.indices.filter { !all[$0].isShape })
        var request = ASSBatchInspectionRequest(script: .string(script), canvasSize: Self.size, times: .seconds(Self.times))
        request.configuration = PsychoFramePlayerController.makeBatchInspectionConfiguration()
        var both = 0
        for try await sample in PsychoFrameTools.inspectASS(request) {
            let seen = Set(sample.events.filter { $0.visiblePixelCount > 0 }.map(\.index))
            if !seen.isDisjoint(with: bits), !seen.isDisjoint(with: text) { both += 1 }
        }
        #expect(both == Self.times.count)
    }

    // MARK: - In front of the text

    /// Draws the shapes above every text alone, and looks at letters under them.
    private static func crossing(_ script: String, _ name: String, at times: [Double]) async throws {
        let highest = events(script).filter { !$0.isShape }.map(\.layer).max() ?? 0
        async let whole = pictures(script, at: times)
        async let front = pictures(with(script) { $0.isShape && $0.layer > highest ? $0.line : nil }, at: times)
        async let rest = pictures(with(script) { $0.isShape && $0.layer > highest ? nil : $0.line }, at: times)
        async let text = pictures(with(script) { $0.isShape ? nil : $0.line }, at: times)
        var (covered, wrong) = (0, 0)
        for (whole, (front, (rest, text))) in zip(try await whole, zip(try await front, zip(try await rest, try await text))) {
            let wanted = over(front, rest)
            for start in stride(from: 0, to: whole.count, by: 4) where front[start + 3] >= 120 && text[start + 3] >= 200 && text[start + 1] > 200 {
                if difference(front, text, at: start) > 40 { covered += 1 }
                if difference(whole, wanted, at: start) > 12 { wrong += 1 }
            }
        }
        #expect(covered > 20 && wrong == 0, "\(name): \(covered) pixels of letters are covered, \(wrong) of them wrongly")
    }

    @Test("Cuts, fists and petal blades still cross the letters", arguments: [KaraokeSungFXKind.delayedCut, .thousandPetalBlades, .fistBarrage, .blackCrescent])
    func cuts(_ kind: KaraokeSungFXKind) async throws {
        try await Self.crossing(Self.script(KaraokeAnimation(sungFX: [.init(kind)]).varied, glow: 0), "\(kind)", at: (0..<24).map { 1.2 + Double($0) * 0.05 })
    }

    @Test("Sabers and beams of a transition still cross the line", arguments: [KaraokeWholeLineTransition.saberCrossCut, .hyperBeamSweep])
    func transitions(_ kind: KaraokeWholeLineTransition) async throws {
        let choreography = KaraokeLineChoreography(entrance: nil, leadInMs: 600, leadOutMs: 600, transition: .init(entry: kind, exit: kind, durationMs: 600))
        try await Self.crossing(Self.script(KaraokeAnimation(choreography: choreography).varied, glow: 0), "\(kind)", at: (0..<14).map { 0.42 + Double($0) * 0.05 } + (0..<12).map { 3.2 + Double($0) * 0.05 })
    }

    @Test("The guide and the strokes of the manga glint are in front of particles and letters") func guide() async throws {
        let script = Self.script(KaraokeAnimation(particles: .init(shape: .bokeh, density: 1, scale: 1.5), hasGuide: true, guideMotion: .init(impact: .init(.mangaCrossGlint, intensity: .dramatic))).varied, glow: 0)
        try await Self.crossing(script, "manga glint", at: (0..<24).map { 1.2 + Double($0) * 0.05 })
    }
}
