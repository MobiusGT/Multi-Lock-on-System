import Foundation

/// Input media / subtitle source kind for an extraction job.
public enum InputSourceKind: String, CaseIterable, Codable, Sendable {
    case burnedInVideo = "burned_in_video"
    case pgsSup = "pgs_sup"
    case mkvEmbeddedBitmap = "mkv_embedded_bitmap"
    case vobSubPair = "vobsub_pair"
    case vobIfoSingle = "vob_ifo_single"
    case dvdVideoTS = "dvd_video_ts"
    case bdmvDisc = "bdmv_disc"

    public var isBitmapSubtitle: Bool {
        self != .burnedInVideo && self != .bdmvDisc
    }

    public var badgeTitle: String {
        switch self {
        case .burnedInVideo: "Video"
        case .pgsSup: "Blu-ray PGS"
        case .mkvEmbeddedBitmap: "MKV Embedded"
        case .vobSubPair: "VobSub"
        case .vobIfoSingle: "VOB+IFO"
        case .dvdVideoTS: "VIDEO_TS"
        case .bdmvDisc: "Blu-ray BDMV"
        }
    }

    public var symbol: String {
        switch self {
        case .burnedInVideo: "film"
        case .pgsSup: "sparkles.tv"
        case .mkvEmbeddedBitmap: "film.stack"
        case .vobSubPair: "captions.bubble"
        case .vobIfoSingle: "opticaldisc"
        case .dvdVideoTS: "opticaldisc.fill"
        case .bdmvDisc: "opticaldisc.fill"
        }
    }
}

/// One discovered media, VobSub pair, VOB+IFO pair, or DVD `VIDEO_TS` folder ready for batch queuing.
public struct DiscoveredBatchItem: Identifiable, Equatable, Codable, Sendable {
    public var id: UUID
    public var displayName: String
    public var sourceKind: InputSourceKind
    public var primaryPath: String
    public var companionVideoPath: String?
    public var companionIFOPath: String?
    public var companionSubPath: String?
    public var relativeFolderPath: String
    public var isAlreadyQueued: Bool
    public var isLikelyExtra: Bool

    public init(
        id: UUID = UUID(),
        displayName: String,
        sourceKind: InputSourceKind,
        primaryPath: String,
        companionVideoPath: String? = nil,
        companionIFOPath: String? = nil,
        companionSubPath: String? = nil,
        relativeFolderPath: String = "",
        isAlreadyQueued: Bool = false,
        isLikelyExtra: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.sourceKind = sourceKind
        self.primaryPath = primaryPath
        self.companionVideoPath = companionVideoPath
        self.companionIFOPath = companionIFOPath
        self.companionSubPath = companionSubPath
        self.relativeFolderPath = relativeFolderPath
        self.isAlreadyQueued = isAlreadyQueued
        self.isLikelyExtra = isLikelyExtra
    }

    public var hasCompanionAudioOrVideo: Bool {
        switch sourceKind {
        case .burnedInVideo, .mkvEmbeddedBitmap, .vobIfoSingle, .dvdVideoTS, .bdmvDisc:
            return true
        case .pgsSup, .vobSubPair:
            return !(companionVideoPath ?? "").isEmpty
        }
    }

    public var pairingSubtitle: String {
        switch sourceKind {
        case .burnedInVideo:
            return "Burned-in video"
        case .pgsSup:
            if let video = companionVideoPath, !video.isEmpty {
                return "Blu-ray PGS paired with \(URL(fileURLWithPath: video).lastPathComponent)"
            }
            return "Standalone Blu-ray PGS (.sup)"
        case .mkvEmbeddedBitmap:
            return "MKV / M2TS embedded bitmap track"
        case .vobSubPair:
            if let video = companionVideoPath, !video.isEmpty {
                return "VobSub paired with \(URL(fileURLWithPath: video).lastPathComponent)"
            }
            return "Standalone VobSub (.idx/.sub)"
        case .vobIfoSingle:
            if let ifo = companionIFOPath, !ifo.isEmpty {
                return "DVD VOB + \(URL(fileURLWithPath: ifo).lastPathComponent)"
            }
            return "DVD VOB (default palette)"
        case .dvdVideoTS:
            return "DVD VIDEO_TS folder"
        case .bdmvDisc:
            return "Decrypted Blu-ray BDMV folder (pick playlists)"
        }
    }
}

