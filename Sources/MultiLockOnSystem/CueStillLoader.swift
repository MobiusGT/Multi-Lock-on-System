import CoreGraphics
import Foundation
import ImageIO
import MultiLockOnSystemKit
import os

/// Decodes cue stills from the source video for STT Compare rows, Flagged Review and the full-frame sheets.
/// Keeps a few full stills and many small row images, and runs at most two row decodes at a time.
actor CueStillLoader {
    typealias Decoder = @Sendable (CueStillDescriptor, String?, LocalProcessBox) async -> CGImage?

    private let decode: Decoder
    private let stills = NSCache<NSString, CGImage>()
    private let crops = NSCache<NSString, CGImage>()
    private let maxRowDecodes = 2
    private var rowDecodes = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private nonisolated let processes = OSAllocatedUnfairLock<[ObjectIdentifier: LocalProcessBox]>(initialState: [:])

    init(decode: @escaping Decoder = CueStillLoader.decodeStill) {
        self.decode = decode
        stills.countLimit = 8
        crops.countLimit = 160
        crops.totalCostLimit = 48 * 1024 * 1024
    }

    /// Full still at the cue's midpoint, or `nil` when the source cannot be read.
    func still(for descriptor: CueStillDescriptor, ffmpeg: String?) async -> CGImage? {
        let key = descriptor.cacheKey as NSString
        if let cached = stills.object(forKey: key) { return cached }
        let box = LocalProcessBox()
        let id = ObjectIdentifier(box)
        processes.withLock { $0[id] = box }
        let image = await decode(descriptor, ffmpeg, box)
        processes.withLock { _ = $0.removeValue(forKey: id) }
        guard !Task.isCancelled, let image else { return nil }
        stills.setObject(image, forKey: key)
        return image
    }

    /// What a small image shows of its still.
    enum Part: Sendable {
        /// The cue's zone, for a row of STT Compare.
        case zone
        /// The whole frame, for the filmstrip of the gallery.
        case frame

        func cut(from still: CGImage, for descriptor: CueStillDescriptor) -> CGImage? {
            switch self {
            case .zone: CueStillLoader.crop(still, to: descriptor.zone)
            case .frame: CueStillLoader.thumbnail(still)
            }
        }
    }

    /// The cue's zone, or a small copy of the whole frame, from the same still.
    func crop(_ part: Part = .zone, for descriptor: CueStillDescriptor, ffmpeg: String?) async -> CGImage? {
        let key = (part == .zone ? descriptor.cropCacheKey : "frame|\(descriptor.cacheKey)") as NSString
        if let cached = crops.object(forKey: key) { return cached }
        await beginRowDecode()
        defer { endRowDecode() }
        guard !Task.isCancelled, let still = await still(for: descriptor, ffmpeg: ffmpeg),
              let crop = part.cut(from: still, for: descriptor) else { return nil }
        crops.setObject(crop, forKey: key, cost: crop.bytesPerRow * crop.height)
        return crop
    }

    /// Stops running decodes when the app quits.
    nonisolated func cancelAll() {
        for box in processes.withLock({ Array($0.values) }) { box.cancel() }
    }

    private func beginRowDecode() async {
        if rowDecodes < maxRowDecodes {
            rowDecodes += 1
        } else {
            // The finishing decode hands over its slot. A cancelled row passes it on without decoding.
            await withCheckedContinuation { waiting.append($0) }
        }
    }

    private func endRowDecode() {
        if waiting.isEmpty {
            rowDecodes -= 1
        } else {
            waiting.removeFirst().resume()
        }
    }

    /// Copies the pixels, so a small row image does not keep the whole still in memory.
    nonisolated static func crop(_ image: CGImage, to zone: NormalizedRect) -> CGImage? {
        let rect = CGRect(
            x: zone.x * Double(image.width),
            y: zone.y * Double(image.height),
            width: max(32, zone.width * Double(image.width)),
            height: max(24, zone.height * Double(image.height))
        ).integral
        guard let part = image.cropping(to: rect) else { return nil }
        return copy(part, width: part.width, height: part.height) ?? part
    }

    /// 256 pixels wide, enough for a filmstrip picture on a Retina display.
    nonisolated static func thumbnail(_ image: CGImage) -> CGImage? {
        let scale = min(1, 256 / Double(max(1, image.width)))
        return copy(image, width: max(1, Int(Double(image.width) * scale)), height: max(1, Int(Double(image.height) * scale)))
    }

    private nonisolated static func copy(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    @concurrent
    private static func decodeStill(
        _ descriptor: CueStillDescriptor, ffmpeg: String?, box: LocalProcessBox
    ) async -> CGImage? {
        guard !descriptor.sourcePath.isEmpty,
              FileManager.default.fileExists(atPath: descriptor.sourcePath) else { return nil }
        if let ffmpeg, let image = await runFFmpeg(ffmpeg, descriptor, box: box) { return image }
        guard !Task.isCancelled else { return nil }
        return await BuiltInFrameDecoder.preview(path: descriptor.sourcePath, atSeconds: descriptor.timestampSeconds)
    }

    @concurrent
    private static func runFFmpeg(
        _ ffmpeg: String, _ descriptor: CueStillDescriptor, box: LocalProcessBox
    ) async -> CGImage? {
        let arguments = FFmpegFrameCommand.arguments(
            forVideoPath: descriptor.sourcePath, atSeconds: descriptor.timestampSeconds,
            decodeMode: .software, maxDimension: 1280
        )
        guard let result = try? await box.run(executable: ffmpeg, arguments: arguments, timeout: 30),
              !Task.isCancelled, result.status == 0,
              let source = CGImageSourceCreateWithData(result.stdout as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(
            source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        )
    }
}
