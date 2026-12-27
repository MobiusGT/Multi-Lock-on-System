import Foundation
import MultiLockOnSystemKit
import SwiftData
import Testing
@testable import MultiLockOnSystem

@Suite("21k · Export sheet and Show Presets")
@MainActor
struct Milestone21kAppTests {
    @Test func cleanCopyIsPerShow() throws {
        let container = try ModelContainer(for: ShowPreset.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let first = ShowPreset(name: "North"), other = ShowPreset(name: "South")
        container.mainContext.insert(first)
        container.mainContext.insert(other)
        let hash = first.presetHash
        #expect(!first.cleanCopy && !other.cleanCopy)
        first.cleanCopy = true
        try container.mainContext.save()
        let fresh = ModelContext(container)
        let shows = try fresh.fetch(FetchDescriptor<ShowPreset>())
        #expect(shows.first { $0.uid == first.uid }?.cleanCopy == true)
        #expect(shows.first { $0.uid == other.uid }?.cleanCopy == false)
        #expect(first.presetHash == hash)
    }

    @Test func sheetWritesReviewAndCleanFiles() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID()
        let cue = SubtitleCue(
            jobUID: id, index: 1, startMs: 100, endMs: 2010, engineAText: "", engineBText: "",
            editedText: "Rooftop", sttOriginal: "屋上", sttRomanized: "okujou", sttEnglish: "Roof",
            cropFilename: "/Users/private/shot.png"
        )
        cue.cueLocks = [.text, .startTime]
        cue.isBookmarked = true
        cue.userApprovedTiming = true
        cue.sttSpeakerLabel = "Blue"
        let preset = ShowPreset(name: "Night")
        var request = ExportContext(
            id: id, isComparison: false, sourcePath: "", mediaPath: "", trackPath: nil,
            revisions: [], chapters: [], hasOrderedChapters: false, durationMs: 3000, honorificsPolicy: "",
            glossary: [], presetUID: preset.uid, glossaryEntries: [], sceneBoundaries: [],
            sceneCutsCacheDirectory: nil, opening: nil, ending: nil,
            options: .init(title: "North"), table: ExportCueTable([cue])
        )
        let baseline = ASSExporter.render(request.table.cues, options: request.options)
        let fingerprint = request.computeMasteringFingerprint().fingerprint
        let track = ASSReviewMetadata.Track(title: "Roof", language: "eng", isDefault: false, isForced: true)
        request.options.configureReviewComments(exportsASS: true, cleanCopy: preset.cleanCopy, track: track)
        let url = try #require(try request.write(to: root, format: .ass).assURL)
        let script = try String(contentsOf: url, encoding: .utf8)
        let result = try #require(try ASSReviewMetadata.read(script))
        let row = try #require(result.records.first)
        #expect(result.file.track == track && row.cue.cueID == cue.uid)
        #expect(row.stt == cue.sttOriginal && row.romaji == cue.sttRomanized && row.ai == cue.sttEnglish)
        #expect(row.cue.isBookmarked && row.cue.userApprovedTiming && row.cue.locks == cue.cueLocks)
        #expect(row.cue.speakerLabel == cue.sttSpeakerLabel)
        #expect(request.computeMasteringFingerprint().fingerprint == fingerprint)

        preset.cleanCopy = true
        request.options.configureReviewComments(exportsASS: true, cleanCopy: preset.cleanCopy, track: track)
        let clean = try #require(try request.write(to: root, format: .ass).assURL)
        #expect(try Data(contentsOf: clean) == Data(baseline.utf8))
        request.options.configureReviewComments(exportsASS: false, cleanCopy: false, track: track)
        #expect(!request.options.includeReviewMetadata)
    }

    @Test func comparisonAndTrackBuilder() throws {
        var source = SubCompareRow(rowIndex: 3, cells: [:], status: .identical, masterText: "Wind",
            originalCC: "風", romaji: "kaze", aiTranslation: "Wind", isBookmarked: true)
        source.cueLocks = .timing
        let table = ExportCueTable(rows: [source], cues: [.init(index: 3, startMs: 5, endMs: 3000, text: "Wind")])
        let cue = try #require(table.trackBuilderInputs.first?.cue)
        #expect(cue == table.cues.first)
        #expect(cue.cueID == source.id && cue.cueLocks == .timing && cue.isBookmarked)
        #expect(cue.sttOriginal == source.originalCC && cue.sttRomanized == source.romaji && cue.sttEnglish == source.aiTranslation)
    }
}
