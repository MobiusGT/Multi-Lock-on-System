import CryptoKit
import Darwin
import Foundation

// MARK: - Persistent MediaSourceDescriptor

/// Unified persistent media identity across Extraction Jobs, Sub Compare sessions, and Theater QC.
/// Supports local files, DVD `VIDEO_TS` titles, and decrypted Blu-ray `BDMV/` playlists (with angle
/// and optional contiguous chapter range) plus optional provenance metadata.
public struct MediaSourceDescriptor: Codable, Hashable, Sendable {
    /// Inclusive 1-based chapter span persisted cleanly as JSON (`start <= end`).
    public struct ChapterRange: Codable, Hashable, Sendable {
        public var start: Int
        public var end: Int

        public init(start: Int, end: Int) {
            let safeStart = max(1, start)
            let safeEnd = max(safeStart, end)
            self.start = safeStart
            self.end = safeEnd
        }

        public init(_ range: ClosedRange<Int>) {
            self.init(start: range.lowerBound, end: range.upperBound)
        }

        public var closedRange: ClosedRange<Int> {
            start...end
        }

        public var displayLabel: String {
            start == end ? "Ch \(start)" : "Ch \(start)–\(end)"
        }
    }

    /// Optional source provenance preserved across remuxes, reloads, and media relinking.
    public struct Provenance: Codable, Hashable, Sendable {
        public var discLabel: String?
        public var playlistLabel: String?
        public var fingerprintSummary: String?
        public var mediaFingerprint: ZGMFXMediaFingerprint?
        public var originalBDMVRootPath: String?
        public var originalPlaylistID: Int?
        public var originalAngle: Int?
        public var originalChapterRange: ChapterRange?

        public init(
            discLabel: String? = nil,
            playlistLabel: String? = nil,
            fingerprintSummary: String? = nil,
            mediaFingerprint: ZGMFXMediaFingerprint? = nil,
            originalBDMVRootPath: String? = nil,
            originalPlaylistID: Int? = nil,
            originalAngle: Int? = nil,
            originalChapterRange: ChapterRange? = nil
        ) {
            self.discLabel = discLabel
            self.playlistLabel = playlistLabel
            self.fingerprintSummary = fingerprintSummary
            self.mediaFingerprint = mediaFingerprint
            self.originalBDMVRootPath = originalBDMVRootPath
            self.originalPlaylistID = originalPlaylistID
            self.originalAngle = originalAngle
            self.originalChapterRange = originalChapterRange
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            discLabel = try c.decodeIfPresent(String.self, forKey: .discLabel)
            playlistLabel = try c.decodeIfPresent(String.self, forKey: .playlistLabel)
            fingerprintSummary = try c.decodeIfPresent(String.self, forKey: .fingerprintSummary)
            mediaFingerprint = try c.decodeIfPresent(ZGMFXMediaFingerprint.self, forKey: .mediaFingerprint)
            originalBDMVRootPath = try c.decodeIfPresent(String.self, forKey: .originalBDMVRootPath)
            originalPlaylistID = try c.decodeIfPresent(Int.self, forKey: .originalPlaylistID)
            originalAngle = try c.decodeIfPresent(Int.self, forKey: .originalAngle)
            originalChapterRange = try c.decodeIfPresent(ChapterRange.self, forKey: .originalChapterRange)
        }
    }

    /// Discriminated persistent source target.
    public enum Kind: Codable, Hashable, Sendable {
        case file(path: String)
        case dvdTitle(videoTSPath: String, titleIndex: Int)
        case bdmvPlaylist(bdmvRootPath: String, playlistID: Int, angle: Int, chapterRange: ChapterRange?)
    }

    public var kind: Kind
    public var provenance: Provenance?

    public init(kind: Kind, provenance: Provenance? = nil) {
        self.kind = kind
        self.provenance = provenance
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(Kind.self, forKey: .kind)
        provenance = try c.decodeIfPresent(Provenance.self, forKey: .provenance)
    }

    public static func file(path: String, provenance: Provenance? = nil) -> Self {
        Self(kind: .file(path: path), provenance: provenance)
    }

    public static func dvdTitle(
        videoTSPath: String,
        titleIndex: Int,
        provenance: Provenance? = nil
    ) -> Self {
        Self(kind: .dvdTitle(videoTSPath: videoTSPath, titleIndex: max(1, titleIndex)), provenance: provenance)
    }

    public static func bdmvPlaylist(
        bdmvRootPath: String,
        playlistID: Int,
        angle: Int = 1,
        chapterRange: ClosedRange<Int>? = nil,
        provenance: Provenance? = nil
    ) -> Self {
        Self(
            kind: .bdmvPlaylist(
                bdmvRootPath: bdmvRootPath,
                playlistID: max(0, playlistID),
                angle: max(1, angle),
                chapterRange: chapterRange.map(ChapterRange.init)
            ),
            provenance: provenance
        )
    }

