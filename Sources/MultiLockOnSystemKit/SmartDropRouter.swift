import Foundation

/// Resolved target workspace and payload for a drag-and-drop operation.
public enum SmartDropDestination: Equatable, Sendable {
    /// 2–4 text subtitle tracks (`.ass`/`.ssa`/`.srt`/`.vtt`), optionally paired with 1 companion video.
    case subCompare(subtitleURLs: [URL], companionVideoURL: URL?, truncatedSubtitleCount: Int = 0)
    /// 1 text subtitle track paired with 0 or 1 video file for single-video timing audit and polish.
    case timingFixer(videoURL: URL?, subtitleURL: URL)
    /// DVD ISO, `VIDEO_TS` folder, VOB/IFO, VobSub (`.idx`/`.sub`), or Blu-ray PGS (`.sup`), optionally with a companion video.
    case bitmapSubs(urls: [URL])
    /// One or more videos (or a multi-episode folder) queued for Capture & Queue extraction.
    case captureQueue(urls: [URL], batchFolderURL: URL? = nil)
    /// Decrypted Blu-ray disc root, `BDMV/` folder, or `BDMV/PLAYLIST/*.mpls` routed to `BDMVPlaylistPickerSheet`.
    case bdmvDisc(rootURL: URL, selectedPlaylistID: Int? = nil)
}

/// Complete result of classifying a set of dropped file/folder URLs.
public struct SmartDropClassification: Equatable, Sendable {
    public let destination: SmartDropDestination
    public let expandedFileCount: Int
    public let wasCapped: Bool

    public init(destination: SmartDropDestination, expandedFileCount: Int, wasCapped: Bool) {
        self.destination = destination
        self.expandedFileCount = expandedFileCount
        self.wasCapped = wasCapped
    }
}

/// Pure-Swift, `Sendable` classifier for Smart Drag-and-Drop combos across Multi Lock-on System.
/// Performs non-recursive folder expansion (capped at `defaultMaxExpandedFiles`) and routes
/// video + subtitle combinations cleanly to `Sub Compare`, `Timing Fixer`, `Bitmap Subs`, or `Capture & Queue`.
public enum SmartDropRouter: Sendable {
    public static let defaultMaxExpandedFiles: Int = 64

    public static let videoExtensions: Set<String> = BatchFolderScanner.videoExtensions
    public static let bitmapSubtitleExtensions: Set<String> = ["sup", "idx", "sub", "vob", "ifo", "iso"]
    public static let textSubtitleExtensions: Set<String> = SubtitleFileParser.supportedExtensions

    public static func isSupportedFileExtension(_ ext: String) -> Bool {
        let lower = ext.lowercased()
        return videoExtensions.contains(lower)
            || bitmapSubtitleExtensions.contains(lower)
            || textSubtitleExtensions.contains(lower)
    }

    /// Classifies dropped URLs (expanding dropped folders non-recursively up to `maxExpandedFiles`).
    /// Returns `nil` when no supported media or subtitle files are present.
    public static func classify(
        urls: [URL],
        maxExpandedFiles: Int = defaultMaxExpandedFiles
    ) -> SmartDropClassification? {
        let cap = max(1, maxExpandedFiles)
        let fileURLs = urls.filter(\.isFileURL)
        guard !fileURLs.isEmpty else { return nil }

        // Prioritize decrypted Blu-ray disc roots, BDMV/ folders, and BDMV/PLAYLIST/*.mpls drops
        // before folder expansion so loose STREAM/*.m2ts clips are never surfaced as video jobs.
        for candidate in fileURLs {
            if let detected = BDMVLocationDetector.detect(candidate) {
                return SmartDropClassification(
                    destination: .bdmvDisc(
                        rootURL: detected.discRootURL,
                        selectedPlaylistID: detected.selectedPlaylistID
                    ),
                    expandedFileCount: 1,
                    wasCapped: false
                )
            }
        }

        let fm = FileManager.default
        var expanded: [URL] = []
        var seenPaths: Set<String> = []
        var wasCapped = false
        var singleDroppedFolder: URL? = nil

        func appendUnique(_ url: URL) -> Bool {
            let std = url.standardizedFileURL
            guard seenPaths.insert(std.path).inserted else { return true }
            if expanded.count >= cap {
                wasCapped = true
                return false
            }
            expanded.append(std)
            return true
        }

        if fileURLs.count == 1 {
            let candidate = fileURLs[0].standardizedFileURL
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: candidate.path, isDirectory: &isDir),
               isDir.boolValue,
               !BatchFolderScanner.isVideoTSDirectory(candidate)
            {
                singleDroppedFolder = candidate
            }
        }

