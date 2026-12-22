import Testing
@testable import MultiLockOnSystemKit

@Suite("Capture Zone auto-detection")
struct CaptureZoneAutoDetectorTests {
    private func line(_ midY: Double, width: Double = 0.4, height: Double = 0.05, midX: Double = 0.5) -> NormalizedTextBox {
        NormalizedTextBox(x: midX - width / 2, y: midY - height / 2, width: width, height: height)
    }

    @Test("Recurring dialogue sizes only the Bottom Zone and keeps room for a second line")
    func bottomOnly() throws {
        var frames = (0..<9).map { [line(0.90 + Double($0 % 3) * 0.004, width: 0.2 + Double($0) * 0.05)] }
        frames.append([])
        let result = CaptureZoneAutoDetector.detect(frames: frames)
        let zone = try #require(result.bottomZone)
        #expect(result.topZone == nil)
        #expect(result.bottomFrameCount == 9)
        #expect(result.summary == "Detected bottom zone from 9/10 frames")
        #expect(zone.y <= 0.875 - 0.05, "One more line fits above")
        #expect(zone.y > 0.70, "The zone stays tight around two lines")
        #expect(zone.maxY >= 0.933 + 0.015, "Descenders and outlines fit below")
        #expect(abs(zone.x + zone.maxX - 1) < 1e-9)
        #expect(zone.width >= NormalizedRect.defaultBottomZone.width - 1e-9)
    }

    @Test("Two-line dialogue is covered in full, including lines split into pieces")
    func twoLines() throws {
        let frames = [
            [line(0.92)],
            [line(0.92, width: 0.2, midX: 0.4), line(0.92, width: 0.15, midX: 0.62), line(0.855, width: 0.9)],
            [line(0.92), line(0.855), line(0.79)],
        ]
        let zone = try #require(CaptureZoneAutoDetector.detect(frames: frames).bottomZone)
        #expect(zone.y < 0.765)
        #expect(zone.x <= 0.05 && zone.maxX >= 0.95)
    }

    @Test("Loose line spacing still counts as one subtitle")
    func looseLineSpacing() throws {
        // Boxes Vision returned for a 1080p frame with 80 px between baselines.
        let frames = [[line(0.907, height: 0.035)], [line(0.907, height: 0.035), line(0.833, height: 0.035)]]
        let zone = try #require(CaptureZoneAutoDetector.detect(frames: frames).bottomZone)
        #expect(zone.y < 0.833 - 0.035 / 2 - 0.009)
    }

    @Test("Recurring upper text adds a Top Zone that never overlaps the Bottom Zone")
    func dualZones() throws {
        let frames = (0..<10).map { index in
            var boxes = [line(0.90)]
            if index % 3 == 0 { boxes.append(line(0.08, width: 0.5)) }
            return boxes
        }
        let result = CaptureZoneAutoDetector.detect(frames: frames)
        let bottom = try #require(result.bottomZone)
        let top = try #require(result.topZone)
        #expect(result.topFrameCount == 4)
        #expect(top.y <= 0.055 && top.maxY >= 0.105 + 0.05)
        #expect(top.maxY < bottom.y)
        #expect(result.summary == "Detected bottom zone from 10/10 frames and top zone from 4/10")
    }

    @Test("Scene text in single frames, tiny marks and corner watermarks never create a zone")
    func rejectsNoise() {
        let logo = NormalizedTextBox(x: 0.86, y: 0.05, width: 0.10, height: 0.04)
        let clock = NormalizedTextBox(x: 0.03, y: 0.90, width: 0.12, height: 0.05)
        var frames = Array(repeating: [logo, clock, line(0.9, width: 0.3, height: 0.006)], count: 10)
        frames[2].append(line(0.70))
        frames[5].append(line(0.93))
        frames[7].append(line(0.20))
        frames[8].append(line(0.50))
        let result = CaptureZoneAutoDetector.detect(frames: frames)
        #expect(!result.foundSubtitles)
        #expect(result.summary == "No recurring subtitles found — adjust manually")
    }