    /// Primary filesystem path associated with this source (media file, `VIDEO_TS`, or Blu-ray disc root).
    public var primaryPath: String {
        switch kind {
        case .file(let path):
            return path
        case .dvdTitle(let videoTSPath, _):
            return videoTSPath
        case .bdmvPlaylist(let bdmvRootPath, _, _, _):
            return bdmvRootPath
        }
    }

    /// Returns a compact human-readable label (e.g. `00001.mpls · Angle 1 · Ch 1–6` or filename).
    public var displayLabel: String {
        if let playlistLabel = provenance?.playlistLabel, !playlistLabel.isEmpty {
            if let discLabel = provenance?.discLabel, !discLabel.isEmpty {
                return "\(discLabel) — \(playlistLabel)"
            }
            return playlistLabel
        }
        switch kind {
        case .file(let path):
            return URL(fileURLWithPath: path).lastPathComponent
        case .dvdTitle(let videoTSPath, let titleIndex):
            let name = URL(fileURLWithPath: videoTSPath).lastPathComponent
            return "\(name) · Title \(titleIndex)"
        case .bdmvPlaylist(let bdmvRootPath, let playlistID, let angle, let chapterRange):
            let disc = provenance?.discLabel ?? URL(fileURLWithPath: bdmvRootPath).lastPathComponent
            let mpls = Self.formatPlaylistLabel(playlistID: playlistID, angle: angle, chapterRange: chapterRange?.closedRange)
            return disc.isEmpty ? mpls : "\(disc) — \(mpls)"
        }
    }

    public static func formatPlaylistLabel(
        playlistID: Int,
        angle: Int = 1,
        chapterRange: ClosedRange<Int>? = nil
    ) -> String {
        var parts = [String(format: "%05d.mpls", max(0, playlistID)), "Angle \(max(1, angle))"]
        if let chapterRange {
            parts.append(ChapterRange(chapterRange).displayLabel)
        }
        return parts.joined(separator: " · ")
    }

    public static func formatFingerprintSummary(_ fingerprint: ZGMFXMediaFingerprint) -> String {
        let sizeText = ByteCountFormatter.string(fromByteCount: fingerprint.byteSize, countStyle: .file)
        let prefix = fingerprint.partialHash.isEmpty ? "" : " · \(fingerprint.partialHash.prefix(8))"
        if fingerprint.durationMs > 0 {
            let secs = fingerprint.durationMs / 1_000
            let mins = secs / 60
            let rem = secs % 60
            return "\(sizeText) · \(String(format: "%02d:%02d", mins, rem))\(prefix)"
        }
        return "\(sizeText)\(prefix)"
    }

    /// Updates the descriptor's primary file path after relinking while retaining all provenance metadata.
    public func updatingFilePath(
        _ newPath: String,
        fingerprint: ZGMFXMediaFingerprint? = nil
    ) -> MediaSourceDescriptor {
        var next = self
        switch kind {
        case .file:
            next.kind = .file(path: newPath)
        case .dvdTitle(_, let titleIndex):
            next.kind = .dvdTitle(videoTSPath: newPath, titleIndex: titleIndex)
        case .bdmvPlaylist(_, let playlistID, let angle, let chapterRange):
            next.kind = .bdmvPlaylist(
                bdmvRootPath: newPath,
                playlistID: playlistID,
                angle: angle,
                chapterRange: chapterRange
            )
        }
        if let fingerprint {
            var prov = next.provenance ?? Provenance()
            prov.mediaFingerprint = fingerprint
            prov.fingerprintSummary = Self.formatFingerprintSummary(fingerprint)
            next.provenance = prov
        }
        return next
    }

    /// Encodes deterministically to compact sorted-keys JSON for SwiftData storage.
    public func encodedJSON() -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func decodeJSON(_ json: String?) -> MediaSourceDescriptor? {
        guard let json, !json.isEmpty, let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(MediaSourceDescriptor.self, from: data)
    }
}

// MARK: - BDMV Location Detector

/// Resolved Blu-ray disc layout discovered from a disc root, direct `BDMV/` folder, or `.mpls` file.
public struct BDMVDetectedLocation: Equatable, Hashable, Codable, Sendable {
    public var discRootURL: URL
    public var bdmvURL: URL
    public var playlistDirectoryURL: URL
    public var selectedPlaylistFileURL: URL?
    public var selectedPlaylistID: Int?
    public var discLabel: String

