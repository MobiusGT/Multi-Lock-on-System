import Foundation
@testable import MultiLockOnSystemKit
import Testing

@Suite("19d Worker protocol of 1.3.0")
struct WorkerProtocolV130Tests {
    private static let payload = WorkerAlignKaraokeSyllablesPayload(
        audioPath: "/tmp/song.wav", startMs: 61_200, endMs: 63_200, text: "kimi no, koe", model: .mmsKaraokeJapanese, language: "ja"
    )

    /// A worker that reads one request and answers with `answer`, in which `@@` stands for the request.
    private static func worker(_ answer: String, status: Int = 0) -> WorkerLaunchConfiguration {
        let script = """
        read -r line
        id=$(printf '%s' "$line" | sed -E 's/.*"requestID":"([^"]*)".*/\\1/')
        cat <<'JSON' | sed "s/@@/$id/"
        \(answer)
        JSON
        exit \(status)
        """
        return WorkerLaunchConfiguration(
            executablePath: "/bin/sh", arguments: ["-c", script], workingDirectory: FileManager.default.temporaryDirectory
        )
    }

    private static func event(_ fields: String, id: String = "@@", command: String = "align_karaoke_syllables") -> String {
        #"{"protocolVersion":1,"requestID":"\#(id)","command":"\#(command)",\#(fields)}"#
    }

    private static let spans = """
    [{"index":0,"text":"ki","startSeconds":61.31,"endSeconds":61.5,"confidence":0.9},{"index":1,"text":"mi","startSeconds":61.52,"endSeconds":61.8,"confidence":0.7},\
    {"index":2,"text":"no","startCs":6190,"endCs":6210},{"index":3,"text":"ko","startSeconds":62.4,"endSeconds":62.6},{"index":4,"text":"e","startSeconds":62.6,"endSeconds":63.05}]
    """

    @Test("The request is one line with the payload of the contract")
    func request() throws {
        let line = try WorkerProtocol.encodeNDJSONLine(.alignKaraokeSyllables(Self.payload, requestID: "r1"))
        #expect(line.last == 0x0A && line.dropLast().firstIndex(of: 0x0A) == nil)
        let object = try #require(JSONSerialization.jsonObject(with: line) as? [String: Any])
        #expect(Set(object.keys) == ["protocolVersion", "requestID", "command", "alignKaraokeSyllables"])
        #expect(object["command"] as? String == "align_karaoke_syllables")
        let sent = try #require(object["alignKaraokeSyllables"] as? [String: Any])
        #expect(sent["audioPath"] as? String == "/tmp/song.wav" && sent["language"] as? String == "ja")
        #expect(sent["startMs"] as? Int == 61_200 && sent["endMs"] as? Int == 63_200)
        #expect(sent["syllables"] as? [String] == ["ki", "mi", "no", "ko", "e"])
        #expect(sent["model"] as? String == "mobiusNT/mms-300m-ForcedAligner-karaoke-ja-Latn-MLX-fp32")
        #expect(try JSONDecoder().decode(WorkerRequest.self, from: line).alignKaraokeSyllables == Self.payload)
    }

    @Test("The model goes by the language of the song", arguments: [
        ("kimi no koe", "ja", .mmsKaraokeJapanese), ("君の声", nil, .mmsKaraokeJapanese), ("Hold me", "en", .qwen3), ("Hold me", nil, .qwen3),
    ] as [(String, String?, KaraokeAlignerModel)])
    func model(_ text: String, _ language: String?, _ expected: KaraokeAlignerModel) {
        #expect(KaraokeAlignerModel.recommended(for: text, language: language) == expected)
        #expect(KaraokeAlignerModel.qwen3.rawValue == "mlx-community/Qwen3-ForcedAligner-0.6B-bf16")
    }

    @Test("The local command gets no credentials, waits for its turn and has only its own payload")
    func validation() throws {
        var launch = Self.worker("")
        try launch.setEndpointEnvironment(WorkerEndpointRole.primary.environment(provider: .gemini, key: "canary"), for: .primary)
        let request = WorkerRequest.alignKaraokeSyllables(Self.payload)
        #expect(try !launch.validated(for: request).environmentOverrides.contains { $0.key.hasPrefix("MLOS_") || $0.value.contains("canary") })
        #expect(request.loadsLocalModel)
        var missing = request
        missing.alignKaraokeSyllables = nil
        #expect(throws: (any Error).self) { try launch.validated(for: missing) }
        var mixed = request
        mixed.alignKaraoke = WorkerAlignKaraokePayload(lyrics: [])
        #expect(throws: (any Error).self) { try launch.validated(for: mixed) }
    }

