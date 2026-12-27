import Foundation
@testable import MultiLockOnSystemKit
import Testing

@Suite("21f Karaoke preview sample steady font size and resting script")
struct Milestone21fKitTests {
    @Test("KaraokePreviewSample keeps size 60 (40 px at 720p) across Rising Gauge, Line Scenes and all staged presets while passing PlayerRules")
    func stagedSamplesKeepSteadyFontSize() throws {
        #expect(KaraokePreviewSample.version == 24)
        #expect(KaraokeAnimationPreset.curated.count == 619)

        let stagedPresets = KaraokeAnimationPreset.curated.filter(\.animation.isStaged)
        #expect(!stagedPresets.isEmpty)

        // Check standalone Rising Gauge, every Line Scene, and every curated staged preset.
        let standaloneStaged: [KaraokeAnimationPreset] = [
            KaraokeAnimationPreset(name: "Rising Gauge", fill: .kf, animation: KaraokeAnimation(sungFX: [.init(.risingGauge)])),
        ] + KaraokeLineSceneKind.allCases.map { kind in
            KaraokeAnimationPreset(name: kind.rawValue, fill: .kf, animation: KaraokeAnimation(scene: .init(kind)))
        }

        for preset in standaloneStaged + stagedPresets {
            let sample = KaraokePreviewSample(preset)
            let styleLine = try #require(sample.script.split(separator: "\n").first { $0.hasPrefix("Style: Karaoke Preview,") })
            let fields = styleLine.split(separator: ",")
            #expect(fields.count >= 3 && fields[2] == "40", "\(preset.name) style line: \(styleLine)")
            #expect(PlayerRules.problems(sample.script, width: KaraokePreviewSample.videoWidth, height: KaraokePreviewSample.videoHeight).isEmpty, "\(preset.name)")
        }
    }

    @Test("Exported ASS scripts keep original font sizes unchanged for Rising Gauge, Line Scenes, and Departing Souls")
    func exportedASSFontSizesUnchanged() throws {
        let risingGauge = KaraokeAnimation(sungFX: [.init(.risingGauge)])
        let lineScene = KaraokeAnimation(scene: .init(.citySkylineDusk))
        let departing = try #require(KaraokeAnimationPreset.curated.first { $0.name == "Departing Souls" }).animation

        let baseStyle = KaraokeStyle(name: "ExportCheck", fontName: "Arial", fontSize: 52)
        for animation in [KaraokeAnimation.none, risingGauge, lineScene, departing] {
            let karaoke = CueKaraoke(
                leadCs: 0,
                syllables: ["so", "ra ", "ni ", "hi", "bi", "ku"].map { .init(text: $0, durationCs: 30) },
                tagStyle: .kf,
                style: baseStyle.animated(animation)
            )
            let cue = ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 2_800, text: karaoke.text, karaoke: karaoke)
            let ass1080 = ASSExporter.render([cue], options: .init(videoWidth: 1_920, videoHeight: 1_080))
            let styleLine = try #require(ass1080.split(separator: "\n").first { $0.hasPrefix("Style: Karaoke ExportCheck,") })
            let fields = styleLine.split(separator: ",")
            #expect(fields.count >= 3 && fields[2] == "52", "Exported 1080p font size must remain 52: \(styleLine)")
        }

        // KaraokeEngine.script also preserves configured Romaji (52) and Japanese (60) font sizes for staged animations.
        let doc = KaraokeDocument(lines: [
            KaraokeLine(
                index: 0,
                startMs: 1_000,
                endMs: 3_000,
                text: "空に響く",
                romaji: "sora ni hibiku",
                syllables: [
                    .init(text: "空", romaji: "so", durationCs: 40),
                    .init(text: "に", romaji: "ra ", durationCs: 40),
                    .init(text: "響", romaji: "ni ", durationCs: 60),
                    .init(text: "く", romaji: "hibiku", durationCs: 60),
                ]
            )
        ])
        for animation in [KaraokeAnimation.none, risingGauge, lineScene, departing] {
            var config = KaraokeRenderConfig()
            config.animation = animation
            let script = KaraokeEngine.script(doc, config: config)
            let romajiStyle = try #require(script.split(separator: "\n").first { $0.hasPrefix("Style: Karaoke-Romaji,") })
            let japaneseStyle = try #require(script.split(separator: "\n").first { $0.hasPrefix("Style: Karaoke-Japanese,") })
            #expect(romajiStyle.split(separator: ",")[2] == "52")
            #expect(japaneseStyle.split(separator: ",")[2] == "60")
        }
    }

    @Test("KaraokeEngine.restingScript isolates the target line without animations, scenes, or neighbors, and preserves dual-row lanes and vertical columns")
    func restingScriptIsolationAndLanes() throws {
        let line0 = KaraokeLine(
            index: 0,
            startMs: 1_000,
            endMs: 3_000,
            text: "空に響く",
            romaji: "sora ni hibiku",
            syllables: ["so", "ra ", "ni ", "hi", "bi", "ku"].map { .init(text: $0, romaji: $0, durationCs: 33) }
        )
        let line1 = KaraokeLine(
            index: 1,
            startMs: 2_500,
            endMs: 4_500,
            text: "君の声",
            romaji: "kimi no koe",
            syllables: ["ki", "mi ", "no ", "ko", "e"].map { .init(text: $0, romaji: $0, durationCs: 40) }
        )

        var config = KaraokeRenderConfig()
        config.showJapanese = false
        config.showTranslation = false
        config.tagStyle = .ko
        config.animation = KaraokeAnimation(
            choreography: KaraokeLineChoreography(staging: .dualRowStaging),
            scene: .init(.citySkylineDusk),
            sungFX: [.init(.risingGauge)]
        )

        let resting0 = KaraokeEngine.restingScript(for: line0, neighbors: [line1], config: config)
        let resting1 = KaraokeEngine.restingScript(for: line1, neighbors: [line0], config: config)
        let events0 = resting0.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
        let events1 = resting1.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }

        // Only the target line is emitted, with no vector shapes (\p1), no motion tags (\move/\t), and \k instead of \ko.
        #expect(events0.count == 1 && events1.count == 1)
        #expect(events0[0].contains("so") && !events0[0].contains("ki"))
        #expect(events1[0].contains("ki") && !events1[0].contains("so"))
        #expect(!resting0.contains("\\p1") && !resting0.contains("\\move") && !resting0.contains("\\ko"))
        #expect(!resting1.contains("\\p1") && !resting1.contains("\\move") && !resting1.contains("\\ko"))

        // Dual-row staging places line1 on lane 1 (nonzero MarginV shift > line0's MarginV).
        let marginV0 = Int(events0[0].split(separator: ",", maxSplits: 9, omittingEmptySubsequences: false)[7]) ?? -1
        let marginV1 = Int(events1[0].split(separator: ",", maxSplits: 9, omittingEmptySubsequences: false)[7]) ?? -1
        #expect(marginV0 == 0 && marginV1 > 54, "marginV0=\(marginV0) marginV1=\(marginV1)")

        // Vertical Japanese layout keeps @ font and \frz-90 positioning.
        var verticalConfig = KaraokeRenderConfig()
        verticalConfig.layout = .verticalRight
        verticalConfig.showRomaji = false
        verticalConfig.showJapanese = true
        verticalConfig.showTranslation = false
        let verticalResting = KaraokeEngine.restingScript(for: line0, neighbors: [], config: verticalConfig)
        #expect(verticalResting.contains("\\frz-90") && verticalResting.contains("@Hiragino Sans"))
    }
}
