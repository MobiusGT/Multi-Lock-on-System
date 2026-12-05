import Foundation
import MultiLockOnSystemKit

/// Executes `ffprobe` off the main actor to inspect container video & audio streams.
enum MediaProbeService {
    static func probe(
        videoURL: URL,
        ffprobePath: String
    ) async throws -> ProbedMediaInfo {
        let path = videoURL.path
        let args = FFprobeParser.arguments(for: path)
        return try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: ffprobePath)
            process.arguments = args
            process.standardInput = FileHandle.nullDevice
            let outPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = FileHandle.nullDevice
            try process.run()
            // Drain stdout BEFORE waitUntilExit to prevent POSIX 64 KB pipe buffer deadlocks.
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw FFprobeError.invalidJSON
            }
            return try FFprobeParser.parse(jsonData: data)
        }.value
    }
}
