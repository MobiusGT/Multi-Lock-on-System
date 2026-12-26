import CoreGraphics
import Foundation
import ImageIO
import MultiLockOnSystemKit
import PsychoFrame
import UniformTypeIdentifiers

// MARK: - 19g The pictures of the gallery

/// Draws the cards of the gallery with libass, away from the main thread and never more than two at once. What was drawn once is
/// read from `Cache/karaoke_previews/`, and what was seen last is in memory.
actor KaraokePreviewThumbnailCache {
    typealias Renderer = @Sendable (KaraokePreviewSample) async throws -> [CGImage]

    static let maxRenders = 2
    /// Folders that stay when there are more: every preset in about eight sets of colors. 19l: there are more presets.
    static let maxFolders = 2_000
    /// 20b: pictures at rest that stay in memory. Some 100 KB each. Every preset stays at hand, in one set of colors and more.
    static let maxStills = 800

    /// One preset that is being drawn, for everybody who asked for it.
    private struct Render {
        let id: UUID
        let task: Task<[CGImage], any Error>
        var waiting: Int
    }

    /// Nil keeps the pictures in memory only.
    private let layout: ProjectStorageLayout?
    private let renderer: Renderer
    private var renders: [String: Render] = [:]
    private var running = 0
    private var queue: [CheckedContinuation<Void, Never>] = []
    /// 20b: with when each was asked for last, so a full cache loses the oldest one and never all of them.
    private var stills: [String: (image: CGImage, use: Int)] = [:]
    private var uses = 0
    /// The last one was used last. Only the card under the pointer and the chosen one move.
    private var strips: [(name: String, frames: [CGImage])] = []
    private var written = 0

    private let stillLimit: Int

    init(layout: ProjectStorageLayout?, maxStills: Int = KaraokePreviewThumbnailCache.maxStills, renderer: @escaping Renderer = KaraokePreviewThumbnailCache.rasterize) {
        (self.layout, stillLimit, self.renderer) = (layout, maxStills, renderer)
    }

    // MARK: Pictures

    /// The picture at rest.
    func still(of sample: KaraokePreviewSample) async throws -> CGImage {
        let name = sample.folderName
        if let known = stills[name] {
            keep(known.image, name)
            return known.image
        }
        if let image = picture(KaraokePreviewSample.restFrame, of: name) {
            keep(image, name)
            return image
        }
        return try await drawn(sample)[KaraokePreviewSample.restFrame]
    }

    /// All pictures, in order.
    func frames(of sample: KaraokePreviewSample) async throws -> [CGImage] {
        let name = sample.folderName
        if let place = strips.firstIndex(where: { $0.name == name }) {
            let strip = strips.remove(at: place)
            strips.append(strip)
            return strip.frames
        }
        let stored = (0..<KaraokePreviewSample.frameCount).compactMap { picture($0, of: name) }
        if stored.count == KaraokePreviewSample.frameCount {
            keep(stored, name)
            return stored
        }
        return try await drawn(sample)
    }

    /// 20n-QA2: an option of the **Customize** page at the moment that tells most about it.
    func picture(of look: KaraokeOptionLook) async throws -> CGImage {
        let name = "\(look.sample.folderName)@\(look.moment.rawValue)"
        if let known = stills[name] {
            keep(known.image, name)
            return known.image
        }
        let drawn = try await frames(of: look.sample), plain = try await frames(of: look.plain)
        let image = drawn[KaraokeOptionLook.telling(drawn, plain: plain, moment: look.moment)]
        keep(image, name)
        return image
    }

    /// After **Clear All Job Cache**. The files are gone already.
    nonisolated func forget() { Task { await self.empty() } }

    private func empty() {
        stills = [:]
        strips = []
    }

    private func keep(_ image: CGImage, _ name: String) {
        uses += 1
        stills[name] = (image, uses)
        if stills.count > stillLimit, let oldest = stills.min(by: { $0.value.use < $1.value.use }) { stills[oldest.key] = nil }
    }

    private func keep(_ frames: [CGImage], _ name: String) {
        keep(frames[KaraokePreviewSample.restFrame], name)
        strips.removeAll { $0.name == name }
        strips.append((name, frames))
        if strips.count > 8 { strips.removeFirst() }
    }

    // MARK: Drawing

    /// Joins a render that is under way. The last one who stops waiting ends it.
    private func drawn(_ sample: KaraokePreviewSample) async throws -> [CGImage] {
        try Task.checkCancellation()
        let name = sample.folderName, id = UUID(), render = renders[name] ?? Render(id: id, task: Task { try await self.draw(sample, id) }, waiting: 0)
        renders[name] = Render(id: render.id, task: render.task, waiting: render.waiting + 1)
        return try await withTaskCancellationHandler {
            try await render.task.value
        } onCancel: {
            Task { await self.leave(name, render.id) }
        }
    }

    private func leave(_ name: String, _ id: UUID) {
        guard let render = renders[name], render.id == id else { return }
        renders[name]?.waiting -= 1
        guard render.waiting <= 1 else { return }
        render.task.cancel()
        renders[name] = nil
    }

    private func draw(_ sample: KaraokePreviewSample, _ id: UUID) async throws -> [CGImage] {
        let name = sample.folderName
        await takeTurn()
        defer {
            // Also after an error, so the next one who looks tries again.
            if renders[name]?.id == id { renders[name] = nil }
            endTurn()
        }
        try Task.checkCancellation()
        let frames = try await renderer(sample)
        guard frames.count == KaraokePreviewSample.frameCount else { throw CocoaError(.fileReadCorruptFile) }
        try Task.checkCancellation()
        keep(frames, name)
        store(frames, name)
        return frames
    }

    private func takeTurn() async {
        guard running >= Self.maxRenders else { return running += 1 }
        await withCheckedContinuation { queue.append($0) }
    }

    /// Hands its place over. The card that came last is the one that someone scrolled to.
    private func endTurn() { if let next = queue.popLast() { next.resume() } else { running -= 1 } }

    // MARK: Files

    private func picture(_ number: Int, of name: String) -> CGImage? {
        guard let layout, let root = try? layout.karaokePreviewCacheDirectory(create: false),
              let source = CGImageSourceCreateWithURL(root.appending(path: "\(name)/\(number).png") as CFURL, nil)
        else { return nil }
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, options), image.width == KaraokePreviewSample.tileWidth else { return nil }
        return image
    }

    /// Without room on the disk the pictures stay in memory.
    private func store(_ frames: [CGImage], _ name: String) {
        let files = FileManager.default
        guard let layout, let root = try? layout.karaokePreviewCacheDirectory() else { return }
        // The folder gets its name once all pictures are in it, so nobody finds half of them.
        let draft = root.appending(component: ".\(UUID().uuidString)", directoryHint: .isDirectory), place = root.appending(component: name, directoryHint: .isDirectory)
        do {
            try files.createDirectory(at: draft, withIntermediateDirectories: false)
            for (number, frame) in frames.enumerated() {
                let file = draft.appending(component: "\(number).png")
                guard let target = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
                CGImageDestinationAddImage(target, frame, nil)
                guard CGImageDestinationFinalize(target) else { throw CocoaError(.fileWriteUnknown) }
            }
            if files.fileExists(atPath: place.path) { try files.removeItem(at: place) }
            try files.moveItem(at: draft, to: place)
        } catch {
            try? files.removeItem(at: draft)
        }
        if written.isMultiple(of: 32) { tidy(root) }
        written += 1
    }

    /// The oldest folders go when someone tried out very many colors, and so does what an app that quit left behind.
    private func tidy(_ root: URL) {
        let files = FileManager.default
        guard let all = try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for draft in all where draft.lastPathComponent.hasPrefix(".") { try? files.removeItem(at: draft) }
        let dated = all.filter { !$0.lastPathComponent.hasPrefix(".") }
            .map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
        for (folder, _) in dated.sorted(by: { $0.1 < $1.1 }).prefix(max(0, dated.count - Self.maxFolders)) { try? files.removeItem(at: folder) }
    }

    // MARK: libass

    /// The same renderer that the video has. Each picture is cut out of the middle of a 720p video.
    @concurrent
    static func rasterize(_ sample: KaraokePreviewSample) async throws -> [CGImage] {
        let request = ASSBitmapRasterizationRequest(
            script: .string(sample.script), canvasSize: VideoSize(width: KaraokePreviewSample.videoWidth, height: KaraokePreviewSample.videoHeight),
            times: .seconds(KaraokePreviewSample.frameTimes), configuration: PsychoFramePlayerController.makeBatchInspectionConfiguration()
        )
        var frames: [CGImage] = []
        for try await frame in PsychoFrameTools.rasterizeASSBitmaps(request) {
            try Task.checkCancellation()
            guard let tile = tile(of: frame) else { throw CocoaError(.fileReadCorruptFile) }
            frames.append(tile)
        }
        return frames
    }

    /// What libass drew, without the empty room around it. Nil when there is nothing.
    static func image(of frame: ASSRasterizedBitmapFrame) -> CGImage? {
        guard !frame.isEmpty, let space = CGColorSpace(name: CGColorSpace.sRGB), let provider = CGDataProvider(data: frame.rgbaData as CFData) else { return nil }
        return CGImage(
            width: frame.width, height: frame.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: frame.bytesPerRow, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }

    private static func tile(of frame: ASSRasterizedBitmapFrame) -> CGImage? {
        let region = KaraokePreviewSample.region, (width, height) = (KaraokePreviewSample.tileWidth, KaraokePreviewSample.tileHeight)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        guard !frame.isEmpty else { return context.makeImage() }
        guard let drawn = image(of: frame) else { return nil }
        let place = frame.placementRect
        // Core Graphics counts from the bottom.
        context.draw(drawn, in: CGRect(
            x: place.minX - region.minX, y: region.maxY - place.maxY, width: CGFloat(frame.width), height: CGFloat(frame.height)
        ))
        return context.makeImage()
    }
}
