import Darwin
import Foundation
import MultiLockOnSystemKit

/// Release-build 24-minute 1080p performance, peak memory, and process-leak benchmark harness.
/// Triggered exclusively by `--benchmark-24m <mkvPath>` so normal launches incur zero overhead.
enum BenchmarkRunner {
    static var requestedVideoPath: String? {
        let args = CommandLine.arguments
        guard let idx = args.firstIndex(of: "--benchmark-24m"),
              idx + 1 < args.count
        else { return nil }
        return args[idx + 1]
    }

    static func runAndExit(videoPath: String) {
        Task.detached(priority: .userInitiated) {
            let exitCode = await execute(videoPath: videoPath)
            fflush(stdout)
            fflush(stderr)
            exit(exitCode)
        }
    }

    private nonisolated static func currentPhysFootprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size) / 4
        let kerr: kern_return_t = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard kerr == KERN_SUCCESS else { return 0 }
        return Double(info.phys_footprint) / (1024.0 * 1024.0)
    }

    private nonisolated static func peakRSSMB() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        // macOS ru_maxrss is in bytes.
        return Double(usage.ru_maxrss) / (1024.0 * 1024.0)
    }

    private nonisolated static func countDirectChildProcesses() -> [String] {
        let pid = getpid()
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        proc.arguments = ["-l", "-P", "\(pid)"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return []
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        let text = String(data: data, encoding: .utf8) ?? ""
        return text
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.contains("pgrep") }
    }

    private nonisolated static func execute(videoPath: String) async -> Int32 {
        let ffmpegPath = "/opt/homebrew/bin/ffmpeg"
        let ffprobePath = "/opt/homebrew/bin/ffprobe"
        let videoURL = URL(fileURLWithPath: videoPath)

        guard FileManager.default.fileExists(atPath: videoPath) else {
            fputs("BENCH FAIL: video missing at \(videoPath)\n", stderr)
            return 1
        }
        guard FileManager.default.isExecutableFile(atPath: ffmpegPath),
              FileManager.default.isExecutableFile(atPath: ffprobePath)
        else {
            fputs("BENCH FAIL: ffmpeg/ffprobe not found in /opt/homebrew/bin\n", stderr)
            return 1
        }

        let cacheRoot = FileManager.default.temporaryDirectory
            .appending(path: "mlos-bench-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: cacheRoot) }

        let jobUID = UUID()
        let startFootprint = currentPhysFootprintMB()
        print(String(format: "BENCH START: video=%@ phys=%.1f MB peakRSS=%.1f MB", videoURL.lastPathComponent, startFootprint, peakRSSMB()))

        // 1. FFprobe metadata
        let probed: ProbedMediaInfo
        do {
            let t0 = ContinuousClock.now
            probed = try await MediaProbeService.probe(videoURL: videoURL, ffprobePath: ffprobePath)
            let dt = ContinuousClock.now - t0
            print(String(format: "BENCH FFPROBE: %.3f s | %dx%d @ %.3f fps | duration=%.1f s | audioTracks=%d",
                         durationSeconds(dt), probed.width, probed.height, probed.frameRate, probed.durationSeconds, probed.audioTracks.count))
        } catch {
            fputs("BENCH FAIL: ffprobe error: \(error)\n", stderr)
            return 1
        }

        // 2. Stage 1.5 WAV Extraction (full 24-min audio -> 16 kHz mono WAV)
        let wavURL = StageCacheManager(rootDirectory: cacheRoot).stage15AudioURL(for: jobUID)
        do {
            let t0 = ContinuousClock.now
            _ = try AudioTrackExtractor.extractWav(
                ffmpegPath: ffmpegPath,
                videoPath: videoPath,
                audioTrackIndex: 0,
                outputWavURL: wavURL
            )
            let dt = ContinuousClock.now - t0
            let wavSizeMB = Double(((try? FileManager.default.attributesOfItem(atPath: wavURL.path)[.size] as? NSNumber)?.int64Value ?? 0)) / (1024.0 * 1024.0)
            print(String(format: "BENCH STAGE1.5 WAV: %.3f s | wav=%.1f MB | phys=%.1f MB | peakRSS=%.1f MB",
                         durationSeconds(dt), wavSizeMB, currentPhysFootprintMB(), peakRSSMB()))
        } catch {
            fputs("BENCH FAIL: Stage 1.5 WAV error: \(error)\n", stderr)
            return 1
        }

        // 3. Full Stage 1 (Apple Vision @ 4 fps + Boundary Refinement + Temporal Median Compositing + 720p Typeset Sweep @ 1 fps)
        let preset = ShowPresetSnapshot(
            sourceLanguage: "jpn",
            bottomZone: MultiLockOnSystemKit.NormalizedRect(x: 0.05, y: 0.80, width: 0.90, height: 0.19), // grid: ok normalized 0...1 video fraction
            hasTopZone: false,
            topZone: .defaultTopZone,
            exclusionMasks: [],
            styleSampleFilenames: [],
            timingRules: .default,
            glossaryEntries: []
        )
        var engineConfig = EngineConfiguration()
        engineConfig.stage1Engine = .appleVision
        engineConfig.stage1ScanFPS = 4.0
        engineConfig.stage1TypesetSweepEnabled = true
        engineConfig.stage1TypesetSweepFPS = 1.0
        engineConfig.stage1AutoExpandEnabled = true

        let request = Stage1RunRequest(
            jobUID: jobUID,
            videoPath: videoPath,
            codedWidth: probed.width,
            codedHeight: probed.height,
            sampleAspectRatio: probed.sampleAspectRatio,
            frameRate: probed.frameRate,
            durationSeconds: probed.durationSeconds,
            preset: preset,
            engines: engineConfig,
            ffmpegPath: ffmpegPath,
            cacheRootDirectory: cacheRoot,
            stage1Fingerprint: "bench-24m"
        )

        let processBox = ActiveProcessBox()
        let stage1Outcome: Stage1RunOutcome
        let totalStage1Duration: Duration
        do {
            let t0 = ContinuousClock.now
            stage1Outcome = try await Stage1Runner.run(
                request: request,
                processBox: processBox
            ) { _ in }
            totalStage1Duration = ContinuousClock.now - t0
        } catch {
            fputs("BENCH FAIL: Stage 1 error: \(error)\n", stderr)
            return 1
        }

        let dialogueCues = stage1Outcome.cues.filter { !$0.isTypesetSweepProbe }
        let typesetCues = stage1Outcome.cues.filter(\.isTypesetSweepProbe)
        let postS1Footprint = currentPhysFootprintMB()
        let postS1Peak = peakRSSMB()
        print(String(
            format: "BENCH STAGE1 TOTAL: %.3f s (scan=%.3f s | refine+median=%.3f s | typesetSweep=%.3f s) | frames=%d | dialogueCues=%d | typesetCues=%d | phys=%.1f MB | peakRSS=%.1f MB",
            durationSeconds(totalStage1Duration),
            stage1Outcome.scanDurationSeconds,
            stage1Outcome.refineDurationSeconds,
            stage1Outcome.typesetSweepDurationSeconds,
            stage1Outcome.scannedFrames,
            dialogueCues.count,
            typesetCues.count,
            postS1Footprint,
            postS1Peak
        ))

        // 4. Cancellation & Zero Orphaned Processes Test
        let cancelBox = ActiveProcessBox()
        let cancelJobUID = UUID()
        let cancelRequest = Stage1RunRequest(
            jobUID: cancelJobUID,
            videoPath: videoPath,
            codedWidth: probed.width,
            codedHeight: probed.height,
            sampleAspectRatio: probed.sampleAspectRatio,
            frameRate: probed.frameRate,
            durationSeconds: probed.durationSeconds,
            preset: preset,
            engines: engineConfig,
            ffmpegPath: ffmpegPath,
            cacheRootDirectory: cacheRoot,
            stage1Fingerprint: "bench-cancel"
        )

        let cancelTask = Task.detached(priority: .userInitiated) { () -> Bool in
            let out = try? await Stage1Runner.run(request: cancelRequest, processBox: cancelBox) { _ in }
            return out?.wasCancelled ?? true
        }
        try? await Task.sleep(for: .milliseconds(600))
        let tCancel = ContinuousClock.now
        cancelBox.terminateAndClear()
        cancelTask.cancel()
        _ = await cancelTask.value
        let cancelLatency = ContinuousClock.now - tCancel
        try? await Task.sleep(for: .milliseconds(250))
        let orphans = countDirectChildProcesses()
        print(String(
            format: "BENCH CANCEL: latency=%.3f s | orphanedChildren=%d (%@) | finalPeakRSS=%.1f MB",
            durationSeconds(cancelLatency),
            orphans.count,
            orphans.isEmpty ? "none" : orphans.joined(separator: ", "),
            peakRSSMB()
        ))

        let capMB = 24.0 * 1024.0
        if peakRSSMB() >= capMB {
            fputs("BENCH FAIL: peak RSS exceeded 24 GB cap\n", stderr)
            return 1
        }
        if !orphans.isEmpty {
            fputs("BENCH FAIL: orphaned child processes remained after cancel: \(orphans)\n", stderr)
            return 1
        }
        if dialogueCues.isEmpty {
            fputs("BENCH FAIL: expected burned-in dialogue cues to be detected\n", stderr)
            return 1
        }
        print("BENCH PASS")
        return 0
    }

    private nonisolated static func durationSeconds(_ d: Duration) -> Double {
        Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
    }
}