    @Test("One noisy frame and a watermark on the dialogue row do not stretch a real zone")
    func noiseDoesNotStretch() throws {
        let logo = NormalizedTextBox(x: 0.90, y: 0.88, width: 0.08, height: 0.04)
        let clean = (0..<8).map { _ in [line(0.90)] }
        var noisy = clean.map { $0 + [logo] }
        noisy[3].append(line(0.62, width: 0.9))
        #expect(CaptureZoneAutoDetector.detect(frames: noisy) == CaptureZoneAutoDetector.detect(frames: clean))
    }

    @Test("Text under an Exclusion Mask is ignored")
    func honorsMasks() {
        let ticker = line(0.95, width: 0.5)
        let frames = Array(repeating: [ticker], count: 8)
        let mask = NormalizedRect(x: 0, y: 0.9, width: 1, height: 0.1)
        #expect(CaptureZoneAutoDetector.detect(frames: frames).bottomZone != nil)
        #expect(CaptureZoneAutoDetector.detect(frames: frames, exclusionMasks: [mask]).bottomZone == nil)
    }

    @Test("Empty input finds nothing", arguments: [0, 10])
    func emptyInput(count: Int) {
        let result = CaptureZoneAutoDetector.detect(frames: Array(repeating: [], count: count))
        #expect(!result.foundSubtitles)
        #expect(result.sampledFrameCount == count)
    }

    @Test("Zones stay inside the frame when text touches the edges or boxes are malformed")
    func clampsToFrame() throws {
        let bad = NormalizedTextBox(x: .nan, y: 0.9, width: .infinity, height: 0.05)
        let frames = Array(repeating: [
            NormalizedTextBox(x: -0.02, y: 0.95, width: 1.04, height: 0.08),
            NormalizedTextBox(x: 0, y: -0.01, width: 1, height: 0.08),
            bad,
        ], count: 4)
        let result = CaptureZoneAutoDetector.detect(frames: frames)
        for zone in [try #require(result.bottomZone), try #require(result.topZone)] {
            #expect(zone.x >= 0 && zone.y >= 0 && zone.maxX <= 1 + 1e-9 && zone.maxY <= 1 + 1e-9)
            #expect(zone.width >= NormalizedRect.minimumDimension && zone.height >= NormalizedRect.minimumDimension)
        }
    }

    @Test("Box and frame order do not change the result")
    func deterministic() {
        let frames = [
            [line(0.92), line(0.855)], [line(0.915, width: 0.7)], [line(0.75)], [line(0.1), line(0.92)], [line(0.1)],
        ]
        let shuffled = Array(frames.map { Array($0.reversed()) }.reversed())
        #expect(CaptureZoneAutoDetector.detect(frames: frames) == CaptureZoneAutoDetector.detect(frames: shuffled))
    }

    // MARK: - Scan modes

    @Test("The default checks every second without a limit, Light every 10 s and Deep every frame", arguments: [
        (CaptureZoneScanMode.standard, 600.0, 600, 1.0),
        (.standard, 1_440, 1_440, 1),
        (.standard, 7_200, 7_200, 1),
        (.standard, 5, 10, 0.5),
        (.light, 1_440, 144, 10),
        (.light, 7_200, 720, 10),
        (.light, 30, 10, 3),
        (.deep, 1_440, 36_000, 0.04),
        (.deep, 7_200, 180_000, 0.04),
    ])
    func sampleTimes(mode: CaptureZoneScanMode, duration: Double, count: Int, interval: Double) throws {
        let times = mode.sampleTimes(duration: duration, frameRate: 25)
        #expect(times.count == count)
        #expect(mode.decodesSequentially == (mode != .light))
        #expect(zip(times, times.dropFirst()).allSatisfy { abs($1 - $0 - interval) < 1e-6 })
        // The samples cover the whole video and stay inside it.
        #expect(abs(try #require(times.first) - interval / 2) < 1e-6)
        #expect(abs(duration - (try #require(times.last)) - interval / 2) < 1e-6)
    }

