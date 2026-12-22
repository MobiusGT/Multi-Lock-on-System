import Foundation

/// Parsed audio stream metadata from `ffprobe -print_format json -show_streams`.
public struct AudioTrackInfo: Identifiable, Hashable, Codable, Sendable {
    /// Absolute container stream index (`stream.index`).
    public var streamIndex: Int
    /// Zero-based audio stream ordinal used by `ffmpeg -map 0:a:<audioIndex>`.
    public var audioIndex: Int
    public var codecName: String
    public var languageCode: String?
    public var title: String?
    public var channels: Int
    public var channelLayout: String?
    public var isDefault: Bool
    public var isCommentary: Bool

    public var id: Int { audioIndex }

    /// Without the title and codec, for controls with little room.
    public var shortLabel: String { "Track \(audioIndex + 1) — \(Self.languageLabel(languageCode))" }

    private static func languageLabel(_ code: String?) -> String {
        guard let code, !code.isEmpty else { return "Undetermined" }
        let readable = ISO639Language.displayName(for: code)
        return readable == code.uppercased() ? code : "\(readable) (\(code))"
    }

    public var displayLabel: String {
        let langPart = Self.languageLabel(languageCode)

        var details: [String] = []
        if let title, !title.isEmpty {
            details.append(title)
        }
        let codecUpper = codecName.uppercased()
        let chPart: String
        switch channels {
        case 1: chPart = "1.0"
        case 2: chPart = "2.0"
        case 6: chPart = "5.1"
        case 8: chPart = "7.1"
        default: chPart = "\(channels)ch"
        }
        details.append("\(codecUpper) \(chPart)")

        return "Track \(audioIndex + 1) — \(langPart), \(details.joined(separator: ", "))"
    }

    public init(
        streamIndex: Int,
        audioIndex: Int,
        codecName: String,
        languageCode: String? = nil,
        title: String? = nil,
        channels: Int = 2,
        channelLayout: String? = nil,
        isDefault: Bool = false,
        isCommentary: Bool = false
    ) {
        self.streamIndex = streamIndex
        self.audioIndex = audioIndex
        self.codecName = codecName
        self.languageCode = languageCode
        self.title = title
        self.channels = channels
        self.channelLayout = channelLayout
        self.isDefault = isDefault
        self.isCommentary = isCommentary
    }
}

/// Classification of an embedded container subtitle stream probed by `ffprobe`.
public enum SubtitleTrackKind: String, CaseIterable, Codable, Sendable {
    case textSoftsub = "text_softsub"
    case bitmapPGS = "bitmap_pgs"
    case bitmapVobSub = "bitmap_vobsub"
    case other = "other"

    public static func classify(codecName: String) -> SubtitleTrackKind {
        switch codecName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "hdmv_pgs_subtitle", "pgssub":
            .bitmapPGS
        case "dvd_subtitle", "dvdsub", "vobsub":
            .bitmapVobSub
        case "ass", "ssa", "subrip", "srt", "webvtt", "mov_text", "tx3g", "text":
            .textSoftsub
        default:
            .other
        }
    }

    public var isBitmap: Bool {
        self == .bitmapPGS || self == .bitmapVobSub
    }

    public var isTextSoftsub: Bool {
        self == .textSoftsub
    }
}

/// Parsed embedded subtitle stream metadata from `ffprobe -print_format json -show_streams`.
public struct SubtitleTrackInfo: Identifiable, Hashable, Codable, Sendable {
    /// Absolute container stream index (`stream.index`).
    public var streamIndex: Int
    /// Zero-based subtitle stream ordinal used by `ffmpeg -map 0:s:<subtitleIndex>`.
    public var subtitleIndex: Int
    public var codecName: String
    public var languageCode: String?
    public var title: String?
    public var isDefault: Bool
    public var isForced: Bool

    public var id: Int { subtitleIndex }

    public var kind: SubtitleTrackKind {
        SubtitleTrackKind.classify(codecName: codecName)
    }

