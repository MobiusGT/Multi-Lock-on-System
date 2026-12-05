import Foundation
import MultiLockOnSystemKit
import Observation

/// Coordinates asynchronous off-main-actor dependency probing and readiness status.
@Observable
final class DependencyManager {
    private(set) var probes: [DependencyTool: DependencyProbeResult] = [:]
    private(set) var hasCompletedInitialProbe: Bool = false
    private(set) var isProbing: Bool = false
    private(set) var homebrewPath: String? = nil

    /// Optional override used only by snapshot/self-test verification to deterministically
    /// demonstrate the missing-tools inline banner on machines that already have tools installed.
    var simulatedMissingTools: [String]? = nil

    var customPaths: [DependencyTool: String] = [:]

    init() {
        if !Store.isOverridden {
            for tool in DependencyTool.allCases {
                if let saved = UserDefaults.standard.string(forKey: Self.overrideKey(for: tool)), !saved.isEmpty {
                    customPaths[tool] = saved
                }
            }
        }
    }

    static func overrideKey(for tool: DependencyTool) -> String {
        "dependency.override.\(tool.rawValue)"
    }

    func setCustomPath(_ path: String?, for tool: DependencyTool, undoManager: UndoManager? = nil) {
        let previous = customPaths[tool]
        let normalized = path?.trimmingCharacters(in: .whitespacesAndNewlines)
        let newValue = (normalized?.isEmpty == false) ? normalized : nil
        guard previous != newValue else { return }

        customPaths[tool] = newValue
        if !Store.isOverridden {
            if let newValue {
                UserDefaults.standard.set(newValue, forKey: Self.overrideKey(for: tool))
            } else {
                UserDefaults.standard.removeObject(forKey: Self.overrideKey(for: tool))
            }
        }

        undoManager?.registerUndo(withTarget: self) { manager in
            manager.setCustomPath(previous, for: tool, undoManager: undoManager)
        }
        undoManager?.setActionName("Locate \(tool.displayName)")

        Task { await probeAll() }
    }

    func readinessSummary(
        presetName: String = "Max Accuracy",
        requiredTools: [DependencyTool] = [.ffmpeg, .ffprobe, .uv],
        missingExtras: [String] = []
    ) -> ReadinessSummary {
        if let simulated = simulatedMissingTools {
            return ReadinessSummary(presetName: presetName, missingItems: simulated)
        }
        guard hasCompletedInitialProbe else {
            return ReadinessSummary(presetName: presetName, missingItems: [])
        }
        return ReadinessSummary.evaluate(
            presetName: presetName,
            requiredTools: requiredTools,
            probes: probes,
            missingExtras: missingExtras
        )
    }

    /// Probes all external CLI tools asynchronously off the main actor.
    func probeAll() async {
        isProbing = true
        let overrides = customPaths
        let snapshot = await Task.detached(priority: .utility) {
            Self.runBlockingProbe(overrides: overrides)
        }.value

        probes = snapshot.results
        homebrewPath = snapshot.homebrewPath
        hasCompletedInitialProbe = true
        isProbing = false
    }

    private nonisolated static func runBlockingProbe(
        overrides: [DependencyTool: String]
    ) -> (results: [DependencyTool: DependencyProbeResult], homebrewPath: String?) {
        let env = DependencySearchEnvironment()
        let brew = DependencyResolver.resolveHomebrewPath()
        var results: [DependencyTool: DependencyProbeResult] = [:]

        for tool in DependencyTool.allCases {
            var probe = DependencyResolver.resolve(
                tool: tool,
                customOverridePath: overrides[tool],
                environment: env
            )
            if let path = probe.executablePath {
                if let output = readVersionOutput(executablePath: path, arguments: tool.versionArguments) {
                    probe.version = DependencyVersionParser.parse(tool: tool, output: output)
                }
            }
            results[tool] = probe
        }
        return (results, brew)
    }

    private nonisolated static func readVersionOutput(executablePath: String, arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        do {
            try process.run()
            process.waitUntilExit()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            let combined = (String(data: data, encoding: .utf8) ?? "") + "\n" + (String(data: errData, encoding: .utf8) ?? "")
            return combined.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return nil
        }
    }
}
