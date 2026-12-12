import Foundation
import MultiLockOnSystemKit

enum MediaProbeService {
    nonisolated static func probe(
        videoURL: URL, ffprobePath: String, processBox: LocalProcessBox = LocalProcessBox()
    ) async throws -> ProbedMediaInfo {
        let args = FFprobeParser.arguments(for: videoURL.path)
        let result = try await processBox.run(executable: ffprobePath, arguments: args, timeout: 30)
        guard result.status == 0 else { throw FFprobeError.processFailed(result.status) }
        try Task.checkCancellation()
        return try FFprobeParser.parse(jsonData: result.stdout)
    }
}
