import AppKit
import ImageIO
import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 19l The icons that someone imported

/// **My Icons**: every picture that was made into an icon, for guides, particles and shapes behind syllables. An animation has a copy of
/// its icon, so nothing here changes a line.
@MainActor
@Observable
final class KaraokeIconShelf {
    private(set) var saved: [CompositeVectorIcon] = []
    /// Why the icons could not be read or kept.
    var message: KaraokeSongShelf.Message?
    /// The picture whose sheet is open.
    var importing: KaraokeIconImport?

    /// Nil keeps them until the app quits, in tests.
    @ObservationIgnored private var store: KaraokeIconStore?
    @ObservationIgnored private var files: KaraokeFileQueue<[CompositeVectorIcon]>?
    @ObservationIgnored private var isRead = false
    /// 20b: whether the file is still being read. What someone adds until then comes on top of it.
    @ObservationIgnored private var isReading = false
    @ObservationIgnored private var arrived: [CompositeVectorIcon] = []

    /// The file is read when someone first looks at icons, not as the app starts.
    func keep(in store: KaraokeIconStore) {
        (self.store, isRead) = (store, false)
        files = KaraokeFileQueue { try store.save($0) } report: { [weak self] error in
            if let error { self?.message = .init(text: "Couldn’t save your icons. \(error.localizedDescription)", isError: true) }
        }
    }

    /// 20b: away from the main thread. The icons are there a moment later.
    func read() {
        guard !isRead else { return }
        isRead = true
        guard let store, let files else { return }
        isReading = true
        files.read({ try store.load() }) { [weak self] found in
            guard let self else { return }
            isReading = false
            switch found {
            case .success(let icons): arrived = icons
            case .failure(let error):
                let folder = store.url.deletingLastPathComponent().path(percentEncoded: false)
                message = .init(text: "Couldn’t read your icons, so their file was put aside in \(folder). \(error.localizedDescription)", isError: true)
            }
            let own = saved
            if !arrived.isEmpty { saved = Self.joined(own, arrived) }
            if own.count + arrived.count > saved.count, saved.count == KaraokeIconStore.maxIcons { message = Self.isFull }
            if files.isWaiting { files.save(saved) }
        }
    }

    /// The icons of the file with new ones before them. None of the file gets lost, however many are new.
    private static func joined(_ new: [CompositeVectorIcon], _ kept: [CompositeVectorIcon]) -> [CompositeVectorIcon] {
        let new = new.filter { icon in !kept.contains { $0.layers == icon.layers } }
        return KaraokeIconStore.unique(new.prefix(max(0, KaraokeIconStore.maxIcons - kept.count)) + kept)
    }

    private static var isFull: KaraokeSongShelf.Message {
        .init(text: "My Icons has \(KaraokeIconStore.maxIcons) icons, the most it can keep. Delete one to add another.", isError: true)
    }

    /// 20b: waits for what is not in the file yet, and tries again what failed.
    func flushPendingSaves() async throws { try await files?.flush() }
    func finishSaving() async { await files?.finish() }

    // MARK: Changes

    /// Keeps an icon under a name of its own. The same picture twice is one icon.
    /// - Returns: The icon with the name that it has now.
    @discardableResult
    func add(_ icon: CompositeVectorIcon, undoManager: UndoManager? = nil) -> CompositeVectorIcon {
        read()
        if let same = saved.first(where: { $0.layers == icon.layers }) { return same }
        guard saved.count < KaraokeIconStore.maxIcons else {
            message = Self.isFull
            return icon
        }
        var icon = icon
        icon.name = KaraokeIconStore.name(for: icon.name, taken: KaraokeIconStore.namesOfTheApp.union(saved.map(\.name)))
        change("Add Icon", undoManager: undoManager) { $0.insert(icon, at: 0) }
        return icon
    }

    func delete(named name: String, undoManager: UndoManager? = nil) {
        change("Delete Icon", undoManager: undoManager) { $0.removeAll { $0.name == name } }
    }

    private func change(_ name: String, undoManager: UndoManager?, _ make: (inout [CompositeVectorIcon]) -> Void) {
        let old = saved
        var new = old
        make(&new)
        guard new != old else { return }
        (saved, message) = (new, nil)
        files?.save(new)
        let isEarly = isReading
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] shelf in
            // What came out of the file since then stays.
            shelf.change(name, undoManager: undoManager) { $0 = isEarly ? Self.joined(old, shelf.arrived) : old }
        }
        undoManager?.setActionName(name)
    }

    // MARK: Files

    /// Asks for a file. Nil when nobody chose one.
    static func pickFile() -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Import Custom Icon"
        panel.message = "Choose a PNG, WebP, JPEG or SVG file."
        panel.allowedContentTypes = KaraokeIconFile.types
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// Reads a file. A drawing is an icon at once, and a picture opens its sheet first.
    /// - Parameters:
    ///   - use: What the icon is there for, such as `the ball`. Nil only keeps it.
    ///   - take: Gets the icon, and what had to change for it.
    func open(_ url: URL, for use: String?, undoManager: UndoManager?, take: @escaping (CompositeVectorIcon, [String]) -> Void) async throws {
        read()
        // The icons that are there already say which name is free.
        await files?.finish()
        switch try await BackgroundIO.run({ try KaraokeIconFile.open(url) }) {
        case .drawing(let imported): add(imported, undoManager: undoManager, take: take)
        case .picture(let picture): importing = KaraokeIconImport(picture, use: use) { [weak self, weak undoManager] in self?.add(.init(icon: $0, notes: $1), undoManager: undoManager, take: take) }
        }
    }

    /// 20b: keeping an icon and using it are one `⌘Z` step.
    private func add(_ imported: KaraokeSVGImporter.Imported, undoManager: UndoManager?, take: (CompositeVectorIcon, [String]) -> Void) {
        undoManager?.beginUndoGrouping()
        take(add(imported.icon, undoManager: undoManager), imported.notes)
        undoManager?.endUndoGrouping()
    }

    /// Only keeps the icon of a file, and says what went wrong above the library.
    func open(_ url: URL, undoManager: UndoManager?) async {
        do {
            try await open(url, for: nil, undoManager: undoManager) { [weak self] icon, notes in
                if self?.message == nil { self?.message = .init(text: (["“\(icon.name)” is under My Icons."] + notes).joined(separator: " "), isError: false) }
            }
        } catch {
            message = .init(text: "Couldn’t use \(url.lastPathComponent). \(error.localizedDescription)", isError: true)
        }
    }
}