    public var isBitmap: Bool { kind.isBitmap }
    public var isTextSoftsub: Bool { kind.isTextSoftsub }

    public var shortCodecLabel: String {
        switch codecName.lowercased() {
        case "hdmv_pgs_subtitle", "pgssub": "PGS"
        case "dvd_subtitle", "dvdsub", "vobsub": "VobSub"
        case "subrip", "srt": "SRT"
        case "ass": "ASS"
        case "ssa": "SSA"
        case "webvtt": "WebVTT"
        case "mov_text", "tx3g": "MOV Text"
        default: codecName.uppercased()
        }
    }

    public var preferredTextExtension: String {
        switch codecName.lowercased() {
        case "ass", "ssa": "ass"
        default: "srt"
        }
    }

    /// Without the title and codec, for controls with little room.
    public var shortLabel: String { "Sub \(subtitleIndex + 1) — \(Self.languageLabel(languageCode))" }

    private static func languageLabel(_ code: String?) -> String {
        guard let code, !code.isEmpty else { return "Undetermined" }
        let readable = ISO639Language.displayName(for: code)
        return readable == code.uppercased() ? code : "\(readable) (\(code))"
    }

    public var displayLabel: String {
        let langPart = Self.languageLabel(languageCode)
        var details: [String] = []
        if let title, !title.isEmpty {
            details.append(title)
        }
        details.append(shortCodecLabel)
        if isForced {
            details.append("Forced")
        } else if isDefault {
            details.append("Default")
        }
        return "Sub \(subtitleIndex + 1) — \(langPart), \(details.joined(separator: ", "))"
    }

    public init(
        streamIndex: Int,
        subtitleIndex: Int,
        codecName: String,
        languageCode: String? = nil,
        title: String? = nil,
        isDefault: Bool = false,
        isForced: Bool = false
    ) {
        self.streamIndex = streamIndex
        self.subtitleIndex = subtitleIndex
        self.codecName = codecName
        self.languageCode = languageCode
        self.title = title
        self.isDefault = isDefault
        self.isForced = isForced
    }
}

/// Probed video, audio, and embedded subtitle metadata for one source video file.
public struct ProbedMediaInfo: Equatable, Codable, Sendable {
    public var videoCodec: String
    public var width: Int
    public var height: Int
    public var codedWidth: Int
    public var codedHeight: Int
    public var pixelCropLeft: Int
    public var pixelCropRight: Int
    public var pixelCropTop: Int
    public var pixelCropBottom: Int
    public var sampleAspectRatio: String
    public var displayAspectRatio: String
    public var frameRate: Double
    public var avgFrameRate: Double?
    public var rFrameRate: Double?
    /// Keep unnamed streams in order because they also occupy FFmpeg attachment indices.
    public var attachmentFilenames: [String?]
    public var durationSeconds: Double
    public var audioTracks: [AudioTrackInfo]
    public var subtitleTracks: [SubtitleTrackInfo]
    public var chapters: [MediaChapter]
    public var hasOrderedChapters: Bool

    public var isVariableFrameRate: Bool {
        guard let avgFrameRate, let rFrameRate, avgFrameRate > 0, rFrameRate > 0 else { return false }
        return abs(avgFrameRate - rFrameRate) > 0.02 * rFrameRate
    }

    public var bitmapSubtitleTracks: [SubtitleTrackInfo] {
        subtitleTracks.filter(\.isBitmap)
    }

    public var textSubtitleTracks: [SubtitleTrackInfo] {
        subtitleTracks.filter(\.isTextSoftsub)
    }

    public var resolutionSummary: String {
        "\(width)×\(height)"
    }

    public var displayAspectRatioValue: Double {
        if let parsed = FFprobeParser.parseRatio(displayAspectRatio), parsed > 0 {
            return parsed
        }
        let sar = FFprobeParser.parseRatio(sampleAspectRatio) ?? 1.0
        guard height > 0 else { return 16.0 / 9.0 }
        return (Double(width) * sar) / Double(height)
    }

