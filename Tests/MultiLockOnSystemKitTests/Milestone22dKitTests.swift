import Foundation
@testable import MultiLockOnSystemKit
import Testing

@Suite("22d Karaoke alignment, wave 2")
struct Milestone22dKitTests {
    private static let newKeys: Set = ["detectHeldNotes", "retryWeakLinesOnVocals", "retryVocalIsolationModel"]

    private static func sent(_ change: (inout KaraokePipelineConfiguration) -> Void) throws -> (WorkerAlignKaraokeSyllablesPayload, Set<String>) {
        var pipeline = KaraokePipelineConfiguration()
        change(&pipeline)
        var payload = WorkerAlignKaraokeSyllablesPayload(
            audioPath: "/tmp/song.wav", startMs: 0, endMs: 2_000, text: "kimi", model: .mmsKaraokeJapanese
        )
        pipeline.apply(to: &payload, vocalCacheDirectory: nil)
        let data = try JSONEncoder().encode(payload)
        #expect(try JSONDecoder().decode(WorkerAlignKaraokeSyllablesPayload.self, from: data) == payload)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return (payload, Set(object.keys))
    }

    private static func statuses(_ models: [KaraokeVocalIsolationModel], presence: LocalModelPresence = .verified) throws -> [LocalModelStatus] {
        try models.map { model in
            let spec = try #require(LocalModelSpec.catalog.first { $0.repoID == model.rawValue })
            return LocalModelStatus(spec: spec, directoryURL: URL(filePath: "/tmp/\(spec.id)"), presence: presence, sizeBytes: 1, fileCount: 1)
        }
    }

    @Test("Older settings keep both options off, and new ones come back")
    func storage() throws {
        let old = Data(#"{"vocalIsolation":"off","splitsMorae":false,"comparesRawAndDry":true,"animationName":"Mine"}"#.utf8)
        let read = try JSONDecoder().decode(KaraokePipelineConfiguration.self, from: old)
        #expect(!read.detectHeldNotes && !read.retryWeakLinesOnVocals && read.retrySeparator == nil)
        #expect(!read.splitsMorae && read.comparesRawAndDry && read.animationName == "Mine")

        var pipeline = KaraokePipelineConfiguration()
        (pipeline.detectHeldNotes, pipeline.retryWeakLinesOnVocals) = (true, true)
        #expect(try JSONDecoder().decode(KaraokePipelineConfiguration.self, from: JSONEncoder().encode(pipeline)) == pipeline)

        // The separator belongs to this Mac and this run.
        var resolved = pipeline
        resolved.retrySeparator = .kimVocal2
        #expect(try JSONDecoder().decode(KaraokePipelineConfiguration.self, from: JSONEncoder().encode(resolved)) == pipeline)
    }

    @Test("The request has nothing new while both options are off")
    func offIsOmitted() throws {
        let (payload, keys) = try Self.sent { $0.retrySeparator = .kimVocal2 }
        #expect(payload.detectHeldNotes == nil && payload.retryWeakLinesOnVocals == nil && payload.retryVocalIsolationModel == nil)
        #expect(keys.isDisjoint(with: Self.newKeys))
    }

    @Test("Each option is sent by itself")
    func onIsSent() throws {
        let held = try Self.sent { $0.detectHeldNotes = true }
        #expect(held.0.detectHeldNotes == true && held.1.intersection(Self.newKeys) == ["detectHeldNotes"])
        let retry = try Self.sent { ($0.retryWeakLinesOnVocals, $0.retrySeparator) = (true, .leadAndBacking) }
        #expect(retry.0.retryWeakLinesOnVocals == true && retry.0.vocalIsolationModel == nil)
        #expect(retry.0.retryVocalIsolationModel == KaraokeVocalIsolationModel.leadAndBacking.rawValue)
    }

    @Test("No retry with full isolation, without a separator, or with SubRoformer", arguments: [
        (KaraokeVocalIsolationModel.kimVocal2, KaraokeVocalIsolationModel.kimVocal2), (.fourStems, .kimVocal2),
        (.rawMix, nil), (.rawMix, .fourStems), (.rawMix, .rawMix),
    ] as [(KaraokeVocalIsolationModel, KaraokeVocalIsolationModel?)])
    func retryIsLeftOut(isolation: KaraokeVocalIsolationModel, separator: KaraokeVocalIsolationModel?) throws {
        let (_, keys) = try Self.sent {
            ($0.vocalIsolation, $0.retryWeakLinesOnVocals, $0.retrySeparator) = (isolation, true, separator)
        }
        #expect(keys.isDisjoint(with: Self.newKeys))
        var pipeline = KaraokePipelineConfiguration()
        (pipeline.vocalIsolation, pipeline.retryWeakLinesOnVocals, pipeline.retrySeparator) = (isolation, true, separator)
        #expect((pipeline.weakLineRetryWarning != nil) == (isolation == .rawMix), "Only a missing separator is worth a warning")
    }

    @Test("The separator for weak lines is on this Mac and never SubRoformer")
    func separator() throws {
        func found(_ statuses: [LocalModelStatus], downloading: String? = nil) -> KaraokeVocalIsolationModel? {
            KaraokePipelineConfiguration.installedRetrySeparator(in: statuses, downloadingModelID: downloading)
        }
        #expect(found([]) == nil)
        #expect(found(try Self.statuses([.fourStems])) == nil)
        #expect(found(try Self.statuses([.fourStems, .idolAndDuet])) == .idolAndDuet)
        #expect(found(try Self.statuses([.kimVocal2], presence: .incomplete)) == nil)
        let kim = try Self.statuses([.kimVocal2])
        #expect(found(kim) == .kimVocal2 && found(kim, downloading: kim[0].spec.id) == nil)
        #expect(KaraokeVocalIsolationModel.allCases.filter(\.runsInWorker) == [.kimVocal2, .leadAndBacking, .leadAndBackingBecruily, .idolAndDuet])
    }

    @Test("A missing model for Vocal Isolation never starts the retry in its place")
    func downgrade() throws {
        var pipeline = KaraokePipelineConfiguration()
        pipeline.retryWeakLinesOnVocals = true
        let statuses = try Self.statuses([.kimVocal2])
        let ready = pipeline.readiness(statuses: statuses).effectivePipeline(from: pipeline)
        #expect(ready.retrySeparator == .kimVocal2 && ready.activelyRetriesWeakLines)
        pipeline.vocalIsolation = .leadAndBacking
        let downgraded = pipeline.readiness(statuses: statuses).effectivePipeline(from: pipeline)
        #expect(downgraded.vocalIsolation == .rawMix && !downgraded.activelyRetriesWeakLines && downgraded.weakLineRetryWarning == nil)
    }
}
