import Foundation
import MultiLockOnSystemKit
import Observation

/// Coordinates asynchronous off-main-actor dependency probing, installation,
/// updates, custom path overrides, and live command logging.
@Observable
final class DependencyManager {
    private(set) var probes: [DependencyTool: DependencyProbeResult] = [:]
    private(set) var hasCompletedInitialProbe: Bool = false
    private(set) var isProbing: Bool = false
    private(set) var homebrewPath: String? = nil

    private(set) var activeTaskLabel: String? = nil
    private(set) var activeTool: DependencyTool? = nil
    private(set) var toolErrors: [DependencyTool: String] = [:]
    private(set) var commandLog: [String] = []
    var isCommandLogExpanded: Bool = false

    /// Used strictly in snapshot/self-test verification to render the missing-tools banner
    /// deterministically even when Homebrew tools are installed locally.
    var simulatedMissingTools: [String]? = nil

    var customPaths: [DependencyTool: String] = [:]

    @ObservationIgnored
    private let runner = StreamingProcessRunner()

    @ObservationIgnored
    private var runningTask: Task<Void, Never>?

    private let environment: DependencySearchEnvironment

    var isBusy: Bool { activeTaskLabel != nil }

    init(environment: DependencySearchEnvironment = DependencySearchEnvironment()) {
        self.environment = environment
        if !Store.isOverridden {
            for tool in DependencyTool.allCases {
                if let saved = UserDefaults.standard.string(forKey: Self.overrideKey(for: tool)), !saved.isEmpty {
                    customPaths[tool] = saved
                }
            }
        }
        // Finding the binaries takes only a few file checks. Views that load before `probeAll()` has read
        // the versions would otherwise report installed tools as missing.
        for tool in DependencyTool.allCases {
            probes[tool] = DependencyResolver.resolve(
                tool: tool, customOverridePath: customPaths[tool], environment: environment
            )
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
        toolErrors[tool] = nil
        if !Store.isOverridden {
            if let newValue {
                UserDefaults.standard.set(newValue, forKey: Self.overrideKey(for: tool))
            } else {
                UserDefaults.standard.removeObject(forKey: Self.overrideKey(for: tool))
            }
        }

        // Update probe immediately for responsive UI & synchronous self-tests, then verify version async.
        let immediate = DependencyResolver.resolve(tool: tool, customOverridePath: newValue, environment: environment)
        probes[tool] = immediate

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

    func appendLog(_ line: String) {
        commandLog.append(line)
        if commandLog.count > 600 {
            commandLog.removeFirst(commandLog.count - 600)
        }
    }

    func clearLog() {
        commandLog.removeAll()
    }

    @ObservationIgnored private(set) var stopCount: UInt64 = 0

    func stopActiveCommand() {
        stopCount &+= 1
        runner.cancelCurrent()
        runningTask?.cancel()
        runningTask = nil
        appendLog("Stopped by user.")
        activeTaskLabel = nil
        activeTool = nil
    }

    func runAction(_ action: DependencyAction, for tool: DependencyTool) {
        guard !isBusy else { return }
        let probe = probes[tool] ?? DependencyProbeResult(tool: tool, executablePath: nil, source: .missing)
        let plan = DependencyCommandBuilder.plan(
            for: tool,
            action: action,
            probe: probe,
            homebrewPath: homebrewPath
        )
        toolErrors[tool] = nil
        activeTool = tool
        activeTaskLabel = plan.summary
        appendLog("$ \(plan.displayCommand)")

        runningTask = Task { [weak self] in
            guard let self else { return }
            let result = await self.runner.run(
                executable: plan.executable,
                arguments: plan.arguments,
                environmentOverrides: plan.environmentOverrides
            ) { [weak self] line in
                Task { @MainActor in
                    self?.appendLog(line)
                }
            }
            if !result.cancelled && result.exitCode != 0 {
                self.toolErrors[tool] = "Could not \(action.rawValue) \(tool.displayName). Open the command log for details and retry."
            } else {
                self.toolErrors[tool] = nil
            }
            self.activeTaskLabel = nil
            self.activeTool = nil
            self.runningTask = nil
            await self.probeAll()
        }
    }

    func installOrUpdateAll() {
        guard !isBusy else { return }
        let plans = DependencyCommandBuilder.planAll(probes: probes, homebrewPath: homebrewPath)
        toolErrors.removeAll()
        activeTool = nil
        activeTaskLabel = "Installing and updating tools…"

        runningTask = Task { [weak self] in
            guard let self else { return }
            for plan in plans {
                if Task.isCancelled { break }
                self.activeTaskLabel = plan.summary
                self.appendLog("$ \(plan.displayCommand)")
                let result = await self.runner.run(
                    executable: plan.executable,
                    arguments: plan.arguments,
                    environmentOverrides: plan.environmentOverrides
                ) { [weak self] line in
                    Task { @MainActor in
                        self?.appendLog(line)
                    }
                }
                if result.cancelled { break }
                if result.exitCode != 0 {
                    self.appendLog("Command finished with an error. Check details above.")
                }
            }
            self.activeTaskLabel = nil
            self.activeTool = nil
            self.runningTask = nil
            await self.probeAll()
        }
    }

    /// `consumeLine` returns true for output it handled, such as progress events. Other lines go to the command log.
    func runExternalCommand(
        summary: String,
        executable: String,
        arguments: [String],
        workingDirectory: URL? = nil,
        environmentOverrides: [String: String] = [:],
        consumeLine: (@MainActor (String) -> Bool)? = nil
    ) async -> Bool {
        guard !isBusy else { return false }
        activeTaskLabel = summary
        appendLog("$ \(([executable] + arguments).joined(separator: " "))")
        let result = await runner.run(
            executable: executable,
            arguments: arguments,
            workingDirectory: workingDirectory,
            environmentOverrides: environmentOverrides
        ) { [weak self] line in
            Task { @MainActor in
                if consumeLine?(line) == true { return }
                self?.appendLog(line)
            }
        }
        activeTaskLabel = nil
        return !result.cancelled && result.exitCode == 0
    }

    /// Probes all external CLI tools asynchronously off the main actor.
    func probeAll() async {
        isProbing = true
        let overrides = customPaths
        let environment = environment
        let snapshot = await Task.detached(priority: .utility) {
            Self.runBlockingProbe(overrides: overrides, environment: environment)
        }.value

        probes = snapshot.results
        homebrewPath = snapshot.homebrewPath
        hasCompletedInitialProbe = true
        isProbing = false
    }

    private nonisolated static func runBlockingProbe(
        overrides: [DependencyTool: String],
        environment: DependencySearchEnvironment
    ) -> (results: [DependencyTool: DependencyProbeResult], homebrewPath: String?) {
        let brew = DependencyResolver.resolveHomebrewPath()
        var results: [DependencyTool: DependencyProbeResult] = [:]

        for tool in DependencyTool.allCases {
            var probe = DependencyResolver.resolve(
                tool: tool,
                customOverridePath: overrides[tool],
                environment: environment
            )
            if let path = probe.executablePath,
               let output = readVersionOutput(executablePath: path, arguments: tool.versionArguments)
            {
                probe.version = DependencyVersionParser.parse(tool: tool, output: output)
            }
            results[tool] = probe
        }
        return (results, brew)
    }

    private nonisolated static func readVersionOutput(executablePath: String, arguments: [String]) -> String? {
        let environment = [
            "PATH": "/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME": NSHomeDirectory(), "LANG": "en_US.UTF-8",
        ]
        let limit = 64 * 1024
        guard let result = try? LocalProcessBox().runBlocking(
            executable: executablePath, arguments: arguments, environment: environment,
            timeout: 5, stdoutLimit: limit, stderrLimit: limit
        ) else { return nil }
        let combined = result.stdout + Data([10]) + result.stderr
        return String(decoding: combined.prefix(limit), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