    public var sampleAspectRatioValue: Double {
        FFprobeParser.parseRatio(sampleAspectRatio) ?? 1.0
    }

    /// Video viewport aspect-fits the visible image, centering it after applying container cropping.
    public var visibleAspectRatio: Double {
        let w = max(1, codedWidth), h = max(1, codedHeight)
        let left = min(max(0, pixelCropLeft), w - 1)
        let top = min(max(0, pixelCropTop), h - 1)
        let visibleW = w - left - min(max(0, pixelCropRight), w - left - 1)
        let visibleH = h - top - min(max(0, pixelCropBottom), h - top - 1)
        // Use the reported raster on uncropped axes (coded dimensions can include padding).
        // Cropping is in sample coordinates, before scaling the horizontal axis by SAR.
        let displayW = visibleW == w ? max(1, width) : visibleW
        let displayH = visibleH == h ? max(1, height) : visibleH
        let sar = sampleAspectRatioValue
        if sar == 1, displayW == width, displayH == height { return displayAspectRatioValue }
        return Double(displayW) * sar / Double(displayH)
    }

    public var formattedDuration: String {
        let totalSeconds = max(0, Int(exactly: durationSeconds.rounded()) ?? 0)
        let h = totalSeconds / 3600
        let m = (totalSeconds % 3600) / 60
        let s = totalSeconds % 60
        if h > 0 {
            return String(format: "%ld:%02ld:%02ld", h, m, s)
        }
        return String(format: "%02ld:%02ld", m, s)
    }

    public init(
        videoCodec: String,
        width: Int,
        height: Int,
        sampleAspectRatio: String = "1:1",
        displayAspectRatio: String = "16:9",
        frameRate: Double = 23.976,
        durationSeconds: Double = 0,
        audioTracks: [AudioTrackInfo] = [],
        subtitleTracks: [SubtitleTrackInfo] = [],
        chapters: [MediaChapter] = [],
        hasOrderedChapters: Bool = false,
        codedWidth: Int? = nil, codedHeight: Int? = nil,
        pixelCropLeft: Int = 0, pixelCropRight: Int = 0, pixelCropTop: Int = 0, pixelCropBottom: Int = 0,
        avgFrameRate: Double? = nil, rFrameRate: Double? = nil, attachmentFilenames: [String?] = []
    ) {
        self.videoCodec = videoCodec
        self.width = width
        self.height = height
        self.codedWidth = codedWidth ?? width
        self.codedHeight = codedHeight ?? height
        self.pixelCropLeft = pixelCropLeft
        self.pixelCropRight = pixelCropRight
        self.pixelCropTop = pixelCropTop
        self.pixelCropBottom = pixelCropBottom
        self.sampleAspectRatio = sampleAspectRatio
        self.displayAspectRatio = displayAspectRatio
        self.frameRate = frameRate
        self.avgFrameRate = avgFrameRate
        self.rFrameRate = rFrameRate
        self.attachmentFilenames = attachmentFilenames
        self.durationSeconds = durationSeconds
        self.audioTracks = audioTracks
        self.subtitleTracks = subtitleTracks
        self.chapters = chapters
        self.hasOrderedChapters = hasOrderedChapters
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.videoCodec = try c.decode(String.self, forKey: .videoCodec)
        self.width = try c.decode(Int.self, forKey: .width)
        self.height = try c.decode(Int.self, forKey: .height)
        self.codedWidth = try c.decodeIfPresent(Int.self, forKey: .codedWidth) ?? width
        self.codedHeight = try c.decodeIfPresent(Int.self, forKey: .codedHeight) ?? height
        self.pixelCropLeft = try c.decodeIfPresent(Int.self, forKey: .pixelCropLeft) ?? 0
        self.pixelCropRight = try c.decodeIfPresent(Int.self, forKey: .pixelCropRight) ?? 0
        self.pixelCropTop = try c.decodeIfPresent(Int.self, forKey: .pixelCropTop) ?? 0
        self.pixelCropBottom = try c.decodeIfPresent(Int.self, forKey: .pixelCropBottom) ?? 0
        self.sampleAspectRatio = try c.decodeIfPresent(String.self, forKey: .sampleAspectRatio) ?? "1:1"
        self.displayAspectRatio = try c.decode(String.self, forKey: .displayAspectRatio)
        self.frameRate = try c.decode(Double.self, forKey: .frameRate)
        self.avgFrameRate = try c.decodeIfPresent(Double.self, forKey: .avgFrameRate)
        self.rFrameRate = try c.decodeIfPresent(Double.self, forKey: .rFrameRate)
        self.attachmentFilenames = try c.decodeIfPresent([String?].self, forKey: .attachmentFilenames) ?? []
        self.durationSeconds = try c.decode(Double.self, forKey: .durationSeconds)
        self.audioTracks = try c.decodeIfPresent([AudioTrackInfo].self, forKey: .audioTracks) ?? []
        self.subtitleTracks = try c.decodeIfPresent([SubtitleTrackInfo].self, forKey: .subtitleTracks) ?? []
        self.chapters = try c.decodeIfPresent([MediaChapter].self, forKey: .chapters) ?? []
        self.hasOrderedChapters = try c.decodeIfPresent(Bool.self, forKey: .hasOrderedChapters) ?? false
    }
}

