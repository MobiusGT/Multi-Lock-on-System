import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("ZGMFXBundleTests")
struct ZGMFXBundleTests {
    // MARK: - Fixtures

    private static let showID = UUID(uuidString: "5A1E0000-0000-4000-8000-000000000001")!
    private static let episodeID = UUID(uuidString: "5A1E0000-0000-4000-8000-000000000002")!

    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ZGMFXBundleTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makeManifest(
        episodeID: UUID = ZGMFXBundleTests.episodeID,
        showID: UUID? = ZGMFXBundleTests.showID,
        fingerprint: ZGMFXMediaFingerprint? = ZGMFXMediaFingerprint(
            filename: "Episode 01.mkv", durationMs: 1_420_000, byteSize: 734_003_200, partialHash: "abc123"
        )
    ) -> ZGMFXManifest {
        ZGMFXManifest(
            episodeID: episodeID,
            showID: showID,
            createdAt: Date(timeIntervalSince1970: 1_765_000_000.25),
            updatedAt: Date(timeIntervalSince1970: 1_765_003_600.5),
            sourceMediaFingerprint: fingerprint,
            appVersion: "1.2.0"
        )
    }

    private func makeBundle() async throws -> ZGMFXBundle {
        let snapshot = ShowPresetSnapshot(
            sourceLanguage: "jpn",
            bottomZone: .defaultBottomZone,
            hasTopZone: false,
            topZone: .defaultTopZone,
            exclusionMasks: [],
            styleSampleFilenames: [],
            timingRules: .default,
            glossaryEntries: [ShowGlossaryEntry(term: "Veda", readingOrAlias: "ヴェーダ", category: "Term")],
            customHonorifics: [
                CustomHonorificRule(suffix: "-dono", action: .replaceWith, replacement: "Lord", notes: "Samurai retainers"),
                CustomHonorificRule(suffix: "sama", action: .keep),
                CustomHonorificRule(suffix: "chan", action: .strip),
            ]
        )
        let line = KaraokeLine(
            index: 0, startMs: 1_000, endMs: 3_000, text: "きみ", romaji: "kimi", translation: "You",
            syllables: [
                KaraokeSyllable(text: "き", romaji: "ki", durationCs: 100),
                KaraokeSyllable(text: "み", romaji: "mi", durationCs: 100),
            ]
        )
        var config = KaraokeRenderConfig()
        config.layout = .verticalRight
        config.tagStyle = .kf
        let karaoke = ZGMFXKaraokeState(
            rawLyrics: "きみ\nあした",
            rawTranslation: "You\nTomorrow",
            requestedCutMode: .tvSize,
            songStartMs: 1_000,
            songEndMs: 90_000,
            renderConfig: config,
            document: KaraokeDocument(songStartMs: 1_000, songEndMs: 90_000, warnings: ["Check line 2"], lines: [line])
        )
        let signature = try await AcousticThemeFingerprint.makeSignature(label: "OP1", samples: Self.themeSamples())
        return ZGMFXBundle(
            manifest: makeManifest(),
            preset: ZGMFXPreset(
                name: "Celestial Being",
                honorificsPolicy: .keep,
                snapshot: snapshot,
                characterVoiceNotes: ["Setsuna": "Terse"]
            ),
            cueSheet: ZGMFXCueSheet(
                cues: [
                    ZGMFXCue(index: 1, startMs: 0, endMs: 1_500, text: "I am Gundam.", speakerLabel: "Setsuna",
                             flagReasons: ["lowConfidence"], isBookmarked: true, userApprovedTiming: true),
                    ZGMFXCue(index: 2, startMs: 1_600, endMs: 3_000, text: "Sign", isTypeset: true, typesetCategory: "Sign"),
                ],
                chapters: [MediaChapter(id: 1, title: "Opening", startMs: 0, endMs: 90_000)]
            ),
            karaoke: karaoke,
            templates: [ZGMFXTemplateFile(filename: "OP1 Template.ass", contents: Data("[Script Info]\n".utf8))],
            signatures: [signature]
        )
    }

    // MARK: - Bundle Codec

    @Test("Round-trips manifest, preset with customHonorifics, cues, karaoke state, templates and signatures")
    func roundTrip() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Episode 01.zgmfx", isDirectory: true)
        let bundle = try await makeBundle()

