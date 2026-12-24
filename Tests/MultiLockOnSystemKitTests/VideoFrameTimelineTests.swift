import Foundation
@testable import MultiLockOnSystemKit
import Testing

@Suite("18o Frames of a video")
struct VideoFrameTimelineTests {
    static let rates = [FrameRate(24_000, 1_001), FrameRate(24), FrameRate(25), FrameRate(30_000, 1_001), FrameRate(30)]

    /// 24 seconds at 23.976, 12 at 29.97 and 23.976 again, which is how many anime discs are made.
    static func hybridTimes(roundsToMs: Bool = false) -> [Double] {
        var times: [Double] = [], time = 0.0
        for (count, rate) in [(576, FrameRate.film), (360, FrameRate(30_000, 1_001)), (300, .film)] {
            for frame in 0..<count { times.append(time + Double(frame) / rate.fps) }
            time += Double(count) / rate.fps
        }
        return roundsToMs ? times.map { ($0 * 1_000).rounded() / 1_000 } : times
    }

    static func hybrid(roundsToMs: Bool = false) throws -> VideoFrameTimeline {
        try #require(VideoFrameTimeline(frameStartTimes: hybridTimes(roundsToMs: roundsToMs)))
    }

    /// The frames a player shows a line on: `start <= frame < end`, in the milliseconds players count with and unrounded.
    static func visibleFrames(_ start: Int, _ end: Int, in timeline: VideoFrameTimeline, around range: FrameRange) -> [Int] {
        let near = max(0, range.start - 4)...timeline.clamp(range.end + 4)
        let exact = near.filter {
            let ms = timeline.startTime(ofFrame: $0) * 1_000
            return Double(start * 10) <= ms + 0.000_001 && ms + 0.000_001 < Double(end * 10)
        }
        let rounded = near.filter {
            let ms = Int((timeline.startTime(ofFrame: $0) * 1_000).rounded())
            return start * 10 <= ms && ms < end * 10
        }
        #expect(exact == rounded, "A player that rounds shows the same frames")
        return exact
    }

    // MARK: - Dragged edges

