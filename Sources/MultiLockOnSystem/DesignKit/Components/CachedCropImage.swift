import ImageIO
import MultiLockOnSystemKit
import SwiftUI

struct ReviewFrameRequest: Equatable {
    let job: UUID
    let id: UUID
    let start: Int
    let end: Int

    init(_ cue: SubtitleCue) {
        job = cue.jobUID
        id = cue.uid
        start = cue.startMs
        end = cue.endMs
    }
}

nonisolated struct ReviewCropRequest: Equatable, Sendable {
    let directory: URL
    let filename: String
    let revision: Int
    let cueID: UUID
    let timestamp: Int
    let zone: String
    let rect: String
}

/// Resolve sandboxed paths and force ImageIO decompression before publishing
/// the thumbnail. The actor serializes transient decode buffers during fast scroll.
actor CropImageCache {
    static let shared = CropImageCache()
    private let images = NSCache<NSString, CGImage>()

    init() {
        images.countLimit = 96
        images.totalCostLimit = 48 * 1024 * 1024
    }

    func image(for request: ReviewCropRequest) -> CGImage? {
        guard !Task.isCancelled, !request.filename.isEmpty,
              let url = CropPathResolver.resolve(cropsDir: request.directory, filename: request.filename),
              let attributes = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        else { return nil }
        let stamp = attributes.contentModificationDate?.timeIntervalSince1970 ?? 0
        let key = "\(url.path)|\(stamp)|\(attributes.fileSize ?? 0)|\(request.revision)" as NSString
        if let image = images.object(forKey: key) { return image }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 1536
        ]
        guard !Task.isCancelled, let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              !Task.isCancelled else { return nil }
        images.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        return image
    }
}

struct CachedCropImage<Placeholder: View>: View {
    @Environment(AppModel.self) private var model
    let request: ReviewCropRequest
    var fallbackCue: SubtitleCue? = nil
    @ViewBuilder let placeholder: () -> Placeholder
    @State private var loaded: (ReviewCropRequest, CGImage)?

    var body: some View {
        Group {
            if let loaded, loaded.0 == request {
                Image(decorative: loaded.1, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                placeholder()
            }
        }
        .task(id: request) {
            loaded = nil
            var image = await CropImageCache.shared.image(for: request)
            if image == nil, !Task.isCancelled, let fallbackCue {
                image = await model.loadStillCrop(for: model.stillDescriptor(for: fallbackCue))
            }
            guard !Task.isCancelled, let image else { return }
            loaded = (request, image)
        }
    }
}

/// Row image cut from the same still that opens when the row is clicked.
struct CueStillImage<Placeholder: View>: View {
    @Environment(AppModel.self) private var model
    let descriptor: CueStillDescriptor
    var part = CueStillLoader.Part.zone
    @ViewBuilder let placeholder: () -> Placeholder
    @State private var loaded: (descriptor: CueStillDescriptor, image: CGImage)?

    /// A reused row never shows the previous cue's image, even before its task restarts.
    private var image: CGImage? {
        if let loaded, loaded.descriptor == descriptor { return loaded.image }
        return model.cueStills.cached(part, for: descriptor)
    }

    var body: some View {
        let image = image
        // Both stay, because SwiftUI needs longer to build a picture than to show another one in it.
        ZStack {
            placeholder()
                .opacity(image == nil ? 1 : 0)
            Image(decorative: image ?? emptyStill, scale: 1)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .opacity(image == nil ? 0 : 1)
        }
        .task(id: descriptor) {
            guard image == nil else { return }
            // Rows that only pass by during a fast scroll never start a decode.
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            guard let image = await model.loadStillCrop(part, for: descriptor), !Task.isCancelled else { return }
            loaded = (descriptor, image)
        }
    }
}

/// One clear pixel, for a row whose picture is not there yet.
private let emptyStill: CGImage = {
    let context = CGContext(
        data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )
    guard let image = context?.makeImage() else { preconditionFailure("A bitmap of one pixel has always room") }
    return image
}()
