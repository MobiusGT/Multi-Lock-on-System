import Foundation
import PsychoFrame
import Testing
@testable import MultiLockOnSystemKit

struct Milestone22uKitTests {
    @Test func presetFingerprints() throws {
        try Milestone22rKitTests().parity()
    }

    private static let words = ["TAIL", "TAIL", "TAIL", "TAIL", "TAIL", "TAIL", "IT"]

    private func script(_ animation: KaraokeAnimation, words: [String] = Self.words, japanese: Bool = false) -> String {
        let text = words.joined(separator: " ")
        let syllables = words.enumerated().map {
            KaraokeSyllable(text: $1, romaji: $1, durationCs: 200 / words.count, spaceBefore: $0 > 0)
        }
        let line = KaraokeLine(index: 1, startMs: 1_000, endMs: 3_000, text: text, japanese: text, romaji: text, syllables: syllables)
        var config = KaraokeRenderConfig()
        config.videoWidth = 1_280
        config.videoHeight = 720
        config.romajiFontName = "MLS Test"
        config.japaneseFontName = "MLS Test"
        config.romajiFontSize = 60
        config.showJapanese = japanese
        config.showRomaji = !japanese
        config.showRuby = false
        config.outlineWidth = 0
        config.shadowDepth = 0
        config.animation = animation
        return KaraokeEngine.script(.init(lines: [line]), config: config)
    }

    private static func effect(_ kind: KaraokeLineEffect) -> KaraokeAnimation {
        let spec = LineTransitionSpec(kind, durationMs: 400, easing: .linear, intensity: kind == .zoomOutSlam ? 0.65 : 1)
        return .init(choreography: .init(entrance: spec, exit: spec, leadInMs: 400, leadOutMs: 400))
    }

    private static var pack: KaraokeAnimation {
        let scale = KaraokePackTransition(id: "scale", title: "Scale", travelPx: 20, arcLiftPx: 0, scaleFactor: 1.6, blurPx: 0)
        return .init(choreography: .init(entrance: nil, leadInMs: 400, leadOutMs: 400, transition: .init(
            packEntryTransition: scale, packExitTransition: scale, durationMs: 400
        )))
    }

    @Test func vocalistEvents() async throws {
        var block = try Duet.song()
        block.cast = Duet.cast(block)
        let rows = try await ImportedKaraokeBlockEngine.reapply(block).block.effects
        let animated = rows.filter { $0.actor == "Ren" }
        let still = rows.filter { $0.actor == "Aki" }
        #expect(!animated.isEmpty && animated.allSatisfy { $0.text.contains("\\q2") })
        #expect(!still.isEmpty && still.allSatisfy { !$0.text.contains("\\q2") })
    }

