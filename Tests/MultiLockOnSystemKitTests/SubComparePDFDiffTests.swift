import CoreGraphics
import CoreText
import Foundation
@testable import MultiLockOnSystemKit
import PDFKit
import Testing

/// 18f: the Diff PDF marks the same characters as the Sub Compare cards.
@Suite("Sub Compare Diff PDF, character by character")
struct SubComparePDFDiffTests {
    private typealias Run = SubComparePDFExporter.DiffRun

    private func tracks(_ texts: [String], offsetMs: Int = 95) -> [SubCompareTrack] {
        texts.enumerated().map { slot, text in
            SubCompareTrack(slotIndex: slot, label: "Release \(slot + 1)", cues: [
                SubCompareCue(index: 1, startMs: 533_030 + slot * offsetMs, endMs: 536_000 + slot * offsetMs, text: text),
            ])
        }
    }

    /// The runs of each track, with `[exact]` and `(shared)` around the marked ones.
    private func marked(_ texts: [String]) throws -> [String] {
        let row = try #require(SubCompareAligner.align(tracks: tracks(texts), autoEstimateOffsets: false).rows.first)
        return try texts.indices.map { slot in
            let segments = try #require(row.cells[slot]?.wordDiff)
            let runs = SubComparePDFExporter.runs(for: segments)
            #expect(runs.map(\.text).joined() == segments.map(\.text).joined())
            return Self.marked(runs)
        }
    }

    private static func marked(_ runs: [SubComparePDFExporter.DiffRun]) -> String {
        runs.map { run in
            switch run.tier {
            case .plain: run.text
            case .shared: "(\(run.text))"
            case .exact: "[\(run.text)]"
            }
        }.joined()
    }

    @Test("Only the letters that differ are exact", arguments: [
        ("Fight now", "fight now", ["[F](ight) now", "[f](ight) now"]),
        ("Hey, Momiji!", "Hey, Monii!", ["Hey, (Mo)[m](i)[j](i)!", "Hey, (Mo)[n](i)(i)!"]),
        ("You are from Class 1-4.", "You are from Glass 1-4.", ["You are from [C](lass) 1-4.", "You are from [G](lass) 1-4."]),
        ("私は行くよ", "私は来くよ", ["(私は)[行](くよ)", "(私は)[来](くよ)"]),
        ("Same line.", "Same line.", ["Same line.", "Same line."]),
    ])
    func tiers(first: String, second: String, expected: [String]) throws {
        let found = try marked([first, second])
        #expect(found.map { $0.replacing(")(", with: "") } == expected.map { $0.replacing(")(", with: "") })
    }

    @Test("Only the digits of a time that differ are exact")
    func times() {
        let runs = SubComparePDFExporter.runs(for: SubCompareWordDiff.compareTime("00:08:53.030", to: ["00:08:53.125"]))
        #expect(runs == [Run(text: "00:08:53.", tier: .shared), Run(text: "030", tier: .exact)])
    }

