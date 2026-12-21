import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("Model download progress")
struct ModelDownloadProgressTests {
    private func line(fraction: Double? = nil, downloaded: Int64 = 0, total: Int64? = nil,
                      command: String = "download_model", kind: String = "progress") -> String {
        var fields = [#""protocolVersion":1,"requestID":"org/repo","command":"\#(command)","kind":"\#(kind)""#]
        if let fraction { fields.append(#""fraction":\#(fraction)"#) }
        fields.append(#""downloadedBytes":\#(downloaded)"#)
        if let total { fields.append(#""totalBytes":\#(total)"#) }
        return "{" + fields.joined(separator: ",") + "}"
    }

    @Test("Starts indeterminate, then advances smoothly past 10% to 100%")
    func advances() {
        var progress = ModelDownloadProgress()
        #expect(progress.fraction == nil)
        #expect(progress.percentText == nil)
        #expect(progress.bytesText == nil)

        let acceptedPlan = progress.consume(line())
        #expect(acceptedPlan)
        #expect(progress.fraction == nil)

        let total: Int64 = 18_500_000_000
        var seen: [Double] = []
        for step in 0...20 {
            let fraction = Double(step) / 20
            let accepted = progress.consume(line(fraction: fraction, downloaded: total / 20 * Int64(step), total: total))
            #expect(accepted)
            seen.append(progress.fraction ?? -1)
        }
        #expect(seen == (0...20).map { Double($0) / 20 })
        #expect(progress.percentText == "100%")
        #expect(progress.downloadedBytes == total)
    }

    @Test("Clamps to 0...1 and never moves backwards")
    func clamps() {
        var progress = ModelDownloadProgress()
        _ = progress.consume(line(fraction: -0.5, total: 100))
        #expect(progress.fraction == 0)
        _ = progress.consume(line(fraction: 0.6, downloaded: 60, total: 100))
        _ = progress.consume(line(fraction: 0.2, downloaded: 20, total: 100))
        #expect(progress.fraction == 0.6)
        #expect(progress.downloadedBytes == 60)
        _ = progress.consume(line(fraction: 7, downloaded: 100, total: 100))
        #expect(progress.fraction == 1)
    }

    @Test("Shows received and total size, and 100% only when everything arrived")
    func text() {
        var progress = ModelDownloadProgress()
        _ = progress.consume(line(downloaded: 5_000_000))
        #expect(progress.bytesText == ModelCacheScanner.formatByteCount(5_000_000))
        _ = progress.consume(line(fraction: 0.999, downloaded: 999_000_000, total: 1_000_000_000))
        #expect(progress.percentText == "99%")
        #expect(progress.bytesText == "\(ModelCacheScanner.formatByteCount(999_000_000)) of \(ModelCacheScanner.formatByteCount(1_000_000_000))")
        progress.finish()
        #expect(progress.percentText == "100%")
        #expect(progress.downloadedBytes == 1_000_000_000)
    }

    @Test("Leaves other output for the command log", arguments: [
        "Downloading org/repo into /tmp/x...", "Traceback (most recent call last):", "{", "{}", "",
        #"{"command":"test_engine","kind":"progress","fraction":0.5}"#,
        #"{"command":"download_model","kind":"error"}"#,
    ])
    func ignoresOtherLines(text: String) {
        var progress = ModelDownloadProgress()
        let accepted = progress.consume(text)
        #expect(!accepted)
        #expect(progress == ModelDownloadProgress())
    }

    @Test("The download runs the bundled worker module from the runtime directory")
    func command() throws {
        let spec = try #require(LocalModelSpec.visionCatalog.first)
        let args = ModelCacheScanner.downloadCommandArguments(spec: spec, destinationDirectory: URL(filePath: "/tmp/model"))
        #expect(args.starts(with: ["run", "--no-sync", "--with", "huggingface-hub", "python", "-c"]))
        #expect(args.suffix(3) == [spec.repoID, "/tmp/model", "directory"])
        #expect(args[6].contains("multi_lock_on_system_worker.model_download"))
        let module = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "worker/src/multi_lock_on_system_worker/model_download.py")
        #expect(FileManager.default.fileExists(atPath: module.path))
    }
}
