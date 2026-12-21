import Foundation
import zlib

// MARK: - 12-21c-2 Pure-Swift Hardened ZIP Archive Helper

/// Compression method supported by `SafeZipArchive`.
public enum SafeZipCompressionMethod: UInt16, Codable, Equatable, Hashable, Sendable {
    case stored = 0
    case deflated = 8
}

/// One in-memory file entry written to or read from a ZIP archive.
public struct SafeZipEntry: Equatable, Sendable {
    public var path: String
    public var data: Data
    public var compressionMethod: SafeZipCompressionMethod

    public init(
        path: String,
        data: Data,
        compressionMethod: SafeZipCompressionMethod = .deflated
    ) {
        self.path = path
        self.data = data
        self.compressionMethod = compressionMethod
    }
}

/// Security and resource bounds enforced on ZIP reads and writes.
public struct SafeZipLimits: Equatable, Sendable {
    public var maxEntryCount: Int
    public var maxSingleEntryBytes: Int
    public var maxTotalUncompressedBytes: Int
    public var maxCompressedArchiveBytes: Int
    public var rejectPathTraversal: Bool
    public var rejectAbsolutePaths: Bool
    public var rejectSymlinks: Bool

    public static let `default` = SafeZipLimits()

    public init(
        maxEntryCount: Int = 4_096,
        maxSingleEntryBytes: Int = 32 * 1024 * 1024,
        maxTotalUncompressedBytes: Int = 256 * 1024 * 1024,
        maxCompressedArchiveBytes: Int = 256 * 1024 * 1024,
        rejectPathTraversal: Bool = true,
        rejectAbsolutePaths: Bool = true,
        rejectSymlinks: Bool = true
    ) {
        self.maxEntryCount = max(1, maxEntryCount)
        self.maxSingleEntryBytes = max(1, maxSingleEntryBytes)
        self.maxTotalUncompressedBytes = max(1, maxTotalUncompressedBytes)
        self.maxCompressedArchiveBytes = max(1, maxCompressedArchiveBytes)
        self.rejectPathTraversal = rejectPathTraversal
        self.rejectAbsolutePaths = rejectAbsolutePaths
        self.rejectSymlinks = rejectSymlinks
    }
}

/// Typed security and format errors thrown by `SafeZipArchive`.
public enum SafeZipError: Error, Equatable, LocalizedError, Sendable {
    case invalidArchive(String)
    case pathTraversal(String)
    case absolutePath(String)
    case symlinkEntry(String)
    case duplicateEntry(String)
    case tooManyEntries(count: Int, limit: Int)
    case entryTooLarge(path: String, limit: Int)
    case archiveTooLarge(limit: Int)
    case unsupportedCompression(path: String, method: UInt16)
    case unsupportedEncryption(path: String)
    case crcMismatch(path: String)
    case decompressionFailed(path: String)
    case compressionFailed(path: String)
    case ioFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidArchive(let detail): "The ZIP archive is malformed or unsupported (\(detail))."
        case .pathTraversal(let path): "Rejected unsafe archive path “\(path)” containing directory traversal."
        case .absolutePath(let path): "Rejected unsafe absolute archive path “\(path)”."
        case .symlinkEntry(let path): "Rejected symbolic link entry “\(path)” inside archive."
        case .duplicateEntry(let path): "Rejected duplicate archive entry “\(path)”."
        case .tooManyEntries(let count, let limit): "Archive contains \(count) entries, exceeding the safety limit of \(limit)."
        case .entryTooLarge(let path, let limit): "Archive entry “\(path)” exceeds the single-file limit of \(limit) bytes."
        case .archiveTooLarge(let limit): "Archive exceeds the safety limit of \(limit) bytes."
        case .unsupportedCompression(let path, let method): "Entry “\(path)” uses unsupported ZIP compression method \(method)."
        case .unsupportedEncryption(let path): "Encrypted ZIP entry “\(path)” is not supported."
        case .crcMismatch(let path): "CRC-32 integrity check failed for archive entry “\(path)”."
        case .decompressionFailed(let path): "Could not decompress archive entry “\(path)”."
        case .compressionFailed(let path): "Could not compress archive entry “\(path)”."
        case .ioFailed(let detail): "Archive I/O failed: \(detail)"
        }
    }
}

