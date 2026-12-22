import Foundation

/// Identifies the video still that belongs to one cue.
///
/// The STT Compare row and the still it opens both use this value, so they always decode the same moment of the
/// same file and share one cache key.
public struct CueStillDescriptor: Hashable, Sendable {
    public var jobID: UUID
    public var cueID: UUID
    public var sourcePath: String
    /// Middle of the cue, when the subtitle is fully visible.
    public var timestampMs: Int
    public var cropFilename: String
    /// Part of the frame shown in the row.
    public var zone: NormalizedRect
    /// Changes when a stage run replaces the job's artifacts.
    public var revision: Int
    /// Bitmap subtitles are not part of the video, so their decoded image is the only correct preview.
    public var prefersSavedCrop: Bool

    public init(
        jobID: UUID,
        cueID: UUID,
        sourcePath: String,
        startMs: Int,
        endMs: Int,
        cropFilename: String,
        zone: NormalizedRect,
        revision: Int,
        prefersSavedCrop: Bool = false
    ) {
        self.jobID = jobID
        self.cueID = cueID
        self.sourcePath = sourcePath
        self.timestampMs = startMs + max(0, endMs - startMs) / 2
        self.cropFilename = cropFilename
        self.zone = zone.clamped()
        self.revision = revision
        self.prefersSavedCrop = prefersSavedCrop
    }

    public var timestampSeconds: Double { Double(timestampMs) / 1000 }

    /// Key for the full still.
    public var cacheKey: String {
        [jobID.uuidString, cueID.uuidString, "\(timestampMs)", "\(revision)", cropFilename, sourcePath]
            .joined(separator: "|")
    }

    /// Key for the row's cut-out of that still.
    public var cropCacheKey: String {
        "\(cacheKey)|\(zone.x),\(zone.y),\(zone.width),\(zone.height)"
    }
}
