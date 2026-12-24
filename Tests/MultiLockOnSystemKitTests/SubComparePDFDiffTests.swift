import CoreGraphics
import CoreText
import Foundation
import ImageIO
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

    @Test("Compact keeps bilingual dialogue, time edits and one-sided rows aligned across pages")
    func compactEpisode() async throws {
        let dialogue: [(String, String)] = [
            ("Hey, Momiji!", "Hey, Monii!"),
            ("Did you hear the bell?", "Did you hear the bell?"),
            ("What? Don't know?", "What!? Y-you don't know?"),
            ("The last train leaves at six.", "The last train leaves at seven."),
            ("Then we'd better hurry.", "Then we'd better hurry."),
            ("駅の前で待っているよ。", "駅の横で待っているよ。"),
            ("Wait for me!", ""),
            ("Take the stairs.", "Take the stairs."),
            ("", "The elevator is out of order."),
            ("I thought you said the festival was on Friday, right after the final rehearsal.",
             "I thought you said the festival was on Saturday, right after the final rehearsal."),
            ("I did.", "I did."),
            ("But the rain changed everything.", "But the rain changed everything."),
            ("もう一度、ここから始めよう。", "もう一度、ここから始めよう。"),
            ("You still have my umbrella.", "You've still got my umbrella."),
            ("This one?", "This one?"),
            ("No, the blue one.", "No, the red one."),
            ("That's my sister's!", "That's my sister's!"),
            ("She said we could borrow it.", "She said we could borrow it."),
            ("Look up there.", "Look up there!"),
            ("花火が上がった！", "花火が上がった！"),
            ("I can see the whole town from here.", "I can see the whole city from here."),
            ("Even the old school?", "Even the old school?"),
            ("Right behind that tower.", "Just behind that tower."),
            ("I remember now.", "I remember now."),
            ("You were the one who found this.", "You're the one who found this."),
            ("Where did you get it?", "Where did you get it?"),
            ("At the station, under the clock.", "At the station, by the clock."),
            ("I waited for an hour.", "I waited for two hours."),
            ("Why didn't you call?", "Why didn't you call?"),
            ("携帯を忘れたんだ。", "電話を忘れたんだ。"),
            ("Of course you did.", ""),
            ("Listen.", "Listen."),
            ("", "Do you hear that?"),
            ("If we run all the way to the river, we'll see the last fireworks from the bridge.",
             "If we hurry down to the river, we can see the last fireworks from the bridge."),
            ("Is there time?", "Is there time?"),
            ("Only if you keep up.", "Only if you keep up."),
            ("ちょっと待って！", "ちょっと待って！"),
            ("Hey, that's my hat!", "Hey, that's my cap!"),
            ("It suits me.", "It suits me."),
            ("In your dreams.", "Keep dreaming."),
            ("There goes the train.", "There goes the train."),
            ("We can walk home.", "We can walk home."),
            ("All the way?", "All the way!?"),
            ("一緒に帰ろう。", "一緒に帰ろう。"),
            ("Promise?", "You promise?"),
            ("I promise.", "I promise."),
            ("See you next spring.", "See you in spring."),
            ("See you then.", "See you then."),
        ]
        let tracks = ["Original", "Revised"].enumerated().map { slot, label in
            var cues = [SubCompareCue]()
            for (i, pair) in dialogue.enumerated() {
                let value = slot == 0 ? pair.0 : pair.1
                guard !value.isEmpty else { continue }
                let start = 230_840 + 4_000 * i
                let shift = i == 4 ? 95 * slot : 0
                cues.append(SubCompareCue(index: 77 + cues.count, startMs: start + shift,
                                          endMs: start + 1_790, text: value))
            }
            return SubCompareTrack(slotIndex: slot, label: label, cues: cues)
        }
        let rows = SubCompareAligner.align(tracks: tracks, autoEstimateOffsets: false).rows
        #expect(rows.count == 48)
        #expect(rows.filter { $0.cells.count == 1 }.count == 4)
        let exporter = SubComparePDFExporter(tracks: tracks, rows: rows, anchorSlot: 0)
        let data = try await exporter.render(options: .init(mode: .condensed))
        let document = try #require(PDFDocument(data: data))
        #expect(document.pageCount == 2)
        let page = try #require(document.page(at: 0))
        let bounds = page.bounds(for: .mediaBox)
        #expect(bounds.size == CGSize(width: 792, height: 612))
        let text = try #require(page.string)
        #expect(text.contains("Page 1 of 2") && text.contains("Original") && text.contains("Revised"))
        #expect(text.contains("駅の前で待っているよ。") && text.contains("駅の横で待っているよ。"))
        #expect(text.contains("04:06.935"))
        #expect(text.contains("Wait for me!") && text.contains("The elevator is out of order."))
        // Each source time is unique within its track. Paired endpoints share a baseline, even after a gap.
        var firstCount = 0
        var previousY = [Int: CGFloat]()
        for row in rows {
            let stamp = String(SRTExporter.formatTimestamp(row.masterEndMs).dropFirst(3)).replacing(",", with: ".")
            let matches = document.findString(stamp, withOptions: [])
            #expect(matches.count == row.cells.count)
            let sheet = try #require(matches.first?.pages.first)
            if sheet === page { firstCount += 1 }
            let rects = matches.map { $0.bounds(for: sheet) }
            let first = try #require(rects.first)
            #expect(matches.allSatisfy { $0.pages.first === sheet })
            #expect(rects.allSatisfy { bounds.insetBy(dx: 20, dy: 20).contains($0) && abs($0.midY - first.midY) < 1 })
            if rects.count == 2 { #expect(abs(rects[0].minX - rects[1].minX) > 360) }
            let pageIndex = document.index(for: sheet)
            #expect(previousY[pageIndex, default: .infinity] - first.midY > 11)
            previousY[pageIndex] = first.midY
        }
        #expect(firstCount >= 25)
        #expect(document.string?.contains("See you in spring.") == true)
        #expect(document.string?.contains("right after the final rehearsal.") == true)
        let ref = try #require(page.pageRef)
        let pixels = try raster(ref, scale: 2)
        let width = Int(bounds.width) * 2
        var counts = [Int: Int]()
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let rgb = Int(pixels[i]) << 16 | Int(pixels[i + 1]) << 8 | Int(pixels[i + 2])
            let left = i / 4 % width < width / 2
            if left ? (rgb == 0xFCECEC || rgb == 0xF8B8B8) : (rgb == 0xE8F9F0 || rgb == 0x9EEAC4) {
                counts[rgb, default: 0] += 1
            }
        }
        for color in [0xFCECEC, 0xF8B8B8, 0xE8F9F0, 0x9EEAC4] { #expect(counts[color, default: 0] > 100) }
        if let path = ProcessInfo.processInfo.environment["MLS_PDF_OUT"] {
            print("Compact page 1: \(firstCount) rows")
            let folder = URL(filePath: path)
            try data.write(to: folder.appending(path: "Compact.pdf"))
            let url = folder.appending(path: "Compact.png")
            let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
            let provider = try #require(CGDataProvider(data: Data(pixels) as CFData))
            let image = try #require(CGImage(width: width, height: pixels.count / (4 * width), bitsPerComponent: 8, bitsPerPixel: 32,
                                            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
            CGImageDestinationAddImage(destination, image, nil)
            #expect(CGImageDestinationFinalize(destination))
        }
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
        let pixels = try raster(page, scale: 1)
        var red = 0, tint = 0
        for index in stride(from: 0, to: pixels.count, by: 4) where pixels[index] > pixels[index + 1] {
            let (r, g, b) = (Int(pixels[index]), Int(pixels[index + 1]), Int(pixels[index + 2]))
            if abs(r - 185) < 12, abs(g - 28) < 12, abs(b - 28) < 12 { red += 1 }
            if r > 235, (210...228).contains(g), (210...228).contains(b), abs(g - b) < 6 { tint += 1 }
        }
        return ((red, tint), document.string ?? "")
    }

    private func raster(_ page: CGPDFPage, scale: Int) throws -> [UInt8] {
        let size = page.getBoxRect(.mediaBox).size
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
        return pixels
    }
}