// MARK: - One picture on its way

/// What the **Import Custom Icon** sheet shows: the picture, how it is converted, and what libass draws of the result.
@MainActor
@Observable
final class KaraokeIconImport: Identifiable {
    typealias Renderer = @Sendable (CompositeVectorIcon) async throws -> CGImage

    let picture: KaraokeIconFile.Picture
    let use: String?
    var options: KaraokeImageVectorImporter.Options
    var name: String
    private(set) var result: KaraokeSVGImporter.Imported?
    /// By libass. It stays while the next one is made.
    private(set) var preview: CGImage?
    private(set) var problem: String?
    private(set) var isConverting = true
    @ObservationIgnored private let take: (CompositeVectorIcon, [String]) -> Void
    @ObservationIgnored private let renderer: Renderer

    init(
        _ picture: KaraokeIconFile.Picture, use: String?, renderer: @escaping Renderer = KaraokeIconRenderer.picture, take: @escaping (CompositeVectorIcon, [String]) -> Void
    ) {
        (self.picture, self.use, self.renderer, self.take) = (picture, use, renderer, take)
        (options, name) = (picture.source.suggested, picture.source.name)
    }

    /// Converts the picture as `options` say, away from the main thread. The sheet starts it again after each change and cancels the one before.
    func convert() async {
        let options = options, source = picture.source
        isConverting = true
        do {
            // While someone drags a slider.
            if result != nil { try await Task.sleep(for: .milliseconds(60)) }
            let found = try await BackgroundIO.run { try KaraokeImageVectorImporter.icon(from: source, options: options) }
            let drawn = try await renderer(found.icon)
            try Task.checkCancellation()
            (result, preview, problem) = (found, drawn, nil)
        } catch {
            guard !Task.isCancelled else { return }
            (result, preview, problem) = (nil, nil, error.localizedDescription)
        }
        isConverting = false
    }

    var canFinish: Bool { result != nil && !isConverting }

    /// Hands the icon over with its name.
    func finish() {
        guard canFinish, let result else { return }
        var icon = result.icon
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        icon.name = String((trimmed.isEmpty ? picture.source.name : trimmed).prefix(80))
        take(icon, result.notes)
    }
}

// MARK: - Files

nonisolated enum KaraokeIconFile {
    static let types: [UTType] = [.png, .webP, .jpeg, .svg]

    struct Picture: Sendable {
        let source: KaraokeImageVectorImporter.Source
        /// Sharp enough for the sheet, in place of the small one that is converted.
        let original: CGImage?
    }

    enum Content: Sendable {
        case drawing(KaraokeSVGImporter.Imported)
        case picture(Picture)
    }

    static func accepts(_ url: URL) -> Bool { ["svg", "png", "webp", "jpg", "jpeg"].contains(url.pathExtension.lowercased()) }

    static func open(_ url: URL) throws -> Content {
        guard url.pathExtension.lowercased() != "svg" else { return .drawing(try read(url)) }
        let data = try ZGMFXLocalStore.readRegularFile(url, limit: KaraokeImageVectorImporter.maxBytes)
        let source = try KaraokeImageVectorImporter.source(from: data, name: url.deletingPathExtension().lastPathComponent)
        let original = CGImageSourceCreateWithData(data as CFData, nil).flatMap {
            CGImageSourceCreateThumbnailAtIndex($0, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: CompositeVectorIcon.previewSide,
            ] as CFDictionary)
        }
        return .picture(Picture(source: source, original: original))
    }

    static func read(_ url: URL) throws -> KaraokeSVGImporter.Imported {
        try KaraokeSVGImporter.icon(from: ZGMFXLocalStore.readRegularFile(url, limit: KaraokeSVGImporter.maxBytes), name: url.deletingPathExtension().lastPathComponent)
    }
}

nonisolated enum KaraokeIconRenderer {
    /// The icon as libass draws it, which is what mpv and IINA show.
    @concurrent
    static func picture(of icon: CompositeVectorIcon) async throws -> CGImage {
        let side = CompositeVectorIcon.previewSide
        let request = ASSBitmapRasterizationRequest(
            script: .string(icon.script), canvasSize: VideoSize(width: side, height: side), times: .seconds([0.5]), configuration: PsychoFramePlayerController.makeBatchInspectionConfiguration()
        )
        for try await frame in PsychoFrameTools.rasterizeASSBitmaps(request) {
            try Task.checkCancellation()
            guard let drawn = KaraokePreviewThumbnailCache.image(of: frame), let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { break }
            // Core Graphics counts from the bottom.
            context.draw(drawn, in: CGRect(x: frame.placementRect.minX, y: CGFloat(side) - frame.placementRect.maxY, width: CGFloat(frame.width), height: CGFloat(frame.height)))
            if let picture = context.makeImage() { return picture }
        }
        try Task.checkCancellation()
        throw KaraokeImageError.empty
    }
}