    public init(
        discRootURL: URL,
        bdmvURL: URL,
        playlistDirectoryURL: URL,
        selectedPlaylistFileURL: URL? = nil,
        selectedPlaylistID: Int? = nil,
        discLabel: String
    ) {
        self.discRootURL = discRootURL
        self.bdmvURL = bdmvURL
        self.playlistDirectoryURL = playlistDirectoryURL
        self.selectedPlaylistFileURL = selectedPlaylistFileURL
        self.selectedPlaylistID = selectedPlaylistID
        self.discLabel = discLabel
    }
}

/// Pure-Swift detector for decrypted Blu-ray `BDMV/` trees:
/// - Disc root folder containing `BDMV/` (with `BDMV/PLAYLIST/*.mpls`)
/// - Direct `BDMV/` folder containing `PLAYLIST/*.mpls`
/// - Individual `.mpls` playlist inside `BDMV/PLAYLIST/`
/// Standalone `.m2ts` files outside `BDMV/STREAM/` are intentionally not treated as Blu-ray discs.
public enum BDMVLocationDetector: Sendable {
    public static func detect(_ url: URL) -> BDMVDetectedLocation? {
        guard url.isFileURL else { return nil }
        let fm = FileManager.default
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: resolved.path, isDirectory: &isDir) else { return nil }

        if !isDir.boolValue {
            guard resolved.pathExtension.lowercased() == "mpls" else { return nil }
            let playlistDir = resolved.deletingLastPathComponent()
            let bdmvDir = playlistDir.deletingLastPathComponent()
            guard playlistDir.lastPathComponent.lowercased() == "playlist",
                  bdmvDir.lastPathComponent.lowercased() == "bdmv"
            else {
                return nil
            }
            let discRoot = bdmvDir.deletingLastPathComponent()
            let playlistID = Int(resolved.deletingPathExtension().lastPathComponent)
            return BDMVDetectedLocation(
                discRootURL: discRoot,
                bdmvURL: bdmvDir,
                playlistDirectoryURL: playlistDir,
                selectedPlaylistFileURL: resolved,
                selectedPlaylistID: playlistID,
                discLabel: displayLabel(forDiscRoot: discRoot)
            )
        }

        // Case 1: Direct `BDMV/` directory.
        if resolved.lastPathComponent.lowercased() == "bdmv",
           let playlistDir = childDirectory(named: "playlist", in: resolved, fileManager: fm),
           directoryContainsMPLS(playlistDir, fileManager: fm)
        {
            let discRoot = resolved.deletingLastPathComponent()
            return BDMVDetectedLocation(
                discRootURL: discRoot,
                bdmvURL: resolved,
                playlistDirectoryURL: playlistDir,
                discLabel: displayLabel(forDiscRoot: discRoot)
            )
        }

        // Case 2: Disc root directory containing `BDMV/PLAYLIST/*.mpls`.
        if let bdmvDir = childDirectory(named: "bdmv", in: resolved, fileManager: fm),
           let playlistDir = childDirectory(named: "playlist", in: bdmvDir, fileManager: fm),
           directoryContainsMPLS(playlistDir, fileManager: fm)
        {
            return BDMVDetectedLocation(
                discRootURL: resolved,
                bdmvURL: bdmvDir,
                playlistDirectoryURL: playlistDir,
                discLabel: displayLabel(forDiscRoot: resolved)
            )
        }

        return nil
    }

    /// Returns `true` when `url` is a Blu-ray disc root, direct `BDMV/` folder, or `BDMV/PLAYLIST/*.mpls`.
    public static func isBDMVSource(_ url: URL) -> Bool {
        detect(url) != nil
    }

    /// Returns `true` when `url` resides inside a valid `BDMV/STREAM/` folder (so scanners never emit loose `.m2ts` clips).
    public static func isInsideBDMVStreamDirectory(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        var current = resolved.deletingLastPathComponent()
        let fm = FileManager.default
        for _ in 0..<8 {
            if current.path == "/" || current.path.isEmpty { break }
            if current.lastPathComponent.lowercased() == "stream" {
                let parent = current.deletingLastPathComponent()
                if parent.lastPathComponent.lowercased() == "bdmv",
                   let playlistDir = childDirectory(named: "playlist", in: parent, fileManager: fm),
                   directoryContainsMPLS(playlistDir, fileManager: fm)
                {
                    return true
                }
            }
            let next = current.deletingLastPathComponent()
            if next.path == current.path { break }
            current = next
        }
        return false
    }

    private static func displayLabel(forDiscRoot url: URL) -> String {
        let name = url.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        return (name.isEmpty || name == "/") ? "Blu-ray Disc" : name
    }

    private static func childDirectory(named lowercaseName: String, in parent: URL, fileManager: FileManager) -> URL? {
        guard let children = try? fileManager.contentsOfDirectory(
            at: parent,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        return children.first { item in
            guard item.lastPathComponent.lowercased() == lowercaseName else { return false }
            var isDir: ObjCBool = false
            return fileManager.fileExists(atPath: item.path, isDirectory: &isDir) && isDir.boolValue
        }
    }

    private static func directoryContainsMPLS(_ directory: URL, fileManager: FileManager) -> Bool {
        guard let children = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return false
        }
        return children.contains { $0.pathExtension.lowercased() == "mpls" }
    }
}