    @Test("A video without a usable duration has no sample times", arguments: [0, -5, .nan, .infinity])
    func noSampleTimes(duration: Double) {
        #expect(CaptureZoneScanMode.allCases.allSatisfy { $0.sampleTimes(duration: duration, frameRate: 25).isEmpty })
    }

    /// One frame per sample of a 24-minute episode. Dialogue fills half of every 6 seconds.
    private func episode(
        _ mode: CaptureZoneScanMode, _ extra: (Double) -> [NormalizedTextBox]
    ) -> CaptureZoneDetection {
        let times = mode.sampleTimes(duration: 1_440, frameRate: 24_000.0 / 1_001)
        let frames = times.map { time in
            (time.truncatingRemainder(dividingBy: 6) < 3 ? [line(0.90)] : []) + extra(time)
        }
        return CaptureZoneAutoDetector.detect(frames: frames, times: times)
    }

    @Test("A sign or title card that stays up for a few seconds is not a zone, however dense the scan",
          arguments: [CaptureZoneScanMode.standard, .deep])
    func denseScanIgnoresBriefSign(mode: CaptureZoneScanMode) throws {
        for seconds in [3.0, 8, 25] {
            let result = episode(mode) { (600..<(600 + seconds)).contains($0) ? [line(0.12, width: 0.5)] : [] }
            #expect(result.topZone == nil, "\(seconds) s")
            #expect(abs(Double(result.bottomFrameCount) / Double(result.sampledFrameCount) - 0.5) < 0.01)
        }
        // Two unrelated signs on the same row are still not dialogue.
        #expect(episode(mode) { [300, 900].contains(($0 / 3).rounded(.down) * 3) ? [line(0.12)] : [] }.topZone == nil)
    }

    @Test("A dense scan finds a few short top lines spread over the episode that a Light Scan can miss",
          arguments: [CaptureZoneScanMode.standard, .deep])
    func denseScanFindsRareTopLines(mode: CaptureZoneScanMode) throws {
        // Six lines of 2 seconds each.
        let isTop = { (time: Double) in [101.0, 340, 584, 811, 1_030, 1_291].contains { ($0..<($0 + 2)).contains(time) } }
        let result = episode(mode) { isTop($0) ? [line(0.08, width: 0.5)] : [] }
        let top = try #require(result.topZone)
        #expect(abs(Double(result.topFrameCount) / Double(result.sampledFrameCount) - 12.0 / 1_440) < 0.001)
        #expect(top.y <= 0.055 && top.maxY >= 0.105 + 0.05 && top.maxY < 0.3)
        #expect(episode(.light) { isTop($0) ? [line(0.08, width: 0.5)] : [] }.topZone == nil)
    }

    @Test("Scene text next to dialogue in a few of many frames does not stretch the zone", arguments: CaptureZoneScanMode.allCases)
    func rareNeighborsDoNotStretch(mode: CaptureZoneScanMode) throws {
        let clean = try #require(episode(mode) { _ in [] }.bottomZone)
        let noisy = try #require(episode(mode) { (600..<603).contains($0) ? [line(0.83, width: 0.98), line(0.76)] : [] }.bottomZone)
        #expect(noisy == clean)
        // Real second lines recur, so they still widen it.
        let twoLines = try #require(episode(mode) { Int($0 / 60) % 3 == 0 ? [line(0.80, height: 0.06)] : [] }.bottomZone)
        #expect(twoLines.y < 0.77 && twoLines.y < clean.y)
    }

    @Test("All three scans agree on the zones of one episode")
    func scansAgree() throws {
        let results = CaptureZoneScanMode.allCases.map { mode in
            episode(mode) { time in
                Int(time / 40) % 4 == 0 ? [line(0.08, width: 0.5)] : (600..<603).contains(time) ? [line(0.3)] : []
            }
        }
        let first = try #require(results.first)
        #expect(first.topZone != nil && first.bottomZone != nil)
        #expect(results.allSatisfy { $0.topZone == first.topZone && $0.bottomZone == first.bottomZone })
    }

    // MARK: - Openings and credits