    @Test func subtitleExport() {
        func render(_ words: [String], _ animation: KaraokeAnimation) -> String {
            let karaoke = CueKaraoke(syllables: words.map { .init(text: $0, durationCs: 20) }, tagStyle: .kf,
                                     style: KaraokeStyle(fontName: "Arial", fontSize: 60, animation: animation))
            let cue = ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 8_000, text: karaoke.text, karaoke: karaoke)
            return ASSExporter.render([cue], options: .init(videoWidth: 1_280, videoHeight: 720))
        }
        let words = ["TA ", "IL"], animation = Self.effect(.zoomOutSlam)
        let animated = render(words, animation)
        #expect(animated.contains("WrapStyle: 0") && animated.contains("{\\q2"))
        #expect(!render(words, .none).contains("\\q2"))
        #expect(!render(Array(repeating: "TAIL ", count: 30) + ["IT"], animation).contains("\\q2"))
    }

    @Test func textEvents() throws {
        let style = try #require(KaraokeScriptStyle(line: "Style: Default,Arial,40,&H00FFFFFF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,2,1,2,16,16,24,1"))
        let line = KaraokeStyledLine(style: style, canvas: CGSize(width: 1_280, height: 720))
        let syllables = [KaraokeTimedText(text: "TA\nIL", startCs: 0, endCs: 200)]
        let layout = line.layout(syllables).layout
        #expect(layout.rows.count == 2 && !layout.hasSoftWrap)
        var split = Self.effect(.scale)
        split.beats = [.pop: .init()]
        for animation in [Self.effect(.zoomOutSlam), Self.effect(.smokeMistEvaporate), Self.effect(.tracking),
                          Self.effect(.whipPanBlur), Self.pack, split] {
            for japanese in [false, true] {
                let ass = script(animation, japanese: japanese)
                #expect(ass.contains("WrapStyle: 0"))
                let rows = ass.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") && !$0.contains("\\p1") }
                #expect(!rows.isEmpty && rows.allSatisfy { $0.components(separatedBy: "\\q2").count == 2 })
            }
            let events = line.events(syllables, fill: .kf, animation: animation, place: .alone, durationCs: 200, isFixed: false, escape: { $0 })
            #expect(!events.isEmpty && events.allSatisfy { $0.text.hasPrefix("{\\q2") })
        }
        let wide = Array(repeating: "TAIL", count: 30)
        let wrapped = KaraokeStyledLine.words(wide.joined(separator: " "), durationCs: 200)
        #expect(line.layout(wrapped).layout.hasSoftWrap)
        #expect(!script(Self.effect(.tracking), words: wide).contains("\\q2"))
        let plain = script(.none, words: ["TAIL"])
        #expect(!plain.contains("\\q2"))
        #expect(plain.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") } ==
                ["Dialogue: 1,0:00:01.00,0:00:03.00,Karaoke-Romaji,,0,0,0,,{\\k200}TAIL"])
    }

    /// MLS Test has a 32 px advance at size 40. At rest these 32 characters fill 80% of the picture.
    /// Remove only the override for a positive control that must actually wrap at the same instant.
    @Test func singleRowInk() async throws {
        let url = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/KaraokeTest.ttf")
        let fonts: [ASSFontSource] = [.data(name: url.lastPathComponent, data: try Data(contentsOf: url))]
        let config = PsychoFrameConfiguration(enabledCapabilities: [.assBatchInspection], audioOutputEnabled: false, embeddedSubtitlePolicy: .off)
        func bounds(_ script: String, at time: Double) async throws -> CGRect {
            let request = ASSBitmapRasterizationRequest(script: .string(script), canvasSize: .init(width: 1_280, height: 720),
                fonts: fonts, times: .seconds([time]), cropToTightBounds: false, allowSystemFontFallback: false, configuration: config)
            for try await frame in PsychoFrameTools.rasterizeASSBitmaps(request) {
                try #require(!frame.isEmpty)
                return frame.rgbaData.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                    var left = frame.width, top = frame.height, right = -1, bottom = -1
                    for y in 0..<frame.height {
                        for x in 0..<frame.width where bytes[y * frame.bytesPerRow + 4 * x + 3] > 8 {
                            left = min(left, x)
                            right = max(right, x)
                            top = min(top, y)
                            bottom = max(bottom, y)
                        }
                    }
                    guard left <= right else { return .zero }
                    return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
                }
            }
            return .zero
        }
        for (name, animation, time) in [("zoom", Self.effect(.zoomOutSlam), 0.82), ("mist", Self.effect(.smokeMistEvaporate), 3.27),
                                        ("tracking", Self.effect(.tracking), 3.27), ("pack", Self.pack, 0.74)] {
            let ass = script(animation)
            let rest = try await bounds(ass, at: 2)
            let ink = try await bounds(ass, at: time)
            let control = ass.replacingOccurrences(of: "\\q2", with: "")
            let wrapped = try await bounds(control, at: time)
            let single = try await bounds(control.replacingOccurrences(of: "WrapStyle: 0", with: "WrapStyle: 2"), at: time)
            let detail = "\(name) rest \(rest), transition \(ink), automatic wrap \(wrapped)"
            #expect((980...1_050).contains(rest.width) && rest.height > 0, "\(detail)")
            #expect(ink == single && ink.width > 1_200, "\(detail)")
            #expect(ink.height > 0 && ink.height < 2 * rest.height, "\(detail)")
            #expect(wrapped.height > 1.6 * ink.height, "\(detail)")
        }
    }

    @Test(arguments: [FrameRate.film, FrameRate(24), FrameRate(25)])
    func nominal(_ rate: FrameRate) throws {
        let timeline = VideoFrameTimeline(rate: rate)
        func detect(_ cuts: [Int]) -> SceneCutCrossing? {
            SceneCutCrossingEngine.crossing(startMs: 1_000, endMs: 3_000, majorCutsMs: cuts, timeline: timeline)
        }
        for count in 1...5 {
            let ms = timeline.startMs(ofFrame: count)
            #expect(detect([1_000 + ms])?.badgeTitle == "Start +\(count)f")
            #expect(detect([3_000 - ms])?.badgeTitle == "End +\(count)f")
        }
        #expect(detect([1_001])?.start?.frames == 1)
        let six = timeline.startMs(ofFrame: 6)
        #expect(detect([999, 1_000, 1_000 + six, 3_000 - six, 3_000, 3_001]) == nil)
        let cuts = SceneCutSnapper.majorCuts([.init(timestampMs: 1_010, visualChangeScore: 0.299),
            .init(timestampMs: 1_080, visualChangeScore: 0.30), .init(timestampMs: 2_880, visualChangeScore: 0.9)])
        let both = try #require(detect(cuts))
        #expect(both.badgeTitle == "Cut +2f/+3f")
        #expect(both.helpText.contains("2 frames (80 ms)") && both.helpText.contains("3 frames (120 ms)"))
        let times = both.snappedTimes(startMs: 1_000, endMs: 3_000, minStartMs: 1_100, maxEndMs: 2_850)
        #expect(times?.startMs == 1_100 && times?.endMs == 2_850)
        #expect(both.snappedTimes(startMs: 1_000, endMs: 3_000, minStartMs: 2_790, maxEndMs: 3_000) == nil)
        #expect(both.snappedTimes(startMs: 1_080, endMs: 2_880, minStartMs: 0, maxEndMs: 3_000) == nil)
    }

    @Test func dialogueOnly() {
        func range(sign: Bool = false, typeset: Bool = false, noise: Bool = false) -> Range<Int>? {
            SceneCutCrossingEngine.dialogueRange(startMs: 100, endMs: 800, isTaggedSign: sign, isTypeset: typeset, isNoise: noise)
        }
        #expect(range() == 100..<800)
        #expect(range(sign: true) == nil && range(typeset: true) == nil && range(noise: true) == nil)
    }

    @Test func variableAndShort() throws {
        let exact = try #require(VideoFrameTimeline(frameStartTimes: [0, 0.1, 0.2, 0.3, 0.4, 0.5, 0.55, 0.57, 0.59, 0.61, 0.63, 0.65, 0.67]))
        let both = try #require(SceneCutCrossingEngine.crossing(startMs: 100, endMs: 670,
            majorCutsMs: [101, 399, 500, 571, 669], timeline: exact))
        #expect(both.start?.frames == 3 && both.start?.cutMs == 400)
        #expect(both.end?.frames == 5 && both.end?.cutMs == 570)
        #expect(SceneCutCrossingEngine.crossing(startMs: 100, endMs: 670, majorCutsMs: [101, 669], timeline: exact) == nil)
        let timeline = VideoFrameTimeline(rate: FrameRate(25))
        for cut in [40, 160] {
            let one = try #require(SceneCutCrossingEngine.crossing(startMs: 0, endMs: 200, majorCutsMs: [cut], timeline: timeline))
            #expect(one.badgeTitle == (cut == 40 ? "Start +1f" : "End +1f"))
            let times = one.snappedTimes(startMs: 0, endMs: 200, minStartMs: 0, maxEndMs: 200)
            #expect(times.map { $0.endMs - $0.startMs } == 160)
        }
    }
}