    @Test("A dragged edge stops only between two frames, inside its limits, and leaves the line a frame")
    func dragsEdges() throws {
        for timeline in [VideoFrameTimeline(rate: FrameRate(25)), try Self.hybrid(), VideoFrameTimeline()] {
            let starts = Set((0..<700).map(timeline.startMs)), ends = Set((0..<700).map(timeline.endMs))
            for ms in stride(from: 0, through: 24_000, by: 137) {
                let start = try #require(timeline.draggedStart(toMs: ms, floorMs: 2_001, endMs: 20_003))
                let end = try #require(timeline.draggedEnd(toMs: ms, startMs: 2_001, ceilingMs: 20_003))
                #expect(starts.contains(start) && start >= 2_001 && start < 20_003 - 30)
                #expect(ends.contains(end) && end <= 20_003 && end > 2_001 + 30)
                if (2_100...19_900).contains(ms) { #expect(abs(start - ms) <= 21 && abs(end - ms) <= 21, "\(ms): \(start), \(end)") }
            }
            #expect(timeline.draggedStart(toMs: 5_000, floorMs: 5_001, endMs: 5_010) == nil && timeline.draggedEnd(toMs: 5_000, startMs: 5_001, ceilingMs: 5_010) == nil)
        }
        let timeline = VideoFrameTimeline(rate: FrameRate(25))
        #expect(timeline.draggedStart(toMs: 1_219, floorMs: 0, endMs: 1_900) == 1_200 && timeline.draggedStart(toMs: 1_221, floorMs: 0, endMs: 1_900) == 1_240)
        #expect(timeline.draggedEnd(toMs: 1_219, startMs: 1_000, ceilingMs: 2_000) == 1_200 && timeline.draggedEnd(toMs: 1_221, startMs: 1_000, ceilingMs: 2_000) == 1_240)
        #expect(timeline.draggedEnd(toMs: 0, startMs: 1_000, ceilingMs: 2_000) == 1_040, "One frame is left")
    }

    // MARK: - Constant rates

    @Test("A constant rate is exact on every frame, also hours in", arguments: rates)
    func constant(rate: FrameRate) {
        let timeline = VideoFrameTimeline(rate: rate, duration: 1_420)
        for frame in Array(0...300) + Array(34_000...34_200) + [250_000] {
            let start = Double(frame * rate.denominator) / Double(rate.numerator)
            #expect(timeline.startTime(ofFrame: frame) == start)
            #expect(timeline.endTime(ofFrame: frame) == timeline.startTime(ofFrame: frame + 1))
            #expect(timeline.frameIndex(at: start) == frame && timeline.frameIndex(at: start + 0.02) == frame)
            #expect(timeline.frameIndex(atMs: timeline.startMs(ofFrame: frame)) == frame, "Whole milliseconds keep their frame")
            #expect(timeline.frameIndex(at: start - 0.002) == max(0, frame - 1))
        }
        #expect(!timeline.isExact && !timeline.isVariable && timeline.label == "\(rate.label) CFR")
        #expect(timeline.frameCount == Int((1_420 * rate.fps).rounded(.up)))
    }

    @Test("Rounded rates find their fraction, and nonsense is 23.976", arguments: [
        (23.976, FrameRate(24_000, 1_001), "23.976"), (23.98, .film, "23.976"), (24, FrameRate(24), "24"), (25, FrameRate(25), "25"),
        (29.97, FrameRate(30_000, 1_001), "29.97"), (30, FrameRate(30), "30"), (59.94, FrameRate(60_000, 1_001), "59.94"),
        (60, FrameRate(60), "60"), (12.5, FrameRate(12_500, 1_000), "12.5"), (0, .film, "23.976"), (.nan, .film, "23.976"), (-24, .film, "23.976"),
    ] as [(Double, FrameRate, String)])
    func nominal(fps: Double, rate: FrameRate, label: String) {
        #expect(FrameRate(nominal: fps) == rate && FrameRate(nominal: fps).label == label)
    }

    @Test("Without a video there are 23.976 frames per second and no last one")
    func offline() {
        let timeline = VideoFrameTimeline()
        #expect(timeline.rate == .film && timeline.frameCount == nil && timeline.endTime == nil)
        #expect(timeline.startMs(ofFrame: 24) == 1_001 && timeline.startMs(ofFrame: -5) == 0)
        #expect(timeline.frameIndex(at: -3) == 0 && timeline.frameIndex(at: .nan) == 0)
    }

    // MARK: - Variable rates

    @Test("A table of times knows every frame of a hybrid video", arguments: [false, true])
    func variable(roundsToMs: Bool) throws {
        let times = Self.hybridTimes(roundsToMs: roundsToMs), timeline = try Self.hybrid(roundsToMs: roundsToMs)
        #expect(timeline.isExact && timeline.isVariable && timeline.frameCount == times.count)
        #expect(timeline.label == "23.976 VFR")
        for frame in times.indices {
            #expect(timeline.startTime(ofFrame: frame) == times[frame])
            #expect(timeline.frameIndex(at: times[frame]) == frame && timeline.frameIndex(atMs: timeline.startMs(ofFrame: frame)) == frame)
            #expect(timeline.frameIndex(at: times[frame] + 0.03) == frame)
            if frame < times.count - 1 { #expect(timeline.endTime(ofFrame: frame) == times[frame + 1]) }
        }
        let end = try #require(timeline.endTime)
        #expect(abs(end - times[times.count - 1] - 1 / FrameRate.film.fps) < 0.001, "The last frame lasts as long as most")
        #expect(timeline.endTime(ofFrame: times.count - 1) == end && timeline.frameIndex(at: 9_999) == times.count - 1)
        #expect(timeline.startTime(ofFrame: 9_999) == times[times.count - 1])
    }

    @Test("Whole milliseconds of Matroska are no variable rate", arguments: rates)
    func roundedConstant(rate: FrameRate) throws {
        let times = (0..<500).map { (Double($0) / rate.fps * 1_000).rounded() / 1_000 }
        let timeline = try #require(VideoFrameTimeline(frameStartTimes: times, lastFrameEndTime: 500 / rate.fps))
        #expect(!timeline.isVariable && timeline.rate == rate && timeline.endTime == 500 / rate.fps)
    }

    @Test("A table needs times in ascending order")
    func rejects() {
        #expect(VideoFrameTimeline(frameStartTimes: []) == nil)
        #expect(VideoFrameTimeline(frameStartTimes: [0, 0.04, 0.04]) == nil)
        #expect(VideoFrameTimeline(frameStartTimes: [0, 0.08, 0.04]) == nil)
        #expect(VideoFrameTimeline(frameStartTimes: [0, .nan]) == nil)
        #expect(VideoFrameTimeline(frameStartTimes: [0, 0.04], lastFrameEndTime: 0.01)?.endTime == 0.08, "An end before the last frame is wrong")
    }

    // MARK: - Ranges

    @Test("Both ends of a range are shown, and ranges next to each other meet")
    func inclusive() throws {
        for timeline in [VideoFrameTimeline(), try Self.hybrid()] {
            #expect(timeline.endTime(ofFrame: 100) == timeline.startTime(ofFrame: 101))
            #expect(timeline.endMs(ofFrame: 100) - timeline.startMs(ofFrame: 100) == 42)
            #expect(timeline.endMs(ofFrame: 150) == timeline.startMs(ofFrame: 151), "No gap and no overlap")
            let first = timeline.timing(of: FrameRange(start: 100, end: 150)), second = timeline.timing(of: FrameRange(start: 151, end: 200))
            #expect(first.end?.ms == second.start?.ms)
            #expect(try #require(first.end).centiseconds <= #require(second.start).centiseconds)
        }
    }

    @Test("Labels count both ends")
    func labels() {
        let range = FrameRange(start: 2_001, end: 2_064)
        #expect(range.label == "F 2001 → 2064 · 64f" && range.countLabel == "64f" && FrameRange.label(2_001) == "F 2001")
        #expect(range.spokenLabel == "Frame 2001 to 2064, 64 frames")
        #expect(FrameRange(start: 100, end: 100).label == "F 100 → 100 · 1f")
        #expect(FrameRange(start: 100, end: 90) == FrameRange(start: 100, end: 100) && FrameRange(start: -4, end: -9).label == "F 0 → 0 · 1f")
        #expect(FrameRange(start: 7, end: 7).spokenLabel == "Frame 7 to 7, 1 frame")
    }

    @Test("Snapping goes inward: the start up, the end down, and never below one frame")
    func snaps() throws {
        for timeline in [VideoFrameTimeline(rate: FrameRate(25)), try #require(VideoFrameTimeline(frameStartTimes: (0..<500).map { Double($0) / 25 }))] {
            // Frame 25 starts at 1.000 and frame 26 at 1.040.
            #expect(timeline.snapRange(startMs: 1_000, endMs: 2_000) == FrameRange(start: 25, end: 49))
            #expect(timeline.snapRange(startMs: 1_001, endMs: 2_039) == FrameRange(start: 26, end: 49))
            #expect(timeline.snapRange(startMs: 999, endMs: 2_040) == FrameRange(start: 25, end: 50))
            #expect(timeline.snapRange(startTime: 1.000_4, endTime: 1.999_6) == FrameRange(start: 25, end: 49), "Half a millisecond is rounding")
            #expect(timeline.snapRange(startMs: 1_010, endMs: 1_030) == FrameRange(start: 26, end: 26), "Shorter than a frame")
            #expect(timeline.snapRange(startMs: 1_000, endMs: 1_000) == FrameRange(start: 25, end: 25))
            #expect(timeline.snapRange(startMs: 0, endMs: 10) == FrameRange(start: 0, end: 0))
        }
    }

    @Test("Snapping twice changes nothing, on any frame of any rate")
    func snapsOnce() throws {
        let timelines = Self.rates.map { VideoFrameTimeline(rate: $0) } + [try Self.hybrid(), try Self.hybrid(roundsToMs: true)]
        for timeline in timelines {
            for start in 0..<900 {
                let range = FrameRange(start: start, end: start + start % 90)
                #expect(timeline.snapRange(startMs: timeline.startMs(ofFrame: range.start), endMs: timeline.endMs(ofFrame: range.end)) == range)
            }
        }
    }

    @Test("A snapped line never starts before it did or ends after it did")
    func neverBleeds() throws {
        for timeline in [VideoFrameTimeline(), try Self.hybrid()] {
            for start in stride(from: 500, to: 40_000, by: 37) {
                let end = start + 700 + start % 613, range = timeline.snapRange(startMs: start, endMs: end)
                #expect(timeline.startMs(ofFrame: range.start) >= start - 1 && timeline.endMs(ofFrame: range.end) <= end + 1)
                #expect(timeline.startMs(ofFrame: range.start) - start <= 42 && end - timeline.endMs(ofFrame: range.end) <= 42)
            }
        }
    }

    // MARK: - Centiseconds

    @Test("In `.ass`, a line is on its own frames and no other, for 500 frames in a row", arguments: 0...3)
    func centiseconds(kind: Int) throws {
        let timeline = switch kind {
        case 0: VideoFrameTimeline(rate: .film)
        case 1: try Self.hybrid()
        case 2: try Self.hybrid(roundsToMs: true)
        default: VideoFrameTimeline(rate: FrameRate(60_000, 1_001))
        }
        // The hybrid ones cross from 23.976 to 29.97 at frame 576.
        for frame in 300..<800 {
            for length in [1, 2, 64] {
                let range = FrameRange(start: frame, end: frame + length - 1)
                let start = timeline.assStartCentiseconds(ofFrame: range.start), end = timeline.assEndCentiseconds(ofFrame: range.end)
                #expect(Self.visibleFrames(start, end, in: timeline, around: range) == Array(range.start...range.end))
                #expect(timeline.assEndCentiseconds(ofFrame: frame) <= timeline.assStartCentiseconds(ofFrame: frame + 1), "Lines side by side never overlap")
            }
        }
    }

    @Test("The edges are half-way between two frames")
    func halfway() {
        let timeline = VideoFrameTimeline(rate: FrameRate(25))
        #expect(timeline.assStartCentiseconds(ofFrame: 0) == 0)
        // Frames 1 and 2 are at 0.04 and 0.08.
        #expect(timeline.assStartCentiseconds(ofFrame: 1) == 2 && timeline.assStartCentiseconds(ofFrame: 2) == 6)
        #expect(timeline.assEndCentiseconds(ofFrame: 0) == 2 && timeline.assEndCentiseconds(ofFrame: 1) == 6)
        let film = VideoFrameTimeline()
        // Frames 99, 100 and 101 are at 4.129, 4.171 and 4.213.
        #expect(film.assStartCentiseconds(ofFrame: 100) == 415 && film.assEndCentiseconds(ofFrame: 100) == 419)
    }

    @Test("Above 100 frames per second, no frame of a line is lost")
    func fast() {
        let timeline = VideoFrameTimeline(rate: FrameRate(120))
        for frame in 0..<500 {
            let range = FrameRange(start: frame, end: frame + 11), start = timeline.assStartCentiseconds(ofFrame: range.start)
            let shown = Self.visibleFrames(start, timeline.assEndCentiseconds(ofFrame: range.end), in: timeline, around: range)
            #expect(Set(shown).isSuperset(of: range.start...range.end) && shown.count <= range.count + 2)
        }
    }

    // MARK: - Export

    private func export(_ cues: [ExportableSubtitleCue], offset: Int = 0) -> [[Int]] {
        var options = SubtitleExportOptions()
        options.assStyle.globalTimingOffsetMs = offset
        let lines = ASSExporter.render(cues, options: options).split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
        return lines.map { line -> [Int] in
            let fields = line.split(separator: ",")
            return [fields[1], fields[2]].map { (SubtitleTime.parse(String($0)) ?? -10) / 10 }
        }
    }

    @Test("The exported file shows every line on its frames")
    func exports() throws {
        for timeline in [VideoFrameTimeline(), try Self.hybrid()] {
            let ranges = (0..<120).map { FrameRange(start: 480 + $0 * 4, end: 483 + $0 * 4 - $0 % 3) }
            let cues = ranges.enumerated().map { index, range in
                ExportableSubtitleCue(
                    index: index + 1, startMs: timeline.startMs(ofFrame: range.start), endMs: timeline.endMs(ofFrame: range.end),
                    text: "Line \(index)", frameTiming: timeline.timing(of: range)
                )
            }
            for (range, times) in zip(ranges, export(cues)) {
                #expect(Self.visibleFrames(times[0], times[1], in: timeline, around: range) == Array(range.start...range.end))
            }
            #expect(SRTExporter.render(cues).contains(SRTExporter.formatTimestamp(cues[0].startMs)), "`.srt` has the exact milliseconds")
        }
    }

    @Test("A line without the mark, or with one for other times, is rounded as before")
    func untagged() {
        func cue(_ timing: FrameTiming?) -> ExportableSubtitleCue {
            ExportableSubtitleCue(index: 1, startMs: 4_171, endMs: 6_256, text: "Line", frameTiming: timing)
        }
        let mark = VideoFrameTimeline().timing(of: FrameRange(start: 100, end: 149))
        #expect(mark.start?.ms == 4_171 && mark.end?.ms == 6_256)
        #expect(export([cue(nil)]) == [[417, 626]] && export([cue(mark)]) == [[415, 623]])
        var moved = cue(mark)
        moved.endMs = 7_000
        #expect(export([moved]) == [[415, 700]], "Only the edge that moved loses its mark")
        moved.startMs = 4_200
        #expect(export([moved]) == [[420, 700]])
        #expect(export([cue(mark)], offset: 1_000) == [[515, 723]] && export([cue(nil)], offset: 1_000) == [[517, 726]])
    }

    @Test("The mark is saved as text, and in archives only when there is one")
    func saves() throws {
        let mark = VideoFrameTimeline().timing(of: FrameRange(start: 100, end: 149))
        #expect(mark.rawValue == "4171:415|6256:623" && FrameTiming(rawValue: mark.rawValue) == mark)
        let half = FrameTiming(start: nil, end: mark.end)
        #expect(half.rawValue == "|6256:623" && FrameTiming(rawValue: half.rawValue) == half)
        #expect(FrameTiming(rawValue: "") == nil && FrameTiming(rawValue: "|") == nil && FrameTiming(rawValue: "soon") == nil)
        #expect(FrameTiming(start: nil, end: nil).rawValue.isEmpty)

        let plain = ArchivedSubtitleCue(jobUID: UUID(), index: 1, startMs: 0, endMs: 900, editedText: "Line")
        #expect(try !String(decoding: JSONEncoder().encode(plain), as: UTF8.self).contains("frameTiming"))
        var marked = plain
        marked.frameTiming = mark
        #expect(try JSONDecoder().decode(ArchivedSubtitleCue.self, from: JSONEncoder().encode(marked)) == marked)
        let checkpoint = CheckpointCueSnapshot(index: 1, startMs: 4_171, endMs: 6_256, text: "Line", frameTiming: mark)
        #expect(try JSONDecoder().decode(CheckpointCueSnapshot.self, from: JSONEncoder().encode(checkpoint)) == checkpoint)
        #expect(checkpoint.hasSameState(as: CheckpointCueSnapshot(id: checkpoint.id, index: 1, startMs: 4_171, endMs: 6_256, text: "Line")))
    }

    @Test("Time or Frames is saved, and a store for tests stays on Time")
    func display() throws {
        let name = "mls-18o-\(UUID().uuidString)", store = try #require(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        #expect(STTCompareTimingDisplay.load(from: store) == .time && STTCompareTimingDisplay.load(from: nil) == .time)
        STTCompareTimingDisplay.frames.save(to: store)
        #expect(STTCompareTimingDisplay.load(from: store) == .frames)
        STTCompareTimingDisplay.time.save(to: nil)
        #expect(STTCompareTimingDisplay.load(from: store) == .frames)
        store.set("fields", forKey: STTCompareTimingDisplay.defaultsKey)
        #expect(STTCompareTimingDisplay.load(from: store) == .time)
        #expect(STTCompareTimingDisplay.allCases.map(\.title) == ["Time", "Frames"])
    }
}

@Suite("18o Reading frames with ffprobe")
struct VideoFrameTimelineLoaderTests {
    /// Packets in the order of decoding, with a B-frame pattern: I P B B P B B.
    static func packets(_ times: [Double], start: Double = 0) -> Data {
        var order: [Int] = [0]
        for group in stride(from: 1, to: times.count, by: 3) {
            let frames = Array(group..<min(group + 3, times.count))
            order += [frames.last ?? group] + frames.dropLast()
        }
        return Data(order.enumerated().map { position, frame in
            let duration = frame + 1 < times.count ? times[frame + 1] - times[frame] : 0.041
            return String(format: "%.6f,%.6f,%.6f\n", times[frame] + start, times[position] + start - 0.08, duration)
        }.joined().utf8)
    }

    @Test("The command reads packets and decodes nothing")
    func command() {
        #expect(VideoFrameTimelineLoader.packetArguments(for: "/a b.mkv") == [
            "-v", "error", "-select_streams", "v:0", "-show_entries", "packet=pts_time,dts_time,duration_time", "-of", "csv=p=0", "/a b.mkv",
        ])
    }