// MARK: - BDMV Output Safety Guard

/// Written only after a successful, complete remux. A path alone cannot identify the disc or the movie.
public struct BDMVCompletionRecord: Codable, Equatable, Sendable {
    let root: String
    let playlist: Int
    let playlistDigest: Data
    let angle: Int
    let chapters: ClosedRange<Int>?
    let device: Int32
    let inode: UInt64
    let modifiedSeconds: Int
    let modifiedNanos: Int
    public let size: Int64

    public init(output: URL, source: URL, playlist: Int, angle: Int, chapters: ClosedRange<Int>?) throws {
        var info = stat()
        guard lstat(output.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0,
              let disc = BDMVLocationDetector.detect(source) else { throw CocoaError(.fileReadCorruptFile) }
        let mpls = disc.bdmvURL.appending(path: String(format: "PLAYLIST/%05d.mpls", playlist))
        playlistDigest = Data(SHA256.hash(data: try SafeFiles.read(mpls, limit: 16 * 1024 * 1024)))
        root = BDMVOutputSafetyGuard.canonicalPath(for: disc.discRootURL)
        self.playlist = playlist
        self.angle = angle
        self.chapters = chapters
        device = info.st_dev
        inode = info.st_ino
        size = info.st_size
        modifiedSeconds = info.st_mtimespec.tv_sec
        modifiedNanos = info.st_mtimespec.tv_nsec
    }

    public static func url(for output: URL) -> URL { output.appendingPathExtension("mls-remux.json") }

    public func save(for output: URL) throws {
        try JSONEncoder().encode(self).write(to: Self.url(for: output), options: .withoutOverwriting)
    }

    public func matches(_ output: URL) -> Bool {
        var info = stat()
        guard lstat(output.path, &info) == 0, info.st_dev == device, info.st_ino == inode,
              info.st_size == size, info.st_mtimespec.tv_sec == modifiedSeconds,
              info.st_mtimespec.tv_nsec == modifiedNanos else { return false }
        guard let data = try? SafeFiles.read(Self.url(for: output), limit: 64 * 1024) else { return false }
        return (try? JSONDecoder().decode(Self.self, from: data)) == self
    }
}

/// Typed safety violations preventing remux writes into a Blu-ray disc tree or broken destinations.
public enum BDMVOutputSafetyIssue: Equatable, Hashable, Sendable {
    case nonLocalDestination
    case unsupportedExtension(String)
    case insideSourceBDMVTree(sourceRoot: String, resolvedDestination: String)
    case symlinkTargetAtDestination(String)
    case destinationDirectoryUnavailable(String)
    case duplicateOutputFilename(String)
    case unresolvedCollision(String)
    case existingCompletedRemux(path: String, byteSize: Int64)
    case insufficientDiskSpace(requiredBytes: UInt64, availableBytes: UInt64)

    public var isBlocking: Bool {
        switch self {
        case .existingCompletedRemux:
            return false
        default:
            return true
        }
    }

    public var userMessage: String {
        switch self {
        case .nonLocalDestination:
            return "Choose a local destination folder for lossless .mkv remuxes."
        case .unsupportedExtension(let ext):
            return "Lossless Blu-ray remuxes must use the .mkv extension (got .\(ext))."
        case .insideSourceBDMVTree:
            return "Cannot write remuxed .mkv files inside the source Blu-ray / BDMV folder tree. Choose a separate output folder."
        case .symlinkTargetAtDestination(let name):
            return "Refusing to write over symlinked path “\(name)”."
        case .destinationDirectoryUnavailable(let path):
            return "Output folder is unavailable or read-only: \(path)"
        case .duplicateOutputFilename(let name):
            return "Duplicate output filename “\(name)” in this remux batch."
        case .unresolvedCollision(let name):
            return "Couldn’t verify “\(name)” as this playlist’s completed remux. Choose a different output."
        case .existingCompletedRemux(let path, let size):
            let name = URL(fileURLWithPath: path).lastPathComponent
            let sizeStr = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
            return "Existing remux found: “\(name)” (\(sizeStr)). It will be reused."
        case .insufficientDiskSpace(let required, let available):
            let needStr = ByteCountFormatter.string(fromByteCount: Int64(min(required, UInt64(Int64.max))), countStyle: .file)
            let freeStr = ByteCountFormatter.string(fromByteCount: Int64(min(available, UInt64(Int64.max))), countStyle: .file)
            return "Not enough free space in destination (\(freeStr) available, need ~\(needStr)). Use Open Playlist Directly for Preview instead."
        }
    }
}

public struct BDMVOutputSafetyReport: Equatable, Sendable {
    public var issues: [BDMVOutputSafetyIssue]

