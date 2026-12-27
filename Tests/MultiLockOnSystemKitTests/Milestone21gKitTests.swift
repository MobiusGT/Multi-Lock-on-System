import CryptoKit
import Foundation
@testable import MultiLockOnSystemKit
import Testing

@Suite("21g (S-171) • Independent Bouncing Guide, Separated Pop-Off & Backwards Compatibility")
struct Milestone21gKitTests {
    private static func sha256(_ parts: [String]) -> String {
        var hasher = SHA256()
        for part in parts { hasher.update(data: Data(part.utf8)) }
        return Data(hasher.finalize()).base64EncodedString()
    }

    // MARK: - 1. Independent Bouncing Guide vs. Syllable Fill

    @Test("Selectable Syllable Fill modes exclude bouncingBallGuide and never overwrite guide state")
    func syllableFillModesExcludeGuide() {
        #expect(KaraokeFillMode.allCases.count == 15)
        #expect(!KaraokeFillMode.allCases.contains(.bouncingBallGuide))
        #expect(KaraokeFillEffect.allCases.count == 12)
        #expect(!KaraokeFillEffect.allCases.contains(.bouncingBallGuide))
        #expect(Set(KaraokeFillCategory.allCases.flatMap(\.modes)) == Set(KaraokeFillMode.allCases))
        #expect(KaraokeFillCategory.allCases.flatMap(\.modes).count == KaraokeFillMode.allCases.count)

        var animation = KaraokeAnimation(fillEffect: .verticalGradient)
        #expect(!animation.hasGuide && animation.fillEffect == .verticalGradient)

        // Enabling guide preserves Syllable Fill and defaults to Optical Hitbox.
        animation.setGuideEnabled(true)
        #expect(animation.hasGuide && animation.fillEffect == .verticalGradient)
        #expect(animation.guideMotion == KaraokeGuideMotion())

        // Changing icon, movement, track, and impact preserves Syllable Fill.
        animation.setGuideIcon(.catPaw)
        animation.setGuide(\.movement, .skateboard)
        animation.setGuideTrack(.glowingCometRibbon)
        animation.setBounceImpact(.starburstSparks)
        #expect(animation.hasGuide && animation.fillEffect == .verticalGradient)
        #expect(animation.guideIcon == .catPaw)
        #expect(animation.guideMotion?.movement == .skateboard)
        #expect(animation.guideMotion?.trackKind == .glowingCometRibbon)
        #expect(animation.bounceImpact?.kind == .starburstSparks)

        // Switching Syllable Fill preserves the active bouncing guide and all its settings.
        animation.fillEffect = .liquidFill
        #expect(animation.hasGuide && animation.fillEffect == .liquidFill)
        #expect(animation.guideIcon == .catPaw && animation.guideMotion?.trackKind == .glowingCometRibbon)

        animation.fillEffect = nil
        #expect(animation.hasGuide && animation.fillEffect == nil)
        #expect(animation.guideIcon == .catPaw && animation.guideMotion?.movement == .skateboard)

        // Disabling guide turns guide off completely while leaving Syllable Fill intact.
        animation.fillEffect = .dualLayerGlow
        animation.setGuideEnabled(false)
        #expect(!animation.hasGuide && animation.guideIcon == nil && animation.guideMotion == nil)
        #expect(animation.fillEffect == .dualLayerGlow)
    }

    @Test("Bouncing guide renders cleanly alongside every Syllable Fill mode within event limits and PlayerRules", arguments: KaraokeFillMode.allCases)
    func bouncingGuideWithEverySyllableFill(_ mode: KaraokeFillMode) throws {
        var animation = KaraokeAnimation(fillEffect: mode.effect)
        animation.setGuideEnabled(true)
        animation.setGuideIcon(.catPaw)
        animation.setGuide(\.movement, .classicHop)
        animation.setGuideTrack(.glowingCometRibbon)

        let karaoke = Song.karaoke(animation, mode.tag)
        let events = Song.events(karaoke, end: 4_000, width: 1_280, height: 720)
        #expect(!events.isEmpty && events.count <= KaraokeEventBudget.hardEventCeiling)
        #expect(KaraokeParticleLayer.maxPerSyllable == 12 && KaraokeEventBudget.hardEventCeiling == 5_000)

        let shapes = events.filter(\.isShape)
        let text = events.filter { !$0.isShape }
        #expect(!shapes.isEmpty, "\(mode) should emit bouncing guide and track shapes")
        #expect(!text.isEmpty, "\(mode) should emit text events")

        // Verify Syllable Fill output is preserved alongside the guide.
        let fillOnlyEvents = Song.events(Song.karaoke(KaraokeAnimation(fillEffect: mode.effect), mode.tag), end: 4_000, width: 1_280, height: 720)
        #expect(events.count > fillOnlyEvents.count, "\(mode) with guide should add guide/track events on top of the fill")

        let script = Song.script(karaoke, end: 4_000, width: 1_280, height: 720)
        #expect(PlayerRules.problems(script, width: 1_280, height: 720) == [], "\(mode)")
    }

