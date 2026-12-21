import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Reference to a lossless Target Style Sample PNG persisted under a Show Preset's `samples/` folder.
public struct StyleSampleReference: Identifiable, Equatable, Hashable, Codable, Sendable {
    public var id: UUID
    /// Strictly a single-segment relative filename (never an absolute path or traversal).
    public var filename: String
    public var label: String
    public var zone: ZoneKind
    public var timestampSeconds: Double
    public var pixelWidth: Int
    public var pixelHeight: Int

    public init(
        id: UUID = UUID(),
        filename: String,
        label: String,
        zone: ZoneKind,
        timestampSeconds: Double,
        pixelWidth: Int,
        pixelHeight: Int
    ) {
        self.id = id
        self.filename = filename
        self.label = label
        self.zone = zone
        self.timestampSeconds = timestampSeconds
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }

    public var dimensionSummary: String {
        "\(pixelWidth)×\(pixelHeight) px"
    }
}

public enum StyleSampleError: Error, LocalizedError, Sendable {
    case invalidFilename
    case cropFailed
    case pngEncodingFailed

    public var errorDescription: String? {
        switch self {
        case .invalidFilename: "Style sample filename must be a single relative filename."
        case .cropFailed: "Could not crop the active Include Zone from the current frame."
        case .pngEncodingFailed: "Could not encode the cropped style sample as lossless PNG."
        }
    }
}

/// Crops, masks, encodes, and stores lossless Target Style Sample PNGs under a Show Preset's
/// dedicated `samples/` directory referenced strictly by relative filename.
public enum StyleSampleStorage: Sendable {
    public static let maxRecommendedSamples: Int = 2

    static func presetDirectory(rootDirectory: URL, presetUID: UUID) -> URL {
        rootDirectory.appending(path: "presets", directoryHint: .isDirectory)
            .appending(component: presetUID.uuidString, directoryHint: .isDirectory)
    }

    public static func samplesDirectory(rootDirectory: URL, presetUID: UUID) -> URL {
        StyleSampleStorage.presetDirectory(rootDirectory: rootDirectory, presetUID: presetUID)
            .appending(path: "samples", directoryHint: .isDirectory)
    }