    public init(issues: [BDMVOutputSafetyIssue] = []) {
        self.issues = issues
    }

    public var blockingIssues: [BDMVOutputSafetyIssue] {
        issues.filter(\.isBlocking)
    }

    public var existingRemuxIssues: [BDMVOutputSafetyIssue] {
        issues.filter {
            if case .existingCompletedRemux = $0 { return true }
            return false
        }
    }

    public var isSafeToWrite: Bool {
        blockingIssues.isEmpty
    }
}

/// Resolves symlinks and validates remux output paths before `PsychoFrameTools.exportBDMVPlaylistLosslessWithReport`.
public enum BDMVOutputSafetyGuard: Sendable {
    /// Safety headroom added above estimated output bytes when checking destination free space (64 MiB).
    public static let freeSpaceHeadroomBytes: UInt64 = 64 * 1_024 * 1_024

    /// Resolves symlinks along the deepest existing ancestor of `url`, then re-appends non-existent tail components.
    public static func canonicalPath(for url: URL) -> String {
        let standardized = url.standardizedFileURL
        var tail: [String] = []
        var cursor = standardized

        while true {
            var info = stat()
            if lstat(cursor.path, &info) == 0 {
                let resolved = cursor.resolvingSymlinksInPath().standardizedFileURL
                let rebuilt = tail.reversed().reduce(resolved) { acc, comp in
                    acc.appendingPathComponent(comp)
                }
                return normalizeMacOSPrivatePrefix(rebuilt.standardizedFileURL.path)
            }
            let parent = cursor.deletingLastPathComponent()
            if parent.path == cursor.path || cursor.path == "/" {
                return normalizeMacOSPrivatePrefix(standardized.path)
            }
            tail.append(cursor.lastPathComponent)
            cursor = parent
        }
    }

    /// Validates a single remux destination file against source `BDMV/` containment, symlinks,
    /// destination writability, duplicate planned filenames, existing remux files, and free space.
    public static func validate(
        destinationURL: URL,
        sourceBDMVRootURL: URL,
        plannedDestinationURLs: [URL] = [],
        completed: BDMVCompletionRecord? = nil,
        requiredBytes: UInt64? = nil,
        availableFreeBytes: UInt64? = nil
    ) -> BDMVOutputSafetyReport {
        var issues: [BDMVOutputSafetyIssue] = []
        guard destinationURL.isFileURL else {
            return BDMVOutputSafetyReport(issues: [.nonLocalDestination])
        }

        let ext = destinationURL.pathExtension.lowercased()
        if ext != "mkv" {
            issues.append(.unsupportedExtension(ext))
        }

        // Refuse symlinked destination file directly.
        var leafStat = stat()
        if lstat(destinationURL.path, &leafStat) == 0, (leafStat.st_mode & S_IFMT) == S_IFLNK {
            issues.append(.symlinkTargetAtDestination(destinationURL.lastPathComponent))
        }

        // Resolve source disc root (if caller passed BDMV/ directly, protect its parent disc root too).
        let detectedSource = BDMVLocationDetector.detect(sourceBDMVRootURL)
        var protectedRoots: [String] = [canonicalPath(for: sourceBDMVRootURL)]
        if let detected = detectedSource {
            protectedRoots.append(canonicalPath(for: detected.discRootURL))
            protectedRoots.append(canonicalPath(for: detected.bdmvURL))
        }
        let canonicalDest = canonicalPath(for: destinationURL)
        for root in protectedRoots {
            if isPath(canonicalDest, insideOrEqualTo: root) {
                issues.append(.insideSourceBDMVTree(sourceRoot: root, resolvedDestination: canonicalDest))
                break
            }
        }

        // Check destination folder writability / availability (walk up to nearest existing directory).
        let parentDir = destinationURL.deletingLastPathComponent()
        if !isDestinationDirectoryAvailable(parentDir) {
            issues.append(.destinationDirectoryUnavailable(parentDir.path))
        }

        // Check duplicate output filenames (case-insensitive on APFS/HFS+).
        if !plannedDestinationURLs.isEmpty {
            let targetKey = canonicalDest.lowercased()
            let matches = plannedDestinationURLs.filter { canonicalPath(for: $0).lowercased() == targetKey }
            if matches.count > 1 {
                issues.append(.duplicateOutputFilename(destinationURL.lastPathComponent))
            }
        }

        if lstat(destinationURL.path, &leafStat) == 0 {
            if let completed, completed.matches(destinationURL) {
                issues.append(.existingCompletedRemux(path: destinationURL.path, byteSize: completed.size))
            } else {
                issues.append(.unresolvedCollision(destinationURL.lastPathComponent))
            }
        } else if errno != ENOENT || lstat(BDMVCompletionRecord.url(for: destinationURL).path, &leafStat) == 0 {
            issues.append(.unresolvedCollision(destinationURL.lastPathComponent))
        }

        // Check volume free space when estimated size is known.
        if let requiredBytes, requiredBytes > 0 {
            let freeBytes = availableFreeBytes ?? volumeAvailableBytes(for: parentDir)
            if let freeBytes {
                let neededWithHeadroom = requiredBytes.addingReportingOverflow(freeSpaceHeadroomBytes).partialValue
                let threshold = requiredBytes <= UInt64.max - freeSpaceHeadroomBytes ? neededWithHeadroom : requiredBytes
                if freeBytes < threshold {
                    issues.append(.insufficientDiskSpace(requiredBytes: threshold, availableBytes: freeBytes))
                }
            }
        }

        return BDMVOutputSafetyReport(issues: issues)
    }

