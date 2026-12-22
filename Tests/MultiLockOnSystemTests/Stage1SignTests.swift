import CoreGraphics
import Foundation
import ImageIO
import MultiLockOnSystemKit
import Testing
@testable import MultiLockOnSystem

@Suite("Stage 1 signs outside the zones", .enabled(if: HardsubFixture.ffmpeg != nil && HardsubFixture.ffprobe != nil))
struct Stage1SignTests {
    private func extract(
        _ lines: [HardsubFixture.Line], frames: Int, pan: Double = 2, language: String = "jpn",
        paint: (@Sendable (Int, CGContext) -> Void)? = nil
    ) async throws -> (times: [Int], cues: [CachedStage1Cue], sizes: [UUID: CGSize]) {
        let root = FileManager.default.temporaryDirectory.appending(path: "signs-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "clip.avi")
        return try await Task.detached(executorPreference: MediaScanExecutor.shared) {
            let times = try HardsubFixture.write(
                to: url, frames: frames, lines: lines, pan: pan, codec: HardsubFixture.xvidAVI, paint: paint
            )
            let cues = try await HardsubFixture.runStage1(url, frames: frames, root: root, language: language, findsSigns: true)
            let names = Dictionary(uniqueKeysWithValues: cues.compactMap { cue in cue.cropFilename.map { ($0, cue.id) } })
            var sizes: [UUID: CGSize] = [:]
            for path in try FileManager.default.subpathsOfDirectory(atPath: root.path) {
                let file = root.appending(path: path)
                guard let id = names[file.lastPathComponent], let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { continue }
                sizes[id] = CGSize(width: image.width, height: image.height)
            }
            return (times, cues, sizes)
        }.value
    }

    @Test("A sign gets its own crop, its exact times and its place, and dialogue stays out")
    func storeRoom() async throws {
        let result = try await extract([
            .init("Where did they put the boxes?", 20..<75),
            .init("Store room 03", 48..<120, midX: 0.32, midY: 0.33),
            .init("Down the hall, past the stairs\non the left side of the lobby\nnext to the old elevator", 90..<150, midY: 0.90),
        ], frames: 170)
        let signs = result.cues.filter(\.isTypesetSweepProbe)
        #expect(signs.count == 1, "\(signs.map(\.rawText))")
        #expect(result.cues.count == 3, "\(result.cues.map(\.rawText))")
        let sign = try #require(signs.first)
        #expect(sign.rawText == "Store room 03")
        #expect(abs(sign.startMs - result.times[48]) <= 50 && abs(sign.endMs - result.times[120]) <= 50, "\(sign.startMs)-\(sign.endMs)")
        let size = try #require(result.sizes[sign.id])
        #expect(size.width < 320 && size.height < 80, "\(size)")

        let bounds = try #require(sign.typesetBounds)
        var options = SubtitleExportOptions()
        (options.videoWidth, options.videoHeight) = (640, 480)
        let ass = ASSExporter.render([ExportableSubtitleCue(
            index: 1, startMs: sign.startMs, endMs: sign.endMs, zone: .top, text: sign.rawText, isTypeset: true, typesetBounds: bounds
        )], options: options)
        let match = try #require(ass.firstMatch(of: /\\an5\\pos\((\d+),(\d+)\)/))
        #expect(abs((Int(match.1) ?? 0) - 205) <= 8 && abs((Int(match.2) ?? 0) - 158) <= 10, "\(match.0)")
    }

    @Test("Japanese credits, flashes and moving signs give no cue", arguments: [0.0, 2.0])
    func nothingToTranslate(pan: Double) async throws {
        let result = try await extract([
            .init("企画プロデューサー\n山田太郎\n音楽監督\n鈴木一郎", 10..<130, midX: 0.5, midY: 0.62),
            .init("BANG", 60..<62, midX: 0.3, midY: 0.3),
        ], frames: 140, pan: pan) { frame, context in
            for (row, character) in "監督佐藤次郎".enumerated() {
                HardsubFixture.draw(String(character), midX: 0.88, midY: 0.2 + Double(row) * 0.07, alpha: 1, in: context)
            }
            HardsubFixture.draw("STATION", midX: 0.1 + Double(frame) * 0.006, midY: 0.18, alpha: 1, in: context)
        }
        #expect(result.cues.isEmpty, "\(result.cues.map(\.rawText))")
    }
}
