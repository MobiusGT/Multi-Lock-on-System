import Foundation
@testable import MultiLockOnSystemKit
import Testing

@Suite("22i Kugiri model and pipeline")
struct Milestone22iKitTests {
    private let pin = KaraokeRefinerModel.kugiri

    @Test func catalogAndDownload() throws {
        let spec = try #require(LocalModelSpec.catalog.first { $0.repoID == "boonyakorn-tan/kugiri" })
        #expect(spec.kind == .forcedAlignment && spec.runtimeTag == "MLX")
        #expect(spec.licenseTag == "CC-BY-NC-SA-4.0" && spec.datasetNotice?.contains("non-commercial") == true)
        #expect(spec.peakRAMGB == 0.4 && spec.estimatedStorageGB == 0.02 && pin.checkpointByteSize == 19_921_300)
        #expect(spec.downloadRevision == "4727708732f99dbd4d262c29fe2585ddbf945bba")
        #expect(spec.downloadAllowPatterns == ["refiner-2.safetensors"])
        #expect(spec.expectedFileSHA256 == ["refiner-2.safetensors": "da72eb3f386fc4002f457e16987a7ce4eac491d362b2bda1ed563a16a7566bb4"])
        #expect(KaraokeModelStep.classify(spec) == .timingRefinement)
        #expect(KaraokeModelStep.timingRefinement.title == "Step 4 — Fine-Timing Refinement")
        let args = ModelCacheScanner.downloadCommandArguments(spec: spec, destinationDirectory: .temporaryDirectory)
        #expect(args.suffix(7) == ["--revision", pin.pinnedRevision, "--allow_patterns", pin.checkpointFilename,
                                   "--expected_file_sha256", pin.checkpointFilename, pin.checkpointSHA256])
        #expect(try JSONDecoder().decode(LocalModelSpec.self, from: JSONEncoder().encode(spec)) == spec)
        let old = Data(#"{"id":"old","displayName":"Old","repoID":"a/b","kind":"Forced Alignment"}"#.utf8)
        let restored = try JSONDecoder().decode(LocalModelSpec.self, from: old)
        #expect(restored.expectedFileSHA256 == nil && restored.downloadRevision == nil)
    }

    @Test func verifiesStandaloneFile() throws {
        var spec = try #require(LocalModelSpec.catalog.first { $0.repoID == pin.rawValue })
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = root.appending(path: spec.directoryName)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let checkpoint = dir.appending(path: pin.checkpointFilename)
        spec.expectedFileSHA256 = [pin.checkpointFilename: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"]
        try Data("abc".utf8).write(to: checkpoint)
        #expect(ModelCacheScanner.scan(spec: spec, rootDirectory: root).presence == .verified)
        try Data("bad".utf8).write(to: checkpoint)
        try Data("{}".utf8).write(to: dir.appending(path: "config.json"))
        #expect(ModelCacheScanner.scan(spec: spec, rootDirectory: root).presence == .incomplete)
    }

    @Test func independentFallbacks() {
        var config = KaraokePipelineConfiguration()
        config.vocalIsolation = .kimVocal2
        let installed = LocalModelSpec.vocalAndAlignmentCatalog.map {
            LocalModelStatus(spec: $0, directoryURL: .temporaryDirectory, presence: .verified, sizeBytes: 1, fileCount: 1)
        }
        #expect(config.readiness(statuses: []).timingRefiner == .notUsed)
        config.refineWithKugiri = true
        let missing = config.readiness(statuses: installed.filter { $0.spec.repoID != pin.rawValue })
        #expect(missing.canAlign && !missing.fallsBackToRawMix && missing.rawMixFallbackWarning == nil)
        #expect(missing.refinerFallbackWarning?.contains("Kugiri") == true && !missing.timingRefiner.isReady)
        let effective = missing.effectivePipeline(from: config)
        #expect(effective.vocalIsolation == .kimVocal2 && !effective.refineWithKugiri)
        let ready = config.readiness(statuses: installed)
        #expect(ready.isReady && ready.timingRefiner == .ready("Downloaded"))
        let noVoice = config.readiness(statuses: installed.filter { $0.spec.repoID != config.vocalIsolation.rawValue })
        #expect(noVoice.fallsBackToRawMix && noVoice.effectivePipeline(from: config).usesKugiri)
        config.aligner = .qwen3
        #expect(config.readiness(statuses: []).timingRefiner == .notUsed)
    }

    @Test func protocolAndOldSettings() throws {
        var config = try JSONDecoder().decode(KaraokePipelineConfiguration.self, from: Data("{}".utf8))
        var payload = WorkerAlignKaraokeSyllablesPayload(audioPath: "/song", startMs: 0, endMs: 500, text: "ka", model: .mmsKaraokeJapanese)
        config.apply(to: &payload, vocalCacheDirectory: nil)
        #expect(!config.refineWithKugiri)
        #expect(try !String(decoding: JSONEncoder().encode(payload), as: UTF8.self).contains("kugiriRefinerModel"))
        config.refineWithKugiri = true
        config.apply(to: &payload, vocalCacheDirectory: nil)
        #expect(try JSONDecoder().decode(KaraokePipelineConfiguration.self, from: JSONEncoder().encode(config)) == config)
        #expect(try JSONDecoder().decode(WorkerAlignKaraokeSyllablesPayload.self, from: JSONEncoder().encode(payload)).kugiriRefinerModel == pin.rawValue)
        payload.model = KaraokeAlignerModel.qwen3.rawValue
        config.apply(to: &payload, vocalCacheDirectory: nil)
        #expect(payload.kugiriRefinerModel == nil)
        let reply = Data(#"{"model":"mms","syllables":[],"refinedByKugiri":true}"#.utf8)
        #expect(try JSONDecoder().decode(WorkerAlignKaraokeSyllablesResult.self, from: reply).refinedByKugiri == true)
    }
}