    /// Validates an entire multi-playlist remux batch, checking cross-item duplicate filenames and combined free space.
    public static func validateBatch(
        destinationURLs: [URL],
        sourceBDMVRootURL: URL,
        completed: [URL: BDMVCompletionRecord] = [:],
        totalRequiredBytes: UInt64? = nil,
        availableFreeBytes: UInt64? = nil
    ) -> BDMVOutputSafetyReport {
        var combined: [BDMVOutputSafetyIssue] = []
        var seenDuplicateKeys: Set<String> = []
        for dest in destinationURLs {
            let single = validate(
                destinationURL: dest,
                sourceBDMVRootURL: sourceBDMVRootURL,
                plannedDestinationURLs: destinationURLs,
                completed: completed[dest],
                requiredBytes: nil,
                availableFreeBytes: availableFreeBytes
            )
            for issue in single.issues {
                if case .duplicateOutputFilename(let name) = issue {
                    guard seenDuplicateKeys.insert(name.lowercased()).inserted else { continue }
                }
                if !combined.contains(issue) {
                    combined.append(issue)
                }
            }
        }
        if let totalRequiredBytes, totalRequiredBytes > 0, let firstDest = destinationURLs.first {
            let free = availableFreeBytes ?? volumeAvailableBytes(for: firstDest.deletingLastPathComponent())
            if let free {
                let threshold = totalRequiredBytes <= UInt64.max - freeSpaceHeadroomBytes
                    ? totalRequiredBytes + freeSpaceHeadroomBytes
                    : totalRequiredBytes
                if free < threshold {
                    combined.append(.insufficientDiskSpace(requiredBytes: threshold, availableBytes: free))
                }
            }
        }
        return BDMVOutputSafetyReport(issues: combined)
    }

    /// Queries available capacity on the volume hosting `directoryURL` (walking up to the nearest existing ancestor).
    public static func volumeAvailableBytes(for directoryURL: URL) -> UInt64? {
        let fm = FileManager.default
        var cursor = directoryURL.standardizedFileURL
        while !fm.fileExists(atPath: cursor.path) {
            let parent = cursor.deletingLastPathComponent()
            if parent.path == cursor.path { break }
            cursor = parent
        }
        let values = try? cursor.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
        ])
        if let important = values?.volumeAvailableCapacityForImportantUsage, important > 0 {
            return UInt64(important)
        }
        if let regular = values?.volumeAvailableCapacity, regular >= 0 {
            return UInt64(regular)
        }
        return nil
    }

    /// Suggests a safe default output directory outside the Blu-ray disc root.
    public static func defaultOutputDirectory(forSourceDiscRoot discRootURL: URL) -> URL {
        let fm = FileManager.default
        let parent = discRootURL.deletingLastPathComponent()
        if isDestinationDirectoryAvailable(parent),
           !isPath(canonicalPath(for: parent), insideOrEqualTo: canonicalPath(for: discRootURL))
        {
            return parent
        }
        if let movies = fm.urls(for: .moviesDirectory, in: .userDomainMask).first {
            return movies
        }
        return fm.homeDirectoryForCurrentUser.appending(component: "Downloads", directoryHint: .isDirectory)
    }

    /// Produces a deterministic, filesystem-safe `.mkv` filename for a remuxed playlist (with optional angle/chapters).
    public static func outputFilename(
        discLabel: String,
        playlistID: Int,
        angle: Int = 1,
        chapterRange: ClosedRange<Int>? = nil
    ) -> String {
        let cleanedDisc = discLabel
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = cleanedDisc.isEmpty ? "Bluray" : cleanedDisc
        var parts = [prefix, String(format: "%05d", max(0, playlistID))]
        if angle > 1 {
            parts.append("Angle\(angle)")
        }
        if let range = chapterRange {
            parts.append("Ch\(range.lowerBound)-\(range.upperBound)")
        }
        return "\(parts.joined(separator: "_")).mkv"
    }

    private static func isDestinationDirectoryAvailable(_ dir: URL) -> Bool {
        let fm = FileManager.default
        var cursor = dir.standardizedFileURL
        while true {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: cursor.path, isDirectory: &isDir) {
                return isDir.boolValue && fm.isWritableFile(atPath: cursor.path)
            }
            let parent = cursor.deletingLastPathComponent()
            if parent.path == cursor.path { return false }
            cursor = parent
        }
    }

    private static func isPath(_ candidate: String, insideOrEqualTo root: String) -> Bool {
        let lhs = candidate.lowercased()
        let rhs = root.hasSuffix("/") ? String(root.dropLast()).lowercased() : root.lowercased()
        if lhs == rhs { return true }
        return lhs.hasPrefix(rhs + "/")
    }

    private static func normalizeMacOSPrivatePrefix(_ path: String) -> String {
        if path == "/var" || path.hasPrefix("/var/") || path == "/tmp" || path.hasPrefix("/tmp/") {
            return "/private" + path
        }
        return path
    }
}