/// Normalizes ISO 639-1 / ISO 639-2B / ISO 639-2T language tags used in MKV/MP4 containers.
public enum ISO639Language: Sendable {
    public struct Option: Identifiable, Hashable, Sendable {
        public let code: String
        public let name: String
        public var id: String { code }
        public var label: String { "\(name) (\(code))" }
    }

    public static let commonOptions: [Option] = [
        Option(code: "jpn", name: "Japanese"),
        Option(code: "eng", name: "English"),
        Option(code: "zho", name: "Chinese"),
        Option(code: "kor", name: "Korean"),
        Option(code: "spa", name: "Spanish"),
        Option(code: "fra", name: "French"),
        Option(code: "deu", name: "German"),
        Option(code: "ita", name: "Italian"),
        Option(code: "por", name: "Portuguese"),
        Option(code: "rus", name: "Russian"),
    ]

    private static let aliases: [String: String] = [
        "ja": "jpn", "jp": "jpn", "jpn": "jpn", "japanese": "jpn",
        "en": "eng", "eng": "eng", "english": "eng",
        "zh": "zho", "chi": "zho", "zho": "zho", "cmn": "zho", "yue": "zho", "chinese": "zho",
        "ko": "kor", "kor": "kor", "korean": "kor",
        "es": "spa", "spa": "spa", "spanish": "spa",
        "fr": "fra", "fre": "fra", "fra": "fra", "french": "fra",
        "de": "deu", "ger": "deu", "deu": "deu", "german": "deu",
        "it": "ita", "ita": "ita", "italian": "ita",
        "pt": "por", "por": "por", "portuguese": "por",
        "ru": "rus", "rus": "rus", "russian": "rus",
    ]

    public static func canonical(_ code: String?) -> String? {
        guard let raw = code?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty
        else { return nil }
        let base = raw.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? raw
        return aliases[base] ?? base
    }

    public static func matches(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let a = canonical(lhs), let b = canonical(rhs) else { return false }
        return a == b
    }

    public static func displayName(for code: String) -> String {
        if let canon = canonical(code),
           let match = commonOptions.first(where: { $0.code == canon })
        {
            return match.name
        }
        return code.uppercased()
    }
}

public enum FFprobeError: Error, Equatable, LocalizedError, Sendable {
    case processFailed(Int32)
    case invalidJSON
    case noVideoStream

    public var errorDescription: String? {
        switch self {
        case .processFailed(let status): "ffprobe exited with status \(status)."
        case .invalidJSON: "Could not read stream metadata returned by ffprobe."
        case .noVideoStream: "This file does not contain a readable video stream."
        }
    }
}

