import CoreGraphics
import Foundation
@testable import MultiLockOnSystem
@testable import MultiLockOnSystemKit
import PsychoFrame
import Testing

@Suite("21h (S-172) • libass Pixel & Geometry Verification Across All 95 Guide Trails", .serialized)
struct Milestone21hRenderTests {
    private static let canvasSize = VideoSize(width: 1_280, height: 720)

    private struct PixelBounds {
        var count: Int = 0
        var minX: Int = .max
        var maxX: Int = .min
        var minY: Int = .max
        var maxY: Int = .min

        var isEmpty: Bool { count == 0 }
    }

    /// Measures visible pixels (`alpha >= threshold`) and their exact canvas coordinates from a rasterized libass frame.
    private static func scanPixels(_ frame: ASSRasterizedBitmapFrame, alphaThreshold: UInt8 = 6) -> PixelBounds {
        guard !frame.isEmpty else { return PixelBounds() }
        let (w, h, row) = (frame.width, frame.height, frame.bytesPerRow)
        let ox = Int(frame.placementRect.minX), oy = Int(frame.placementRect.minY)
        return frame.rgbaData.withUnsafeBytes { raw in
            var bounds = PixelBounds()
            for y in 0..<h {
                let rowStart = y * row
                for x in 0..<w where raw[rowStart + x * 4 + 3] >= alphaThreshold {
                    bounds.count += 1
                    let cx = ox + x, cy = oy + y
                    if cx < bounds.minX { bounds.minX = cx }
                    if cx > bounds.maxX { bounds.maxX = cx }
                    if cy < bounds.minY { bounds.minY = cy }
                    if cy > bounds.maxY { bounds.maxY = cy }
                }
            }
            return bounds
        }
    }

    /// Counts visible pixels inside a canvas-space rectangle.
    private static func inkInRect(_ frame: ASSRasterizedBitmapFrame, rect: CGRect, alphaThreshold: UInt8 = 8) -> Int {
        guard !frame.isEmpty else { return 0 }
        let (w, h, row) = (frame.width, frame.height, frame.bytesPerRow)
        let ox = Int(frame.placementRect.minX), oy = Int(frame.placementRect.minY)
        let xStart = max(0, Int(floor(rect.minX)) - ox), xEnd = min(w - 1, Int(ceil(rect.maxX)) - ox)
        let yStart = max(0, Int(floor(rect.minY)) - oy), yEnd = min(h - 1, Int(ceil(rect.maxY)) - oy)
        guard xStart <= xEnd, yStart <= yEnd else { return 0 }
        return frame.rgbaData.withUnsafeBytes { raw in
            var sum = 0
            for y in yStart...yEnd {
                let rowStart = y * row
                for x in xStart...xEnd where raw[rowStart + x * 4 + 3] >= alphaThreshold {
                    sum += 1
                }
            }
            return sum
        }
    }

    /// Returns the peak alpha byte in `[xLow...xHigh]` canvas columns.
    private static func peakAlpha(_ frame: ASSRasterizedBitmapFrame, inXRange range: ClosedRange<Int>) -> UInt8 {
        guard !frame.isEmpty else { return 0 }
        let (w, h, row) = (frame.width, frame.height, frame.bytesPerRow)
        let ox = Int(frame.placementRect.minX)
        let xStart = max(0, range.lowerBound - ox), xEnd = min(w - 1, range.upperBound - ox)
        guard xStart <= xEnd else { return 0 }
        return frame.rgbaData.withUnsafeBytes { raw in
            var best: UInt8 = 0
            for y in 0..<h {
                let rowStart = y * row
                for x in xStart...xEnd {
                    let a = raw[rowStart + x * 4 + 3]
                    if a > best { best = a }
                }
            }
            return best
        }
    }