/// Minimal, self-contained pure-Swift ZIP reader and writer backed by macOS system `zlib`.
/// Enforces deterministic UTF-8 writes and strict Zip-Slip, symlink, entry-count, CRC-32,
/// and streaming Zip-Bomb inflation guards on every read.
public enum SafeZipArchive: Sendable {
    private static let localFileHeaderSignature: UInt32 = 0x0403_4B50
    private static let centralDirectorySignature: UInt32 = 0x0201_4B50
    private static let endOfCentralDirectorySignature: UInt32 = 0x0605_4B50
    private static let utf8Flag: UInt16 = 0x0800
    private static let encryptedFlag: UInt16 = 0x0001
    private static let versionMadeByUnix: UInt16 = (3 << 8) | 20
    private static let versionNeededDeflate: UInt16 = 20
    private static let regularFileExternalAttrs: UInt32 = (0o100644 << 16)
    private static let defaultDosTime: UInt16 = 0
    private static let defaultDosDate: UInt16 = 0x0021 // 1980-01-01 deterministic timestamp

    // MARK: - Path Validation

    /// Validates an archive member path against Zip-Slip, absolute paths, backslashes, NUL bytes,
    /// Windows drive prefixes, and empty or `.`/`..` path segments.
    public static func validateEntryPath(
        _ rawPath: String,
        allowDirectoryTrailingSlash: Bool = false,
        limits: SafeZipLimits = .default
    ) throws -> String {
        guard !rawPath.isEmpty else {
            throw SafeZipError.invalidArchive("empty entry path")
        }
        guard !rawPath.contains("\0") else {
            throw SafeZipError.pathTraversal(rawPath)
        }
        if rawPath.contains("\\") {
            throw SafeZipError.pathTraversal(rawPath)
        }
        if rawPath.hasPrefix("/") {
            if limits.rejectAbsolutePaths {
                throw SafeZipError.absolutePath(rawPath)
            }
        }
        // Reject Windows drive letters like "C:/..."
        if rawPath.count >= 2 {
            let second = rawPath[rawPath.index(after: rawPath.startIndex)]
            if second == ":", rawPath.first?.isLetter == true {
                if limits.rejectAbsolutePaths {
                    throw SafeZipError.absolutePath(rawPath)
                }
            }
        }

        let isDirectory = rawPath.hasSuffix("/")
        if isDirectory && !allowDirectoryTrailingSlash {
            throw SafeZipError.invalidArchive("unexpected directory path '\(rawPath)'")
        }
        let trimmed = isDirectory ? String(rawPath.dropLast()) : rawPath
        guard !trimmed.isEmpty else {
            throw SafeZipError.absolutePath(rawPath)
        }

        let components = trimmed.split(separator: "/", omittingEmptySubsequences: false)
        for component in components {
            if component.isEmpty {
                throw SafeZipError.pathTraversal(rawPath)
            }
            if component == ".." || component == "." {
                if limits.rejectPathTraversal {
                    throw SafeZipError.pathTraversal(rawPath)
                }
            }
        }
        return rawPath
    }

    // MARK: - Write