/// Pure parser for `ffprobe -v error -print_format json -show_format -show_streams -show_chapters` output.
public enum FFprobeParser: Sendable {
    public static func arguments(for videoPath: String) -> [String] {
        [
            "-v", "error",
            "-print_format", "json",
            "-show_format",
            "-show_streams",
            "-show_chapters",
            "-protocol_whitelist", "file",
            "-i", videoPath,
        ]
    }

    public static func parse(jsonData: Data) throws -> ProbedMediaInfo {
        struct Root: Decodable {
            struct Format: Decodable {
                var duration: String?
                var tags: [String: String]?
            }
            struct StreamRecord: Decodable {
                let fields: Stream
                let crop: [String: Int]

                // FFprobe versions expose Matroska PixelCropLeft/Right/Top/Bottom either
                // as tags or as crop_left/right/top/bottom in stream side data.
                init(from decoder: Decoder) throws {
                    var stream = try Stream(from: decoder)
                    let values = try decoder.container(keyedBy: Key.self)
                    var result: [String: Int] = [:]
                    func read(_ container: KeyedDecodingContainer<Key>) {
                        for key in container.allKeys {
                            let name = key.stringValue.lowercased().replacingOccurrences(of: "_", with: "")
                            let field = name.hasPrefix("pixel") ? String(name.dropFirst(5)) : name
                            guard ["cropleft", "cropright", "croptop", "cropbottom"].contains(field) else { continue }
                            let number = (try? container.decode(Int.self, forKey: key))
                                ?? (try? container.decode(String.self, forKey: key)).flatMap { Int($0) }
                            if let number, number >= 0 { result[field] = number }
                        }
                    }
                    read(values)
                    for name in ["tags", "side_data", "side_data_list"] {
                        let key = Key(stringValue: name)
                        if let object = try? values.nestedContainer(keyedBy: Key.self, forKey: key) { read(object) }
                        if var list = try? values.nestedUnkeyedContainer(forKey: key) {
                            while !list.isAtEnd, let item = try? list.nestedContainer(keyedBy: Key.self) { read(item) }
                        }
                    }
                    if let tags = try? values.nestedContainer(keyedBy: Key.self, forKey: Key(stringValue: "tags")) {
                        stream.tags = Dictionary(uniqueKeysWithValues: tags.allKeys.compactMap { key -> (String, String)? in
                            guard let value = try? tags.decode(String.self, forKey: key) else { return nil }
                            return (key.stringValue, value)
                        })
                    }
                    fields = stream
                    crop = result
                }

                struct Key: CodingKey {
                    let stringValue: String
                    var intValue: Int? { nil }
                    init(stringValue: String) { self.stringValue = stringValue }
                    init?(intValue: Int) { return nil }
                }
            }
            struct Stream: Decodable {
                struct Disposition: Decodable {
                    var `default`: Int?
                    var forced: Int?
                    var comment: Int?
                    var commentary: Int?
                }
                var index: Int?
                var codecType: String?
                var codecName: String?
                var width: Int?
                var height: Int?
                var codedWidth: Int?
                var codedHeight: Int?
                var sampleAspectRatio: String?
                var displayAspectRatio: String?
                var avgFrameRate: String?
                var rFrameRate: String?
                var duration: String?
                var channels: Int?
                var channelLayout: String?
                var disposition: Disposition?
                var tags: [String: String]?

                enum CodingKeys: String, CodingKey {
                    case index
                    case codecType = "codec_type"
                    case codecName = "codec_name"
                    case width
                    case height
                    case codedWidth = "coded_width"
                    case codedHeight = "coded_height"
                    case sampleAspectRatio = "sample_aspect_ratio"
                    case displayAspectRatio = "display_aspect_ratio"
                    case avgFrameRate = "avg_frame_rate"
                    case rFrameRate = "r_frame_rate"
                    case duration
                    case channels
                    case channelLayout = "channel_layout"
                    case disposition
                }
            }
            struct Chapter: Decodable {
                var id: Int?
                var startTime: String?
                var endTime: String?
                var tags: [String: String]?

                enum CodingKeys: String, CodingKey {
                    case id
                    case startTime = "start_time"
                    case endTime = "end_time"
                    case tags
                }
            }
            var format: Format?
            var streams: [StreamRecord]?
            var chapters: [Chapter]?
        }

        let root: Root
        do {
            root = try JSONDecoder().decode(Root.self, from: jsonData)
        } catch {
            throw FFprobeError.invalidJSON
        }

        let streams = (root.streams ?? []).map(\.fields)
        guard let record = root.streams?.first(where: { $0.fields.codecType == "video" }) else {
            throw FFprobeError.noVideoStream
        }

        let video = record.fields
        let width = video.width ?? video.codedWidth ?? 1920
        let height = video.height ?? video.codedHeight ?? 1080
        let codedWidth = video.codedWidth.flatMap { $0 > 0 ? $0 : nil } ?? width
        let codedHeight = video.codedHeight.flatMap { $0 > 0 ? $0 : nil } ?? height
        let sar = sanitizedAspectRatio(video.sampleAspectRatio) ?? "1:1"
        let sarValue = parseRatio(sar) ?? 1
        let displayWidth = sarValue == 1 ? String(width) : String(Double(width) * sarValue)
        let dar = sanitizedAspectRatio(video.displayAspectRatio) ?? "\(displayWidth):\(height)"
        let avgFrameRate = parseFrameRate(video.avgFrameRate)
        let rFrameRate = parseFrameRate(video.rFrameRate)
        let attachments = streams.filter { $0.codecType == "attachment" }.map { lowercasedTags($0.tags)["filename"] }
        let duration = parseSeconds(root.format?.duration)
            ?? parseSeconds(video.duration)
            ?? 0.0

        var audioTracks: [AudioTrackInfo] = []
        var audioOrdinal = 0
        for stream in streams where stream.codecType == "audio" {
            let lowerTags = lowercasedTags(stream.tags)
            let language = lowerTags["language"]
            let title = lowerTags["title"]
            let isDefault = (stream.disposition?.default ?? 0) == 1
            let titleLower = (title ?? "").lowercased()
            let isCommentary = (stream.disposition?.comment ?? 0) == 1
                || (stream.disposition?.commentary ?? 0) == 1
                || titleLower.contains("commentary")
                || titleLower.contains("director")

            audioTracks.append(
                AudioTrackInfo(
                    streamIndex: stream.index ?? audioOrdinal,
                    audioIndex: audioOrdinal,
                    codecName: stream.codecName ?? "unknown",
                    languageCode: language,
                    title: title,
                    channels: stream.channels ?? 2,
                    channelLayout: stream.channelLayout,
                    isDefault: isDefault,
                    isCommentary: isCommentary
                )
            )
            audioOrdinal += 1
        }

        var subtitleTracks: [SubtitleTrackInfo] = []
        var subtitleOrdinal = 0
        for stream in streams where stream.codecType == "subtitle" {
            let lowerTags = lowercasedTags(stream.tags)
            let language = lowerTags["language"]
            let title = lowerTags["title"]
            let isDefault = (stream.disposition?.default ?? 0) == 1
            let titleLower = (title ?? "").lowercased()
            let isForced = (stream.disposition?.forced ?? 0) == 1
                || titleLower.contains("forced")
                || titleLower.contains("signs")

            subtitleTracks.append(
                SubtitleTrackInfo(
                    streamIndex: stream.index ?? subtitleOrdinal,
                    subtitleIndex: subtitleOrdinal,
                    codecName: stream.codecName ?? "unknown",
                    languageCode: language,
                    title: title,
                    isDefault: isDefault,
                    isForced: isForced
                )
            )
            subtitleOrdinal += 1
        }

        var parsedChapters: [MediaChapter] = []
        for (idx, ch) in (root.chapters ?? []).enumerated() {
            let startMs = parseMilliseconds(ch.startTime) ?? 0
            let endMs = max(startMs, parseMilliseconds(ch.endTime) ?? startMs)
            let lowerTags = lowercasedTags(ch.tags)
            let title = (lowerTags["title"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            parsedChapters.append(
                MediaChapter(
                    id: ch.id ?? idx,
                    title: title,
                    startMs: startMs,
                    endMs: endMs
                )
            )
        }
        parsedChapters.sort { lhs, rhs in
            if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
            return lhs.endMs < rhs.endMs
        }

        let hasOrderedChapters = detectOrderedChapters(
            formatTags: root.format?.tags,
            chapterTags: (root.chapters ?? []).map(\.tags)
        )

        return ProbedMediaInfo(
            videoCodec: video.codecName ?? "unknown",
            width: width,
            height: height,
            sampleAspectRatio: sar,
            displayAspectRatio: dar,
            frameRate: avgFrameRate ?? rFrameRate ?? 23.976,
            durationSeconds: duration,
            audioTracks: audioTracks,
            subtitleTracks: subtitleTracks,
            chapters: parsedChapters, hasOrderedChapters: hasOrderedChapters, codedWidth: codedWidth, codedHeight: codedHeight,
            pixelCropLeft: record.crop["cropleft"] ?? 0, pixelCropRight: record.crop["cropright"] ?? 0,
            pixelCropTop: record.crop["croptop"] ?? 0, pixelCropBottom: record.crop["cropbottom"] ?? 0,
            avgFrameRate: avgFrameRate, rFrameRate: rFrameRate, attachmentFilenames: attachments
        )
    }

    /// Auto-selects the preferred subtitle stream (defaulting to full non-forced English) from probed container tracks.
    public static func recommendedSubtitleTrackIndex(
        in tracks: [SubtitleTrackInfo],
        preferredLanguage: String? = "eng"
    ) -> Int {
        guard !tracks.isEmpty else { return 0 }
        if let preferred = ISO639Language.canonical(preferredLanguage) {
            let fullMatches = tracks.filter {
                !$0.isForced && ISO639Language.matches($0.languageCode, preferred)
            }
            if let defFull = fullMatches.first(where: \.isDefault) {
                return defFull.subtitleIndex
            }
            if let firstFull = fullMatches.first {
                return firstFull.subtitleIndex
            }
            if let anyMatch = tracks.first(where: { ISO639Language.matches($0.languageCode, preferred) }) {
                return anyMatch.subtitleIndex
            }
        }
        if let defTrack = tracks.first(where: { $0.isDefault && !$0.isForced }) {
            return defTrack.subtitleIndex
        }
        return tracks[0].subtitleIndex
    }

    /// Auto-selects the best audio track index for a Show Preset's `sourceLanguage`:
    /// 1. First non-commentary track matching `sourceLanguage` (preferring container default if multiple match)
    /// 2. Any track matching `sourceLanguage` (even commentary if no primary track exists)
    /// 3. Container default track
    /// 4. Track 0
    public static func recommendedAudioTrackIndex(
        in tracks: [AudioTrackInfo],
        preferredLanguage: String?
    ) -> Int {
        guard !tracks.isEmpty else { return 0 }

        if let preferred = ISO639Language.canonical(preferredLanguage) {
            let matchingPrimary = tracks.filter {
                !$0.isCommentary && ISO639Language.matches($0.languageCode, preferred)
            }
            if let defaultPrimary = matchingPrimary.first(where: \.isDefault) {
                return defaultPrimary.audioIndex
            }
            if let firstPrimary = matchingPrimary.first {
                return firstPrimary.audioIndex
            }
            if let anyMatch = tracks.first(where: { ISO639Language.matches($0.languageCode, preferred) }) {
                return anyMatch.audioIndex
            }
        }

        if let defaultNonCommentary = tracks.first(where: { $0.isDefault && !$0.isCommentary }) {
            return defaultNonCommentary.audioIndex
        }
        if let defaultTrack = tracks.first(where: \.isDefault) {
            return defaultTrack.audioIndex
        }
        return tracks[0].audioIndex
    }

    private static func lowercasedTags(_ tags: [String: String]?) -> [String: String] {
        Dictionary(
            (tags ?? [:]).map { ($0.key.lowercased(), $0.value) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// Detects Matroska Ordered Chapters and linked-segment signals (`EditionFlagOrdered`, `SegmentUID`,
    /// `NextSegmentUID`, `PrevSegmentUID`, `ChapterSegmentUID`, `SegmentFamily`, or multi-edition chapter UIDs)
    /// from `ffprobe` container and chapter metadata tags.
    private static func detectOrderedChapters(
        formatTags: [String: String]?,
        chapterTags: [[String: String]?]
    ) -> Bool {
        func normalizeKey(_ key: String) -> String {
            key.lowercased()
                .replacingOccurrences(of: "_", with: "")
                .replacingOccurrences(of: "-", with: "")
                .replacingOccurrences(of: " ", with: "")
        }
        func isTruthy(_ raw: String) -> Bool {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return trimmed == "1" || trimmed == "true" || trimmed == "yes"
        }
        func hasLinkedTag(in tags: [String: String]?) -> Bool {
            guard let tags, !tags.isEmpty else { return false }
            let orderedFlagKeys: Set<String> = ["editionflagordered", "orderedchapters", "ordered"]
            let linkedUIDKeys: Set<String> = [
                "segmentuid", "chaptersegmentuid", "nextsegmentuid", "prevsegmentuid",
                "nextuid", "prevuid", "segmentfamily",
            ]
            for (rawKey, rawValue) in tags {
                let key = normalizeKey(rawKey)
                let val = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if orderedFlagKeys.contains(key), isTruthy(val) {
                    return true
                }
                if linkedUIDKeys.contains(key), !val.isEmpty {
                    return true
                }
            }
            return false
        }

        if hasLinkedTag(in: formatTags) {
            return true
        }

        var distinctEditionUIDs: Set<String> = []
        for tags in chapterTags {
            if hasLinkedTag(in: tags) {
                return true
            }
            if let tags {
                for (rawKey, rawValue) in tags where normalizeKey(rawKey) == "editionuid" {
                    let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        distinctEditionUIDs.insert(trimmed)
                    }
                }
            }
        }
        return distinctEditionUIDs.count > 1
    }

    private static func parseSeconds(_ raw: String?) -> Double? {
        guard let raw, let seconds = Double(raw), seconds.isFinite, seconds >= 0 else { return nil }
        // Double(Int.max) rounds up on arm64. Stay below it even after scaling to milliseconds.
        return min(seconds, Double(Int.max).nextDown / 1_000)
    }

    private static func parseMilliseconds(_ raw: String?) -> Int? {
        guard let seconds = parseSeconds(raw) else { return nil }
        return Int(exactly: (seconds * 1_000).rounded())
    }

    public static func parseFrameRate(_ raw: String?) -> Double? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if raw.contains("/") { return parseRatio(raw) }
        guard let value = Double(raw) else { return nil }
        return validatedRatio(value)
    }

    public static func parseRatio(_ raw: String?) -> Double? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        let sep: Character = raw.contains(":") ? ":" : "/"
        let parts = raw.split(separator: sep, omittingEmptySubsequences: false)
        guard parts.count == 2,
              let num = Double(parts[0]),
              let den = Double(parts[1]),
              num.isFinite, den.isFinite, num > 0, den > 0
        else { return nil }
        return validatedRatio(num / den)
    }

    private static func validatedRatio(_ value: Double) -> Double? {
        // FFmpeg represents frame rates and time bases as ratios of signed 32-bit integers.
        let limit = Double(Int32.max)
        guard value.isFinite, value >= 1 / limit, value <= limit else { return nil }
        return value
    }

    private static func sanitizedAspectRatio(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              raw != "0:1",
              raw != "N/A",
              parseRatio(raw) != nil
        else { return nil }
        return raw
    }
}