// MARK: - BDMV Playlist Grouping

/// Pure-Swift track metadata summary for playlist grouping and UI display.
public struct BDMVTrackSummary: Equatable, Hashable, Codable, Sendable {
    public var codec: String
    public var languageCode: String?
    public var format: String?

    public init(codec: String, languageCode: String? = nil, format: String? = nil) {
        self.codec = codec
        self.languageCode = languageCode
        self.format = format
    }

    public var compactLabel: String {
        let lang = languageCode?.trimmingCharacters(in: .whitespacesAndNewlines)
        let langPart = (lang?.isEmpty == false) ? lang!.lowercased() : "und"
        let codecPart = codec.replacingOccurrences(of: "hdmv_pgs_subtitle", with: "PGS")
            .replacingOccurrences(of: "pcm_bluray", with: "LPCM")
            .uppercased()
        if let format, !format.isEmpty {
            return "\(langPart) \(codecPart) (\(format))"
        }
        return "\(langPart) \(codecPart)"
    }
}

/// Pure-Swift value snapshot of one Blu-ray `.mpls` playlist for deterministic grouping and unit testing.
public struct BDMVPlaylistSummary: Identifiable, Equatable, Hashable, Codable, Sendable {
    public var id: Int { playlistID }
    public var playlistID: Int
    public var fileName: String
    public var durationSeconds: Double
    public var chapterCount: Int
    public var angleCount: Int
    public var playItemCount: Int
    public var videoSummary: String
    public var audioTracks: [BDMVTrackSummary]
    public var subtitleTracks: [BDMVTrackSummary]

    public init(
        playlistID: Int,
        fileName: String? = nil,
        durationSeconds: Double,
        chapterCount: Int = 1,
        angleCount: Int = 1,
        playItemCount: Int = 1,
        videoSummary: String = "",
        audioTracks: [BDMVTrackSummary] = [],
        subtitleTracks: [BDMVTrackSummary] = []
    ) {
        self.playlistID = playlistID
        self.fileName = fileName ?? String(format: "%05d.mpls", max(0, playlistID))
        self.durationSeconds = max(0, durationSeconds)
        self.chapterCount = max(0, chapterCount)
        self.angleCount = max(1, angleCount)
        self.playItemCount = max(0, playItemCount)
        self.videoSummary = videoSummary
        self.audioTracks = audioTracks
        self.subtitleTracks = subtitleTracks
    }

