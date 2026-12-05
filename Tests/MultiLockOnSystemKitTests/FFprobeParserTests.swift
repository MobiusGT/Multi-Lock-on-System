import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("FFprobeParser")
struct FFprobeParserTests {
    @Test("Parses multi-stream MKV JSON and auto-selects primary Japanese track skipping commentary")
    func parsesMultiAudioMKVAndSkipsCommentary() throws {
        let json = """
        {
          "format": {
            "duration": "1440.125"
          },
          "streams": [
            {
              "index": 0,
              "codec_type": "video",
              "codec_name": "hevc",
              "width": 1920,
              "height": 1080,
              "sample_aspect_ratio": "1:1",
              "display_aspect_ratio": "16:9",
              "avg_frame_rate": "24000/1001"
            },
            {
              "index": 1,
              "codec_type": "audio",
              "codec_name": "aac",
              "channels": 2,
              "channel_layout": "stereo",
              "disposition": { "default": 1, "comment": 0 },
              "tags": { "language": "eng", "title": "English Dub" }
            },
            {
              "index": 2,
              "codec_type": "audio",
              "codec_name": "aac",
              "channels": 2,
              "channel_layout": "stereo",
              "disposition": { "default": 0, "comment": 1 },
              "tags": { "language": "jpn", "title": "Cast Commentary" }
            },
            {
              "index": 3,
              "codec_type": "audio",
              "codec_name": "flac",
              "channels": 6,
              "channel_layout": "5.1",
              "disposition": { "default": 0, "comment": 0 },
              "tags": { "language": "ja", "title": "Original Japanese" }
            }
          ]
        }
        """

        let info = try FFprobeParser.parse(jsonData: Data(json.utf8))
        #expect(info.videoCodec == "hevc")
        #expect(info.width == 1920)
        #expect(info.height == 1080)
        #expect(abs(info.frameRate - 23.976023976) < 0.001)
        #expect(abs(info.durationSeconds - 1440.125) < 0.01)
        #expect(info.audioTracks.count == 3)
        #expect(info.audioTracks[1].isCommentary)
        #expect(!info.audioTracks[2].isCommentary)

        // Should match Japanese primary track (audioIndex 2) and skip Japanese commentary (audioIndex 1)
        let jpnIdx = FFprobeParser.recommendedAudioTrackIndex(in: info.audioTracks, preferredLanguage: "jpn")
        #expect(jpnIdx == 2)

        // Switching preset to English selects English default track (audioIndex 0)
        let engIdx = FFprobeParser.recommendedAudioTrackIndex(in: info.audioTracks, preferredLanguage: "eng")
        #expect(engIdx == 0)

        // Unknown language falls back to container default (audioIndex 0)
        let fallbackIdx = FFprobeParser.recommendedAudioTrackIndex(in: info.audioTracks, preferredLanguage: "fra")
        #expect(fallbackIdx == 0)
    }

    @Test("Parses anamorphic DVD SAR and DAR accurately")
    func parsesAnamorphicSAR() throws {
        let json = """
        {
          "format": { "duration": "60.0" },
          "streams": [
            {
              "index": 0,
              "codec_type": "video",
              "codec_name": "mpeg2video",
              "width": 720,
              "height": 480,
              "sample_aspect_ratio": "32:27",
              "display_aspect_ratio": "16:9",
              "r_frame_rate": "30000/1001"
            }
          ]
        }
        """
        let info = try FFprobeParser.parse(jsonData: Data(json.utf8))
        #expect(abs(info.sampleAspectRatioValue - (32.0 / 27.0)) < 0.001)
        #expect(abs(info.displayAspectRatioValue - (16.0 / 9.0)) < 0.001)
    }

    @Test("Live ffprobe integration against generated multi-audio MKV when ffmpeg/ffprobe are installed")
    func liveMultiAudioMKVProbe() throws {
        let env = DependencySearchEnvironment()
        guard let ffmpegPath = DependencyResolver.resolve(tool: .ffmpeg, environment: env).executablePath,
              let ffprobePath = DependencyResolver.resolve(tool: .ffprobe, environment: env).executablePath
        else {
            return
        }

        let tempMKV = FileManager.default.temporaryDirectory
            .appending(path: "mlos-probe-test-\(UUID().uuidString).mkv")
        defer { try? FileManager.default.removeItem(at: tempMKV) }

        // Generate a tiny 1-second 2-track (eng + jpn) MKV via lavfi
        let gen = Process()
        gen.executableURL = URL(fileURLWithPath: ffmpegPath)
        gen.arguments = [
            "-y", "-v", "error",
            "-f", "lavfi", "-i", "color=c=navy:s=640x360:r=24:d=1",
            "-f", "lavfi", "-i", "sine=frequency=440:duration=1",
            "-f", "lavfi", "-i", "sine=frequency=660:duration=1",
            "-map", "0:v:0", "-map", "1:a:0", "-map", "2:a:0",
            "-c:v", "mpeg4", "-c:a", "aac",
            "-metadata:s:a:0", "language=eng", "-metadata:s:a:0", "title=English Dub",
            "-metadata:s:a:1", "language=jpn", "-metadata:s:a:1", "title=Japanese Original",
            "-disposition:a:0", "default",
            tempMKV.path,
        ]
        try gen.run()
        gen.waitUntilExit()
        #expect(gen.terminationStatus == 0)

        let probe = Process()
        probe.executableURL = URL(fileURLWithPath: ffprobePath)
        probe.arguments = FFprobeParser.arguments(for: tempMKV.path)
        let pipe = Pipe()
        probe.standardOutput = pipe
        try probe.run()
        probe.waitUntilExit()
        #expect(probe.terminationStatus == 0)

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let parsed = try FFprobeParser.parse(jsonData: data)
        #expect(parsed.width == 640)
        #expect(parsed.height == 360)
        #expect(parsed.audioTracks.count == 2)
        #expect(FFprobeParser.recommendedAudioTrackIndex(in: parsed.audioTracks, preferredLanguage: "jpn") == 1)
        #expect(FFprobeParser.recommendedAudioTrackIndex(in: parsed.audioTracks, preferredLanguage: "eng") == 0)
    }
}