    /// Encodes `entries` into deterministic ZIP archive bytes sorted by path.
    public static func encode(entries: [SafeZipEntry], limits: SafeZipLimits = .default) throws -> Data {
        let countLimit = min(limits.maxEntryCount, Int(UInt16.max) - 1)
        guard entries.count <= countLimit else {
            throw SafeZipError.tooManyEntries(count: entries.count, limit: countLimit)
        }
        var remaining = limits.maxTotalUncompressedBytes
        let byteLimit = min(limits.maxCompressedArchiveBytes, Int(UInt32.max) - 1)
        // Reserve the end record, then both headers and both UTF-8 filenames per entry.
        var encodedSize = 22
        guard encodedSize <= byteLimit else { throw SafeZipError.archiveTooLarge(limit: byteLimit) }
        var seen = Set<String>()
        var validated: [SafeZipEntry] = []
        validated.reserveCapacity(entries.count)
        for entry in entries {
            let path = try validateEntryPath(entry.path, allowDirectoryTrailingSlash: false, limits: limits)
            guard entry.data.count <= min(limits.maxSingleEntryBytes, Int(UInt32.max) - 1) else {
                throw SafeZipError.entryTooLarge(path: path, limit: limits.maxSingleEntryBytes)
            }
            guard entry.data.count <= remaining else {
                throw SafeZipError.archiveTooLarge(limit: limits.maxTotalUncompressedBytes)
            }
            remaining -= entry.data.count
            encodedSize += 30 + 46 + 2 * path.utf8.count
            guard encodedSize <= byteLimit else { throw SafeZipError.archiveTooLarge(limit: byteLimit) }
            guard seen.insert(path).inserted else {
                throw SafeZipError.duplicateEntry(path)
            }
            validated.append(SafeZipEntry(path: path, data: entry.data, compressionMethod: entry.compressionMethod))
        }
        validated.sort { $0.path < $1.path }

        struct CentralRecord {
            let pathData: Data
            let method: UInt16
            let crc: UInt32
            let compressedSize: UInt32
            let uncompressedSize: UInt32
            let localHeaderOffset: UInt32
        }

        var archive = Data()
        var centralRecords: [CentralRecord] = []
        centralRecords.reserveCapacity(validated.count)

        for entry in validated {
            try Task.checkCancellation()
            let pathData = Data(entry.path.utf8)
            guard pathData.count <= Int(UInt16.max) else {
                throw SafeZipError.invalidArchive("entry filename too long: \(entry.path)")
            }
            let crc = computeCRC32(entry.data)
            let method: SafeZipCompressionMethod
            let payload: Data
            switch entry.compressionMethod {
            case .stored:
                method = .stored
                payload = entry.data
            case .deflated:
                if entry.data.isEmpty {
                    method = .stored
                    payload = Data()
                } else {
                    method = .deflated
                    payload = try rawDeflate(entry.data, entryPath: entry.path)
                }
            }

            guard payload.count <= byteLimit - encodedSize else {
                throw SafeZipError.archiveTooLarge(limit: byteLimit)
            }
            encodedSize += payload.count

            let localOffset = UInt32(archive.count)
            archive.appendLE(localFileHeaderSignature)
            archive.appendLE(versionNeededDeflate)
            archive.appendLE(utf8Flag)
            archive.appendLE(method.rawValue)
            archive.appendLE(defaultDosTime)
            archive.appendLE(defaultDosDate)
            archive.appendLE(crc)
            archive.appendLE(UInt32(payload.count))
            archive.appendLE(UInt32(entry.data.count))
            archive.appendLE(UInt16(pathData.count))
            archive.appendLE(UInt16(0)) // extra field length
            archive.append(pathData)
            archive.append(payload)

            centralRecords.append(
                CentralRecord(
                    pathData: pathData,
                    method: method.rawValue,
                    crc: crc,
                    compressedSize: UInt32(payload.count),
                    uncompressedSize: UInt32(entry.data.count),
                    localHeaderOffset: localOffset
                )
            )
        }

        guard archive.count <= Int(UInt32.max) else {
            throw SafeZipError.archiveTooLarge(limit: Int(UInt32.max))
        }
        let centralDirectoryOffset = UInt32(archive.count)
        let centralStart = archive.count

        for record in centralRecords {
            archive.appendLE(centralDirectorySignature)
            archive.appendLE(versionMadeByUnix)
            archive.appendLE(versionNeededDeflate)
            archive.appendLE(utf8Flag)
            archive.appendLE(record.method)
            archive.appendLE(defaultDosTime)
            archive.appendLE(defaultDosDate)
            archive.appendLE(record.crc)
            archive.appendLE(record.compressedSize)
            archive.appendLE(record.uncompressedSize)
            archive.appendLE(UInt16(record.pathData.count))
            archive.appendLE(UInt16(0)) // extra length
            archive.appendLE(UInt16(0)) // comment length
            archive.appendLE(UInt16(0)) // disk number start
            archive.appendLE(UInt16(0)) // internal file attrs
            archive.appendLE(regularFileExternalAttrs)
            archive.appendLE(record.localHeaderOffset)
            archive.append(record.pathData)
        }

        let centralDirectorySize = archive.count - centralStart
        guard centralDirectorySize <= Int(UInt32.max) else {
            throw SafeZipError.archiveTooLarge(limit: Int(UInt32.max))
        }

        archive.appendLE(endOfCentralDirectorySignature)
        archive.appendLE(UInt16(0)) // disk number
        archive.appendLE(UInt16(0)) // central dir start disk
        archive.appendLE(UInt16(centralRecords.count))
        archive.appendLE(UInt16(centralRecords.count))
        archive.appendLE(UInt32(centralDirectorySize))
        archive.appendLE(centralDirectoryOffset)
        archive.appendLE(UInt16(0)) // archive comment length

        return archive
    }

