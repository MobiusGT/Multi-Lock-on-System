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
    private nonisolated(unsafe) let stills = NSCache<NSString, CGImage>()
    /// Thread-safe by itself, like `stills`. A row that comes back into sight reads its picture without waiting for the actor.
    private nonisolated(unsafe) let crops = NSCache<NSString, CGImage>()
    private let maxRowDecodes = 2
    private var rowDecodes = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private nonisolated let processes = OSAllocatedUnfairLock<[ObjectIdentifier: LocalProcessBox]>(initialState: [:])

    init(decode: @escaping Decoder = CueStillLoader.decodeStill) {
        self.decode = decode
        stills.countLimit = 8
        crops.countLimit = 400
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
    nonisolated enum Part: Hashable, Sendable {
        /// The cue's zone, as large as it is in the still.
        case zone
        /// 18h: the cue's zone with the pixels that a row of STT Compare has for it, so no frame has to scale it down.
        case row(scale: CGFloat)
        /// The whole frame, for the filmstrip of the gallery.
        case frame

        /// How large a row shows its picture.
        static let rowSize = CGSize(width: 144, height: 48)

        func cut(from still: CGImage, for descriptor: CueStillDescriptor) -> CGImage? {
            switch self {
            case .zone: CueStillLoader.crop(still, to: descriptor.zone)
            case .row: CueStillLoader.crop(still, to: descriptor.zone).flatMap(fitted)
            case .frame: CueStillLoader.thumbnail(still)
            }
        }

        /// A picture that was cut already, no larger than this part needs it.
        func fitted(_ image: CGImage) -> CGImage? {
            guard case .row(let scale) = self else { return image }
            return CueStillLoader.fitted(image, in: CGSize(width: Self.rowSize.width * scale, height: Self.rowSize.height * scale))
        }

        fileprivate func key(for descriptor: CueStillDescriptor) -> NSString {
            switch self {
            case .zone: descriptor.cropCacheKey as NSString
            case .row(let scale): "row@\(scale)|\(descriptor.cropCacheKey)" as NSString
            case .frame: "frame|\(descriptor.cacheKey)" as NSString
            }
        }
    }

    /// A picture that is ready to draw, at once.
    nonisolated func cached(_ part: Part, for descriptor: CueStillDescriptor) -> CGImage? {
        crops.object(forKey: part.key(for: descriptor))
    }

    /// The whole frame of a line that was read a moment ago, at once.
    nonisolated func cachedStill(for descriptor: CueStillDescriptor) -> CGImage? {
        stills.object(forKey: descriptor.cacheKey as NSString)
    }

    /// Keeps a picture from another source, such as the saved crop of a line whose video is away.
    func keep(_ image: CGImage, as part: Part, for descriptor: CueStillDescriptor) -> CGImage {
        let image = part.fitted(image) ?? image
        crops.setObject(image, forKey: part.key(for: descriptor), cost: image.bytesPerRow * image.height)
        return image
    }

    /// The cue's zone, or a small copy of the whole frame, from the same still.
    func crop(_ part: Part = .zone, for descriptor: CueStillDescriptor, ffmpeg: String?) async -> CGImage? {
        let key = part.key(for: descriptor)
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

    /// The whole picture inside of a box of pixels, decoded and ready to draw. A smaller one stays as it is.
    nonisolated static func fitted(_ image: CGImage, in box: CGSize) -> CGImage? {
        let scale = min(box.width / Double(max(1, image.width)), box.height / Double(max(1, image.height)))
        guard scale < 1 else { return image }
        return copy(image, width: max(1, Int((Double(image.width) * scale).rounded())), height: max(1, Int((Double(image.height) * scale).rounded())))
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