/// Complete structured summary returned by `BatchFolderScanner.scan`.
public struct BatchFolderScanResult: Equatable, Sendable {
    public var rootFolder: URL
    public var includeSubfolders: Bool
    public var items: [DiscoveredBatchItem]

    public var videoCount: Int { items.filter { $0.sourceKind == .burnedInVideo }.count }
    public var pgsSupCount: Int { items.filter { $0.sourceKind == .pgsSup }.count }
    public var vobSubPairCount: Int { items.filter { $0.sourceKind == .vobSubPair }.count }
    public var vobIfoCount: Int { items.filter { $0.sourceKind == .vobIfoSingle }.count }
    public var dvdVideoTSCount: Int { items.filter { $0.sourceKind == .dvdVideoTS }.count }
    public var bdmvDiscCount: Int { items.filter { $0.sourceKind == .bdmvDisc }.count }
    public var alreadyQueuedCount: Int { items.filter(\.isAlreadyQueued).count }

    public init(rootFolder: URL, includeSubfolders: Bool, items: [DiscoveredBatchItem]) {
        self.rootFolder = rootFolder
        self.includeSubfolders = includeSubfolders
        self.items = items
    }
}

/// Recursively scans folders (or dropped URL mixes) for videos, auto-paired `.idx`/`.sub` VobSub sets,
/// single `.vob`+`.ifo` pairs, and `VIDEO_TS` DVD folders with natural alphanumeric sorting and deduplication.
public enum BatchFolderScanner: Sendable {
    public static let videoExtensions: Set<String> = [
        "mkv", "mp4", "mov", "m4v", "ts", "m2ts", "avi", "webm",
    ]
    public static let companionAudioExtensions: Set<String> = [
        "mka", "flac", "wav", "m4a", "ac3", "dts", "ogg", "opus",
    ]
    public static let supportedSingleFileExtensions: Set<String> =
        videoExtensions.union(["sup", "idx", "sub", "vob", "ifo"])

    private static let extraFolderKeywords: [String] = [
        "extras", "extra", "specials", "special", "bonus", "bonuses", "sps", "ncop", "nced", "pv", "trailers", "menus",
    ]
    private static let extraFilenameTokens: [String] = [
        "ncop", "nced", "creditless", "clean opening", "clean ending", "trailer", "teaser",
        "promo", "commercial", "menu", "bonus", "extra", "special", "preview",
    ]

    /// Natural alphanumeric comparator ("Ep 2" before "Ep 10", "S01E02" before "S01E10").
    public static func naturalCompare(_ lhs: String, _ rhs: String) -> Bool {
        let cmp = lhs.localizedStandardCompare(rhs)
        if cmp == .orderedSame {
            return lhs < rhs
        }
        return cmp == .orderedAscending
    }