    public var formattedDuration: String {
        let total = Int(durationSeconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}

/// Grouped classification of discovered Blu-ray playlists into episodes, main feature, extras, and short stubs.
public struct BDMVGroupedPlaylists: Equatable, Sendable {
    /// Likely multi-episode playlist group (natural playlist ID order), or single main feature when only one feature exists.
    public var episodes: [BDMVPlaylistSummary]
    /// Distinct Play-All / full-disc or feature playlist when separate from `episodes`.
    public var mainFeature: BDMVPlaylistSummary?
    /// Bonus/extra playlists (`>= 60 s`) outside the episode cluster and main feature.
    public var extras: [BDMVPlaylistSummary]
    /// Short stubs (`< 60 s`) hidden by default unless toggled on.
    public var shortStubs: [BDMVPlaylistSummary]

    public init(
        episodes: [BDMVPlaylistSummary] = [],
        mainFeature: BDMVPlaylistSummary? = nil,
        extras: [BDMVPlaylistSummary] = [],
        shortStubs: [BDMVPlaylistSummary] = []
    ) {
        self.episodes = episodes
        self.mainFeature = mainFeature
        self.extras = extras
        self.shortStubs = shortStubs
    }

    /// Default initial selection: all clustered episodes if present, else the main feature, else first non-stub.
    public var defaultSelectedPlaylistIDs: Set<Int> {
        if !episodes.isEmpty {
            return Set(episodes.map(\.playlistID))
        }
        if let mainFeature {
            return [mainFeature.playlistID]
        }
        if let first = extras.first ?? shortStubs.first {
            return [first.playlistID]
        }
        return []
    }
}

/// Pure-Swift playlist classifier grouping Blu-ray `.mpls` playlists into episode clusters,
/// main feature / Play-All, extras, and `< 60 s` short stubs.
public enum BDMVPlaylistGrouping: Sendable {
    public static let shortStubThresholdSeconds: Double = 60.0
    public static let minimumEpisodeLengthSeconds: Double = 600.0   // 10 min
    public static let maximumEpisodeLengthSeconds: Double = 4_200.0 // 70 min
    public static let episodeClusterToleranceFraction: Double = 0.25

    public static func group(_ playlists: [BDMVPlaylistSummary]) -> BDMVGroupedPlaylists {
        let sorted = playlists.sorted { $0.playlistID < $1.playlistID }
        let stubs = sorted.filter { $0.durationSeconds < shortStubThresholdSeconds }
        let nonStubs = sorted.filter { $0.durationSeconds >= shortStubThresholdSeconds }

        guard !nonStubs.isEmpty else {
            return BDMVGroupedPlaylists(episodes: [], mainFeature: nil, extras: [], shortStubs: stubs)
        }

        // Find the strongest episode-length cluster (2+ playlists between 10m and 70m within ±25% duration).
        let episodeCandidates = nonStubs.filter {
            $0.durationSeconds >= minimumEpisodeLengthSeconds && $0.durationSeconds <= maximumEpisodeLengthSeconds
        }

        var bestCluster: [BDMVPlaylistSummary] = []
        for anchor in episodeCandidates {
            let low = anchor.durationSeconds * (1.0 - episodeClusterToleranceFraction)
            let high = anchor.durationSeconds * (1.0 + episodeClusterToleranceFraction)
            let cluster = episodeCandidates.filter { $0.durationSeconds >= low && $0.durationSeconds <= high }
            if cluster.count > bestCluster.count {
                bestCluster = cluster
            } else if cluster.count == bestCluster.count, !cluster.isEmpty {
                let clusterMean = cluster.reduce(0.0) { $0 + $1.durationSeconds } / Double(cluster.count)
                let bestMean = bestCluster.reduce(0.0) { $0 + $1.durationSeconds } / Double(bestCluster.count)
                if clusterMean > bestMean {
                    bestCluster = cluster
                }
            }
        }

        if bestCluster.count >= 2 {
            let episodes = bestCluster.sorted { $0.playlistID < $1.playlistID }
            let episodeIDs = Set(episodes.map(\.playlistID))
            let remaining = nonStubs.filter { !episodeIDs.contains($0.playlistID) }
            let medianEp = episodes[episodes.count / 2].durationSeconds

            // If there is a Play-All / full-disc playlist significantly longer than one episode, surface it as mainFeature.
            let playAll = remaining
                .filter { $0.durationSeconds >= medianEp * 1.65 }
                .max { lhs, rhs in
                    lhs.durationSeconds != rhs.durationSeconds
                        ? lhs.durationSeconds < rhs.durationSeconds
                        : lhs.playlistID > rhs.playlistID
                }

            let extras = remaining
                .filter { $0.playlistID != playAll?.playlistID }
                .sorted { $0.playlistID < $1.playlistID }

            return BDMVGroupedPlaylists(
                episodes: episodes,
                mainFeature: playAll,
                extras: extras,
                shortStubs: stubs
            )
        }

        // Single feature / OVA disc (no multi-episode cluster): longest non-stub is main feature.
        let mainFeature = nonStubs.max { lhs, rhs in
            lhs.durationSeconds != rhs.durationSeconds
                ? lhs.durationSeconds < rhs.durationSeconds
                : lhs.playlistID > rhs.playlistID
        }
        let extras = nonStubs
            .filter { $0.playlistID != mainFeature?.playlistID }
            .sorted { $0.playlistID < $1.playlistID }

        return BDMVGroupedPlaylists(
            episodes: [],
            mainFeature: mainFeature,
            extras: extras,
            shortStubs: stubs
        )
    }
}