    @Test("Spans in seconds and in hundredths become tags that start when each syllable is sung")
    func roundTrip() async throws {
        let answer = Self.event(#""kind":"progress","message":"Loading the aligner…""#) + "\n"
            + Self.event(#""kind":"result","karaokeSyllablesResult":{"model":"mms","syllables":\#(Self.spans),"warnings":[]}"#)
        let result = try await WorkerProcessClient.alignKaraokeSyllables(Self.payload, launch: Self.worker(answer))
        #expect(result.syllables.count == 5 && result.syllables[2].startCs == 6_190)
        #expect(abs((result.confidence ?? 0) - 0.8) < 0.001)
        let timing = try result.timing(of: 5, startMs: 61_200, endMs: 63_200)
        #expect(timing.leadCs == 11 && timing.durations == [21, 38, 50, 20, 45])

        let parts = KaraokeSyllabifier.split("kimi no, koe")
        let karaoke = CueKaraoke(leadCs: timing.leadCs, syllables: zip(parts, timing.durations).map { .init(text: $0, durationCs: $1) })
        let script = ASSExporter.render([ExportableSubtitleCue(index: 1, startMs: 61_200, endMs: 63_200, text: "kimi no, koe", karaoke: karaoke)])
        #expect(script.contains(#",,{\k11}{\kf21}ki{\kf38}mi {\kf50}no, {\kf20}ko{\kf45}e"#))
    }

    @Test("Spans in the wrong order or outside of the line never give negative times")
    func disorder() throws {
        let result = WorkerAlignKaraokeSyllablesResult(model: "m", syllables: [
            .init(text: "a", startSeconds: 0.5, endSeconds: 1.2), .init(text: "b", startSeconds: 1.6, endSeconds: 1.7),
            .init(text: "c", startSeconds: 1.4, endSeconds: 1.5), .init(text: "d", startSeconds: 9, endSeconds: 9.5),
        ])
        let timing = try result.timing(of: 4, startMs: 1_000, endMs: 2_000)
        #expect(timing.leadCs == 0 && timing.durations == [60, 0, 40, 0])
        #expect(throws: KaraokeSyllableAlignmentError.self) { try result.timing(of: 3, startMs: 1_000, endMs: 2_000) }
        #expect(throws: KaraokeSyllableAlignmentError.self) { try result.timing(of: 4, startMs: 20_000, endMs: 21_000) }
    }

    @Test("A worker without the command says that it is not installed", arguments: [
        // What the worker of today answers: another name for the request, and no error status.
        event(#""kind":"error","errorCode":"unknown_command","message":"Unsupported command""#, id: "unknown", command: "test_engine"),
        event(#""kind":"error","errorCode":"unknown_command","message":"Unsupported command""#), "",
    ])
    func notInstalled(_ answer: String) async {
        await #expect(throws: KaraokeSyllableAlignmentError.notInstalled) {
            try await WorkerProcessClient.alignKaraokeSyllables(Self.payload, launch: Self.worker(answer))
        }
    }

    @Test("Any other failure keeps its own message")
    func otherFailures() async {
        await #expect { try await WorkerProcessClient.alignKaraokeSyllables(
            Self.payload, launch: Self.worker(Self.event(#""kind":"error","errorCode":"model_missing","message":"Download the aligner first""#))
        ) } throws: { $0.localizedDescription.contains("Download the aligner first") }
        await #expect { try await WorkerProcessClient.alignKaraokeSyllables(Self.payload, launch: Self.worker("", status: 3)) } throws: {
            !($0 is KaraokeSyllableAlignmentError)
        }
        await #expect(throws: KaraokeSyllableAlignmentError.unusable("The aligner returned no syllables.")) {
            try await WorkerProcessClient.alignKaraokeSyllables(Self.payload, launch: Self.worker(Self.event(#""kind":"result""#)))
        }
    }
}