    /// Resolves a validated single-segment relative filename inside the preset's `samples/` folder.
    /// Returns `nil` if `filename` attempts path traversal or contains path separators.
    public static func sampleFileURL(rootDirectory: URL, presetUID: UUID, filename: String) -> URL? {
        let dir = samplesDirectory(rootDirectory: rootDirectory, presetUID: presetUID)
        let expected = samplesDirectory(rootDirectory: rootDirectory.resolvingSymlinksInPath(), presetUID: presetUID)
        guard dir.resolvingSymlinksInPath().path == expected.path,
              let url = SafeFiles.child(dir, filename: filename, extensions: ["png"]),
              SafeFiles.regular(url, limit: byteLimit, allowMissing: true) else { return nil }
        if FileManager.default.fileExists(atPath: url.path) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), validPNG(source) else { return nil }
        }
        return url
    }

    private static let byteLimit = 20 * 1024 * 1024

    static func validPNG(_ data: Data) -> Bool {
        guard data.count <= byteLimit,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return validPNG(source)
    }

    private static func validPNG(_ source: CGImageSource) -> Bool {
        guard let type = CGImageSourceGetType(source), type as String == UTType.png.identifier,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return false }
        return width > 0 && height > 0 && width <= 40_000_000 / height
    }

    /// Applies any Exclusion Masks (solid black fill matching Stage 1 `drawbox`) in full-frame
    /// coordinates, crops to `normalizedZone`, and encodes lossless PNG bytes.
    public static func cropPNGData(
        from image: CGImage,
        normalizedZone: NormalizedRect,
        exclusionMasks: [NormalizedRect]
    ) throws -> (data: Data, width: Int, height: Int) {
        let imgW = image.width
        let imgH = image.height
        guard imgW >= 2, imgH >= 2, imgW <= 40_000_000 / imgH else { throw StyleSampleError.cropFailed }

        // Render full frame onto sRGB CGContext and paint Exclusion Masks solid black before cropping.
        let workingImage: CGImage
        if exclusionMasks.isEmpty {
            workingImage = image
        } else {
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(
                data: nil,
                width: imgW,
                height: imgH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                throw StyleSampleError.cropFailed
            }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: imgW, height: imgH))
            ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            for mask in exclusionMasks {
                let px = CropFilterBuilder.codedPixelRect(for: mask, codedWidth: imgW, codedHeight: imgH)
                // CGContext origin is bottom-left; flip Y from top-left pixel coordinates.
                let cgY = imgH - (px.y + px.height)
                ctx.fill(CGRect(x: px.x, y: cgY, width: px.width, height: px.height))
            }
            guard let composited = ctx.makeImage() else {
                throw StyleSampleError.cropFailed
            }
            workingImage = composited
        }

        // CGImage.cropping(to:) uses top-left pixel coordinates.
        let cropPx = CropFilterBuilder.codedPixelRect(for: normalizedZone, codedWidth: imgW, codedHeight: imgH)
        let cropRect = CGRect(x: cropPx.x, y: cropPx.y, width: cropPx.width, height: cropPx.height)
        guard let cropped = workingImage.cropping(to: cropRect) else {
            throw StyleSampleError.cropFailed
        }

        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            mutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw StyleSampleError.pngEncodingFailed
        }
        CGImageDestinationAddImage(dest, cropped, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw StyleSampleError.pngEncodingFailed
        }

        return (mutableData as Data, cropped.width, cropped.height)
    }

    /// Crops `normalizedZone` from `image`, writes a lossless PNG into the preset's `samples/`
    /// folder, and returns its relative-filename `StyleSampleReference`.
    public static func saveSample(
        from image: CGImage,
        normalizedZone: NormalizedRect,
        exclusionMasks: [NormalizedRect],
        zoneKind: ZoneKind,
        timestampSeconds: Double,
        label: String? = nil,
        rootDirectory: URL,
        presetUID: UUID
    ) throws -> StyleSampleReference {
        let encoded = try cropPNGData(
            from: image,
            normalizedZone: normalizedZone,
            exclusionMasks: exclusionMasks
        )

        let id = UUID()
        let ms = max(0, Int((timestampSeconds * 1000.0).rounded()))
        let shortID = id.uuidString.prefix(8).lowercased()
        let filename = "sample_\(zoneKind.rawValue)_\(ms)_\(shortID).png"

        _ = try writePNGData(
            encoded.data,
            filename: filename,
            rootDirectory: rootDirectory,
            presetUID: presetUID
        )

        let resolvedLabel = label?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? label!
            : "\(zoneKind.title) — \(FFmpegFrameCommand.formatTimecode(timestampSeconds))"

        return StyleSampleReference(
            id: id,
            filename: filename,
            label: resolvedLabel,
            zone: zoneKind,
            timestampSeconds: timestampSeconds,
            pixelWidth: encoded.width,
            pixelHeight: encoded.height
        )
    }

    /// Persists PNG bytes to a validated relative filename (used for initial save and `⌘Z` undo restore).
    @discardableResult
    public static func writePNGData(
        _ data: Data,
        filename: String,
        rootDirectory: URL,
        presetUID: UUID
    ) throws -> URL {
        guard let url = sampleFileURL(rootDirectory: rootDirectory, presetUID: presetUID, filename: filename) else {
            throw StyleSampleError.invalidFilename
        }
        guard validPNG(data) else { throw StyleSampleError.pngEncodingFailed }
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return url
    }

    public static func readPNGData(
        filename: String,
        rootDirectory: URL,
        presetUID: UUID
    ) -> Data? {
        guard let url = sampleFileURL(rootDirectory: rootDirectory, presetUID: presetUID, filename: filename) else {
            return nil
        }
        guard let data = try? SafeFiles.read(url, limit: byteLimit), validPNG(data) else { return nil }
        return data
    }

    public static func deleteSample(
        filename: String,
        rootDirectory: URL,
        presetUID: UUID
    ) {
        guard let url = sampleFileURL(rootDirectory: rootDirectory, presetUID: presetUID, filename: filename) else {
            return
        }
        try? FileManager.default.removeItem(at: url)
    }
}

// MARK: - Character Face Thumbnail Storage (12-14b)

public enum CharacterThumbnailError: Error, LocalizedError, Sendable {
    case invalidFilename
    case encodeFailed

    public var errorDescription: String? {
        switch self {
        case .invalidFilename: "Character thumbnail filename must be a single relative PNG filename."
        case .encodeFailed: "Could not encode the captured character face thumbnail as PNG."
        }
    }
}

/// Confined storage for character face thumbnails under `<rootDirectory>/presets/<presetUID>/characters/<uuid>.png`
/// (never inside disposable `Cache/`), with strict symlink, traversal, and PNG validation.
public enum CharacterThumbnailStorage: Sendable {
    public static let targetPixelSize: Int = 256
    private static let byteLimit: Int = 8 * 1024 * 1024

    public static func charactersDirectory(rootDirectory: URL, presetUID: UUID) -> URL {
        StyleSampleStorage.presetDirectory(rootDirectory: rootDirectory, presetUID: presetUID)
            .appending(path: "characters", directoryHint: .isDirectory)
    }

