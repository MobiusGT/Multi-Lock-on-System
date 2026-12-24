import Foundation

/// 18o: reads the time of every frame with ffprobe, without decoding any of them, and keeps the result until the file changes.
public actor VideoFrameTimelineLoader {
    /// Reads one file with one list of arguments and returns what ffprobe prints.
    public typealias Runner = @Sendable (_ executable: String, _ arguments: [String]) async throws -> Data

    private struct Key: Hashable {
        var path: String
        var size: Int
        var modified: Date
    }

    private let run: Runner
    private var timelines: [Key: VideoFrameTimeline] = [:]
    /// The oldest first.
    private var order: [Key] = []
    /// Enough for a season, at some 300 KB for an episode.
    private let capacity = 24

    /// Demuxing an episode from a disk takes a few seconds. A slow server gets longer, but not forever.
    private static let timeout: TimeInterval = 180

    public init() {
        run = { executable, arguments in
            let output = try await LocalProcessBox().run(executable: executable, arguments: arguments, timeout: Self.timeout)
            guard output.status == 0 else { throw FFprobeError.processFailed(output.status) }
            return output.stdout
        }
    }

    init(run: @escaping Runner) { self.run = run }

    /// The frames of a video, or nil when the file is not there or ffprobe cannot read it. The caller then counts with a
    /// constant rate. Cancelling the task stops ffprobe.
    public func timeline(forVideoAt path: String, ffprobePath: String) async throws -> VideoFrameTimeline? {
        guard let key = Self.key(for: path) else { return nil }
        if let known = timelines[key] { return known }
        do {
            let clock = Self.parseClock(try await run(ffprobePath, Self.clockArguments(for: key.path)))
            let packets = try await run(ffprobePath, Self.packetArguments(for: key.path))
            guard let timeline = Self.parse(packets: packets, clock: clock) else { return nil }
            remember(timeline, for: key)
            return timeline
        } catch {
            try Task.checkCancellation()
            if error is CancellationError { throw error }
            return nil
        }
    }

    private func remember(_ timeline: VideoFrameTimeline, for key: Key) {
        // An older state of the same file is of no use.
        order.removeAll { $0.path == key.path }
        timelines = timelines.filter { $0.key.path != key.path }
        order.append(key)
        timelines[key] = timeline
        if order.count > capacity { timelines[order.removeFirst()] = nil }
    }

    private static func key(for path: String) -> Key? {
        let path = URL(fileURLWithPath: path).standardizedFileURL.path
        guard let facts = try? FileManager.default.attributesOfItem(atPath: path), facts[.type] as? FileAttributeType == .typeRegular,
              let size = facts[.size] as? Int, let modified = facts[.modificationDate] as? Date else { return nil }
        return Key(path: path, size: size, modified: modified)
    }

    // MARK: - ffprobe

    static func packetArguments(for path: String) -> [String] {
        ["-v", "error", "-select_streams", "v:0", "-show_entries", "packet=pts_time,dts_time,duration_time", "-of", "csv=p=0", path]
    }

    static func clockArguments(for path: String) -> [String] {
        ["-v", "error", "-select_streams", "v:0", "-show_entries", "format=start_time,duration:stream=start_time", "-of", "json", path]
    }

    /// Where the file and its video start, and how long the file is.
    struct Clock: Equatable, Sendable {
        var start = 0.0
        var videoStart: Double?
        var duration: Double?
    }

    static func parseClock(_ json: Data) -> Clock {
        struct Entry: Decodable { var start_time: String?, duration: String? }
        struct Root: Decodable { var streams: [Entry]?, format: Entry? }
        let root = try? JSONDecoder().decode(Root.self, from: json)
        return Clock(
            start: number(root?.format?.start_time) ?? 0, videoStart: number(root?.streams?.first?.start_time),
            duration: number(root?.format?.duration)
        )
    }

    /// Packets come in the order of decoding, so B-frames are out of order. Some have no `pts` or no `dts`, and then the other
    /// one has to do. Nil when nothing useful is left, or when the clock of the file starts again in the middle.
    static func parse(packets: Data, clock: Clock = Clock()) -> VideoFrameTimeline? {
        var frames: [(time: Double, duration: Double?)] = []
        var latest = -Double.infinity
        for line in packets.split(whereSeparator: { $0 == UInt8(ascii: "\n") || $0 == UInt8(ascii: "\r") }) {
            let fields = line.split(separator: UInt8(ascii: ","), maxSplits: 3, omittingEmptySubsequences: false)
                .map { number(String(decoding: $0, as: UTF8.self)) }
            guard let time = fields[0] ?? (fields.count > 1 ? fields[1] : nil) else { continue }
            // DVD video can count from zero again. No order of frames comes out of that.
            guard time > latest - 5 else { return nil }
            latest = max(latest, time)
            frames.append((time - clock.start, fields.count > 2 ? fields[2] : nil))
        }
        frames.sort { $0.time < $1.time }
        let videoStart = clock.videoStart.map { $0 - clock.start }
        // Frames that an MP4 edit list cuts off have a time, but nobody sees them.
        if let videoStart { frames.removeAll { $0.time < videoStart - 0.001 } }

        var times: [Double] = [], lastDuration: Double?
        times.reserveCapacity(frames.count)
        for frame in frames where times.last.map({ frame.time - $0 >= 0.001 - 0.000_001 }) ?? true {
            times.append(frame.time)
            lastDuration = frame.duration
        }
        // One picture is a cover, not a video.
        guard times.count > 1, let last = times.last else { return nil }
        var end = lastDuration.flatMap { $0 > 0 ? last + $0 : nil }
        if end == nil, let duration = clock.duration {
            // The sound can be longer than the picture.
            let step = (last - times[0]) / Double(times.count - 1)
            if duration > last, duration - last <= step * 2 { end = duration }
        }
        return VideoFrameTimeline(frameStartTimes: times, lastFrameEndTime: end, playerOffset: videoStart)
    }

    private static func number(_ text: String?) -> Double? {
        text.flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }.flatMap { $0.isFinite ? $0 : nil }
    }
}