        try bundle.write(to: url)
        let fm = FileManager.default
        for path in ["manifest.json", "preset.json", "cues.json", "state/karaoke.json",
                     "templates/OP1 Template.ass", "signatures/01-OP1.json"] {
            #expect(fm.fileExists(atPath: url.appendingPathComponent(path).path), "missing \(path)")
        }

        let decoded = try ZGMFXBundle.read(from: url)
        #expect(decoded == bundle)
        #expect(decoded.preset?.customHonorifics.first?.suffix == "dono")
        #expect(decoded.preset?.customHonorifics.first?.action == .replaceWith)
        #expect(decoded.karaoke?.renderConfig.layout == .verticalRight)
        #expect(decoded.karaoke?.document?.lines.first?.romaji == "kimi")

        // Rewriting replaces the bundle atomically and stays byte-for-byte deterministic.
        let firstManifest = try Data(contentsOf: url.appendingPathComponent("manifest.json"))
        var updated = decoded
        updated.karaoke = nil
        try updated.write(to: url)
        #expect(!fm.fileExists(atPath: url.appendingPathComponent("state/karaoke.json").path))
        #expect(try Data(contentsOf: url.appendingPathComponent("manifest.json")) == firstManifest)
        #expect(try ZGMFXBundle.read(from: url) == updated)
    }

    @Test("Rejects traversal filenames, symlinked entries and non-bundle destinations")
    func pathTraversalRejection() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Episode.zgmfx", isDirectory: true)
        let base = try await makeBundle()

        for name in ["../escape.ass", "/etc/passwd.ass", "nested/op.ass", "..", ".hidden.ass", "op.sh", "a\\b.ass"] {
            var bundle = base
            bundle.templates = [ZGMFXTemplateFile(filename: name, contents: Data())]
            #expect(throws: ZGMFXBundle.BundleError.unsafePath(name)) { try bundle.write(to: url) }
        }
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("escape.ass").path))

        // Never overwrites a non-bundle destination such as source media.
        let media = root.appendingPathComponent("Episode.mkv")
        try Data("media".utf8).write(to: media)
        #expect(throws: ZGMFXBundle.BundleError.invalidDestination) { try base.write(to: media) }
        let occupied = root.appendingPathComponent("Occupied.zgmfx", isDirectory: true)
        try FileManager.default.createDirectory(at: occupied, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: occupied.appendingPathComponent("notes.txt"))
        #expect(throws: ZGMFXBundle.BundleError.destinationNotBundle) { try base.write(to: occupied) }
        #expect(try Data(contentsOf: media) == Data("media".utf8))

        // A symlink planted inside templates/ that points outside the bundle is refused on read.
        try base.write(to: url)
        let outside = root.appendingPathComponent("secret.ass")
        try Data("secret".utf8).write(to: outside)
        try FileManager.default.createSymbolicLink(
            at: url.appendingPathComponent("templates/link.ass"), withDestinationURL: outside
        )
        #expect(throws: ZGMFXBundle.BundleError.unsafePath("templates/link.ass")) { try ZGMFXBundle.read(from: url) }
    }

    @Test("Unsupported schema versions are refused")
    func unsupportedSchema() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Future.zgmfx", isDirectory: true)
        var manifest = makeManifest()
        manifest.schemaVersion = 99
        try ZGMFXBundle(manifest: manifest).write(to: url)
        #expect(throws: ZGMFXBundle.BundleError.unsupportedSchema(99)) { try ZGMFXBundle.read(from: url) }
        #expect(ZGMFXSyncDetector.detect(manifest: manifest, target: ZGMFXSyncTarget(episodeID: Self.episodeID)) == .incompatible)
    }

    @Test("ShowPreset JSON without customHonorifics decodes with an empty default and stable hash")
    func backwardCompatiblePresetDecoding() throws {
        let legacy = Data("""
        {
          "sourceLanguage": "jpn",
          "bottomZone": {"x": 0.1, "y": 0.75, "width": 0.8, "height": 0.2},
          "hasTopZone": false,
          "topZone": {"x": 0.1, "y": 0.05, "width": 0.8, "height": 0.2},
          "exclusionMasks": [],
          "styleSampleFilenames": [],
          "timingRules": {"minDisplayDurationMs": 800, "mergeGapThresholdMs": 150, "fixDroppedSpaces": true, "fixILLSwaps": true, "resolveOverlaps": true},
          "glossaryEntries": []
        }
        """.utf8)
        let snapshot = try JSONDecoder().decode(ShowPresetSnapshot.self, from: legacy)
        #expect(snapshot.customHonorifics.isEmpty)

        let rule = try JSONDecoder().decode(
            CustomHonorificRule.self, from: Data(#"{"suffix": " -senpai ", "action": "strip"}"#.utf8)
        )
        #expect(rule.suffix == "senpai")
        #expect(rule.replacement.isEmpty && rule.notes.isEmpty)

        var withRules = snapshot
        withRules.customHonorifics = [rule]
        #expect(ShowPresetFingerprint.presetHash(snapshot: withRules) != ShowPresetFingerprint.presetHash(snapshot: snapshot))
    }

    // MARK: - Sync Mode Auto-Detection

    @Test("Sync mode: same episode or media → full import, same show → season carryover, other show → incompatible")
    func syncModeDetection() {
        let manifest = makeManifest()
        let media = manifest.sourceMediaFingerprint!

        #expect(ZGMFXSyncDetector.detect(manifest: manifest, target: ZGMFXSyncTarget(episodeID: Self.episodeID)) == .sameEpisodeFullImport)

        var renamed = media
        renamed.filename = "Renamed.mkv"
        let byMedia = ZGMFXSyncTarget(episodeID: UUID(), showID: UUID(), sourceMediaFingerprint: renamed)
        #expect(ZGMFXSyncDetector.detect(manifest: manifest, target: byMedia) == .sameEpisodeFullImport)

        let otherMedia = ZGMFXMediaFingerprint(filename: "Episode 02.mkv", durationMs: 1_421_000, byteSize: 700_000_000, partialHash: "def456")
        let nextEpisode = ZGMFXSyncTarget(episodeID: UUID(), showID: Self.showID, sourceMediaFingerprint: otherMedia)
        let carryover = ZGMFXSyncDetector.detect(manifest: manifest, target: nextEpisode)
        #expect(carryover == .seasonCarryover)
        #expect(carryover.payload.contains([.glossary, .customHonorifics, .templates, .signatures]))
        #expect(!carryover.payload.contains(.cues))
        #expect(!carryover.payload.contains(.karaoke))
        #expect(ZGMFXSyncMode.sameEpisodeFullImport.payload.contains([.cues, .karaoke, .preset, .glossary, .templates]))

        #expect(ZGMFXSyncDetector.detect(manifest: manifest, target: ZGMFXSyncTarget(episodeID: UUID())) == .seasonCarryover)
        #expect(ZGMFXSyncDetector.detect(manifest: manifest, target: ZGMFXSyncTarget(episodeID: UUID(), showID: UUID())) == .incompatible)
    }

    @Test("Media fingerprint hashes head and tail and survives renames")
    func mediaFingerprint() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        var bytes = Data((0..<(3 << 20)).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let a = root.appendingPathComponent("a.mkv")
        try bytes.write(to: a)
        let b = root.appendingPathComponent("b.mkv")
        try bytes.write(to: b)
        bytes[bytes.count - 1] ^= 0xFF
        let c = root.appendingPathComponent("c.mkv")
        try bytes.write(to: c)

        let fa = try ZGMFXMediaFingerprint.make(fileURL: a, durationMs: 1_000)
        let fb = try ZGMFXMediaFingerprint.make(fileURL: b, durationMs: 1_000)
        let fc = try ZGMFXMediaFingerprint.make(fileURL: c, durationMs: 1_000)
        #expect(fa.partialHash.count == 64)
        #expect(fa.byteSize == Int64(3 << 20))
        #expect(fa.matches(fb))
        #expect(!fa.matches(fc))
    }

    // MARK: - Acoustic Theme Fingerprint

    private static let sampleRate = AcousticThemeFingerprint.sampleRate

    /// Deterministic LCG so the synthetic "WAV" content is identical on every run.
    private struct SeededNoise {
        var state: UInt64
        mutating func next() -> Float {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Float(Int64(bitPattern: state >> 11) % 2_000_001 - 1_000_000) / 1_000_000
        }
    }

    /// Chord sequence (`notes` per second, 3 partials each) with an optional linear chirp,
    /// quantized through 16-bit PCM like a decoded WAV.
    private static func synth(
        seconds: Double,
        noteSeconds: Double,
        baseHz: [Double],
        chirp: ClosedRange<Double>? = nil,
        noise: Float = 0,
        seed: UInt64 = 1
    ) -> [Float] {
        let count = Int(seconds * Double(sampleRate))
        var rng = SeededNoise(state: seed)
        return (0..<count).map { index in
            let t = Double(index) / Double(sampleRate)
            let note = Int(t / noteSeconds)
            let root = baseHz[note % baseHz.count]
            var value = 0.0
            for (partial, gain) in [(1.0, 0.25), (1.5, 0.15), (2.0, 0.1)] {
                value += gain * sin(2 * .pi * root * partial * t)
            }
            if let chirp {
                let rate = (chirp.upperBound - chirp.lowerBound) / seconds
                value += 0.12 * sin(2 * .pi * (chirp.lowerBound * t + 0.5 * rate * t * t))
            }
            let sample = Float(value) + noise * rng.next()
            return Float(Int16(max(-1, min(1, sample)) * 32_767)) / 32_767
        }
    }

    private static func themeSamples() -> [Float] {
        synth(seconds: 6, noteSeconds: 0.5,
              baseHz: [262, 392, 330, 523, 294, 440, 349, 587, 247, 370, 415, 311],
              chirp: 400...3_200)
    }

    private static func episodeSamples(themeAt offset: Double?) -> [Float] {
        var episode = synth(seconds: 30, noteSeconds: 0.37,
                            baseHz: [180, 610, 275, 830, 455, 205, 720], noise: 0.02, seed: 7)
        if let offset {
            let theme = themeSamples()
            let start = Int(offset * Double(sampleRate))
            for (index, sample) in theme.enumerated() {
                episode[start + index] = 0.8 * sample + 0.2 * episode[start + index]
            }
        }
        return episode
    }

    @Test("Locates a stored OP theme inside a new episode within one hop")
    func acousticMatchLocatesTheme() async throws {
        let signature = try await AcousticThemeFingerprint.makeSignature(label: "OP1", samples: Self.themeSamples())
        #expect(signature.durationMs == 6_000)
        #expect(signature.quantizedFrames.count == signature.frameCount * AcousticThemeFingerprint.bandCount)

        let decoded = try JSONDecoder().decode(AcousticThemeSignature.self, from: JSONEncoder().encode(signature))
        #expect(decoded == signature)

        let match = try #require(
            try await AcousticThemeFingerprint.match(signature: decoded, in: Self.episodeSamples(themeAt: 11.37))
        )
        let hopMs = AcousticThemeFingerprint.hopLength * 1000 / Self.sampleRate
        #expect(abs(match.startMs - 11_370) <= hopMs)
        #expect(abs(match.endMs - 17_370) <= hopMs)
        #expect(match.label == "OP1")
        #expect(match.confidence >= 0.65 && match.confidence <= 1)
    }

    @Test("Unrelated audio returns nil and bad inputs throw")
    func acousticMatchRejectsUnrelatedAudio() async throws {
        let signature = try await AcousticThemeFingerprint.makeSignature(label: "ED1", samples: Self.themeSamples())
        let unrelated = Self.episodeSamples(themeAt: nil)
        #expect(try await AcousticThemeFingerprint.match(signature: signature, in: unrelated) == nil)
        let best = try #require(try await AcousticThemeFingerprint.match(signature: signature, in: unrelated, threshold: 0))
        #expect(best.confidence < 0.25)

        let shortClip = [Float](repeating: 0.1, count: 1_000)
        #expect(try await AcousticThemeFingerprint.match(signature: signature, in: shortClip) == nil)
        await #expect(throws: AcousticThemeFingerprint.FingerprintError.unsupportedSampleRate(44_100)) {
            try await AcousticThemeFingerprint.match(signature: signature, in: shortClip, sampleRate: 44_100)
        }
        await #expect(throws: AcousticThemeFingerprint.FingerprintError.silent) {
            try await AcousticThemeFingerprint.makeSignature(label: "Silence", samples: [Float](repeating: 0, count: 32_000))
        }
    }
}