    /// Scans `folderURL` for supported media, VobSub pairs, VOB+IFO pairs, and `VIDEO_TS` folders.
    public static func scan(
        folderURL: URL,
        includeSubfolders: Bool = true,
        existingQueuedPaths: Set<String> = []
    ) -> BatchFolderScanResult {
        let standardizedRoot = folderURL.standardizedFileURL
        let normalizedExisting = Set(existingQueuedPaths.map { URL(fileURLWithPath: $0).standardizedFileURL.path })

        var items: [DiscoveredBatchItem] = []

        // Direct Blu-ray disc root or BDMV/ folder dropped or chosen directly.
        if let bdmv = BDMVLocationDetector.detect(standardizedRoot) {
            let rootPath = bdmv.discRootURL.standardizedFileURL.path
            items.append(
                DiscoveredBatchItem(
                    displayName: "\(bdmv.discLabel) (BDMV)",
                    sourceKind: .bdmvDisc,
                    primaryPath: rootPath,
                    relativeFolderPath: "",
                    isAlreadyQueued: normalizedExisting.contains(rootPath),
                    isLikelyExtra: false
                )
            )
            return BatchFolderScanResult(rootFolder: standardizedRoot, includeSubfolders: includeSubfolders, items: items)
        }

        // Direct VIDEO_TS folder dropped or chosen directly.
        if isVideoTSDirectory(standardizedRoot) {
            let parentName = standardizedRoot.deletingLastPathComponent().lastPathComponent
            let title = parentName.isEmpty || parentName == "/" ? standardizedRoot.lastPathComponent : "\(parentName) (VIDEO_TS)"
            items.append(
                DiscoveredBatchItem(
                    displayName: title,
                    sourceKind: .dvdVideoTS,
                    primaryPath: standardizedRoot.path,
                    relativeFolderPath: "",
                    isAlreadyQueued: normalizedExisting.contains(standardizedRoot.path),
                    isLikelyExtra: false
                )
            )
            return BatchFolderScanResult(rootFolder: standardizedRoot, includeSubfolders: includeSubfolders, items: items)
        }

        var directoriesToVisit: [URL] = [standardizedRoot]
        var visitedPaths: Set<String> = []

        while !directoriesToVisit.isEmpty && !Task.isCancelled {
            let dir = directoriesToVisit.removeFirst()
            let dirPath = dir.standardizedFileURL.path
            guard !visitedPaths.contains(dirPath) else { continue }
            visitedPaths.insert(dirPath)

            let children = listDirectoryChildren(dir)
            var subdirs: [URL] = []
            var files: [URL] = []

            for child in children {
                if Task.isCancelled { break }
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: child.path, isDirectory: &isDir) else { continue }
                if isDir.boolValue {
                    if let bdmv = BDMVLocationDetector.detect(child) {
                        let rootPath = bdmv.discRootURL.standardizedFileURL.path
                        let rel = relativeFolder(of: child.deletingLastPathComponent(), root: standardizedRoot)
                        let label = "\(bdmv.discLabel) (BDMV)"
                        if !items.contains(where: { $0.sourceKind == .bdmvDisc && $0.primaryPath == rootPath }) {
                            items.append(
                                DiscoveredBatchItem(
                                    displayName: label,
                                    sourceKind: .bdmvDisc,
                                    primaryPath: rootPath,
                                    relativeFolderPath: rel,
                                    isAlreadyQueued: normalizedExisting.contains(rootPath),
                                    isLikelyExtra: looksLikeExtra(name: label, relativeFolder: rel)
                                )
                            )
                        }
                    } else if isVideoTSDirectory(child) {
                        let rel = relativeFolder(of: child.deletingLastPathComponent(), root: standardizedRoot)
                        let dvdLabel = child.lastPathComponent.caseInsensitiveCompare("VIDEO_TS") == .orderedSame
                            ? "\(child.deletingLastPathComponent().lastPathComponent) (VIDEO_TS)"
                            : child.lastPathComponent
                        items.append(
                            DiscoveredBatchItem(
                                displayName: dvdLabel,
                                sourceKind: .dvdVideoTS,
                                primaryPath: child.standardizedFileURL.path,
                                relativeFolderPath: rel,
                                isAlreadyQueued: normalizedExisting.contains(child.standardizedFileURL.path),
                                isLikelyExtra: looksLikeExtra(name: dvdLabel, relativeFolder: rel)
                            )
                        )
                    } else if includeSubfolders {
                        subdirs.append(child)
                    }
                } else {
                    files.append(child)
                }
            }

            let relFolder = relativeFolder(of: dir, root: standardizedRoot)
            items.append(
                contentsOf: discoverItemsInDirectory(
                    files: files,
                    relativeFolder: relFolder,
                    normalizedExisting: normalizedExisting
                )
            )

            subdirs.sort { naturalCompare($0.lastPathComponent, $1.lastPathComponent) }
            directoriesToVisit.append(contentsOf: subdirs)
        }

        items.sort { lhs, rhs in
            if lhs.relativeFolderPath != rhs.relativeFolderPath {
                return naturalCompare(lhs.relativeFolderPath, rhs.relativeFolderPath)
            }
            return naturalCompare(lhs.displayName, rhs.displayName)
        }

