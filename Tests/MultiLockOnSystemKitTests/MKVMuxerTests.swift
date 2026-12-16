import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("MKV subtitle track routing")
struct MKVMuxerTests {
    private let video = URL(filePath: "/source.mkv")
    private let tracks = [
        MKVSubtitleTrackInput(url: URL(filePath: "/show.eng.ass"), title: "English (No Honorifics)", languageCode: "eng", isDefault: false),
        MKVSubtitleTrackInput(url: URL(filePath: "/show.enm.ass"), title: "English (Honorifics)", languageCode: "enm", isDefault: true),
    ]
    private let options = MKVMuxOptions(
        fontAttachmentPaths: ["/a/VF.ttc", "/b/vf.TTC", "/a/../a/VF.ttc", "/a/B.otf", "/a/C.ttf", "/a/C.TTF", "/a/D.txt"],
        outputURL: URL(filePath: "/out.mkv")
    )

    private func values(_ flag: String, in args: [String]) -> [String] {
        zip(args, args.dropFirst()).compactMap { $0 == flag ? $1 : nil }
    }

    @Test("mkvmerge scopes each track's flags to its own input 0")
    func mkvmerge() {
        let args = MKVMuxer.buildMkvmergeArguments(sourceVideoURL: video, subtitleTracks: tracks, options: options)
        #expect(Array(args.prefix(21)) == [
            "-o", "/out.mkv", "/source.mkv",
            "--language", "0:eng", "--track-name", "0:English (No Honorifics)",
            "--default-track-flag", "0:no", "--forced-display-flag", "0:no", "/show.eng.ass",
            "--language", "0:enm", "--track-name", "0:English (Honorifics)",
            "--default-track-flag", "0:yes", "--forced-display-flag", "0:no", "/show.enm.ass",
        ])
        #expect(values("--attach-file", in: args) == ["/a/VF.ttc", "/a/B.otf", "/a/C.ttf"])
        #expect(values("--attachment-mime-type", in: args) == [
            "application/x-truetype-font", "application/vnd.ms-opentype", "application/x-truetype-font",
        ])
    }

    @Test("ffmpeg indexes chapters by input and dispositions by output stream type")
    func ffmpeg() {
        var tracks = tracks
        tracks[1].isForced = true
        let args = MKVMuxer.buildFFmpegFallbackArguments(
            sourceVideoURL: video, subtitleTracks: tracks, existingSubtitleStreamCount: 3, existingAttachmentStreamCount: 2,
            options: options, chaptersMetadataPath: "/chapters.txt", outputPathOverride: "/partial.mkv"
        )
        #expect(values("-i", in: args) == ["/source.mkv", "/show.eng.ass", "/show.enm.ass", "/chapters.txt"])
        #expect(values("-map", in: args) == ["0", "1:0", "2:0"])
        #expect(values("-map_chapters", in: args) == ["3"])
        #expect(values("-c", in: args) == ["copy"])
        #expect(values("-metadata:s:s:3", in: args) == ["language=eng", "title=English (No Honorifics)"])
        #expect(values("-metadata:s:s:4", in: args) == ["language=enm", "title=English (Honorifics)"])
        #expect(values("-disposition:s:3", in: args) == ["0"])
        #expect(values("-disposition:s:4", in: args) == ["default+forced"])
        #expect(values("-attach", in: args) == ["/a/VF.ttc", "/a/B.otf", "/a/C.ttf"])
        #expect(values("-metadata:s:t:2", in: args) == ["mimetype=application/x-truetype-font"])
        #expect(args.last == "/partial.mkv")
    }

    @Test("Single-track callers keep their original title, language and forced flag")
    func legacy() {
        let options = MKVMuxOptions(trackTitle: " Signs ", languageCode: "ja", isDefaultTrack: false,
                                    isForcedTrack: true, outputURL: options.outputURL)
        let mkv = MKVMuxer.buildMkvmergeArguments(sourceVideoURL: video, subtitleURL: tracks[0].url, options: options)
        let ff = MKVMuxer.buildFFmpegFallbackArguments(sourceVideoURL: video, subtitleURL: tracks[0].url, options: options)
        #expect(values("--language", in: mkv) == ["0:jpn"])
        #expect(values("--forced-display-flag", in: mkv) == ["0:yes"])
        #expect(values("-metadata:s:s:0", in: ff) == ["language=jpn", "title=Signs"])
        #expect(values("-disposition:s:0", in: ff) == ["forced"])
    }

    @Test("Direct, symlink and hard-link output aliases are refused before launch")
    func overwrite() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let source = root.appending(path: "test.mkv")
        let hard = root.appending(path: "hard.mkv")
        let link = root.appending(path: "link.mkv")
        try Data("original".utf8).write(to: source)
        try fm.linkItem(at: source, to: hard)
        try fm.createSymbolicLink(at: link, withDestinationURL: source)
        var inputs = tracks
        for i in inputs.indices {
            inputs[i].url = root.appending(path: "\(i).ass")
            try Data().write(to: inputs[i].url)
        }
        for destination in [source, link, hard] {
            await #expect(throws: MKVMuxError.inPlaceOverwriteRefused(destination.path)) {
                try await MKVMuxer.mux(sourceVideoURL: source, subtitleTracks: inputs,
                                       options: .init(outputURL: destination), mkvmergePath: nil, ffmpegPath: nil)
            }
        }
        #expect(try Data(contentsOf: source) == Data("original".utf8))
    }

    @Test("Installed muxers preserve both tracks on a synthetic video")
    func livePair() async throws {
        guard let ffmpeg = DependencyResolver.resolve(tool: .ffmpeg).executablePath,
              let probe = DependencyResolver.resolve(tool: .ffprobe).executablePath else { return }
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appending(path: "source.mkv")
        let fixture = try await LocalProcessBox().run(
            executable: ffmpeg, arguments: ["-nostdin", "-v", "error", "-f", "lavfi", "-i",
                                           "color=size=64x64:duration=1", "-c:v", "ffv1", source.path], timeout: 10
        )
        try #require(fixture.status == 0, "\(fixture.detail)")
        let cue = ExportableSubtitleCue(index: 1, startMs: 0, endMs: 800, text: "Ken-san!")
        let analysis = try HonorificsExportEngine(policy: .keep).analyze([.init(cue)])
        let inputs = try analysis.renderASS().map { track, script in
            let url = root.appending(path: track.sidecarFilename(stem: "episode"))
            try script.write(to: url, atomically: true, encoding: .utf8)
            return track.muxInput(url: url)
        }
        let font = root.appending(path: "VF.ttc")
        try Data("ttcf".utf8).write(to: font)
        var backends: [String?] = [nil]
        if let mkv = DependencyResolver.resolve(tool: .mkvmerge).executablePath { backends.append(mkv) }
        for backend in backends {
            let output = root.appending(path: backend == nil ? "fallback.mkv" : "merged.mkv")
            let result = try await MKVMuxer.mux(
                sourceVideoURL: source, subtitleTracks: inputs,
                options: .init(fontAttachmentPaths: [font.path, font.path], outputURL: output),
                mkvmergePath: backend, ffmpegPath: ffmpeg, ffprobePath: probe
            )
            #expect(result.attachedFontCount == 1)
            #expect(result.engineUsed == (backend == nil ? .ffmpegFallback : .mkvmerge))
            let check = try await LocalProcessBox().run(executable: probe, arguments: FFprobeParser.arguments(for: output.path), timeout: 10)
            let media = try FFprobeParser.parse(jsonData: check.stdout)
            #expect(media.subtitleTracks.map(\.languageCode) == ["eng", "enm"])
            #expect(media.subtitleTracks.map(\.title) == inputs.map(\.title))
            #expect(media.subtitleTracks.map(\.isDefault) == [false, true])
            #expect(media.attachmentFilenames == ["VF.ttc"])
        }
    }
}