    private func box(_ x: ClosedRange<Double>, _ midY: Double, height: Double = 0.05) -> NormalizedTextBox {
        NormalizedTextBox(x: x.lowerBound, y: midY - height / 2, width: x.upperBound - x.lowerBound, height: height)
    }

    /// Opening from 60 s to 150 s: a romaji lyric on top, its translation at the bottom, a stack of Japanese
    /// credits in between and the fansub's own credit on the left. The longest lyric shows once, for 4 seconds.
    private func opening(_ time: Double, creditX: ClosedRange<Double>, creditTop: Double) -> [NormalizedTextBox] {
        guard (60..<150).contains(time) else { return [] }
        let verse = Int((time - 60) / 5)
        let isLongest = verse == 7
        var boxes = [
            isLongest ? box(0.04...0.80, 0.075) : line(0.075, width: 0.3 + Double(verse % 4) * 0.05),
            isLongest ? box(0.11...0.90, 0.91) : line(0.91, width: 0.35 + Double(verse % 3) * 0.1),
            box(0.04...0.32, 0.80, height: 0.04),
        ]
        boxes += (0..<6).map { box(creditX, creditTop + Double($0) * 0.06, height: 0.045) }
        // Vertical names beside the stack.
        boxes.append(NormalizedTextBox(x: 0.40, y: 0.14, width: 0.03, height: 0.15))
        return boxes
    }

    @Test("Opening lyrics are never clipped, and Japanese credits below them never stretch a zone", arguments: [
        // Beside the center, close to the lyric and 200 px below it, and a centered stack.
        (0.55...0.82, 0.17), (0.55...0.82, 0.27), (0.38...0.62, 0.27),
    ], CaptureZoneScanMode.allCases)
    func openingCredits(credits: (x: ClosedRange<Double>, top: Double), mode: CaptureZoneScanMode) throws {
        let result = episode(mode) { opening($0, creditX: credits.x, creditTop: credits.top) }
        let top = try #require(result.topZone), bottom = try #require(result.bottomZone)
        #expect(top.x < 0.04 && top.maxX > 0.80)
        #expect(top.y <= 0.05 && top.maxY >= 0.10 + 0.05, "The lyric and room for a second line")
        #expect(top.maxY < 0.225, "Not over the credits")
        #expect(bottom.x < 0.11 && bottom.maxX > 0.90 && bottom.maxY >= 0.935)
        #expect(bottom.y > 0.75, "The fansub credit does not pull the zone up")
    }

    @Test("One full-width line widens the zone, because clipping it would lose text")
    func longestLineCounts() throws {
        let zone = try #require(episode(.standard) { (600..<603).contains($0) ? [line(0.905, width: 0.99)] : [] }.bottomZone)
        #expect(zone.x == 0 && zone.maxX == 1)
        let usual = try #require(episode(.standard) { _ in [] }.bottomZone)
        #expect(usual.x <= 0.03 + 1e-9 && usual.maxX >= 0.97 - 1e-9)
    }

    @Test("Credits alone never create a Top Zone, and lyrics set from the left edge do")
    func creditsAreNotSubtitles() throws {
        let credits = episode(.standard) { (60..<150).contains($0) ? [box(0.06...0.34, 0.12), box(0.62...0.88, 0.18)] : [] }
        #expect(credits.topZone == nil)
        let lyrics = episode(.standard) { time in
            (60..<150).contains(time) ? [box(0.04...(Int(time / 5) % 3 == 0 ? 0.62 : 0.34), 0.075)] : []
        }
        let top = try #require(lyrics.topZone)
        #expect(top.x < 0.04 && top.maxY < 0.225)
    }

    @Test("A lyric near the edge wins over centered credits that recur more often")
    func edgeRowWins() throws {
        let result = episode(.standard) { time in
            ((60..<120).contains(time) ? [line(0.075)] : []) + ((60..<150).contains(time) ? [line(0.22, width: 0.2)] : [])
        }
        let top = try #require(result.topZone)
        #expect(top.y <= 0.05 && top.maxY < 0.225)
    }
}
