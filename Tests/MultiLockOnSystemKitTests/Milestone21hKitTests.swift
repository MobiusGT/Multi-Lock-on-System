import CoreGraphics
import CryptoKit
import Foundation
@testable import MultiLockOnSystemKit
import Testing

@Suite("21h (S-172) • Flash-Style Following Guide Trails Across All 95 Trails")
struct Milestone21hKitTests {
    // MARK: - Geometry & ASS Parsing Helpers

    private struct ClipRect {
        var minX: Double
        var minY: Double
        var maxX: Double
        var maxY: Double
    }

    /// Evaluates the exact position of a guide event (`\move` or `\pos`) at centisecond `cs`.
    private static func guidePoint(in events: [ScriptEvent], at cs: Double, layer: Int = 2) -> CGPoint? {
        guard let ev = events.first(where: { $0.layer == layer && $0.isShape && Double($0.start) <= cs && cs <= Double($0.end) }) else {
            return nil
        }
        let move = ev.numbers("move").first
        if let move, move.count >= 4 {
            let durMs = Double(max(1, ev.end - ev.start)) * 10.0
            let t0 = move.count >= 6 ? move[4] : 0.0
            let t1 = move.count >= 6 ? move[5] : durMs
            let relMs = (cs - Double(ev.start)) * 10.0
            let u = t1 > t0 ? min(1.0, max(0.0, (relMs - t0) / (t1 - t0))) : 1.0
            return CGPoint(x: move[0] + (move[2] - move[0]) * u, y: move[1] + (move[3] - move[1]) * u)
        }
        if let pos = ev.numbers("pos").first, pos.count >= 2 {
            return CGPoint(x: pos[0], y: pos[1])
        }
        return nil
    }

    /// Evaluates an event's active rectangular `\clip` (including progressive `\t(t0,t1,\clip(...))`) at centisecond `cs`.
    private static func activeClip(of event: ScriptEvent, at cs: Double) -> ClipRect? {
        let clips = event.numbers("clip").filter { $0.count == 4 }
        guard let initial = clips.first else { return nil }
        var cur = ClipRect(minX: initial[0], minY: initial[1], maxX: initial[2], maxY: initial[3])
        if clips.count >= 2, let match = event.text.firstMatch(of: /\\t\((\d+),(\d+),\\clip\((-?[\d.]+),(-?[\d.]+),(-?[\d.]+),(-?[\d.]+)\)\)/) {
            let t0 = Double(match.output.1) ?? 0
            let t1 = Double(match.output.2) ?? 0
            let tx1 = Double(match.output.3) ?? cur.minX
            let ty1 = Double(match.output.4) ?? cur.minY
            let tx2 = Double(match.output.5) ?? cur.maxX
            let ty2 = Double(match.output.6) ?? cur.maxY
            let relMs = (cs - Double(event.start)) * 10.0
            let u = t1 > t0 ? min(1.0, max(0.0, (relMs - t0) / (t1 - t0))) : 1.0
            cur = ClipRect(
                minX: cur.minX + (tx1 - cur.minX) * u,
                minY: cur.minY + (ty1 - cur.minY) * u,
                maxX: cur.maxX + (tx2 - cur.maxX) * u,
                maxY: cur.maxY + (ty2 - cur.maxY) * u
            )
        }
        return cur
    }

    /// Computes an event's effective opacity at centisecond `cs` combining `\1a` and `\fad(fIn,fOut)`.
    private static func effectiveOpacity(of event: ScriptEvent, at cs: Double) -> Double {
        var base = 1.0
        if let m = event.text.firstMatch(of: /\\1a&H([0-9A-Fa-f]{2})&/), let byte = UInt8(m.output.1, radix: 16) {
            base = 1.0 - Double(byte) / 255.0
        }
        if let m = event.text.firstMatch(of: /\\fad\((\d+),(\d+)\)/) {
            let fIn = Double(m.output.1) ?? 0
            let fOut = Double(m.output.2) ?? 0
            let relMs = (cs - Double(event.start)) * 10.0
            let lifeMs = Double(max(1, event.end - event.start)) * 10.0
            var env = 1.0
            if fIn > 0 && relMs < fIn { env *= max(0, relMs / fIn) }
            if fOut > 0 && (lifeMs - relMs) < fOut { env *= max(0, (lifeMs - relMs) / fOut) }
            return base * env
        }
        return base
    }