    @Test("Disabling bouncing guide removes guide shapes while keeping Syllable Fill identical to fill-only")
    func disablingGuideRestoresFillOnlyOutput() {
        for mode in [KaraokeFillMode.instant, .smoothSweep, .verticalGradient, .liquidFill, .dualLayerGlow, .calligraphyBrushReveal] {
            var anim = KaraokeAnimation(fillEffect: mode.effect)
            let baseline = Song.script(Song.karaoke(anim, mode.tag))
            anim.setGuideEnabled(true)
            anim.setGuideIcon(.catPaw)
            let withGuide = Song.script(Song.karaoke(anim, mode.tag))
            #expect(withGuide != baseline && withGuide.contains("\\p1}"))
            anim.setGuideEnabled(false)
            #expect(Song.script(Song.karaoke(anim, mode.tag)) == baseline, "\(mode)")
        }
    }

    // MARK: - 2. Separated Pop-Off Default (Letters Leave vs. Copy Leaves)

    @Test("Float Up and all Pop-Off motions default to Letters Leave with no stationary copy left behind", arguments: PopOffPhysics.allCases)
    func popOffDefaultsToLettersLeave(_ physics: PopOffPhysics) throws {
        let config = PopOffFallConfig(physics: physics)
        #expect(config.structure == .detachOnly, "Default Pop-Off structure must be Letters Leave (.detachOnly)")

        let lettersLeave = KaraokeAnimation(popOff: config)
        let events = Song.events(Song.karaoke(lettersLeave, .k))
        let still = events.filter { $0.layer == 0 }
        let flying = events.filter { $0.layer > 0 }
        #expect(!flying.isEmpty)
        // With Letters Leave, layer-0 syllables end right as each syllable is sung (no full-line stationary copy left behind).
        #expect(still.allSatisfy { $0.end < 400 }, "\(physics): Letters Leave must not leave a full-duration stationary copy")
        #expect(PlayerRules.problems(Song.script(Song.karaoke(lettersLeave, .k)), width: 1_920, height: 1_080) == [])

        // Explicit Copy Leaves keeps the stationary layer-0 line from start (100) to end (400) while copies fly on top.
        var copyConfig = config
        copyConfig.structure = .twoLayerLeaveBehind
        let copyLeaves = KaraokeAnimation(popOff: copyConfig)
        let copyEvents = Song.events(Song.karaoke(copyLeaves, .k))
        let copyStill = copyEvents.filter { $0.layer == 0 }
        let copyFlying = copyEvents.filter { $0.layer > 0 }
        #expect(copyStill.count == 1 && copyStill[0].start == 100 && copyStill[0].end == 400)
        #expect(!copyFlying.isEmpty)
        #expect(PlayerRules.problems(Song.script(Song.karaoke(copyLeaves, .k)), width: 1_920, height: 1_080) == [])
    }

    // MARK: - 3. Backwards Compatibility & Migration (.zgmfx, .stts, .gatx, CueKaraoke)