        return BatchFolderScanResult(
            rootFolder: standardizedRoot,
            includeSubfolders: includeSubfolders,
            items: items
        )
    }

    /// Resolves an arbitrary set of dropped or selected file URLs (videos, `.idx`/`.sub`, `.vob`/`.ifo`)
    /// into naturally sorted, auto-paired `DiscoveredBatchItem` records.
    public static func resolveIndividualURLs(
        _ urls: [URL],
        existingQueuedPaths: Set<String> = []
    ) -> [DiscoveredBatchItem] {
        let normalizedExisting = Set(existingQueuedPaths.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
        var byDir: [URL: [URL]] = [:]
        var dvdItems: [DiscoveredBatchItem] = []

        for rawURL in urls {
            if Task.isCancelled { return [] }
            let url = rawURL.standardizedFileURL
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                if let bdmv = BDMVLocationDetector.detect(url) {
                    let rootPath = bdmv.discRootURL.standardizedFileURL.path
                    if !dvdItems.contains(where: { $0.sourceKind == .bdmvDisc && $0.primaryPath == rootPath }) {
                        dvdItems.append(
                            DiscoveredBatchItem(
                                displayName: "\(bdmv.discLabel) (BDMV)",
                                sourceKind: .bdmvDisc,
                                primaryPath: rootPath,
                                relativeFolderPath: "",
                                isAlreadyQueued: normalizedExisting.contains(rootPath),
                                isLikelyExtra: false
                            )
                        )
                    }
                } else if isVideoTSDirectory(url) {
                    let parentName = url.deletingLastPathComponent().lastPathComponent
                    let label = parentName.isEmpty || parentName == "/" ? url.lastPathComponent : "\(parentName) (VIDEO_TS)"
                    dvdItems.append(
                        DiscoveredBatchItem(
                            displayName: label,
                            sourceKind: .dvdVideoTS,
                            primaryPath: url.path,
                            relativeFolderPath: "",
                            isAlreadyQueued: normalizedExisting.contains(url.path),
                            isLikelyExtra: false
                        )
                    )
                }
            } else {
                if let bdmv = BDMVLocationDetector.detect(url) {
                    let rootPath = bdmv.discRootURL.standardizedFileURL.path
                    if !dvdItems.contains(where: { $0.sourceKind == .bdmvDisc && $0.primaryPath == rootPath }) {
                        dvdItems.append(
                            DiscoveredBatchItem(
                                displayName: "\(bdmv.discLabel) (BDMV)",
                                sourceKind: .bdmvDisc,
                                primaryPath: rootPath,
                                relativeFolderPath: "",
                                isAlreadyQueued: normalizedExisting.contains(rootPath),
                                isLikelyExtra: false
                            )
                        )
                    }
                    continue
                }
                if BDMVLocationDetector.isInsideBDMVStreamDirectory(url) {
                    continue
                }
                let parent = url.deletingLastPathComponent().standardizedFileURL
                byDir[parent, default: []].append(url)
            }
        }

        var results = dvdItems
        for (dir, selectedFiles) in byDir {
            if Task.isCancelled { return [] }
            // Also inspect sibling files in the same directory so dropping only `Ep01.idx` still finds `Ep01.sub` and `Ep01.mkv`!
            let allSiblings = listDirectoryChildren(dir)
            let selectedPaths = Set(selectedFiles.map(\.path))
            let discovered = discoverItemsInDirectory(
                files: allSiblings,
                relativeFolder: "",
                normalizedExisting: normalizedExisting
            ).filter { item in
                selectedPaths.contains(item.primaryPath)
                    || (item.companionSubPath.map { selectedPaths.contains($0) } ?? false)
                    || (item.companionIFOPath.map { selectedPaths.contains($0) } ?? false)
                    || (item.companionVideoPath.map { selectedPaths.contains($0) } ?? false)
            }
            results.append(contentsOf: discovered)
        }

        results.sort { naturalCompare($0.displayName, $1.displayName) }
        return results
    }

    /// Finds a matching sibling video or audio file in the same directory as an `.idx` or `.sup` file.
    public static func findCompanionMedia(forIdxURL idxURL: URL) -> URL? {
        findCompanionMedia(forBitmapURL: idxURL)
    }

    public static func findCompanionMedia(forBitmapURL bitmapURL: URL) -> URL? {
        let dir = bitmapURL.deletingLastPathComponent()
        let stem = bitmapURL.deletingPathExtension().lastPathComponent.lowercased()
        let siblings = listDirectoryChildren(dir)

        // Prefer video files over audio-only files when both share the same stem.
        let matchingVideos = siblings.filter {
            videoExtensions.contains($0.pathExtension.lowercased())
                && $0.deletingPathExtension().lastPathComponent.lowercased() == stem
        }.sorted { naturalCompare($0.lastPathComponent, $1.lastPathComponent) }
        if let video = matchingVideos.first {
            return video.standardizedFileURL
        }

        let matchingAudio = siblings.filter {
            companionAudioExtensions.contains($0.pathExtension.lowercased())
                && $0.deletingPathExtension().lastPathComponent.lowercased() == stem
        }.sorted { naturalCompare($0.lastPathComponent, $1.lastPathComponent) }
        return matchingAudio.first?.standardizedFileURL
    }

    /// Finds the matching `.ifo` palette file for a `.vob` (`Episode01.ifo` or `VTS_01_0.IFO`).
    public static func findCompanionIFO(forVobURL vobURL: URL) -> URL? {
        let dir = vobURL.deletingLastPathComponent()
        let stem = vobURL.deletingPathExtension().lastPathComponent
        let siblings = listDirectoryChildren(dir)

        if let exact = siblings.first(where: {
            $0.pathExtension.lowercased() == "ifo"
                && $0.deletingPathExtension().lastPathComponent.caseInsensitiveCompare(stem) == .orderedSame
        }) {
            return exact.standardizedFileURL
        }

        // Standard DVD title VOB naming: VTS_XX_1.VOB -> VTS_XX_0.IFO
        let upper = stem.uppercased()
        if upper.hasPrefix("VTS_"), upper.count >= 8 {
            let prefix = String(upper.prefix(6)) // "VTS_01"
            let expectedIFO = "\(prefix)_0"
            if let vtsIFO = siblings.first(where: {
                $0.pathExtension.lowercased() == "ifo"
                    && $0.deletingPathExtension().lastPathComponent.uppercased() == expectedIFO
            }) {
                return vtsIFO.standardizedFileURL
            }
        }
        return nil
    }

    /// Detects whether a directory is a DVD `VIDEO_TS` folder containing `.IFO` + `.VOB` title streams.
    public static func isVideoTSDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            return false
        }
        let children = listDirectoryChildren(url)
        let namesUpper = Set(children.map { $0.lastPathComponent.uppercased() })
        let hasVideoTSIFO = namesUpper.contains("VIDEO_TS.IFO")
        let hasVtsIFO = namesUpper.contains(where: { $0.hasPrefix("VTS_") && $0.hasSuffix("_0.IFO") })
        let hasVtsVOB = namesUpper.contains(where: { $0.hasPrefix("VTS_") && $0.hasSuffix(".VOB") && !$0.hasSuffix("_0.VOB") })
        return (hasVideoTSIFO || url.lastPathComponent.caseInsensitiveCompare("VIDEO_TS") == .orderedSame)
            && hasVtsIFO
            && hasVtsVOB
    }

    // MARK: - Directory Pairing Helpers

    private static func discoverItemsInDirectory(
        files: [URL],
        relativeFolder: String,
        normalizedExisting: Set<String>
    ) -> [DiscoveredBatchItem] {
        var items: [DiscoveredBatchItem] = []
        var consumedVideoPaths: Set<String> = []

        let sortedFiles = files.sorted { naturalCompare($0.lastPathComponent, $1.lastPathComponent) }
        let filesByLowerName = Dictionary(
            sortedFiles.map { ($0.lastPathComponent.lowercased(), $0.standardizedFileURL) },
            uniquingKeysWith: { first, _ in first }
        )
        let videosByLowerStem: [String: URL] = {
            var map: [String: URL] = [:]
            for f in sortedFiles where videoExtensions.contains(f.pathExtension.lowercased()) {
                let stem = f.deletingPathExtension().lastPathComponent.lowercased()
                if map[stem] == nil {
                    map[stem] = f.standardizedFileURL
                }
            }
            return map
        }()
        let audioByLowerStem: [String: URL] = {
            var map: [String: URL] = [:]
            for f in sortedFiles where companionAudioExtensions.contains(f.pathExtension.lowercased()) {
                let stem = f.deletingPathExtension().lastPathComponent.lowercased()
                if map[stem] == nil {
                    map[stem] = f.standardizedFileURL
                }
            }
            return map
        }()

        // 1a. Discover Blu-ray PGS (.sup) and auto-attach matching sibling video/audio into ONE job.
        for file in sortedFiles where file.pathExtension.lowercased() == "sup" {
            let stdSup = file.standardizedFileURL
            let stem = stdSup.deletingPathExtension().lastPathComponent
            let lowerStem = stem.lowercased()
            let companionMedia = videosByLowerStem[lowerStem] ?? audioByLowerStem[lowerStem]
            if let video = videosByLowerStem[lowerStem] {
                consumedVideoPaths.insert(video.path)
            }
            let alreadyQueued = normalizedExisting.contains(stdSup.path)
                || (companionMedia.map { normalizedExisting.contains($0.path) } ?? false)
            items.append(
                DiscoveredBatchItem(
                    displayName: companionMedia?.lastPathComponent ?? stdSup.lastPathComponent,
                    sourceKind: .pgsSup,
                    primaryPath: stdSup.path,
                    companionVideoPath: companionMedia?.path,
                    relativeFolderPath: relativeFolder,
                    isAlreadyQueued: alreadyQueued,
                    isLikelyExtra: looksLikeExtra(name: stem, relativeFolder: relativeFolder)
                )
            )
        }

        // 1b. Pair VobSub (.idx + .sub) and auto-attach matching sibling video/audio so they enqueue as ONE job.
        for file in sortedFiles where file.pathExtension.lowercased() == "idx" {
            let stdIdx = file.standardizedFileURL
            let stem = stdIdx.deletingPathExtension().lastPathComponent
            let lowerStem = stem.lowercased()
            guard let subURL = filesByLowerName["\(lowerStem).sub"] else {
                continue
            }
            let companionMedia = videosByLowerStem[lowerStem] ?? audioByLowerStem[lowerStem]
            if let video = videosByLowerStem[lowerStem] {
                consumedVideoPaths.insert(video.path)
            }
            let alreadyQueued = normalizedExisting.contains(stdIdx.path)
                || (companionMedia.map { normalizedExisting.contains($0.path) } ?? false)
            items.append(
                DiscoveredBatchItem(
                    displayName: companionMedia?.lastPathComponent ?? stdIdx.lastPathComponent,
                    sourceKind: .vobSubPair,
                    primaryPath: stdIdx.path,
                    companionVideoPath: companionMedia?.path,
                    companionSubPath: subURL.path,
                    relativeFolderPath: relativeFolder,
                    isAlreadyQueued: alreadyQueued,
                    isLikelyExtra: looksLikeExtra(name: stem, relativeFolder: relativeFolder)
                )
            )
        }

        // 2. Discover single demuxed .vob files (+ auto-paired .ifo palette).
        for file in sortedFiles where file.pathExtension.lowercased() == "vob" {
            let stdVob = file.standardizedFileURL
            let upperName = stdVob.lastPathComponent.uppercased()
            // Skip menu-only VOBs (VIDEO_TS.VOB, VTS_XX_0.VOB).
            if upperName == "VIDEO_TS.VOB" || upperName.hasSuffix("_0.VOB") {
                continue
            }
            let ifoURL = findCompanionIFO(forVobURL: stdVob)
            items.append(
                DiscoveredBatchItem(
                    displayName: stdVob.lastPathComponent,
                    sourceKind: .vobIfoSingle,
                    primaryPath: stdVob.path,
                    companionIFOPath: ifoURL?.path,
                    relativeFolderPath: relativeFolder,
                    isAlreadyQueued: normalizedExisting.contains(stdVob.path),
                    isLikelyExtra: looksLikeExtra(name: stdVob.lastPathComponent, relativeFolder: relativeFolder)
                )
            )
        }

        // 3. Remaining standalone video files (skipping any video already auto-paired to a VobSub job
        //    and never emitting loose transport clips from inside a Blu-ray BDMV/STREAM/ folder).
        for file in sortedFiles where videoExtensions.contains(file.pathExtension.lowercased()) {
            let stdVideo = file.standardizedFileURL
            guard !consumedVideoPaths.contains(stdVideo.path),
                  !BDMVLocationDetector.isInsideBDMVStreamDirectory(stdVideo)
            else { continue }
            items.append(
                DiscoveredBatchItem(
                    displayName: stdVideo.lastPathComponent,
                    sourceKind: .burnedInVideo,
                    primaryPath: stdVideo.path,
                    relativeFolderPath: relativeFolder,
                    isAlreadyQueued: normalizedExisting.contains(stdVideo.path),
                    isLikelyExtra: looksLikeExtra(name: stdVideo.lastPathComponent, relativeFolder: relativeFolder)
                )
            )
        }

        return items
    }

    private static func listDirectoryChildren(_ dir: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
    }

    private static func relativeFolder(of dir: URL, root: URL) -> String {
        let dirPath = dir.standardizedFileURL.path
        let rootPath = root.standardizedFileURL.path
        if dirPath == rootPath { return "" }
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        if dirPath.hasPrefix(prefix) {
            return String(dirPath.dropFirst(prefix.count))
        }
        return dir.lastPathComponent
    }

    private static func looksLikeExtra(name: String, relativeFolder: String) -> Bool {
        let folderSegments = relativeFolder.lowercased().split(separator: "/").map(String.init)
        if folderSegments.contains(where: { extraFolderKeywords.contains($0) }) {
            return true
        }
        let lowered = name.lowercased()
        for token in extraFilenameTokens {
            if lowered.contains(token) {
                return true
            }
        }
        return false
    }
}