    @Test("Spaces between changed words stay plain, and a space that differs is marked")
    func spaces() {
        let runs = SubComparePDFExporter.runs(for: [
            .init(kind: .changed, text: "a b ", isExact: false), .init(kind: .changed, text: " ", isExact: true),
        ])
        #expect(runs == [
            Run(text: "a", tier: .shared), Run(text: " ", tier: .plain), Run(text: "b", tier: .shared),
            Run(text: " ", tier: .plain), Run(text: " ", tier: .exact),
        ])
    }

    @Test("No highlight covers another one, also where a line wraps", arguments: [40, 90, 200] as [CGFloat])
    func rectangles(width: CGFloat) throws {
        let words = Array(repeating: ["Mo", "m", "iji ", "駅", "で", "会", "おう "], count: 12).flatMap(\.self)
        let string = NSMutableAttributedString(string: "")
        var highlights: [(range: NSRange, tier: Run.Tier, color: CGColor)] = []
        let color = CGColor(gray: 0, alpha: 1)
        for (index, word) in words.enumerated() {
            let tier: Run.Tier = index.isMultiple(of: 2) ? .shared : .exact
            let font = CTFontCreateWithName((tier == .exact ? "Helvetica-Bold" : "Helvetica") as CFString, 11, nil)
            let part = NSAttributedString(string: word, attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
            highlights.append((NSRange(location: string.length, length: part.length), tier, color))
            string.append(part)
        }
        var block = SubComparePDFExporter.Block()
        let bottom = try block.append(string, x: 10, top: 5, width: width, highlights: highlights)
        #expect(block.lines.count > 1)
        #expect(Set(block.marks.map(\.tier)) == [.shared, .exact])
        for (index, mark) in block.marks.enumerated() {
            #expect(mark.rect.minX >= 10 && mark.rect.maxX <= 10 + width + 0.01 && mark.rect.maxY <= bottom + 0.01)
            for other in block.marks[(index + 1)...] {
                let overlap = mark.rect.intersection(other.rect)
                #expect(overlap.isNull || overlap.width < 0.01 || overlap.height < 0.01, "\(mark.rect) \(other.rect)")
            }
        }
    }

    @Test("The PDF has the text of both tracks, the red letters and the light tint", arguments: [
        ["Fight", "fight"], ["Momiji", "Monii"], ["Class", "Glass"], ["行くよ", "来くよ"],
    ])
    func pdf(texts: [String]) async throws {
        let (changed, text) = try await render(tracks(texts))
        for part in texts + ["00:08:53.030", "00:08:53.125"] { #expect(text.contains(part), "\(part) in \(text)") }
        #expect(changed.red > 10)
        #expect(changed.tint > 100)

        let (same, _) = try await render(tracks([texts[0], texts[0]], offsetMs: 0))
        #expect(same.red == 0 && same.tint == 0)
    }

    @Test("Long lines in three tracks keep every page and word")
    func pages() async throws {
        let cues = { (word: String) in (0..<16).map { index in
            SubCompareCue(index: index + 1, startMs: index * 4_000, endMs: index * 4_000 + 3_000,
                          text: "\(index): \(word) waits, 駅の前で待っている, until the last train of the night leaves")
        } }
        let tracks = ["Momiji", "Monii", "momiji"].enumerated().map {
            SubCompareTrack(slotIndex: $0.offset, label: "Release \($0.offset + 1)", cues: cues($0.element))
        }
        let rows = SubCompareAligner.align(tracks: tracks, autoEstimateOffsets: false).rows
        let data = try await SubComparePDFExporter(tracks: tracks, rows: rows, anchorSlot: 0).render(options: .init())
        let document = try #require(PDFDocument(data: data))
        #expect(document.pageCount > 1)
        let text = (document.string ?? "").filter { !$0.isWhitespace }
        #expect(text.components(separatedBy: "Momiji").count == 17)
        #expect(text.components(separatedBy: "Monii").count == 17)
        #expect(text.components(separatedBy: "駅の前で待っている").count == 49)
    }

    /// Renders the report, and counts the pixels of its first page in the two diff colors.
    private func render(_ tracks: [SubCompareTrack]) async throws -> (colors: (red: Int, tint: Int), text: String) {
        let rows = SubCompareAligner.align(tracks: tracks, autoEstimateOffsets: false).rows
        let data = try await SubComparePDFExporter(tracks: tracks, rows: rows, anchorSlot: 0).render(options: .init())
        #expect(data.starts(with: Data("%PDF".utf8)))
        // `MLS_PDF_OUT` keeps the reports with differences, to look at them.
        if let folder = ProcessInfo.processInfo.environment["MLS_PDF_OUT"], tracks[0].cues[0].text != tracks[1].cues[0].text {
            try data.write(to: URL(filePath: folder).appending(path: "\(tracks[0].cues[0].text)-\(tracks[1].cues[0].text).pdf"))
        }
        let document = try #require(PDFDocument(data: data))
        #expect(document.pageCount == 1)
        let page = try #require(document.page(at: 0)?.pageRef)
        let size = page.getBoxRect(.mediaBox).size, scale = 1
        let width = Int(size.width) * scale, height = Int(size.height) * scale
        let sRGB = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try #require(CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            context.drawPDFPage(page)
        }
        var red = 0, tint = 0
        for index in stride(from: 0, to: pixels.count, by: 4) where pixels[index] > pixels[index + 1] {
            let (r, g, b) = (Int(pixels[index]), Int(pixels[index + 1]), Int(pixels[index + 2]))
            if abs(r - 185) < 12, abs(g - 28) < 12, abs(b - 28) < 12 { red += 1 }
            if r > 235, (210...228).contains(g), (210...228).contains(b), abs(g - b) < 6 { tint += 1 }
        }
        return ((red, tint), document.string ?? "")
    }
}