    @Test("Legacy JSON, CueKaraoke, ZGMFX, .stts ProjectArchive and .gatx files migrate legacy guide-fill cleanly and round-trip independent guide + fill")
    func legacyMigrationAndRoundTrip() throws {
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys

        // 1. Legacy KaraokeAnimation JSON using "fillEffect": "bouncingBallGuide"
        let legacyJSON = """
        {
          "fillEffect": "bouncingBallGuide",
          "guideMotion": {
            "squashes": true,
            "spins": false,
            "flashes": true,
            "wobbles": false,
            "pushesDown": true,
            "opticalHitboxEnabled": true,
            "trackKind": "glowingCometRibbon",
            "movement": "skateboard"
          }
        }
        """
        let migrated = try decoder.decode(KaraokeAnimation.self, from: Data(legacyJSON.utf8))
        #expect(migrated.hasGuide == true)
        #expect(migrated.fillEffect == nil)
        #expect(migrated.guideMotion?.pushesDown == true)
        #expect(migrated.guideMotion?.trackKind == .glowingCometRibbon)
        #expect(migrated.guideMotion?.movement == .skateboard)

        // 2. Explicit new JSON with "hasGuide": true and no fillEffect also decodes cleanly.
        let explicitGuideOnly = try decoder.decode(KaraokeAnimation.self, from: Data(#"{"hasGuide":true}"#.utf8))
        #expect(explicitGuideOnly.hasGuide == true && explicitGuideOnly.fillEffect == nil)

        // 3. Independent guide + separate Syllable Fill round-trips cleanly across every persistence format.
        var combined = KaraokeAnimation(fillEffect: .verticalGradient, hasGuide: true, guideIcon: .catPaw, guideMotion: KaraokeGuideMotion(squashes: true, trackKind: .glowingCometRibbon, movement: .skateboard))
        combined.popOff = PopOffFallConfig(physics: .floatUpEvaporate)
        let combinedData = try encoder.encode(combined)
        let combinedJSON = String(decoding: combinedData, as: UTF8.self)
        #expect(combinedJSON.contains(#""fillEffect":"verticalGradient""#) && combinedJSON.contains(#""hasGuide":true"#))
        #expect(try decoder.decode(KaraokeAnimation.self, from: combinedData) == combined)

        // 4. CueKaraoke rawValue (SwiftData SubtitleCue.karaokeRaw) with legacy bouncingBallGuide migrates cleanly.
        let legacyCueKaraokeJSON = """
        {"leadCs":20,"style":{"animationStack":{"fillEffect":"bouncingBallGuide","guideMotion":{"flashes":false,"opticalHitboxEnabled":true,"pushesDown":true,"spins":false,"squashes":true,"wobbles":false}},"fontName":"Arial","fontSize":52,"glowHex":"","glowSize":0,"isBold":true,"isItalic":false,"name":"Default","outlineHex":"#141414","outlineWidth":2.5,"primaryHex":"#5EC8FF","secondaryHex":"#FFFFFF","shadowDepth":1},"syllables":[{"durationCs":40,"text":"so"},{"durationCs":40,"text":"ra"}],"tagStyle":"kf"}
        """
        let decodedCueKaraoke = try #require(CueKaraoke(rawValue: legacyCueKaraokeJSON))
        #expect(decodedCueKaraoke.tagStyle == .kf)
        #expect(decodedCueKaraoke.animation.hasGuide == true)
        #expect(decodedCueKaraoke.animation.fillEffect == nil)
        #expect(decodedCueKaraoke.animation.guideMotion?.pushesDown == true)

        // Combined CueKaraoke round-trips through rawValue.
        let combinedKaraoke = Song.karaoke(combined, .kf)
        #expect(CueKaraoke(rawValue: combinedKaraoke.rawValue) == combinedKaraoke)

        // 5. ZGMFXCueSheet & ZGMFXKaraokeState (`.zgmfx` bundle)
        let legacyStateJSON = """
        {"rawLyrics":"sora","rawTranslation":"","renderConfig":{"animation":{"fillEffect":"bouncingBallGuide"},"baseColorHex":"#FFFFFF","fontName":"Hiragino Sans","glowColorHex":"","glowSize":0,"highlightColorHex":"#5EC8FF","japaneseFontSize":60,"layout":"classicFansub","outlineColorHex":"#141414","outlineWidth":2.5,"romajiFontSize":52,"rubyFontSize":24,"shadowDepth":1,"showJapanese":true,"showRomaji":true,"showRuby":true,"showTranslation":true,"tagStyle":"kf","translationFontSize":40,"videoHeight":1080,"videoWidth":1920},"requestedCutMode":"auto","songEndMs":4000,"songStartMs":1000}
        """
        let decodedState = try decoder.decode(ZGMFXKaraokeState.self, from: Data(legacyStateJSON.utf8))
        #expect(decodedState.renderConfig.animation.hasGuide == true)
        #expect(decodedState.renderConfig.animation.fillEffect == nil)
        #expect(decodedState.renderConfig.tagStyle == .kf)

        var combinedConfig = KaraokeRenderConfig()
        combinedConfig.tagStyle = .kf
        combinedConfig.animation = combined
        let zgmfxState = ZGMFXKaraokeState(rawLyrics: "sora", songStartMs: 1_000, songEndMs: 4_000, renderConfig: combinedConfig)
        let zgmfxSheet = ZGMFXCueSheet(cues: [ZGMFXCue(index: 1, startMs: 1_000, endMs: 4_000, text: combinedKaraoke.text, karaoke: combinedKaraoke)])
        #expect(try decoder.decode(ZGMFXKaraokeState.self, from: encoder.encode(zgmfxState)) == zgmfxState)
        #expect(try decoder.decode(ZGMFXCueSheet.self, from: encoder.encode(zgmfxSheet)) == zgmfxSheet)

        // 6. ProjectArchiveStateSnapshot (`.stts` archive)
        let jobUID = UUID()
        let archiveSnapshot = ProjectArchiveStateSnapshot(
            cues: [ArchivedSubtitleCue(jobUID: jobUID, index: 1, startMs: 1_000, endMs: 4_000, editedText: combinedKaraoke.text, karaokeRaw: legacyCueKaraokeJSON)],
            karaokeState: decodedState
        )
        let archiveRoundTrip = try decoder.decode(ProjectArchiveStateSnapshot.self, from: encoder.encode(archiveSnapshot))
        let restoredArchiveKaraoke = try #require(archiveRoundTrip.cues.first?.karaokeRaw.flatMap(CueKaraoke.init(rawValue:)))
        #expect(restoredArchiveKaraoke.animation.hasGuide == true && restoredArchiveKaraoke.animation.fillEffect == nil)
        #expect(archiveRoundTrip.karaokeState?.renderConfig.animation.hasGuide == true)
        #expect(archiveRoundTrip.karaokeState?.renderConfig.animation.fillEffect == nil)

        // 7. `.gatx` preset bundle migration & round-trip
        let combinedPreset = KaraokeAnimationPreset(name: "21g Guide + Gradient", fill: .kf, animation: combined)
        let gatxData = try KaraokeGATXCodec.encode(.init(combinedPreset))
        let gatxDecoded = try KaraokeGATXCodec.decode(gatxData)
        #expect(gatxDecoded.presets.first?.animation == combined && gatxDecoded.changes.isEmpty)
    }

    // MARK: - 4. All 619 Curated Presets Parity & Migration

    @Test("All 619 curated presets use independent hasGuide with zero legacy fillEffect=.bouncingBallGuide and keep byte-identical export output")
    func curatedPresetsMigratedAndByteIdentical() {
        let curated = KaraokeAnimationPreset.curated
        #expect(curated.count == 619)

        let guidePresets = curated.filter(\.animation.hasGuide)
        #expect(guidePresets.count >= 150, "Expected curated bouncing guide presets to survive migration")
        #expect(curated.allSatisfy { $0.animation.fillEffect != .bouncingBallGuide })
        #expect(guidePresets.allSatisfy { $0.animation.fillEffect == nil && $0.fill != nil })

        // Verify byte-for-byte ASS export parity across all 619 presets; updated in 21h (S-172) strictly for the 118 active guide-trail presets.
        let dump = LiveQA5KitTests.presetScriptsDump()
        #expect(Self.sha256(dump.classic) == "I9aePnTX2Lv125zkKdHHBaUIhH3VnvU+tAzWv+bF9Ck=")
        #expect(Self.sha256(dump.vertical) == "e4jVRVUyEeHLwh7BxnnjQjh/m9QnNkbaH4lRq0UE9jo=")
        #expect(Self.sha256(dump.cueExport) == "y+xkVQDLTlUdrJi2l2emvGNXwbIbU952xQ3MLgbOBQo=")
    }

    // MARK: - 5. Non-Karaoke Golden ASSExporter Parity

    @Test("Non-karaoke ASSExporter output stays 100% byte-identical")
    func nonKaraokeASSExporterByteIdentical() {
        let cues = [
            ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 3_250, text: "First dialogue line."),
            ExportableSubtitleCue(index: 2, startMs: 3_500, endMs: 5_000, text: "Whispered line.", isItalic: true),
            ExportableSubtitleCue(index: 3, startMs: 5_200, endMs: 7_400, zone: .top, text: "Station Sign", isTypeset: true, isSign: true, signComment: "Top sign"),
            ExportableSubtitleCue(index: 4, startMs: 8_000, endMs: 10_000, text: "Speaker one.", isDualSpeaker: true, secondaryText: "Speaker two."),
        ]
        let rendered = ASSExporter.render(cues, options: SubtitleExportOptions())
        #expect(!rendered.contains("Karaoke") && !rendered.contains("\\k") && !rendered.contains("\\p1"))
        #expect(rendered.contains("Dialogue: 0,0:00:01.00,0:00:03.25,Default,,0,0,0,,First dialogue line."))
        #expect(rendered.contains("Dialogue: 0,0:00:03.50,0:00:05.00,Default,,0,0,0,,{\\i1}Whispered line."))
        #expect(rendered.contains("Comment: 0,0:00:05.20,0:00:07.40,sign,,0,0,0,[SIGN],Top sign"))
        #expect(rendered.contains("Dialogue: 1,0:00:05.20,0:00:07.40,sign,sign,0,0,0,,{\\an8}Station Sign"))
        #expect(rendered.contains("Dialogue: 0,0:00:08.00,0:00:10.00,Default,,0,0,0,,Speaker one."))
        #expect(rendered.contains("Dialogue: 1,0:00:08.00,0:00:10.00,Secondary,Speaker2,0,0,0,,Speaker two."))
        #expect(rendered == ASSExporter.render(cues, options: SubtitleExportOptions()))
    }
}
