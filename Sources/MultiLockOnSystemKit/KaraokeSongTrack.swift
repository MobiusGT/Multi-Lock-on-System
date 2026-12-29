import Foundation

public enum KaraokeSongTrackKind: String, Codable, CaseIterable, Sendable {
    case opening, ending, insert

    public var abbreviation: String {
        switch self {
        case .opening: "OP"
        case .ending: "ED"
        case .insert: "Insert"
        }
    }
}

/// One editable song. Imported ASS Song Blocks remain episode-wide.
public struct KaraokeSongTrack: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var kind: KaraokeSongTrackKind
    public var label: String
    public var rawLyrics: String
    public var rawTranslation: String
    public var requestedCutMode: KaraokeCutMode
    public var songStartMs: Int
    public var songEndMs: Int
    public var renderConfig: KaraokeRenderConfig
    public var document: KaraokeDocument?
    public var beatGrid: KaraokeBeatGrid?
    public var cueLinks: [KaraokeCueLink]?

    public init(
        id: UUID = UUID(), kind: KaraokeSongTrackKind = .opening, label: String? = nil,
        rawLyrics: String = "", rawTranslation: String = "", requestedCutMode: KaraokeCutMode = .auto,
        songStartMs: Int = 0, songEndMs: Int = 90_000, renderConfig: KaraokeRenderConfig = .init(),
        document: KaraokeDocument? = nil, beatGrid: KaraokeBeatGrid? = nil, cueLinks: [KaraokeCueLink]? = nil
    ) {
        self.id = id
        self.kind = kind
        self.label = label ?? "\(kind.abbreviation) 1"
        self.rawLyrics = rawLyrics
        self.rawTranslation = rawTranslation
        self.requestedCutMode = requestedCutMode
        self.songStartMs = songStartMs
        self.songEndMs = songEndMs
        self.renderConfig = renderConfig
        self.document = document
        self.beatGrid = beatGrid
        self.cueLinks = cueLinks
    }
}

extension KaraokeEngine {
    /// Namespace actual output only. Labels can be renamed, repeated, or contain ASS delimiters.
    public static func render(_ tracks: [KaraokeSongTrack]) -> KaraokeRender {
        var numbers: [KaraokeSongTrackKind: Int] = [:]
        var songs: [(String, KaraokeRender)] = []
        let canvas = tracks.first(where: { $0.document?.lines.isEmpty == false })?.renderConfig ?? .init()
        for track in tracks {
            guard let document = track.document, !document.lines.isEmpty else { continue }
            var config = track.renderConfig
            config.videoWidth = canvas.videoWidth
            config.videoHeight = canvas.videoHeight
            let song = render(document, config: config)
            guard !song.events.isEmpty else { continue }
            numbers[track.kind, default: 0] += 1
            songs.append(("\(track.kind.abbreviation)\(numbers[track.kind, default: 0])", song))
        }
        guard songs.count > 1 else { return songs.first?.1 ?? render(KaraokeDocument(lines: []), config: canvas) }
        var result = KaraokeRender(playResX: songs[0].1.playResX, playResY: songs[0].1.playResY, styleLines: [], events: [])
        for (prefix, song) in songs {
            // Change only the style field. Font names, literal lyrics and drawing tags are opaque.
            let name = "Karaoke-\(prefix)-"
            result.styleLines += song.styleLines.map { "Style: " + name + $0.dropFirst("Style: Karaoke-".count) }
            result.events += song.events.map { event in
                var event = event
                event.style = name + event.style.dropFirst("Karaoke-".count)
                return event
            }
        }
        result.events.sort { $0.startMs < $1.startMs }
        return result
    }
}
