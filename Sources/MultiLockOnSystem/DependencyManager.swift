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

    // S-031 Embedded Video Engine (`libmpv`)
    private(set) var mpvProbe: MPVLibraryProbeResult = MPVLibraryProbeResult(sourceKind: .missing)
    private(set) var mpvSourcePreference: MPVLibrarySourcePreference = .auto
    private(set) var mpvCustomDylibPath: String? = nil
    private(set) var isCheckingMPVUpdate: Bool = false
    private(set) var mpvError: String? = nil
    private(set) var mpvReloadRevision: Int = 0

    /// Used strictly in snapshot/self-test verification to render the missing-tools banner
    /// deterministically even when Homebrew tools are installed locally.
    var simulatedMissingTools: [String]? = nil

    var customPaths: [DependencyTool: String] = [:]

    @ObservationIgnored
    private let runner = StreamingProcessRunner()

    @ObservationIgnored
    private var runningTask: Task<Void, Never>?

    var isBusy: Bool { activeTaskLabel != nil }

    init() {
        if !Store.isOverridden {
            for tool in DependencyTool.allCases {
                if let saved = UserDefaults.standard.string(forKey: Self.overrideKey(for: tool)), !saved.isEmpty {
                    customPaths[tool] = saved
                }
            }
            if let rawPref = UserDefaults.standard.string(forKey: "player.mpvSourcePreference"),
               let parsed = MPVLibrarySourcePreference(rawValue: rawPref)
            {
                mpvSourcePreference = parsed
            }
            if let savedDylib = UserDefaults.standard.string(forKey: "player.mpvCustomDylibPath"), !savedDylib.isEmpty {
                mpvCustomDylibPath = savedDylib
            }
        }
    }

    func setMPVSourcePreference(_ preference: MPVLibrarySourcePreference, undoManager: UndoManager? = nil) {
        let previous = mpvSourcePreference
        guard previous != preference else { return }
        mpvSourcePreference = preference
        mpvError = nil
        if !Store.isOverridden {
            UserDefaults.standard.set(preference.rawValue, forKey: "player.mpvSourcePreference")
        }
        undoManager?.registerUndo(withTarget: self) { manager in
            manager.setMPVSourcePreference(previous, undoManager: undoManager)
        }
        undoManager?.setActionName("Change Player Library Source")
        Task { await reloadMPVEngine() }
    }

    func setMPVCustomDylibPath(_ path: String?, undoManager: UndoManager? = nil) {
        let previous = mpvCustomDylibPath
        let normalized = path?.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextValue = (normalized?.isEmpty == false) ? normalized : nil
        guard previous != nextValue else { return }
        mpvCustomDylibPath = nextValue
        mpvError = nil
        if !Store.isOverridden {
            if let nextValue {
                UserDefaults.standard.set(nextValue, forKey: "player.mpvCustomDylibPath")
            } else {
                UserDefaults.standard.removeObject(forKey: "player.mpvCustomDylibPath")
            }
        }
        undoManager?.registerUndo(withTarget: self) { manager in
            manager.setMPVCustomDylibPath(previous, undoManager: undoManager)
        }
        undoManager?.setActionName("Locate libmpv.2.dylib")
        Task { await reloadMPVEngine() }
    }

    /// Re-probes `libmpv.2.dylib` off the main actor and notifies any mounted `MPVPlayerController`.
    func reloadMPVEngine() async {
        let pref = mpvSourcePreference
        let custom = mpvCustomDylibPath
        let outdatedKeep = mpvProbe.outdatedLatestVersion
        let probed = await Task.detached(priority: .utility) {
            Self.runBlockingMPVProbe(preference: pref, customPath: custom)
        }.value
        var updated = probed
        if updated.sourceKind == .homebrew {
            updated.outdatedLatestVersion = outdatedKeep
        }
        mpvProbe = updated
        mpvError = updated.loadError
        mpvReloadRevision &+= 1
    }

    /// On-demand `brew outdated --verbose mpv` check.
    func checkMPVOutdated() async {
        guard let brew = homebrewPath, !isCheckingMPVUpdate else { return }
        isCheckingMPVUpdate = true
        defer { isCheckingMPVUpdate = false }
        let output = await Task.detached(priority: .utility) {
            Self.readVersionOutput(executablePath: brew, arguments: ["outdated", "--verbose", "mpv"]) ?? ""
        }.value
        if let parsed = MPVLibraryResolver.parseBrewOutdatedMPV(output: output) {
            mpvProbe.outdatedLatestVersion = parsed.available
            appendLog("Homebrew mpv update available: \(parsed.installed ?? "installed") → \(parsed.available)")
        } else {
            mpvProbe.outdatedLatestVersion = nil
            appendLog("Homebrew mpv is up to date.")
        }
    }

    /// Installs or upgrades Homebrew `mpv` (`brew install mpv` / `brew upgrade mpv`) and reloads `libmpv`.
    func installOrUpdateMPV() {
        guard !isBusy else { return }
        let hasBrewMPV = FileManager.default.fileExists(atPath: MPVLibraryResolver.homebrewDylibPath)
            || FileManager.default.fileExists(atPath: MPVLibraryResolver.homebrewOptDylibPath)
        let action: DependencyAction = hasBrewMPV ? .update : .install
        guard let plan = DependencyCommandBuilder.planMPV(action: action, homebrewPath: homebrewPath) else {
            mpvError = "Install Homebrew (/opt/homebrew/bin/brew) or install IINA from iina.io to enable embedded playback."
            return
        }
        mpvError = nil
        activeTool = nil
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
                self.mpvError = "Could not \(action.rawValue) mpv via Homebrew. Open the command log for details."
            } else {
                self.mpvError = nil
                self.mpvProbe.outdatedLatestVersion = nil
            }
            self.activeTaskLabel = nil
            self.runningTask = nil
            await self.reloadMPVEngine()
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
        let immediate = DependencyResolver.resolve(tool: tool, customOverridePath: newValue)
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

    func stopActiveCommand() {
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

    func runExternalCommand(
        summary: String,
        executable: String,
        arguments: [String],
        workingDirectory: URL? = nil,
        environmentOverrides: [String: String] = [:]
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
                self?.appendLog(line)
            }
        }
        activeTaskLabel = nil
        return !result.cancelled && result.exitCode == 0
    }

    /// Probes all external CLI tools and `libmpv` asynchronously off the main actor.
    func probeAll() async {
        isProbing = true
        let overrides = customPaths
        let pref = mpvSourcePreference
        let customMPV = mpvCustomDylibPath
        let snapshot = await Task.detached(priority: .utility) {
            let cli = Self.runBlockingProbe(overrides: overrides)
            let mpv = Self.runBlockingMPVProbe(preference: pref, customPath: customMPV)
            return (cli.results, cli.homebrewPath, mpv)
        }.value

        probes = snapshot.0
        homebrewPath = snapshot.1
        mpvProbe = snapshot.2
        mpvError = snapshot.2.loadError
        hasCompletedInitialProbe = true
        isProbing = false
    }

    private nonisolated static func runBlockingMPVProbe(
        preference: MPVLibrarySourcePreference,
        customPath: String?
    ) -> MPVLibraryProbeResult {
        let (_, probe) = MPVDynamicLibrary.loadBestAvailable(
            preference: preference,
            customPath: customPath
        )
        return probe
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