    private static func filterLayer(_ script: String, layer: Int) -> String {
        script.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.hasPrefix("Dialogue:") || ($0.hasPrefix("Dialogue: \(layer),") && $0.contains("\\p1}")) }
            .joined(separator: "\n") + "\n"
    }

    private static func rasterize(_ script: String, at times: [Double]) async throws -> [ASSRasterizedBitmapFrame] {
        let req = ASSBitmapRasterizationRequest(
            script: .string(script),
            canvasSize: canvasSize,
            times: .seconds(times),
            configuration: PsychoFramePlayerController.makeBatchInspectionConfiguration()
        )
        var out: [ASSRasterizedBitmapFrame] = []
        for try await frame in PsychoFrameTools.rasterizeASSBitmaps(req) { out.append(frame) }
        return out
    }

    /// Parses the exact guide center `(x, y)` at `seconds` from layer-2 `\move`/`\pos` events in `script`.
    private static func guideCenter(in script: String, at seconds: Double) -> CGPoint? {
        let cs = seconds * 100.0
        for line in script.split(separator: "\n") where line.hasPrefix("Dialogue: 2,") && line.contains("\\p1}") {
            let parts = line.dropFirst("Dialogue: ".count).split(separator: ",", maxSplits: 9, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 10 else { continue }
            func toCs(_ s: String) -> Double {
                let d = s.split(whereSeparator: { ":.".contains($0) }).compactMap { Double($0) }
                return ((d[0] * 60 + d[1]) * 60 + d[2]) * 100 + d[3]
            }
            let start = toCs(parts[1]), end = toCs(parts[2])
            guard start <= cs && cs <= end else { continue }
            let text = parts[9]
            if let m = text.firstMatch(of: /\\move\((-?[\d.]+),(-?[\d.]+),(-?[\d.]+),(-?[\d.]+)(?:,(\d+),(\d+))?\)/) {
                let x1 = Double(m.output.1) ?? 0, y1 = Double(m.output.2) ?? 0
                let x2 = Double(m.output.3) ?? 0, y2 = Double(m.output.4) ?? 0
                let durMs = max(1.0, (end - start) * 10.0)
                let t0 = m.output.5.flatMap(Double.init) ?? 0.0
                let t1 = m.output.6.flatMap(Double.init) ?? durMs
                let relMs = (cs - start) * 10.0
                let u = t1 > t0 ? min(1.0, max(0.0, (relMs - t0) / (t1 - t0))) : 1.0
                return CGPoint(x: x1 + (x2 - x1) * u, y: y1 + (y2 - y1) * u)
            }
            if let p = text.firstMatch(of: /\\pos\((-?[\d.]+),(-?[\d.]+)\)/) {
                return CGPoint(x: Double(p.output.1) ?? 0, y: Double(p.output.2) ?? 0)
            }
        }
        return nil
    }

    private static func makeScript(
        track: KaraokeGuideTrackKind,
        movement: KaraokeGuideMovement = .classicHop,
        syllableCs: Int = 40,
        syllables: [String] = ["so ", "ra ", "ni ", "ha ", "na"]
    ) -> String {
        let motion = KaraokeGuideMotion(
            squashes: false, spins: false, flashes: false, wobbles: false, pushesDown: false,
            opticalHitboxEnabled: true, trackKind: track, trackOpacity: 0.92, trackWidthPx: 4.5,
            movement: movement
        )
        let anim = KaraokeAnimation(fillEffect: nil, hasGuide: true, guideIcon: nil, guideMotion: motion).varied
        let leadCs = 20
        let endMs = 1_000 + (leadCs + syllables.count * syllableCs + 80) * 10
        let karaoke = CueKaraoke(
            leadCs: leadCs,
            syllables: syllables.map { .init(text: $0, durationCs: syllableCs) },
            tagStyle: .kf,
            style: KaraokeStyle().animated(anim)
        )
        let cue = ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: endMs, text: karaoke.text, karaoke: karaoke)
        return ASSExporter.render([cue], options: SubtitleExportOptions(videoWidth: canvasSize.width, videoHeight: canvasSize.height))
    }

    // MARK: - 1. All 95 Trails in Real libass (`rasterizeASSBitmaps` + `inspectASS`)

    @Test("All 95 trails render zero pixels ahead of the guide at early, mid-hop & pre-landing, brightest behind guide, and clear cleanly after landing", arguments: KaraokeGuideTrackKind.activeCases)
    func all95TrailsLibassPixelAndInspectAudit(_ track: KaraokeGuideTrackKind) async throws {
        let script = Self.makeScript(track: track, movement: .classicHop, syllableCs: 40)
        // Hop 0: 1.20s -> 1.60s. Last hop (hop 3) lands at 2.80s; 3.05s is 250ms after final landing.
        let times = [1.28, 1.40, 1.54, 3.05]
        let trailOnly = Self.filterLayer(script, layer: 1)
        let frames = try await Self.rasterize(trailOnly, at: times)
        #expect(frames.count == times.count)

        for idx in 0..<3 {
            let t = times[idx]
            let guide = try #require(Self.guideCenter(in: script, at: t), "\(track) missing guide at \(t)")
            let bounds = Self.scanPixels(frames[idx])
            #expect(!bounds.isEmpty, "\(track) emitted zero trail pixels in libass at t=\(t)")
            #expect(
                bounds.maxX <= Int(ceil(guide.x)),
                "\(track) leaked trail pixels AHEAD of guide at t=\(t): maxX=\(bounds.maxX) > guideX=\(guide.x)"
            )
        }

        // Brightest immediately behind the guide & fading toward tail at pre-landing (t = 1.54).
        let preFrame = frames[2]
        let preBounds = Self.scanPixels(preFrame)
        let span = preBounds.maxX - preBounds.minX
        if span >= 24 {
            let third = max(6, span / 3)
            let tailPeak = Self.peakAlpha(preFrame, inXRange: preBounds.minX...(preBounds.minX + third))
            let headPeak = Self.peakAlpha(preFrame, inXRange: (preBounds.maxX - third)...preBounds.maxX)
            #expect(headPeak > tailPeak, "\(track) headPeak(\(headPeak)) should be brighter than tailPeak(\(tailPeak))")
        }

        // Cleared cleanly 250ms after final landing (zero lingering trail pixels).
        let afterBounds = Self.scanPixels(frames[3])
        #expect(afterBounds.isEmpty, "\(track) lingered after landing at t=3.05: \(afterBounds.count) pixels remain")

        // Confirm via PsychoFrameTools.inspectASS on the full script (text + trail + guide).
        let events = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
        let trailIndices = Set(events.indices.filter { events[$0].hasPrefix("Dialogue: 1,") && events[$0].contains("\\p1}") })
        var inspectReq = ASSBatchInspectionRequest(script: .string(script), canvasSize: Self.canvasSize, times: .seconds([1.40, 1.54, 3.05]))
        inspectReq.configuration = PsychoFramePlayerController.makeBatchInspectionConfiguration()
        var visiblePerSample: [Bool] = []
        for try await sample in PsychoFrameTools.inspectASS(inspectReq) {
            visiblePerSample.append(sample.events.contains { trailIndices.contains($0.index) && $0.visiblePixelCount > 0 })
        }
        #expect(visiblePerSample == [true, true, false], "\(track) inspectASS visibility=\(visiblePerSample)")
    }

    // MARK: - 2. Neon Laser Sightline Target Marker Appears ONLY Upon Landing (libass Pixels)

    @Test("Neon Laser Sightline target reticle renders zero pixels before landing and locks visibly onto the syllable at landing")
    func neonLaserSightlineTargetMarkerPixelCheck() async throws {
        let script = Self.makeScript(track: .neonLaserSightline, movement: .classicHop, syllableCs: 40)
        // Hop 0 lands at t = 1.60s on syllable 1. Measure the exact landing point from guide at 1.60s.
        let landPt = try #require(Self.guideCenter(in: script, at: 1.60))
        // Target reticle sits at hop.contactTo (just below guide center, centered around x = landPt.x).
        let targetZone = CGRect(x: landPt.x + 2, y: landPt.y - 25, width: 34, height: 55)

        let trailOnly = Self.filterLayer(script, layer: 1)
        // Early (1.28), mid (1.40), pre-landing (1.57 — just 30ms before landing!), landing+30ms (1.63), cleared (1.85).
        let times = [1.28, 1.40, 1.57, 1.63, 1.85]
        let frames = try await Self.rasterize(trailOnly, at: times)
        #expect(frames.count == 5)

        // ZERO pixels in the target landing reticle zone at early, mid, and 30ms pre-landing!
        for idx in 0..<3 {
            let aheadInk = Self.inkInRect(frames[idx], rect: targetZone)
            #expect(aheadInk == 0, "Neon Laser Sightline target reticle appeared BEFORE landing at t=\(times[idx]): \(aheadInk) pixels")
        }

        // Visible reticle right on landing (t = 1.63s)!
        let landingInk = Self.inkInRect(frames[3], rect: targetZone)
        #expect(landingInk > 20, "Neon Laser Sightline target reticle missing at landing (t=1.63): \(landingInk) pixels")

        // Verify via inspectASS that the reticle event itself is invisible before 1.60 and visible at 1.63.
        let events = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
        let hop0ReticleIdx = try #require(events.indices.first { events[$0].contains("\\fscx135\\fscy135") })
        var inspectReq = ASSBatchInspectionRequest(script: .string(script), canvasSize: Self.canvasSize, times: .seconds([1.40, 1.57, 1.63, 1.85]))
        inspectReq.configuration = PsychoFramePlayerController.makeBatchInspectionConfiguration()
        var reticleVisible: [Bool] = []
        for try await sample in PsychoFrameTools.inspectASS(inspectReq) {
            reticleVisible.append(sample.events.contains { $0.index == hop0ReticleIdx && $0.visiblePixelCount > 0 })
        }
        #expect(reticleVisible == [false, false, true, false], "Neon Laser reticle visibility=\(reticleVisible)")
    }

    // MARK: - 3. Tail Catch-Up / Shrink After Landing & Looping/Reversing Paths in libass

    @Test("Trail tail catches up and shrinks cleanly into the landing point after touchdown")
    func trailShrinksCleanlyAfterLanding() async throws {
        // 2-syllable line (1 single hop: 1.20s -> 1.60s) so we can isolate hop 0's tail shrink with zero hop 1 overlap!
        let script = Self.makeScript(track: .glowingCometRibbon, movement: .classicHop, syllableCs: 40, syllables: ["so ", "ra"])
        let trailOnly = Self.filterLayer(script, layer: 1)
        let frames = try await Self.rasterize(trailOnly, at: [1.56, 1.68, 1.86])
        let preLand = Self.scanPixels(frames[0])
        let postLand = Self.scanPixels(frames[1])
        let cleared = Self.scanPixels(frames[2])

        #expect(!preLand.isEmpty && !postLand.isEmpty)
        let preSpan = preLand.maxX - preLand.minX
        let postSpan = postLand.maxX - postLand.minX
        #expect(postLand.minX > preLand.minX, "Tail left edge should advance toward landing point: \(postLand.minX) vs \(preLand.minX)")
        #expect(postSpan < preSpan, "Trail span should shrink cleanly after landing: \(postSpan) vs \(preSpan)")
        #expect(cleared.isEmpty, "Trail should vanish completely after catch-up: \(cleared.count) pixels")
    }

    @Test("High bounces, vertical drops, and looping/reversing paths render zero forward pixels ahead of the guide in libass", arguments: [
        KaraokeGuideTrackKind.glowingCometRibbon,
        .prismaticRainbowArc,
        .lightningTether,
        .dottedBreadcrumbArc,
        .redThread,
        .rubberArmStretch,
    ])
    func loopingAndVerticalDropPathsInLibass(_ track: KaraokeGuideTrackKind) async throws {
        // 1. Boomerang (50 cs hops: outgoing 1.20..1.55, reversing LEFT 1.55..1.70, final landing at 3.20)
        let boom = Self.makeScript(track: track, movement: .boomerang, syllableCs: 50)
        let boomTrail = Self.filterLayer(boom, layer: 1)
        let boomTimes = [1.30, 1.42, 3.45]
        let boomFrames = try await Self.rasterize(boomTrail, at: boomTimes)
        for idx in 0..<2 {
            let guide = try #require(Self.guideCenter(in: boom, at: boomTimes[idx]))
            let bounds = Self.scanPixels(boomFrames[idx])
            #expect(!bounds.isEmpty, "\(track) boomerang empty at \(boomTimes[idx])")
            #expect(bounds.maxX <= Int(ceil(guide.x)), "\(track) boomerang leaked right at \(boomTimes[idx]): \(bounds.maxX) > \(guide.x)")
        }
        #expect(Self.scanPixels(boomFrames[2]).isEmpty, "\(track) boomerang lingered after landing")

        // 2. Quick Set (vertical drop 1.52..1.60 after hover 1.44..1.52):
        // Check directly in the vertical drop shaft beneath the hovering/dropping guide (not the far-left takeoff tail).
        let qs = Self.makeScript(track: track, movement: .quickSet, syllableCs: 40)
        let qsTrail = Self.filterLayer(qs, layer: 1)
        let qsFrames = try await Self.rasterize(qsTrail, at: [1.48, 1.56, 3.05])
        let hoverGuide = try #require(Self.guideCenter(in: qs, at: 1.48))
        let dropGuide = try #require(Self.guideCenter(in: qs, at: 1.56))
        let hoverBounds = Self.scanPixels(qsFrames[0])
        #expect(!hoverBounds.isEmpty && hoverBounds.maxX <= Int(ceil(hoverGuide.x)), "\(track) quickSet leaked right of hovering guide")
        let hoverShaftBelow = CGRect(x: hoverGuide.x - 6, y: ceil(hoverGuide.y) + 22, width: 16, height: 34)
        #expect(Self.inkInRect(qsFrames[0], rect: hoverShaftBelow) == 0, "\(track) quickSet leaked into drop shaft while hovering")
        let dropShaftBelow = CGRect(x: dropGuide.x - 10, y: ceil(dropGuide.y) + 1, width: 28, height: 60)
        #expect(Self.inkInRect(qsFrames[1], rect: dropShaftBelow) == 0, "\(track) quickSet leaked below dropping guide at t=1.56")
        #expect(!Self.scanPixels(qsFrames[1]).isEmpty, "\(track) quickSet missing trail during drop")
        #expect(Self.scanPixels(qsFrames[2]).isEmpty, "\(track) quickSet lingered after landing")

        // 3. Figure-Eight Weave & Moon Gravity
        for move in [KaraokeGuideMovement.figureEightWeave, .moonGravity, .fallingLeaf] {
            let s = Self.makeScript(track: track, movement: move, syllableCs: 40)
            let frames = try await Self.rasterize(Self.filterLayer(s, layer: 1), at: [1.40, 1.54, 3.05])
            #expect(!Self.scanPixels(frames[0]).isEmpty && !Self.scanPixels(frames[1]).isEmpty, "\(track) \(move) missing visible trail")
            #expect(Self.scanPixels(frames[2]).isEmpty, "\(track) \(move) lingered after landing")
        }
    }
}
