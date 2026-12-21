import Foundation

/// Progress of one local model download, built from the worker's `download_model` NDJSON events.
public struct ModelDownloadProgress: Equatable, Sendable {
    /// `nil` until the worker knows the total size. Show an indeterminate bar for it.
    public private(set) var fraction: Double?
    public private(set) var downloadedBytes: Int64 = 0
    public private(set) var totalBytes: Int64?

    public init() {}

    private struct Event: Decodable {
        let command: String
        let kind: String
        let fraction: Double?
        let downloadedBytes: Int64?
        let totalBytes: Int64?
    }

    /// Applies one line of worker output. Returns false for ordinary output, which belongs in the command log.
    public mutating func consume(_ line: String) -> Bool {
        guard line.hasPrefix("{"),
              let event = try? JSONDecoder().decode(Event.self, from: Data(line.utf8)),
              event.command == "download_model", event.kind == "progress" else { return false }
        if let value = event.fraction { fraction = max(fraction ?? 0, min(1, max(0, value))) }
        if let bytes = event.downloadedBytes { downloadedBytes = max(downloadedBytes, bytes) }
        if let bytes = event.totalBytes, bytes > 0 { totalBytes = bytes }
        return true
    }

    public mutating func finish() {
        fraction = 1
        if let totalBytes { downloadedBytes = totalBytes }
    }

    /// Rounds down, so 100% only shows when everything has arrived.
    public var percentText: String? {
        fraction.map { "\(Int($0 * 100))%" }
    }

    /// For example `1.2 GB of 18.5 GB`, or only the received size while the total is unknown.
    public var bytesText: String? {
        if let totalBytes {
            return "\(ModelCacheScanner.formatByteCount(downloadedBytes)) of \(ModelCacheScanner.formatByteCount(totalBytes))"
        }
        return downloadedBytes > 0 ? ModelCacheScanner.formatByteCount(downloadedBytes) : nil
    }
}