        for rawURL in fileURLs {
            if wasCapped { break }
            let url = rawURL.standardizedFileURL
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }

            if isDir.boolValue {
                if BatchFolderScanner.isVideoTSDirectory(url) {
                    if !appendUnique(url) { break }
                    continue
                }
                let children = nonRecursiveSupportedChildren(in: url, fileManager: fm)
                for child in children {
                    if !appendUnique(child) { break }
                }
            } else if isSupportedFileExtension(url.pathExtension) {
                if !appendUnique(url) { break }
            }
        }

        guard !expanded.isEmpty else { return nil }

        var videos: [URL] = []
        var textSubtitles: [URL] = []
        var bitmapSources: [URL] = []
        var bdmvDiscs: [BDMVDetectedLocation] = []

        for url in expanded {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                if let bdmv = BDMVLocationDetector.detect(url) {
                    bdmvDiscs.append(bdmv)
                } else if BatchFolderScanner.isVideoTSDirectory(url) {
                    bitmapSources.append(url)
                }
                continue
            }
            let ext = url.pathExtension.lowercased()
            if textSubtitleExtensions.contains(ext) {
                textSubtitles.append(url)
            } else if bitmapSubtitleExtensions.contains(ext) {
                bitmapSources.append(url)
            } else if videoExtensions.contains(ext) {
                videos.append(url)
            }
        }

        let destination: SmartDropDestination
        if bdmvDiscs.count == 1 && videos.isEmpty && textSubtitles.isEmpty && bitmapSources.isEmpty {
            let disc = bdmvDiscs[0]
            destination = .bdmvDisc(rootURL: disc.discRootURL, selectedPlaylistID: disc.selectedPlaylistID)
        } else if !bdmvDiscs.isEmpty && textSubtitles.isEmpty {
            let discURLs = bdmvDiscs.map(\.discRootURL)
            destination = .captureQueue(urls: videos + bitmapSources + discURLs, batchFolderURL: singleDroppedFolder)
        } else if videos.count == 1 && textSubtitles.count >= 2 {
            destination = .subCompare(
                subtitleURLs: Array(textSubtitles.prefix(4)),
                companionVideoURL: videos[0],
                truncatedSubtitleCount: max(0, textSubtitles.count - 4)
            )
        } else if videos.isEmpty && textSubtitles.count >= 2 {
            destination = .subCompare(
                subtitleURLs: Array(textSubtitles.prefix(4)),
                companionVideoURL: nil,
                truncatedSubtitleCount: max(0, textSubtitles.count - 4)
            )
        } else if videos.count == 1 && textSubtitles.count == 1 {
            destination = .timingFixer(videoURL: videos[0], subtitleURL: textSubtitles[0])
        } else if videos.isEmpty && textSubtitles.count == 1 && bitmapSources.isEmpty {
            destination = .timingFixer(videoURL: nil, subtitleURL: textSubtitles[0])
        } else if !bitmapSources.isEmpty && textSubtitles.isEmpty {
            if videos.count <= 1 {
                destination = .bitmapSubs(urls: bitmapSources + videos)
            } else {
                destination = .captureQueue(urls: videos + bitmapSources, batchFolderURL: singleDroppedFolder)
            }
        } else if !videos.isEmpty {
            let folderForBatch = (videos.count > 1) ? singleDroppedFolder : nil
            destination = .captureQueue(urls: videos, batchFolderURL: folderForBatch)
        } else if !textSubtitles.isEmpty {
            destination = .timingFixer(videoURL: videos.first, subtitleURL: textSubtitles[0])
        } else {
            return nil
        }

        return SmartDropClassification(
            destination: destination,
            expandedFileCount: expanded.count,
            wasCapped: wasCapped
        )
    }

    private static func nonRecursiveSupportedChildren(in directory: URL, fileManager: FileManager) -> [URL] {
        guard let rawItems = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let supported = rawItems.filter { item in
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: item.path, isDirectory: &isDir) else { return false }
            if isDir.boolValue {
                return BatchFolderScanner.isVideoTSDirectory(item) || BDMVLocationDetector.isBDMVSource(item)
            }
            if BDMVLocationDetector.isInsideBDMVStreamDirectory(item) {
                return false
            }
            return isSupportedFileExtension(item.pathExtension)
        }

        return supported.sorted { BatchFolderScanner.naturalCompare($0.lastPathComponent, $1.lastPathComponent) }
    }
}
