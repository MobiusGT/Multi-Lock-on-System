import Darwin
import Foundation

enum SafeFiles {
    static func regular(_ url: URL, limit: Int, allowMissing: Bool = false) -> Bool {
        var info = stat()
        guard url.isFileURL, !url.path.contains("\0") else { return false }
        guard lstat(url.path, &info) == 0 else { return allowMissing && errno == ENOENT }
        return (info.st_mode & S_IFMT) == S_IFREG && info.st_size <= limit && (!allowMissing || info.st_nlink == 1)
    }

    static func read(_ url: URL, limit: Int) throws -> Data {
        guard (0..<Int.max).contains(limit), regular(url, limit: limit) else { throw CocoaError(.fileReadCorruptFile) }
        let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_size <= limit, let data = try file.read(upToCount: limit + 1),
              data.count <= limit else { throw CocoaError(.fileReadCorruptFile) }
        return data
    }

    static func child(_ directory: URL, filename: String, extensions: Set<String>) -> URL? {
        var info = stat()
        if lstat(directory.path, &info) == 0 {
            guard info.st_mode & S_IFMT == S_IFDIR else { return nil }
        } else if errno != ENOENT {
            return nil
        }
        guard !filename.isEmpty, !filename.contains("/"), !filename.contains("\\"),
              !filename.contains(".."), !filename.contains("\0") else { return nil }
        let root = directory.resolvingSymlinksInPath().standardizedFileURL
        let file = root.appending(path: filename, directoryHint: .notDirectory)
        guard extensions.contains(file.pathExtension.lowercased()),
              file.resolvingSymlinksInPath().deletingLastPathComponent().path == root.path else { return nil }
        return file
    }
}

public enum CropPathResolver {
    /// Name of a Stage 2 re-crop. Cue numbers change when cues are split, merged or deleted, so the name uses the
    /// cue's UUID. Cues keep their stored filename, so older `cue_0001_recrop.png` files still resolve.
    public static func recropFilename(for cueID: UUID) -> String {
        "cue_\(cueID.uuidString)_recrop.png"
    }

    /// Name of a Missing-Line Probe image. With numbered names, a later Stage 2 run would overwrite the image of a
    /// cue that an earlier run confirmed.
    public static func probeFilename(for cueID: UUID) -> String {
        "probe_\(cueID.uuidString).png"
    }

    public static func resolve(cropsDir: URL, filename: String) -> URL? {
        guard let url = SafeFiles.child(cropsDir, filename: filename, extensions: ["png", "jpg"]),
              SafeFiles.regular(url, limit: 25 * 1024 * 1024) else { return nil }
        return url
    }
}

/// Recheck live identity at promotion, including aliases through parent directories and hard links.
public enum ExportFileSafety {
    public static func sameFile(_ lhs: URL, _ rhs: URL) -> Bool {
        if lhs.resolvingSymlinksInPath().standardizedFileURL.path ==
            rhs.resolvingSymlinksInPath().standardizedFileURL.path { return true }
        var a = stat(), b = stat()
        return stat(lhs.path, &a) == 0 && stat(rhs.path, &b) == 0 &&
            a.st_dev == b.st_dev && a.st_ino == b.st_ino
    }

    public static func validate(_ outputs: [URL], protecting inputs: [URL]) throws {
        for (index, output) in outputs.enumerated() {
            try Task.checkCancellation()
            guard !inputs.contains(where: { sameFile($0, output) }),
                  !outputs.prefix(index).contains(where: { sameFile($0, output) }),
                  SafeFiles.regular(output, limit: Int.max, allowMissing: true) else {
                throw SubtitleExportError.writeFailed(
                    fileName: output.lastPathComponent,
                    reason: "Choose a separate output file for each export and keep the source files intact."
                )
            }
        }
    }
}
