import CoreGraphics
import Foundation
import ImageIO
import MultiLockOnSystemKit
import Testing

@Suite("StyleSampleStorage")
struct StyleSampleStorageTests {
    private func makeTwoBandTestImage(width: Int = 200, height: Int = 100) throws -> CGImage {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let ctx = try #require(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        // CoreGraphics origin is bottom-left:
        // Bottom half (y = 0..<50 in CG, which is y = 0.5...1.0 in top-left normalized): bright red
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height / 2))
        // Top half (y = 50..<100 in CG, which is y = 0.0...0.5 in top-left normalized): bright green
        ctx.setFillColor(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: height / 2, width: width, height: height / 2))
        return try #require(ctx.makeImage())
    }

    private func sampleRGBA(from pngData: Data, x: Int, y: Int) throws -> (r: UInt8, g: UInt8, b: UInt8) {
        let source = try #require(CGImageSourceCreateWithData(pngData as CFData, nil))
        let cg = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        var pixel: [UInt8] = [0, 0, 0, 0]
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let ctx = try #require(
            CGContext(
                data: &pixel,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        // Draw full image shifted so top-left (x, y) lands at (0, 0)
        let cgY = cg.height - 1 - y
        ctx.draw(cg, in: CGRect(x: -x, y: -cgY, width: cg.width, height: cg.height))
        return (pixel[0], pixel[1], pixel[2])
    }

    @Test("Saves lossless PNG crops under preset samples folder with relative filename and masks applied")
    func saveCropAppliesMasksAndWritesRelativePNG() throws {
        let tmpRoot = FileManager.default.temporaryDirectory
            .appending(path: "mlos-samples-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let presetUID = UUID()
        let source = try makeTwoBandTestImage(width: 200, height: 100)

        // Bottom half normalized zone (should contain red pixels) + Exclusion Mask covering left side of bottom zone
        let bottomZone = NormalizedRect(x: 0.10, y: 0.60, width: 0.80, height: 0.30)
        let leftMask = NormalizedRect(x: 0.10, y: 0.60, width: 0.25, height: 0.30)

        let ref = try StyleSampleStorage.saveSample(
            from: source,
            normalizedZone: bottomZone,
            exclusionMasks: [leftMask],
            zoneKind: .bottom,
            timestampSeconds: 18.120,
            rootDirectory: tmpRoot,
            presetUID: presetUID
        )

        #expect(!ref.filename.contains("/"))
        #expect(ref.filename.hasSuffix(".png"))
        #expect(ref.pixelWidth > 0 && ref.pixelHeight > 0)
        #expect(ref.zone == .bottom)

        let pngData = try #require(
            StyleSampleStorage.readPNGData(filename: ref.filename, rootDirectory: tmpRoot, presetUID: presetUID)
        )
        // PNG magic signature
        #expect(pngData.prefix(8) == Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))

        // Left masked portion of crop must be painted pure black
        let maskedPx = try sampleRGBA(from: pngData, x: 8, y: ref.pixelHeight / 2)
        #expect(maskedPx.r == 0 && maskedPx.g == 0 && maskedPx.b == 0)

        // Right unmasked portion of bottom crop must preserve bottom red pixels (not green top!)
        let unmaskedPx = try sampleRGBA(from: pngData, x: ref.pixelWidth - 10, y: ref.pixelHeight / 2)
        #expect(unmaskedPx.r > 240 && unmaskedPx.g < 15 && unmaskedPx.b < 15)

        // Delete and restore round-trip (mirrors ⌘Z undo)
        StyleSampleStorage.deleteSample(filename: ref.filename, rootDirectory: tmpRoot, presetUID: presetUID)
        #expect(StyleSampleStorage.readPNGData(filename: ref.filename, rootDirectory: tmpRoot, presetUID: presetUID) == nil)
        _ = try StyleSampleStorage.writePNGData(pngData, filename: ref.filename, rootDirectory: tmpRoot, presetUID: presetUID)
        #expect(StyleSampleStorage.readPNGData(filename: ref.filename, rootDirectory: tmpRoot, presetUID: presetUID) == pngData)
    }

    @Test("Rejects path traversal and path separators in relative filenames")
    func rejectsTraversalFilenames() {
        let root = URL(fileURLWithPath: "/tmp/mlos-root")
        let uid = UUID()
        #expect(StyleSampleStorage.sampleFileURL(rootDirectory: root, presetUID: uid, filename: "../escape.png") == nil)
        #expect(StyleSampleStorage.sampleFileURL(rootDirectory: root, presetUID: uid, filename: "sub/file.png") == nil)
        #expect(StyleSampleStorage.sampleFileURL(rootDirectory: root, presetUID: uid, filename: "") == nil)
        #expect(StyleSampleStorage.sampleFileURL(rootDirectory: root, presetUID: uid, filename: "sample_1.png") != nil)
    }
}
