import CoreGraphics
import Foundation
import MultiLockOnSystemKit
import PsychoFrame
import Testing
@testable import MultiLockOnSystem

/// What libass draws for animated karaoke. It is the same renderer that the video of Sub Review and the Karaoke page have.
@Suite("19d-2 Karaoke animation in libass")
struct KaraokeAnimationRenderTests {
    /// What is drawn on the canvas at one moment.
    private struct Picture {
        let bounds: CGRect
        let total: Double
        private let alpha: [UInt8]
        private let pixels: Data

        init(_ frame: ASSRasterizedBitmapFrame) {
            let bytes = frame.rgbaData, (width, height, row) = (frame.isEmpty ? 0 : frame.width, frame.height, frame.bytesPerRow)
            alpha = bytes.withUnsafeBytes { raw in (0..<(width * height)).map { raw[$0 / width * row + $0 % width * 4 + 3] } }
            (bounds, pixels) = (frame.isEmpty ? .zero : frame.placementRect, bytes)
            total = Double(alpha.reduce(0) { $0 + Int($1) }) / 255
        }

        /// How much of both pictures differs, from 0 for the same one to 1 for two that have nothing in common.
        func difference(from other: Picture) -> Double {
            guard total + other.total > 0 else { return 0 }
            let whole = bounds.union(other.bounds)
            var sum = 0
            for y in Int(whole.minY)..<Int(whole.maxY) { for x in Int(whole.minX)..<Int(whole.maxX) { sum += abs(alpha(x, y) - other.alpha(x, y)) } }
            return Double(sum) / 255 / (total + other.total)
        }

        func differsInColor(from other: Picture) -> Bool { bounds != other.bounds || pixels != other.pixels }

        private func alpha(_ x: Int, _ y: Int) -> Int {
            let (x, y, width) = (x - Int(bounds.minX), y - Int(bounds.minY), Int(bounds.width))
            return x >= 0 && y >= 0 && x < width && y < Int(bounds.height) ? Int(alpha[y * width + x]) : 0
        }
    }

    private static func pictures(_ script: String, at times: [Double], size: VideoSize = VideoSize(width: 1_280, height: 720)) async throws -> [Picture] {
        let request = ASSBitmapRasterizationRequest(
            script: .string(script), canvasSize: size, times: .seconds(times), configuration: PsychoFramePlayerController.makeBatchInspectionConfiguration()
        )
        var found: [Picture] = [], isAsking = true
        await fonts.take()
        do {
            for try await frame in PsychoFrameTools.rasterizeASSBitmaps(request) {
                if isAsking, !frame.isEmpty {
                    isAsking = false
                    await fonts.pass()
                }
                found.append(Picture(frame))
            }
        } catch {
            if isAsking { await fonts.pass() }
            throw error
        }
        if isAsking { await fonts.pass() }
        return found
    }

    private static let fonts = Turn()

    /// One script at a time until its first picture. When every thread of a new process asks for a font at once, Core Text may never answer.
    private actor Turn {
        private var isTaken = false
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func take() async {
            guard isTaken else { return isTaken = true }
            await withCheckedContinuation { waiting.append($0) }
        }

        func pass() { if waiting.isEmpty { isTaken = false } else { waiting.removeFirst().resume() } }
    }