    /// Encodes `entries` and writes the ZIP atomically to `url`.
    public static func write(entries: [SafeZipEntry], to url: URL, permissions: Int? = nil, limits: SafeZipLimits = .default) throws {
        guard url.isFileURL, SafeFiles.regular(url, limit: Int.max, allowMissing: true) else {
            throw SafeZipError.ioFailed("Destination '\(url.lastPathComponent)' is not a regular file path.")
        }
        let data = try encode(entries: entries, limits: limits)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            if let permissions {
                try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
            }
        } catch {
            throw SafeZipError.ioFailed(error.localizedDescription)
        }
    }

    // MARK: - Read

    /// Reads and validates a ZIP archive from disk using `SafeFiles.read` and `limits`.
    public static func read(from url: URL, limits: SafeZipLimits = .default) throws -> [SafeZipEntry] {
        guard url.isFileURL, SafeFiles.regular(url, limit: limits.maxCompressedArchiveBytes) else {
            throw SafeZipError.ioFailed("'\(url.lastPathComponent)' is missing, unreadable, a symlink, or exceeds the size limit.")
        }
        let data: Data
        do {
            data = try SafeFiles.read(url, limit: limits.maxCompressedArchiveBytes)
        } catch {
            throw SafeZipError.ioFailed(error.localizedDescription)
        }
        return try decode(data: data, limits: limits)
    }

    /// Decodes ZIP archive bytes, enforcing Zip-Slip, symlink, entry-count, CRC-32, and streaming Zip-Bomb limits.
    public static func decode(data: Data, limits: SafeZipLimits = .default) throws -> [SafeZipEntry] {
        guard data.count >= 22 else {
            throw SafeZipError.invalidArchive("file too small to contain ZIP EOCD")
        }
        guard data.count <= limits.maxCompressedArchiveBytes else {
            throw SafeZipError.archiveTooLarge(limit: limits.maxCompressedArchiveBytes)
        }

        let eocdOffset = try locateEOCD(in: data)
        let diskNumber = data.readUInt16LE(at: eocdOffset + 4)
        let centralDirDisk = data.readUInt16LE(at: eocdOffset + 6)
        guard diskNumber == 0, centralDirDisk == 0 else {
            throw SafeZipError.invalidArchive("multi-disk ZIP archives are not supported")
        }

        let entriesOnDisk = data.readUInt16LE(at: eocdOffset + 8)
        let totalEntries = data.readUInt16LE(at: eocdOffset + 10)
        guard entriesOnDisk == totalEntries else {
            throw SafeZipError.invalidArchive("inconsistent central directory entry count")
        }
        guard totalEntries != UInt16.max else {
            throw SafeZipError.invalidArchive("ZIP64 archives are not supported")
        }
        guard Int(totalEntries) <= limits.maxEntryCount else {
            throw SafeZipError.tooManyEntries(count: Int(totalEntries), limit: limits.maxEntryCount)
        }

        let centralDirSize = Int(data.readUInt32LE(at: eocdOffset + 12))
        let centralDirOffset = Int(data.readUInt32LE(at: eocdOffset + 16))
        guard centralDirSize != Int(UInt32.max), centralDirOffset != Int(UInt32.max) else {
            throw SafeZipError.invalidArchive("ZIP64 central directory is not supported")
        }
        guard centralDirOffset >= 0,
              centralDirSize >= 0,
              centralDirOffset + centralDirSize <= eocdOffset
        else {
            throw SafeZipError.invalidArchive("central directory bounds exceed archive size")
        }

        var cursor = centralDirOffset
        let centralEnd = centralDirOffset + centralDirSize
        var seenPaths = Set<String>()
        var totalUncompressed = 0
        var entries: [SafeZipEntry] = []
        entries.reserveCapacity(Int(totalEntries))

        for _ in 0..<Int(totalEntries) {
            try Task.checkCancellation()
            guard cursor + 46 <= centralEnd else {
                throw SafeZipError.invalidArchive("truncated central directory header")
            }
            guard data.readUInt32LE(at: cursor) == centralDirectorySignature else {
                throw SafeZipError.invalidArchive("invalid central directory signature")
            }

            let versionMadeBy = data.readUInt16LE(at: cursor + 4)
            let generalPurposeFlags = data.readUInt16LE(at: cursor + 8)
            let methodRaw = data.readUInt16LE(at: cursor + 10)
            let expectedCRC = data.readUInt32LE(at: cursor + 16)
            let compressedSizeU32 = data.readUInt32LE(at: cursor + 20)
            let uncompressedSizeU32 = data.readUInt32LE(at: cursor + 24)
            let filenameLength = Int(data.readUInt16LE(at: cursor + 28))
            let extraLength = Int(data.readUInt16LE(at: cursor + 30))
            let commentLength = Int(data.readUInt16LE(at: cursor + 32))
            let externalAttrs = data.readUInt32LE(at: cursor + 38)
            let localHeaderOffset = Int(data.readUInt32LE(at: cursor + 42))

            let nameStart = cursor + 46
            let nextRecord = nameStart + filenameLength + extraLength + commentLength
            guard nextRecord <= centralEnd else {
                throw SafeZipError.invalidArchive("truncated central directory metadata")
            }

            let nameSlice = data.subdata(in: nameStart..<(nameStart + filenameLength))
            guard let rawName = String(data: nameSlice, encoding: .utf8)
                ?? String(data: nameSlice, encoding: .isoLatin1)
            else {
                throw SafeZipError.invalidArchive("undecodable entry filename")
            }
            cursor = nextRecord

            // Validate path safety BEFORE checking directory status so traversal/absolute dirs are caught too.
            let validatedPath = try validateEntryPath(rawName, allowDirectoryTrailingSlash: true, limits: limits)

            // Symlink and special Unix file type guard.
            let hostOS = versionMadeBy >> 8
            if hostOS == 3 || hostOS == 19 { // Unix or macOS
                let unixMode = (externalAttrs >> 16) & 0xFFFF
                let fileType = unixMode & 0xF000
                if fileType == 0xA000 { // S_IFLNK
                    if limits.rejectSymlinks {
                        throw SafeZipError.symlinkEntry(validatedPath)
                    }
                } else if fileType != 0, fileType != 0x8000, fileType != 0x4000 {
                    throw SafeZipError.symlinkEntry(validatedPath)
                }
            }

            // Skip pure directory entries after validating path & symlink flags.
            if validatedPath.hasSuffix("/") {
                continue
            }

            guard seenPaths.insert(validatedPath).inserted else {
                throw SafeZipError.duplicateEntry(validatedPath)
            }

            if (generalPurposeFlags & encryptedFlag) != 0 {
                throw SafeZipError.unsupportedEncryption(path: validatedPath)
            }

            guard let method = SafeZipCompressionMethod(rawValue: methodRaw) else {
                throw SafeZipError.unsupportedCompression(path: validatedPath, method: methodRaw)
            }

            guard compressedSizeU32 != UInt32.max, uncompressedSizeU32 != UInt32.max else {
                throw SafeZipError.invalidArchive("ZIP64 entry size is not supported for '\(validatedPath)'")
            }
            let compressedSize = Int(compressedSizeU32)
            let declaredUncompressedSize = Int(uncompressedSizeU32)

            guard declaredUncompressedSize <= limits.maxSingleEntryBytes else {
                throw SafeZipError.entryTooLarge(path: validatedPath, limit: limits.maxSingleEntryBytes)
            }
            guard totalUncompressed <= limits.maxTotalUncompressedBytes - declaredUncompressedSize else {
                throw SafeZipError.archiveTooLarge(limit: limits.maxTotalUncompressedBytes)
            }

            // Read local file header to find exact payload offset (handles differing extra field sizes & bit-3 descriptors).
            guard localHeaderOffset >= 0, localHeaderOffset + 30 <= centralDirOffset else {
                throw SafeZipError.invalidArchive("local file header out of bounds for '\(validatedPath)'")
            }
            guard data.readUInt32LE(at: localHeaderOffset) == localFileHeaderSignature else {
                throw SafeZipError.invalidArchive("invalid local file header signature for '\(validatedPath)'")
            }
            let localNameLen = Int(data.readUInt16LE(at: localHeaderOffset + 26))
            let localExtraLen = Int(data.readUInt16LE(at: localHeaderOffset + 28))
            let payloadStart = localHeaderOffset + 30 + localNameLen + localExtraLen
            let payloadEnd = payloadStart + compressedSize
            guard payloadStart >= localHeaderOffset + 30, payloadEnd <= centralDirOffset else {
                throw SafeZipError.invalidArchive("entry payload out of bounds for '\(validatedPath)'")
            }

            let compressedPayload = data.subdata(in: payloadStart..<payloadEnd)
            let remainingBudget = limits.maxTotalUncompressedBytes - totalUncompressed
            let effectiveLimit = min(limits.maxSingleEntryBytes, remainingBudget)

            let uncompressed: Data
            switch method {
            case .stored:
                guard compressedPayload.count <= limits.maxSingleEntryBytes else {
                    throw SafeZipError.entryTooLarge(path: validatedPath, limit: limits.maxSingleEntryBytes)
                }
                guard compressedPayload.count <= remainingBudget else {
                    throw SafeZipError.archiveTooLarge(limit: limits.maxTotalUncompressedBytes)
                }
                uncompressed = compressedPayload
            case .deflated:
                uncompressed = try rawInflate(
                    compressedPayload,
                    entryPath: validatedPath,
                    singleEntryLimit: limits.maxSingleEntryBytes,
                    effectiveLimit: effectiveLimit,
                    totalArchiveLimit: limits.maxTotalUncompressedBytes
                )
            }

            guard uncompressed.count == declaredUncompressedSize else {
                throw SafeZipError.invalidArchive("uncompressed size mismatch for '\(validatedPath)'")
            }
            let actualCRC = computeCRC32(uncompressed)
            guard actualCRC == expectedCRC else {
                throw SafeZipError.crcMismatch(path: validatedPath)
            }

            totalUncompressed += uncompressed.count
            entries.append(SafeZipEntry(path: validatedPath, data: uncompressed, compressionMethod: method))
        }

        return entries
    }

    /// Maps decoded ZIP entries by relative path for O(1) lookup.
    public static func entryMap(from entries: [SafeZipEntry]) -> [String: Data] {
        var map: [String: Data] = [:]
        map.reserveCapacity(entries.count)
        for entry in entries {
            map[entry.path] = entry.data
        }
        return map
    }

    // MARK: - EOCD & zlib Primitives

    private static func locateEOCD(in data: Data) throws -> Int {
        let minOffset = max(0, data.count - 22 - Int(UInt16.max))
        var offset = data.count - 22
        while offset >= minOffset {
            if data.readUInt32LE(at: offset) == endOfCentralDirectorySignature {
                let commentLength = Int(data.readUInt16LE(at: offset + 20))
                if offset + 22 + commentLength == data.count {
                    return offset
                }
            }
            offset -= 1
        }
        throw SafeZipError.invalidArchive("End of Central Directory record not found")
    }

    static func computeCRC32(_ data: Data) -> UInt32 {
        let initial = zlib.crc32(0, nil, 0)
        guard !data.isEmpty else { return UInt32(initial) }
        return data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.bindMemory(to: Bytef.self).baseAddress else {
                return UInt32(initial)
            }
            var crc = initial
            var remaining = rawBuffer.count
            var offset = 0
            let chunkLimit = Int(UInt32.max / 2)
            while remaining > 0 {
                let step = min(remaining, chunkLimit)
                crc = zlib.crc32(crc, base.advanced(by: offset), uInt(step))
                offset += step
                remaining -= step
            }
            return UInt32(truncatingIfNeeded: crc)
        }
    }

    private static func rawDeflate(_ input: Data, entryPath: String) throws -> Data {
        var stream = z_stream()
        let initStatus = deflateInit2_(
            &stream,
            Z_DEFAULT_COMPRESSION,
            Z_DEFLATED,
            -MAX_WBITS,
            8,
            Z_DEFAULT_STRATEGY,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else {
            throw SafeZipError.compressionFailed(path: entryPath)
        }
        defer { deflateEnd(&stream) }

        var output = Data()
        let chunkSize = 64 * 1024
        var chunk = [UInt8](repeating: 0, count: chunkSize)

        let deflateResult: Int32 = input.withUnsafeBytes { rawIn in
            guard let inBase = rawIn.bindMemory(to: Bytef.self).baseAddress else {
                return Z_DATA_ERROR
            }
            stream.next_in = UnsafeMutablePointer(mutating: inBase)
            stream.avail_in = uInt(rawIn.count)

            while true {
                let status: Int32 = chunk.withUnsafeMutableBufferPointer { outBuf in
                    stream.next_out = outBuf.baseAddress
                    stream.avail_out = uInt(chunkSize)
                    return deflate(&stream, Z_FINISH)
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 {
                    output.append(contentsOf: chunk[0..<produced])
                }
                if status == Z_STREAM_END {
                    return Z_STREAM_END
                }
                if status != Z_OK && status != Z_BUF_ERROR {
                    return status
                }
                if produced == 0 && stream.avail_in == 0 {
                    return status
                }
            }
        }

        guard deflateResult == Z_STREAM_END else {
            throw SafeZipError.compressionFailed(path: entryPath)
        }
        return output
    }

    private static func rawInflate(
        _ input: Data,
        entryPath: String,
        singleEntryLimit: Int,
        effectiveLimit: Int,
        totalArchiveLimit: Int
    ) throws -> Data {
        var stream = z_stream()
        let initStatus = inflateInit2_(
            &stream,
            -MAX_WBITS,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else {
            throw SafeZipError.decompressionFailed(path: entryPath)
        }
        defer { inflateEnd(&stream) }

        var output = Data()
        let chunkSize = 64 * 1024
        var chunk = [UInt8](repeating: 0, count: chunkSize)

        var limitError: SafeZipError?
        let inflateResult: Int32 = input.withUnsafeBytes { rawIn in
            if !input.isEmpty, let inBase = rawIn.bindMemory(to: Bytef.self).baseAddress {
                stream.next_in = UnsafeMutablePointer(mutating: inBase)
                stream.avail_in = uInt(rawIn.count)
            } else {
                stream.next_in = nil
                stream.avail_in = 0
            }

            while true {
                let status: Int32 = chunk.withUnsafeMutableBufferPointer { outBuf in
                    stream.next_out = outBuf.baseAddress
                    stream.avail_out = uInt(chunkSize)
                    return inflate(&stream, Z_NO_FLUSH)
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 {
                    if output.count + produced > singleEntryLimit {
                        limitError = .entryTooLarge(path: entryPath, limit: singleEntryLimit)
                        return Z_MEM_ERROR
                    }
                    if output.count + produced > effectiveLimit {
                        limitError = .archiveTooLarge(limit: totalArchiveLimit)
                        return Z_MEM_ERROR
                    }
                    output.append(contentsOf: chunk[0..<produced])
                }
                if status == Z_STREAM_END {
                    return Z_STREAM_END
                }
                if status != Z_OK {
                    return status
                }
                if produced == 0 && stream.avail_in == 0 {
                    return Z_DATA_ERROR
                }
            }
        }

        if let limitError {
            throw limitError
        }
        guard inflateResult == Z_STREAM_END else {
            throw SafeZipError.decompressionFailed(path: entryPath)
        }
        return output
    }
}

// MARK: - Little-Endian Helpers

private extension Data {
    mutating func appendLE(_ value: UInt16) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    mutating func appendLE(_ value: UInt32) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    func readUInt16LE(at offset: Int) -> UInt16 {
        let b0 = UInt16(self[startIndex + offset])
        let b1 = UInt16(self[startIndex + offset + 1])
        return b0 | (b1 << 8)
    }

    func readUInt32LE(at offset: Int) -> UInt32 {
        let b0 = UInt32(self[startIndex + offset])
        let b1 = UInt32(self[startIndex + offset + 1])
        let b2 = UInt32(self[startIndex + offset + 2])
        let b3 = UInt32(self[startIndex + offset + 3])
        return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
    }
}
