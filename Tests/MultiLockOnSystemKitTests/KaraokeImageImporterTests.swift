import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import MultiLockOnSystemKit

/// Pictures that are drawn for these tests, from the top left.
enum TestPicture {
    static func context(_ width: Int, _ height: Int, back: String? = nil) -> CGContext {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        if let back {
            context.setFillColor(color(back))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        return context
    }

    static func color(_ hex: String) -> CGColor {
        let parts = [1, 3, 5].map { CGFloat(Int(hex.dropFirst($0).prefix(2), radix: 16)!) / 255 }
        return CGColor(srgbRed: parts[0], green: parts[1], blue: parts[2], alpha: 1)
    }

    static func data(_ context: CGContext, _ type: UTType = .png) -> Data {
        let data = NSMutableData(), target = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(target, context.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        CGImageDestinationFinalize(target)
        return data as Data
    }

    /// A red circle with a blue square in it.
    static func badge(_ side: Int = 300, back: String? = nil, _ type: UTType = .png) -> Data {
        let context = context(side, side, back: back), side = CGFloat(side)
        context.setFillColor(color("#E03030"))
        context.fillEllipse(in: CGRect(x: side * 0.1, y: side * 0.1, width: side * 0.8, height: side * 0.8))
        context.setFillColor(color("#2040E0"))
        context.fill(CGRect(x: side * 0.35, y: side * 0.35, width: side * 0.3, height: side * 0.3))
        return data(context, type)
    }

    /// A small sword: `#` is steel, `o` gold, and `.` nothing.
    static let sword = ["......##", ".....##.", "....##..", "o..##...", ".o##....", "..o.....", ".o.o....", "o...o..."]

    static func sprite(_ rows: [String], times size: Int = 1) -> Data {
        let context = context(rows[0].count * size, rows.count * size)
        for (y, row) in rows.enumerated() {
            for (x, letter) in row.enumerated() where letter != "." {
                context.setFillColor(color(letter == "#" ? "#C8D4E6" : "#F0B030"))
                context.fill(CGRect(x: x * size, y: y * size, width: size, height: size))
            }
        }
        return data(context)
    }

    /// More colors and edges than any icon can have.
    static func noise(_ side: Int) -> Data {
        let context = context(side, side)
        for y in 0..<(side / 4) {
            for x in 0..<(side / 4) {
                let dice = KaraokeDice.seed("\(x) \(y)")
                context.setFillColor(CGColor(srgbRed: CGFloat(dice % 256) / 255, green: CGFloat(dice / 256 % 256) / 255, blue: CGFloat(dice / 65_536 % 256) / 255, alpha: 1))
                context.fill(CGRect(x: x * 4, y: y * 4, width: 4, height: 4))
            }
        }
        return data(context)
    }
}

@Suite("19l Pictures as icons")
struct KaraokeImageImporterTests {
    typealias Importer = KaraokeImageVectorImporter

    private func icon(_ data: Data, _ options: Importer.Options? = nil) throws -> CompositeVectorIcon {
        let source = try Importer.source(from: data, name: "Badge")
        return try Importer.icon(from: source, options: options ?? source.suggested).icon
    }

    private func isNear(_ hex: String, _ other: String) -> Bool {
        func parts(_ hex: String) -> [Int] { [1, 3, 5].map { Int(hex.dropFirst($0).prefix(2), radix: 16) ?? 999 } }
        return zip(parts(hex), parts(other)).allSatisfy { abs($0 - $1) < 24 }
    }

    private func box(_ icon: CompositeVectorIcon) -> CGRect { icon.layers.reduce(.null) { $0.union($1.path.boundingBoxOfPath) } }

    @Test("A smooth trace has the colors and the outline of a PNG, in the middle of its box") func smooth() throws {
        let icon = try icon(TestPicture.badge()), box = box(icon)
        #expect(icon.name == "Badge" && icon.layers.count == 2 && isNear(icon.layers[0].colorHex, "#E03030") && isNear(icon.layers[1].colorHex, "#2040E0"), "\(icon.colors)")
        #expect(abs(box.width - 200) < 3 && abs(box.height - 200) < 3 && abs(box.midX) < 1.5 && abs(box.midY) < 1.5, "\(box)")
        // The square is 3/8 of the circle, and the circle is not a few long lines.
        let square = icon.layers[1].path.boundingBoxOfPath
        #expect(abs(square.width - 75) < 6 && abs(square.midX) < 3 && icon.layers[0].vertexCount >= 12 && icon.layers[1].vertexCount <= 12, "\(square), \(icon.vertexCount)")
        #expect(icon.weight == .light)
        #expect(try self.icon(TestPicture.badge()) == icon, "Always the same")
    }

    @Test("A circle is round, and the corners of a square stay sharp") func round() throws {
        let icon = try icon(TestPicture.badge()), box = icon.layers[0].path.boundingBoxOfPath
        for corner in VectorOutline(drawing: icon.layers[0].drawing).contours[0].corners {
            #expect(abs(hypot(corner.x - box.midX, corner.y - box.midY) - 100) < 2.5, "\(corner)")
        }
        #expect(icon.layers[0].drawing.contains(" b ") && !icon.layers[1].drawing.contains(" b "))
        // Without room for curves it keeps its lines.
        var room = 5
        let outline = VectorOutline(drawing: "m 0 -50 l 35 -35 50 0 35 35 0 50 -35 35 -50 0 -35 -35")
        #expect(outline.smoothed(&room) == outline && room == 5)
        room = 400
        #expect(outline.smoothed(&room).contours[0].steps.count == 8 && room < 400)
    }

    @Test("The background of a JPEG goes away as far as the slider says, and at 0 it stays") func background() throws {
        let data = TestPicture.badge(back: "#FFFFFF", .jpeg), source = try Importer.source(from: data, name: "Badge")
        #expect(source.isOpaque && source.suggested.background > 0 && source.suggested.mode == .smooth)
        let cut = try icon(data), whole = try icon(data, .init(colorCount: 3, background: 0))
        #expect(!cut.colors.contains { isNear($0, "#FFFFFF") } && cut.colors.contains { isNear($0, "#E03030") } && cut.colors.contains { isNear($0, "#2040E0") }, "\(cut.colors)")
        #expect(whole.layers.count == 3 && whole.colors.contains { isNear($0, "#FFFFFF") }, "\(whole.colors)")
        // A picture that has transparency keeps all that can be seen.
        #expect(try !Importer.source(from: TestPicture.badge(), name: "").isOpaque)
    }

    @Test("Pixel art becomes whole squares in its own colors, also when it was made larger") func sprite() throws {
        let small = try Importer.source(from: TestPicture.sprite(TestPicture.sword), name: "Sword"), large = try Importer.source(from: TestPicture.sprite(TestPicture.sword, times: 9), name: "Sword")
        #expect(small.suggested.mode == .pixel && large.suggested.mode == .pixel && large.width == 72)
        let icon = try Importer.icon(from: small, options: small.suggested).icon
        #expect(Set(icon.colors) == ["#C8D4E6", "#F0B030"] && icon.layers.count == 2)
        #expect(try Importer.icon(from: large, options: large.suggested).icon == icon)
        // 8 squares of 25 units: every corner is a multiple of 25 from the corner of the box.
        for layer in icon.layers {
            let numbers = layer.drawing.split(separator: " ").compactMap { Double($0) }
            #expect(numbers.count > 8 && numbers.allSatisfy { $0 == $0.rounded() && Int($0 + 100).isMultiple(of: 25) }, "\(layer.drawing)")
        }
        #expect(box(icon) == CGRect(x: -100, y: -100, width: 200, height: 200))
        // The toggle also works for a picture that is no pixel art.
        #expect(try self.icon(TestPicture.badge(), .init(mode: .pixel)).layers.count >= 2)
    }

    @Test("Runs of one color are as few rectangles as rows allow") func runs() {
        let runs = KaraokePixelRuns.rectangles([[true, true, true, false], [true, true, true, false], [false, false, true, true]])
        #expect(runs.count == 2 && runs.reduce(0) { $0 + $1.width * $1.height } == 8)
        #expect(KaraokePixelRuns.rectangles([[false, false]]).isEmpty)
    }

    @Test("No picture and no slider gets over 12 layers or 400 points", arguments: [Importer.Mode.smooth, .pixel])
    func limits(_ mode: Importer.Mode) throws {
        for data in [TestPicture.noise(256), TestPicture.badge()] {
            let source = try Importer.source(from: data, name: "Noise")
            for (colors, detail) in [(2, 0.0), (6, 0.5), (12, 1), (99, 9), (-4, -.infinity)] {
                let options = Importer.Options(mode: mode, colorCount: colors, detail: detail, background: 0)
                do {
                    let icon = try Importer.icon(from: source, options: options).icon
                    #expect(icon.layers.count <= min(12, max(2, colors)) && icon.vertexCount <= 400 && icon.layers.allSatisfy { $0.vertexCount >= 3 }, "\(options): \(icon.layers.count), \(icon.vertexCount)")
                } catch let error as KaraokeImageError {
                    #expect(error == .tooDetailed || error == .empty)
                }
            }
        }
    }

    @Test("Less detail has fewer points, and the badge follows them") func weight() throws {
        let data = TestPicture.noise(64), low = try icon(data, .init(colorCount: 12, detail: 0, background: 0)), high = try icon(data, .init(colorCount: 12, detail: 1, background: 0))
        #expect(low.vertexCount <= high.vertexCount && high.weight == .heavy, "\(low.vertexCount), \(high.vertexCount)")
        func layer(_ count: Int) throws -> CompositeVectorIcon.Layer {
            let points = (0..<count).map { place in (Int((90 * cos(Double(place) * 2 * .pi / Double(count))).rounded()), Int((90 * sin(Double(place) * 2 * .pi / Double(count))).rounded())) }
            return try #require(.init(drawing: "m \(points[0].0) \(points[0].1) l " + points.dropFirst().map { "\($0.0) \($0.1)" }.joined(separator: " "), colorHex: "#FFFFFF"))
        }
        let weights = try [100, 121, 260, 261].map { try #require(CompositeVectorIcon(name: "", layers: [layer($0)])).weight }
        #expect(weights == [.light, .medium, .medium, .heavy])
    }

    @Test("WebP is read, and anything else says what is wrong") func files() throws {
        // 24 × 16 pixels: a blue and a yellow half on nothing, made for this test.
        let webP = try #require(Data(base64Encoded: "UklGRjgAAABXRUJQVlA4TCwAAAAvF8ADEBcgEEjyR5hpQIFAEtT+as///Ae8FQgkbV5yJZd0PEFE/ydgvcJXDg=="))
        let source = try Importer.source(from: webP, name: "Flag"), icon = try Importer.icon(from: source, options: source.suggested).icon
        #expect(source.width == 24 && source.height == 16 && Set(icon.colors) == ["#3366FF", "#FFCC00"])
        #expect(box(icon).width == 2 * box(icon).height)
        for (data, error) in [
            (Data("soup".utf8), KaraokeImageError.unsupported), (Data(), .unsupported), (TestPicture.data(TestPicture.context(8, 8), .gif), .unsupported),
            (TestPicture.badge().prefix(60), .unsupported), (TestPicture.data(TestPicture.context(16_001, 1)), .tooLarge), (Data(count: Importer.maxBytes + 1), .tooLarge),
        ] {
            #expect(throws: error) { try Importer.source(from: data, name: "") }
            #expect(error.errorDescription?.isEmpty == false)
        }
        for mode in Importer.Mode.allCases {
            #expect(throws: KaraokeImageError.empty) { try self.icon(TestPicture.data(TestPicture.context(40, 40)), .init(mode: mode)) }
            #expect(throws: KaraokeImageError.empty) { try self.icon(TestPicture.data(TestPicture.context(40, 40, back: "#336699")), .init(mode: mode, background: 0.2)) }
        }
    }
}

@Suite("19l The icons that someone keeps")
struct KaraokeIconStoreTests {
    @Test("Icons are kept beside the presets and outside of Cache, under names of their own, and a damaged file is put aside") func store() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "mls-19l-\(UUID().uuidString)", directoryHint: .isDirectory), layout = ProjectStorageLayout(baseURL: folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = KaraokeIconStore(layout: layout), place = store.url.deletingLastPathComponent()
        #expect(place.lastPathComponent == "karaoke_presets" && place == KaraokePresetStore(layout: layout).url.deletingLastPathComponent() && !store.url.path.contains("Cache"))
        #expect(try store.load().isEmpty)
        var mine = CompositeVectorIcon.catPaw, other = CompositeVectorIcon.crown
        (mine.name, other.name) = ("Logo", "Logo")
        try store.save([mine, other, .reticle])
        let kept = try store.load()
        #expect(kept.map(\.name) == ["Logo", "Logo 2", "Multi-Lock-On Reticle 2"] && kept.map(\.layers) == [mine, other, .reticle].map(\.layers))
        try Data("{\"icons\": 4}".utf8).write(to: store.url)
        #expect(throws: (any Error).self) { try store.load() }
        let files = try FileManager.default.contentsOfDirectory(atPath: place.path), after = try store.load()
        #expect(files.contains { $0.contains("damaged") } && after.isEmpty)
        // One icon that can't be read does not take the others with it.
        let good = String(decoding: try JSONEncoder().encode(mine), as: UTF8.self)
        try Data("{\"icons\": [{\"name\": \"Bad\"}, \(good)]}".utf8).write(to: store.url)
        #expect(try store.load() == [mine])
    }
}