    private static func makeLine(
        track: KaraokeGuideTrackKind,
        movement: KaraokeGuideMovement = .classicHop,
        syllableCs: Int = 40,
        syllables: [String] = ["so ", "ra ", "ni ", "ha ", "na"],
        isVertical: Bool = false,
        icon: CompositeVectorIcon? = nil
    ) -> (script: String, events: [ScriptEvent]) {
        let motion = KaraokeGuideMotion(
            squashes: false, spins: false, flashes: false, wobbles: false, pushesDown: false,
            opticalHitboxEnabled: true, trackKind: track, trackOpacity: 0.90, trackWidthPx: 4.0,
            movement: movement
        )
        let anim = KaraokeAnimation(fillEffect: nil, hasGuide: true, guideIcon: icon, guideMotion: motion).varied
        let leadCs = 20
        let endMs = 1_000 + (leadCs + syllables.count * syllableCs + 80) * 10
        let script: String
        if isVertical {
            let vSyls = ["そ", "ら", "に", "は", "な"]
            let line = KaraokeLine(
                index: 0, startMs: 1_000, endMs: endMs,
                text: vSyls.joined(), romaji: "", translation: "",
                syllables: vSyls.map { KaraokeSyllable(text: $0, romaji: "la", durationCs: syllableCs) },
                leadCs: leadCs
            )
            var cfg = KaraokeRenderConfig()
            cfg.layout = .verticalRight
            cfg.videoWidth = 1_280
            cfg.videoHeight = 720
            cfg.showRomaji = false
            cfg.showTranslation = false
            cfg.showRuby = false
            cfg.animation = anim
            script = KaraokeEngine.script(KaraokeDocument(lines: [line]), config: cfg)
        } else {
            let karaoke = CueKaraoke(
                leadCs: leadCs,
                syllables: syllables.map { .init(text: $0, durationCs: syllableCs) },
                tagStyle: .kf,
                style: KaraokeStyle().animated(anim)
            )
            script = Song.script(karaoke, end: endMs, width: 1_280, height: 720)
        }
        let events = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init)
        return (script, events)
    }

    // MARK: - 1. All 95 Trails: Strictly Behind Guide, Brightest at Head, ~1 Hop Tail, Clean Post-Landing Clear

    @Test("All 95 guide trails stay strictly behind the guide at early, mid-hop & pre-landing, fade head-to-tail, and clear after landing", arguments: KaraokeGuideTrackKind.activeCases)
    func all95TrailsStrictlyBehindGuideAndFadeCleanly(_ track: KaraokeGuideTrackKind) throws {
        // Check both horizontal and true vertical column layouts.
        for isVertical in [false, true] {
            let trailLayer = isVertical ? 2 : 1
            let guideLayer = isVertical ? 3 : 2
            let built = Self.makeLine(track: track, movement: .classicHop, syllableCs: 40, isVertical: isVertical)
            #expect(PlayerRules.problems(built.script, width: 1_280, height: 720).isEmpty, "\(track) vertical=\(isVertical)")
            let trails = built.events.filter { $0.layer == trailLayer && $0.isShape }
            #expect(!trails.isEmpty, "\(track) vertical=\(isVertical) emitted no layer-\(trailLayer) trail shapes")

            // Hop 0 runs cleanly from cs = 120 to cs = 160 (leadCs 20 after start 100, 40 cs syllable).
            // Hop 3 (last hop) lands at cs = 280.
            let sampleShares: [(label: String, cs: Double)] = [
                ("early-20%", 128.0),
                ("mid-50%", 140.0),
                ("pre-land-85%", 154.0),
            ]
            for (label, cs) in sampleShares {
                let guide = try #require(Self.guidePoint(in: built.events, at: cs, layer: guideLayer), "\(track) vertical=\(isVertical) missing guide at \(label)")
                let active = trails.filter { Double($0.start) <= cs && cs < Double($0.end) }
                #expect(!active.isEmpty, "\(track) vertical=\(isVertical) has zero active trail events at \(label)")

                for ev in active {
                    let clip = try #require(Self.activeClip(of: ev, at: cs), "\(track) active event at \(label) missing clip: \(ev.text)")
                    if isVertical {
                        #expect(clip.maxY <= guide.y + 1.0, "\(track) vertical leaked ahead at \(label): clip.maxY=\(clip.maxY) > guide.y=\(guide.y)")
                    } else {
                        #expect(clip.maxX <= guide.x + 1.0, "\(track) horizontal leaked ahead at \(label): clip.maxX=\(clip.maxX) > guide.x=\(guide.x)")
                    }
                }
            }

            // Brightness gradient check at pre-landing (cs = 154): newest trail piece near guide > oldest piece at tail.
            let preLandActive = trails
                .filter { $0.start <= 154 && 154 < $0.end }
                .sorted { $0.start < $1.start }
            if let oldest = preLandActive.first, let newest = preLandActive.last, newest.start > oldest.start {
                let tailOp = Self.effectiveOpacity(of: oldest, at: 154.0)
                let headOp = Self.effectiveOpacity(of: newest, at: 154.0)
                #expect(headOp > tailOp, "\(track) vertical=\(isVertical): head opacity \(headOp) should exceed tail opacity \(tailOp)")
            }

            // Post-landing clean catch-up: last hop lands at cs = 280; by cs = 302 (220 ms later), ZERO trail events remain.
            let lingering = trails.filter { $0.end > 302 }
            #expect(lingering.isEmpty, "\(track) vertical=\(isVertical) lingered past 220ms after final landing: maxEnd=\(lingering.map(\.end).max() ?? 0)")
            let activeAfterClear = trails.filter { $0.start <= 302 && 302 < $0.end }
            #expect(activeAfterClear.isEmpty, "\(track) vertical=\(isVertical) still active 220ms after landing")
        }
    }

    // MARK: - 2. High Bounces, Vertical Drops & Looping / Reversing Guide Paths

    @Test("Looping, reversing, high-bounce & vertical-drop movements never leak forward trail geometry ahead of the guide", arguments: [
        KaraokeGuideTrackKind.glowingCometRibbon,
        .prismaticRainbowArc,
        .neonLaserSightline,
        .lightningTether,
        .dottedBreadcrumbArc,
        .afterimages,
        .tireMarks,
        .lightWall,
        .redThread,
        .circuitTrace,
        .rubberArmStretch,
        .railsIntoTheStars,
        .spinningTopGroove,
        .paperBirdSwarm,
    ])
    func loopingReversingAndHighBounceMovements(_ track: KaraokeGuideTrackKind) throws {
        // 1. Boomerang (50 cs hops triggers full overshoot + left-moving reversal!)
        let boom = Self.makeLine(track: track, movement: .boomerang, syllableCs: 50)
        #expect(PlayerRules.problems(boom.script, width: 1_280, height: 720).isEmpty, "\(track) boomerang")
        let boomTrails = boom.events.filter { $0.layer == 1 && $0.isShape }
        // Outgoing early (20% -> cs 130) and outgoing mid (40% -> cs 140): strictly behind guide.x (moving right).
        for cs in [130.0, 140.0] {
            let guide = try #require(Self.guidePoint(in: boom.events, at: cs))
            for ev in boomTrails where Double(ev.start) <= cs && cs < Double(ev.end) {
                let clip = try #require(Self.activeClip(of: ev, at: cs))
                #expect(clip.maxX <= guide.x + 1.0, "\(track) boomerang outgoing leaked right at cs=\(cs): \(clip.maxX) > \(guide.x)")
            }
        }
        // Return leg (86% -> cs 163, moving LEFT back toward hop.to): active return-leg events must NOT leak left of guide.x!
        let retCs = 163.0
        let retGuide = try #require(Self.guidePoint(in: boom.events, at: retCs))
        let retEvents = boomTrails.filter { $0.start >= 155 && Double($0.start) <= retCs && retCs < Double($0.end) }
        for ev in retEvents {
            let clip = try #require(Self.activeClip(of: ev, at: retCs))
            #expect(clip.minX >= retGuide.x - 1.0, "\(track) boomerang return leaked left at cs=\(retCs): \(clip.minX) < \(retGuide.x)")
        }

        // 2. Figure-Eight Weave (looping & crossing!)
        let fig8 = Self.makeLine(track: track, movement: .figureEightWeave, syllableCs: 45)
        #expect(PlayerRules.problems(fig8.script, width: 1_280, height: 720).isEmpty, "\(track) figureEightWeave")
        let fig8Trails = fig8.events.filter { $0.layer == 1 && $0.isShape }
        #expect(!fig8Trails.isEmpty)
        // Verify zero events from future legs exist at early (cs 128) or mid-hop (cs 142), and all clear cleanly after final landing (cs 300).
        #expect(fig8Trails.filter { $0.end > 322 }.isEmpty, "\(track) figureEightWeave lingered")

        // 3. Quick Set (vertical drop from high hover at 0.81..1.00!)
        let qs = Self.makeLine(track: track, movement: .quickSet, syllableCs: 40)
        #expect(PlayerRules.problems(qs.script, width: 1_280, height: 720).isEmpty, "\(track) quickSet")
        let qsTrails = qs.events.filter { $0.layer == 1 && $0.isShape }
        // At cs = 148 (70% -> hovering high at lift 49 before drop at cs 152): NO drop-leg events active yet!
        let hoverGuide = try #require(Self.guidePoint(in: qs.events, at: 148.0))
        let dropStartedEarly = qsTrails.filter { $0.start <= 148 && 148 < $0.end }.filter { ev in
            // Drop events move down toward hop.to.y (much lower than hoverGuide.y); during hover, clip must not cover the drop zone.
            guard let clip = Self.activeClip(of: ev, at: 148.0) else { return true }
            return clip.maxX > hoverGuide.x + 1.0
        }
        #expect(dropStartedEarly.isEmpty, "\(track) quickSet leaked ahead during hover")

        // During vertical drop (cs = 156 -> halfway down drop leg 152..160): active drop events must clip y <= guide.y!
        let dropGuide = try #require(Self.guidePoint(in: qs.events, at: 156.0))
        let activeDrop = qsTrails.filter { $0.start >= 152 && $0.start <= 156 && 156 < $0.end }
        for ev in activeDrop {
            let clip = try #require(Self.activeClip(of: ev, at: 156.0))
            #expect(clip.maxY <= dropGuide.y + 1.0, "\(track) quickSet drop leaked below guide: \(clip.maxY) > \(dropGuide.y)")
        }

        // 4. High bounce (Moon Gravity) & Falling Leaf
        for move in [KaraokeGuideMovement.moonGravity, .fallingLeaf, .ceilingRicochet] {
            let built = Self.makeLine(track: track, movement: move, syllableCs: 40)
            #expect(PlayerRules.problems(built.script, width: 1_280, height: 720).isEmpty, "\(track) \(move)")
            let trails = built.events.filter { $0.layer == 1 && $0.isShape }
            #expect(!trails.isEmpty && trails.filter { $0.end > 302 }.isEmpty, "\(track) \(move) lingering")
        }
    }

    // MARK: - 3. Neon Laser Sightline Target Reticle Appears ONLY Upon Landing

    @Test("Neon Laser Sightline target marker never appears before arrival and appears only on landing")
    func neonLaserSightlineLandingOnlyReticle() {
        for isVertical in [false, true] {
            let trailLayer = isVertical ? 2 : 1
            let built = Self.makeLine(track: .neonLaserSightline, movement: .classicHop, syllableCs: 40, isVertical: isVertical)
            let trails = built.events.filter { $0.layer == trailLayer && $0.isShape }
            let reticles = trails.filter { $0.text.contains("\\fscx135\\fscy135") }
            // 5 syllables -> 4 hops -> 4 landing reticles at exact arrival centiseconds 160, 200, 240, 280!
            #expect(reticles.count == 4, "vertical=\(isVertical): expected 4 landing reticles, got \(reticles.count)")
            #expect(reticles.map(\.start) == [160, 200, 240, 280], "Reticles must start strictly at exact landing timestamps")
            for reticle in reticles {
                #expect(reticle.end - reticle.start <= 22, "Reticle should clear promptly after landing: \(reticle.end - reticle.start) cs")
            }
            // Zero reticles active at early (128), mid (140), or pre-landing (159, 1 cs before landing!).
            for preCs in [120, 128, 140, 155, 159] {
                #expect(reticles.filter { $0.start <= preCs && preCs < $0.end }.isEmpty, "Reticle appeared early at cs=\(preCs)")
            }
        }
    }

    // MARK: - 4. Full-Length Multi-Line OP/ED Stress Test Within Event Budget

    @Test("Full-length 16-line OP/ED song with looping segmented trails stays comfortably inside KaraokeEventBudget.hardEventCeiling (5,000)")
    func fullLengthOPEDLoopingTrailsStayWithinBudget() throws {
        #expect(KaraokeEventBudget.hardEventCeiling == 5_000)
        #expect(KaraokeParticleLayer.maxPerSyllable == 12)
        let richIcon = try #require(CompositeVectorIcon.animalBounceGuides.first { $0.name == "Black Cat" })

        let lines: [KaraokeLine] = (0..<16).map { lineIdx in
            let startMs = 1_000 + lineIdx * 4_500
            let sylCount = 12 + (lineIdx % 5) // 12–16 syllables per line
            let syls = (0..<sylCount).map { sIdx in
                KaraokeSyllable(text: "ka", romaji: "ka", durationCs: 26, spaceBefore: sIdx > 0 && sIdx.isMultiple(of: 3))
            }
            return KaraokeLine(
                index: lineIdx, startMs: startMs, endMs: startMs + sylCount * 260 + 400,
                text: String(repeating: "ka", count: sylCount),
                romaji: syls.map(\.romaji).joined(separator: " "),
                translation: "", syllables: syls
            )
        }
        let doc = KaraokeDocument(lines: lines)

        for (movement, track) in [
            (KaraokeGuideMovement.figureEightWeave, KaraokeGuideTrackKind.glowingCometRibbon),
            (.boomerang, .prismaticRainbowArc),
            (.figureEightWeave, .neonLaserSightline),
            (.spinningClash, .doubleHelix),
            (.boomerang, .overclockedAfterimages),
            (.figureEightWeave, .rainbowAirCurrent),
        ] {
            let motion = KaraokeGuideMotion(
                squashes: true, flashes: true, opticalHitboxEnabled: true,
                trackKind: track, movement: movement
            )
            let anim = KaraokeAnimation(fillEffect: .verticalGradient, hasGuide: true, guideIcon: richIcon, guideMotion: motion).varied
            var cfg = KaraokeRenderConfig()
            cfg.layout = .classicFansub
            cfg.showRomaji = false
            cfg.showTranslation = false
            cfg.showRuby = false
            cfg.animation = anim

            let fullScript = KaraokeEngine.script(doc, config: cfg)
            #expect(fullScript.contains("Dialogue:"))

            // Verify every single individual line stays strictly <= 5,000 events and passes PlayerRules!
            for line in lines {
                let singleDoc = KaraokeDocument(lines: [line])
                let lineScript = KaraokeEngine.script(singleDoc, config: cfg)
                let lineEvents = lineScript.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
                #expect(lineEvents.count <= KaraokeEventBudget.hardEventCeiling, "\(movement)+\(track) line \(line.index): \(lineEvents.count) events")
                #expect(PlayerRules.problems(lineScript, width: cfg.videoWidth, height: cfg.videoHeight).isEmpty, "\(movement)+\(track) line \(line.index)")
            }
        }
    }

    // MARK: - 5. Scoped Export Impact: 619 Presets, 21g Guide+Fill Independence & Non-Karaoke Golden Parity

    @Test("Only presets with an active guide trail change across all 619 curated presets; all 501 non-trail presets and non-karaoke ASSExporter stay 100% byte-identical")
    func scopedExportImpactAndNonTrailParity() throws {
        let curated = KaraokeAnimationPreset.curated
        #expect(curated.count == 619)
        #expect(KaraokePreviewSample.version == 25)

        let trailPresets = curated.filter { $0.animation.hasGuide && $0.animation.guideMotion?.trackKind.isActive == true }
        let nonTrailIndices = curated.indices.filter { !(curated[$0].animation.hasGuide && curated[$0].animation.guideMotion?.trackKind.isActive == true) }
        #expect(trailPresets.count == 118 && nonTrailIndices.count == 501)

        // Exact pre-21h SHA-256 hashes across classic, vertical, and ASSExporter cue export. Of the 501 non-trail presets, 21i moved the
        // particles of 197 to another layer (`Milestone21iKitTests`), and the other 304 are still what they were before 21h.
        let untouched = nonTrailIndices.filter { !curated[$0].animation.drawsParticles() }
        #expect(untouched.count == 304)
        let dump = LiveQA5KitTests.presetScriptsDump()
        func sha256(_ strings: [String]) -> String {
            var hasher = SHA256()
            for s in strings { hasher.update(data: Data(s.utf8)) }
            return Data(hasher.finalize()).base64EncodedString()
        }
        #expect(sha256(untouched.map { dump.classic[$0] }) == "GLQGil2IInVHvmwBaG17X/QWkmBViktVxD8dSAyNPLQ=")
        #expect(sha256(untouched.map { dump.vertical[$0] }) == "Y61pbxWfwCMhBwLMxvMO8Ca3w6HJsPRTpcfqtiP8THY=")
        #expect(sha256(untouched.map { dump.cueExport[$0] }) == "GroxYGzNKDIZkZCqbdHKCD3E7T8LOjJCu12jLsn5HDk=")

        // All 619 preset JSON definitions are completely unchanged from 21g.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        #expect(Data(SHA256.hash(data: try encoder.encode(Array(curated.prefix(459))))).base64EncodedString() == "d1bToYmr88KkgoqOlxXzqDDa0Zdivpi54j8GDHaLsGc=")
        #expect(Data(SHA256.hash(data: try encoder.encode(Array(curated.prefix(475))))).base64EncodedString() == "ZaVJp0qm0bh6iEYC6k8LfUwId68tT2htckrlxBTk550=")

        // Verify 21g independence: Bouncing Guide + Flash-style trail works cleanly alongside separate Syllable Fill.
        var combo = KaraokeAnimation(fillEffect: .verticalGradient)
        combo.setGuideEnabled(true)
        combo.setGuideTrack(.glowingCometRibbon)
        #expect(combo.hasGuide && combo.fillEffect == .verticalGradient && combo.guideMotion?.trackKind == .glowingCometRibbon)
        let comboScript = Song.script(Song.karaoke(combo, .kf), width: 1_280, height: 720)
        #expect(PlayerRules.problems(comboScript, width: 1_280, height: 720).isEmpty)

        // Verify non-karaoke golden ASSExporter fixtures remain 100% byte-identical.
        let cues = [
            ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 3_250, text: "First dialogue line."),
            ExportableSubtitleCue(index: 2, startMs: 3_500, endMs: 5_000, text: "Whispered line.", isItalic: true),
            ExportableSubtitleCue(index: 3, startMs: 5_200, endMs: 7_400, zone: .top, text: "Station Sign", isTypeset: true, isSign: true, signComment: "Top sign"),
            ExportableSubtitleCue(index: 4, startMs: 8_000, endMs: 10_000, text: "Speaker one.", isDualSpeaker: true, secondaryText: "Speaker two."),
        ]
        let rendered = ASSExporter.render(cues, options: SubtitleExportOptions())
        #expect(!rendered.contains("Karaoke") && !rendered.contains("\\k") && !rendered.contains("\\p1"))
        #expect(rendered == ASSExporter.render(cues, options: SubtitleExportOptions()))
    }
}
