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

    @Test("Standard samples every 10 s up to 120 frames, and Full samples every second", arguments: [
        (CaptureZoneScanMode.standard, 600.0, 60, 10.0),
        (.standard, 1_200, 120, 10),
        (.standard, 1_440, 120, 12),
        (.standard, 7_200, 120, 60),
        (.standard, 30, 10, 3),
        (.full, 1_440, 1_440, 1),
        (.full, 7_200, 7_200, 1),
        (.full, 5, 10, 0.5),
    ])
    func sampleTimes(mode: CaptureZoneScanMode, duration: Double, count: Int, interval: Double) throws {
        let times = mode.sampleTimes(duration: duration)
        #expect(times.count == count)
        #expect(zip(times, times.dropFirst()).allSatisfy { abs($1 - $0 - interval) < 1e-6 })
        // The samples cover the whole video and stay inside it.
        #expect(abs(try #require(times.first) - interval / 2) < 1e-6)
        #expect(abs(duration - (try #require(times.last)) - interval / 2) < 1e-6)
    }

    @Test("A video without a usable duration has no sample times", arguments: [0, -5, .nan, .infinity])
    func noSampleTimes(duration: Double) {
        #expect(CaptureZoneScanMode.allCases.allSatisfy { $0.sampleTimes(duration: duration).isEmpty })
    }

    /// One frame per sample of a 24-minute episode. Dialogue fills half of every 6 seconds.
    private func episode(
        _ mode: CaptureZoneScanMode, _ extra: (Double) -> [NormalizedTextBox]
    ) -> CaptureZoneDetection {
        let times = mode.sampleTimes(duration: 1_440)
        let frames = times.map { time in
            (time.truncatingRemainder(dividingBy: 6) < 3 ? [line(0.90)] : []) + extra(time)
        }
        return CaptureZoneAutoDetector.detect(frames: frames, times: times)
    }

    @Test("A Full Scan ignores a sign or title card that stays up for a few seconds")
    func fullScanIgnoresBriefSign() throws {
        for seconds in [3.0, 8, 25] {
            let result = episode(.full) { (600..<(600 + seconds)).contains($0) ? [line(0.12, width: 0.5)] : [] }
            #expect(result.topZone == nil, "\(seconds) s")
            #expect(result.bottomFrameCount == 720)
        }
        // Two unrelated signs on the same row are still not dialogue.
        #expect(episode(.full) { [300, 900].contains(($0 / 3).rounded(.down) * 3) ? [line(0.12)] : [] }.topZone == nil)
    }

    @Test("A Full Scan finds a few short top lines spread over the episode that a Standard Scan can miss")
    func fullScanFindsRareTopLines() throws {
        // Six lines of 2 seconds each.
        let isTop = { (time: Double) in [101.0, 340, 584, 811, 1_030, 1_291].contains { ($0..<($0 + 2)).contains(time) } }
        let result = episode(.full) { isTop($0) ? [line(0.08, width: 0.5)] : [] }
        let top = try #require(result.topZone)
        #expect(result.topFrameCount == 12 && result.sampledFrameCount == 1_440)
        #expect(top.y <= 0.055 && top.maxY >= 0.105 + 0.05 && top.maxY < 0.3)
        #expect(episode(.standard) { isTop($0) ? [line(0.08, width: 0.5)] : [] }.topZone == nil)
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
}