    @Test("B-frames are put in order, and a hybrid video keeps both of its rates")
    func order() throws {
        let times = VideoFrameTimelineTests.hybridTimes(roundsToMs: true)
        let timeline = try #require(VideoFrameTimelineLoader.parse(packets: Self.packets(times)))
        #expect(timeline.frameCount == times.count && timeline.isVariable && timeline.label == "23.976 VFR")
        for (frame, time) in times.enumerated() { #expect(abs(timeline.startTime(ofFrame: frame) - time) < 0.000_001) }
        #expect(abs(try #require(timeline.endTime) - times[times.count - 1] - 0.041) < 0.000_001, "The end comes from the last packet")
    }

    @Test("Missing, doubled and broken times do no harm")
    func broken() throws {
        let text = "0.000000,-0.080000,0.040000\nN/A,0.040000,N/A\r\n0.120000,N/A,0.040000\n\n0.080000,0.040000,0.040000,extra\n"
            + "0.080000,0.080000,0.040000\nN/A,N/A,N/A\nnonsense\n0.160000,0.120000,N/A\n"
        let timeline = try #require(VideoFrameTimelineLoader.parse(packets: Data(text.utf8)))
        #expect((0..<5).map(timeline.startMs(ofFrame:)) == [0, 40, 80, 120, 160] && timeline.frameCount == 5)
        #expect(timeline.endMs(ofFrame: 4) == 200, "Without a duration, the last frame lasts as long as most")
        let clock = VideoFrameTimelineLoader.Clock(duration: 0.19)
        #expect(VideoFrameTimelineLoader.parse(packets: Data(text.utf8), clock: clock)?.endMs(ofFrame: 4) == 190, "The file ends there")
        let sound = VideoFrameTimelineLoader.Clock(duration: 9)
        #expect(VideoFrameTimelineLoader.parse(packets: Data(text.utf8), clock: sound)?.endMs(ofFrame: 4) == 200, "The sound goes on")
        #expect(VideoFrameTimelineLoader.parse(packets: Data()) == nil && VideoFrameTimelineLoader.parse(packets: Data("0.0,0.0,0.04".utf8)) == nil)
        let restarted = "10.0,10.0,0.04\n10.04,10.04,0.04\n0.0,0.0,0.04\n0.04,0.04,0.04\n"
        #expect(VideoFrameTimelineLoader.parse(packets: Data(restarted.utf8)) == nil, "The clock of a DVD that starts again")
    }

    @Test("Time counts from the start of the file, and the player from the first picture")
    func clock() throws {
        let json = #"{"streams":[{"start_time":"1.483333"}],"format":{"start_time":"1.460000","duration":"2.023333"}}"#
        let clock = VideoFrameTimelineLoader.parseClock(Data(json.utf8))
        #expect(clock == .init(start: 1.46, videoStart: 1.483333, duration: 2.023333))
        #expect(VideoFrameTimelineLoader.parseClock(Data("{}".utf8)) == .init() && VideoFrameTimelineLoader.parseClock(Data()) == .init())
        let times = (0..<48).map { Double($0) / 24 }
        let timeline = try #require(VideoFrameTimelineLoader.parse(packets: Self.packets(times, start: 1.483333), clock: clock))
        #expect(timeline.startMs(ofFrame: 0) == 23 && timeline.startMs(ofFrame: 24) == 1_023)
        #expect(timeline.playerMs(forMs: 1_023) == 1_000 && timeline.frameIndex(atPlayerMs: 1_000) == 24 && timeline.playerMs(forMs: 3) == 0)
        // Two frames that an edit list cuts off.
        let cut = VideoFrameTimelineLoader.Clock(start: 0, videoStart: 0)
        let trimmed = try #require(VideoFrameTimelineLoader.parse(packets: Self.packets(times, start: -2.0 / 24), clock: cut))
        #expect(trimmed.frameCount == 46 && trimmed.startMs(ofFrame: 0) == 0)
    }

    /// Counts how often ffprobe would run.
    private actor Calls {
        var count = 0
        func add() { count += 1 }
    }

    @Test("A file is read once, again when it changes, and never when it is not there")
    func caches() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "mls-18o-\(UUID().uuidString).mkv")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("one".utf8).write(to: url)
        let calls = Calls(), packets = Self.packets((0..<100).map { Double($0) / 25 })
        let loader = VideoFrameTimelineLoader { _, arguments in
            await calls.add()
            return arguments.contains("json") ? Data("{}".utf8) : packets
        }
        let first = try await loader.timeline(forVideoAt: url.path, ffprobePath: "ffprobe")
        #expect(first?.label == "25 CFR" && first?.isExact == true)
        let folder = url.deletingLastPathComponent().path
        let again = try await loader.timeline(forVideoAt: "\(folder)/./\(url.lastPathComponent)", ffprobePath: "ffprobe")
        #expect(again == first)
        #expect(await calls.count == 2, "One look at the start of the file and one at its packets")
        try Data("changed".utf8).write(to: url)
        _ = try await loader.timeline(forVideoAt: url.path, ffprobePath: "ffprobe")
        #expect(await calls.count == 4)
        #expect(try await loader.timeline(forVideoAt: "/Volumes/Away/Sample Show - 01.mkv", ffprobePath: "ffprobe") == nil)
        #expect(await calls.count == 4)
    }

    @Test("When ffprobe fails there are no exact frames, and a cancelled read says so")
    func fails() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "mls-18o-\(UUID().uuidString).mkv")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("one".utf8).write(to: url)
        #expect(try await VideoFrameTimelineLoader().timeline(forVideoAt: url.path, ffprobePath: "/usr/bin/false") == nil)
        #expect(try await VideoFrameTimelineLoader().timeline(forVideoAt: url.path, ffprobePath: "/nowhere/ffprobe") == nil)
        let slow = VideoFrameTimelineLoader { _, _ in
            try await Task.sleep(for: .seconds(60))
            return Data()
        }
        let task = Task { try await slow.timeline(forVideoAt: url.path, ffprobePath: "ffprobe") }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