    /// Resolves a validated single-segment `.png` filename strictly confined inside the preset's
    /// `characters/` directory. Returns `nil` on path traversal, separators, symlinks, or invalid PNGs.
    public static func thumbnailFileURL(rootDirectory: URL, presetUID: UUID, filename: String) -> URL? {
        guard let validName = CharacterSheetEntry.validatedThumbnailFilename(filename) else { return nil }
        let dir = charactersDirectory(rootDirectory: rootDirectory, presetUID: presetUID)
        let expected = charactersDirectory(rootDirectory: rootDirectory.resolvingSymlinksInPath(), presetUID: presetUID)
        guard dir.resolvingSymlinksInPath().path == expected.path else { return nil }

        // Reject symlinked intermediate `presets/`, `<presetUID>/`, or `characters/` directories.
        let presetsDir = rootDirectory.appending(path: "presets", directoryHint: .isDirectory)
        let presetDir = presetsDir.appending(path: presetUID.uuidString, directoryHint: .isDirectory)
        for ancestor in [presetsDir, presetDir, dir] where FileManager.default.fileExists(atPath: ancestor.path) {
            let vals = try? ancestor.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
            guard vals?.isSymbolicLink == false, vals?.isDirectory == true else { return nil }
        }

        guard let url = SafeFiles.child(dir, filename: validName, extensions: ["png"]),
              SafeFiles.regular(url, limit: byteLimit, allowMissing: true)
        else { return nil }

        if FileManager.default.fileExists(atPath: url.path) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), validPNG(source) else { return nil }
        }
        return url
    }

    /// Center-crops `image` to a square (focusing slightly above bottom subtitle area) and scales to
    /// `targetSize × targetSize` sRGB PNG bytes.
    public static func squareFacePNGData(from image: CGImage, targetSize: Int = targetPixelSize) throws -> Data {
        let imgW = image.width
        let imgH = image.height
        let side = max(32, min(targetSize, 512))
        guard imgW >= 2, imgH >= 2, imgW <= 40_000_000 / imgH else { throw CharacterThumbnailError.encodeFailed }

        let cropSide = min(imgW, imgH)
        let cropX = (imgW - cropSide) / 2
        // Slight upper bias for vertical frames so character faces stay centered above lower subtitles.
        let cropY = max(0, (imgH - cropSide) / 3)
        let cropRect = CGRect(x: cropX, y: cropY, width: cropSide, height: cropSide)
        guard let cropped = image.cropping(to: cropRect) else { throw CharacterThumbnailError.encodeFailed }

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw CharacterThumbnailError.encodeFailed
        }
        ctx.interpolationQuality = .high
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let scaled = ctx.makeImage() else { throw CharacterThumbnailError.encodeFailed }

        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(mutableData, UTType.png.identifier as CFString, 1, nil) else {
            throw CharacterThumbnailError.encodeFailed
        }
        CGImageDestinationAddImage(dest, scaled, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw CharacterThumbnailError.encodeFailed
        }
        return mutableData as Data
    }

    /// Crops `image` into a square face PNG and saves it under `<rootDirectory>/presets/<presetUID>/characters/<uuid>.png`.
    public static func saveThumbnail(
        from image: CGImage,
        rootDirectory: URL,
        presetUID: UUID
    ) throws -> (filename: String, data: Data) {
        let data = try squareFacePNGData(from: image)
        let filename = "\(UUID().uuidString.lowercased()).png"
        _ = try writePNGData(data, filename: filename, rootDirectory: rootDirectory, presetUID: presetUID)
        return (filename, data)
    }

    /// Writes validated PNG bytes to a confined `<uuid>.png` filename (supports initial save & `⌘Z` undo restore).
    @discardableResult
    public static func writePNGData(
        _ data: Data,
        filename: String,
        rootDirectory: URL,
        presetUID: UUID
    ) throws -> URL {
        guard let url = thumbnailFileURL(rootDirectory: rootDirectory, presetUID: presetUID, filename: filename) else {
            throw CharacterThumbnailError.invalidFilename
        }
        guard validPNG(data) else { throw CharacterThumbnailError.encodeFailed }
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard thumbnailFileURL(rootDirectory: rootDirectory, presetUID: presetUID, filename: filename) != nil else {
            throw CharacterThumbnailError.invalidFilename
        }
        try data.write(to: url, options: .atomic)
        return url
    }

    public static func readPNGData(filename: String, rootDirectory: URL, presetUID: UUID) -> Data? {
        guard let url = thumbnailFileURL(rootDirectory: rootDirectory, presetUID: presetUID, filename: filename) else {
            return nil
        }
        guard let data = try? SafeFiles.read(url, limit: byteLimit), validPNG(data) else { return nil }
        return data
    }

    public static func deleteThumbnail(filename: String, rootDirectory: URL, presetUID: UUID) {
        guard let url = thumbnailFileURL(rootDirectory: rootDirectory, presetUID: presetUID, filename: filename) else {
            return
        }
        try? FileManager.default.removeItem(at: url)
    }

    static func validPNG(_ data: Data) -> Bool {
        guard data.count <= byteLimit,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return validPNG(source)
    }

    private static func validPNG(_ source: CGImageSource) -> Bool {
        guard let type = CGImageSourceGetType(source), type as String == UTType.png.identifier,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return false }
        return width > 0 && height > 0 && width <= 40_000_000 / height
    }
}