    private static func script(
        _ text: String, _ animation: KaraokeAnimation, fill: KaraokeTagStyle = .kf, style: KaraokeStyle = KaraokeStyle(), zone: ZoneKind = .bottom, isItalic: Bool = false
    ) throws -> String {
        // From 1 s to 4 s, and sung from 1.5 s to 3.5 s.
        var karaoke = try #require(CueKaraoke(evenly: text, durationMs: 2_000, tagStyle: fill, style: style.animated(animation)))
        karaoke.leadCs = 50
        let cue = ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 4_000, zone: zone, text: text, isItalic: isItalic, karaoke: karaoke)
        // A handoff only draws when the next line on this row also opts in.
        var cues = [cue]
        if let transition = animation.lineTransition, transition.handoffMode != .none {
            cues.append(ExportableSubtitleCue(index: 2, startMs: 4_000, endMs: 7_000, zone: zone, text: text, isItalic: isItalic, karaoke: karaoke))
        }
        return ASSExporter.render(cues, options: SubtitleExportOptions(videoWidth: 1_280, videoHeight: 720))
    }

    @Test("Syllables that are drawn alone are where the whole line has them", arguments: [
        "kimi no koe ga", "Hold me tight, don't let go", "きっととおく", "きみの kimi なまえ", "AVA To. WAVE Yo", "yoake no\nsora ni",
        "itsuka kitto kimi to futari de mita ano hoshizora no shita de mou ichido aeru to shinjite iru kara",
    ])
    func splitGeometry(_ text: String) async throws {
        for (style, zone, isItalic) in [
            (KaraokeStyle(), ZoneKind.bottom, false), (KaraokeStyle.presets[1], .top, true), (KaraokeStyle(fontName: "Hiragino Sans W6", fontSize: 60), .bottom, false),
        ] {
            let whole = try await Self.pictures(Self.script(text, .none, style: style, zone: zone, isItalic: isItalic), at: [1.2, 3.8])
            let split = try await Self.pictures(Self.script(text, Self.beat(.tilt), style: style, zone: zone, isItalic: isItalic), at: [1.2, 3.8])
            for (whole, split) in zip(whole, split) {
                #expect(whole.total > 100 && whole.difference(from: split) < 0.03, "\(text) in \(style.name): \(whole.difference(from: split))")
            }
        }
    }

    @Test("Every effect shows, and a line without a beat stands still in the middle", arguments: KaraokeAnimationPreset.builtIn)
    func effects(_ preset: KaraokeAnimationPreset) async throws {
        let text = "kimi no koe ga", fill = preset.fill ?? .kf, times = Array(stride(from: 1.02, to: 4, by: 0.09))
        let still = try await Self.pictures(Self.script(text, .none, fill: fill), at: times), moving = try await Self.pictures(Self.script(text, preset.animation, fill: fill), at: times)
        // 19i: a whole line can come and leave only before and after its own times. No syllable has begun at 1.47 s, and all have ended at the last one.
        let leads = preset.animation.shownLeads(startMs: 1_000), before = Array(stride(from: 1.02 - Double(leads.inMs) / 1_000, to: 1, by: 0.09))
        let after = Array(stride(from: 4.02, to: 4 + Double(leads.outMs) / 1_000, by: 0.09))
        let ways = before + after, shown = ways.isEmpty ? [] : try await Self.pictures(Self.script(text, preset.animation, fill: fill), at: ways)
        #expect(shown.count == ways.count)
        #expect(
            zip(still, moving).contains { $0.differsInColor(from: $1) }
                || zip(shown, Array(repeating: moving[5], count: before.count) + Array(repeating: moving[33], count: after.count)).contains { $0.total > 100 && $0.differsInColor(from: $1) }
        )
        guard !preset.animation.splitsSyllables else { return }
        // Shapes and the glow of a fill go on while the line stands still, so this is about its entrance and exit only.
        var line = preset.animation
        line.hasGuide = false
        line.scene = nil
        for effect in line.sungFX { line[sung: effect.kind] = nil }
        (line.particles, line.fillEffect, line.gradient, line.backdrop, line.popOff) = (nil, nil, nil, nil, nil)
        // 19n: a seesaw, the camera and a wake move all of the line while it is sung.
        for kind in KaraokeSignatureFXKind.allCases { line[signature: kind] = nil }
        for kind in KaraokeFoodAnimalFXKind.allCases { line[foodAnimal: kind] = nil }
        for kind in KaraokeThematicFXKind.allCases { line[thematic: kind] = nil }
        // A reflection stays below the line for as long as it is there.
        (line.entrances[.mirrorReflection], line.exits[.mirrorReflection]) = (nil, nil)
        let middle = line == preset.animation ? moving[17] : try await Self.pictures(Self.script(text, line, fill: fill), at: times)[17]
        #expect(still[17].difference(from: middle) < 0.01)
    }

    @Test("No frame between two events of a syllable is empty or drawn twice", arguments: [KaraokeTagStyle.k, .kf, .ko])
    func noFlashes(_ fill: KaraokeTagStyle) async throws {
        let usual = KaraokeEffectAmount(), animations = [
            KaraokeAnimation(beats: [.pop: usual, .hop: usual, .tilt: usual, .breathe: usual]), KaraokeAnimation(beats: [.dimUnsung: usual, .fadeSung: usual]),
            KaraokeAnimation(entrances: [.slide: usual, .fade: usual], exits: [.slide: usual, .fade: usual]),
            KaraokeAnimation(entrances: [.slide: usual, .fade: usual], exits: [.slide: usual, .fade: usual], beats: [.pop: usual, .hop: usual]),
        ]
        for animation in animations {
            let times = stride(from: 1.4, to: 3.6, by: 0.01).map { $0 }
            let totals = try await Self.pictures(Self.script("kimi no", animation, fill: fill, style: KaraokeStyle(outlineWidth: 0, shadowDepth: 0)), at: times).map(\.total)
            let jumps = zip(totals, totals.dropFirst()).map { abs($0 - $1) / max($0, $1) }
            #expect(totals.allSatisfy { $0 > 50 } && jumps.max()! < 0.08, "\(animation): \(jumps.max()!)")
        }
    }

    @Test("The curtain cuts nothing off once it is open, whatever moves behind it", arguments: [KaraokeStyle(), KaraokeStyle.presets[1]])
    func curtain(_ style: KaraokeStyle) async throws {
        let slow = KaraokeEffectAmount(speed: 0.5), strong = KaraokeEffectAmount(intensity: 2), wipes = [KaraokeLineEffect.wipe: slow]
        for (line, beats) in [
            ([:], [:]), ([.scale: strong, .blur: strong], [:]), ([.slide: strong, .tracking: strong], [:]),
            ([:], [.pop: strong, .glow: strong]), ([:], [.hop: strong, .tilt: strong]), ([:], [.breathe: strong]),
        ] as [([KaraokeLineEffect: KaraokeEffectAmount], [KaraokeBeatEffect: KaraokeEffectAmount])] {
            let script = try Self.script("kimi no", KaraokeAnimation(entrances: wipes.merging(line) { $1 }, exits: wipes.merging(line) { $1 }, beats: beats), fill: .k, style: style)
            // The same line behind a curtain that is always open, and without one.
            let closed = script.replacing(/\\t\(\d+,\d+,(\\clip\([^)]*\))\)/, with: ""), box = Self.widest(script)
            let open = closed.replacing(/\\clip\([^)]*\)/, with: "\\clip(\(box))"), free = closed.replacing(/\\clip\([^)]*\)/, with: "")
            let times = Array(stride(from: 1.03, to: 4, by: 0.1))
            for (open, free) in zip(try await Self.pictures(open, at: times), try await Self.pictures(free, at: times)) { #expect(!open.differsInColor(from: free)) }
        }
    }

    /// The box of a curtain that is open.
    private static func widest(_ script: String) -> String {
        let clips = script.matches(of: /\\clip\((-?\d+),(-?\d+),(-?\d+),(-?\d+)\)/).map { [$0.1, $0.2, $0.3, $0.4].compactMap { Int($0) } }
        return "\(clips.map { $0[0] }.min()!),\(clips[0][1]),\(clips.map { $0[2] }.max()!),\(clips[0][3])"
    }

    @Test("Columns, ruby and the translation of the Karaoke page stay in place too", arguments: KaraokeLayoutMode.allCases)
    func page(_ layout: KaraokeLayoutMode) async throws {
        let document = KaraokeDocument(lines: [KaraokeLine(index: 0, startMs: 1_000, endMs: 4_000, text: "きみのゆめ", romaji: "kimi no yume", translation: "Your dream", syllables: [
            KaraokeSyllable(text: "きみ", romaji: "kimi", durationCs: 100), KaraokeSyllable(text: "の", romaji: "no", durationCs: 100),
            KaraokeSyllable(text: "ゆめ", romaji: "yume", durationCs: 50),
        ])])
        var config = KaraokeRenderConfig()
        (config.layout, config.showTranslation, config.videoWidth, config.videoHeight, config.japaneseFontName) = (layout, true, 1_280, 720, "Hiragino Sans W6")
        let still = try await Self.pictures(KaraokeEngine.script(document, config: config), at: [3.8])
        config.animation = Self.beat(.tilt)
        let split = try await Self.pictures(KaraokeEngine.script(document, config: config), at: [3.8])
        #expect(still[0].total > 100 && still[0].difference(from: split[0]) < 0.05, "\(still[0].difference(from: split[0]))")
    }

    private static func beat(_ effect: KaraokeBeatEffect) -> KaraokeAnimation { KaraokeAnimation(beats: [effect: KaraokeEffectAmount()]) }
}
