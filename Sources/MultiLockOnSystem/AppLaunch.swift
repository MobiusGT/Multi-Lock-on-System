import AppKit
import Darwin
import MultiLockOnSystemKit

/// The entry point. It runs before SwiftUI starts and before the database opens, so a second copy never touches either.
@main
enum AppLaunch {
    static func main() {
        if handOver() { exit(0) }
        if kind == .isolated { IsolatedRun.leaveNoDockTile() }
        MultiLockOnSystemApp.main()
    }

    static let kind: SingleInstancePolicy.LaunchKind = {
        let current = NSRunningApplication.current
        // Until AppKit starts, macOS knows nothing about a process that was started by its path. Someone typed that path.
        let isUnregistered = current.bundleIdentifier == nil
        return SingleInstancePolicy.launchKind(
            environment: ProcessInfo.processInfo.environment, arguments: CommandLine.arguments,
            isRegularApp: isUnregistered || current.activationPolicy == .regular
        )
    }()

    /// Brings the copy that already runs to the front, with its window. False when this launch should go on.
    private static func handOver() -> Bool {
        guard kind == .interactive, let bundleID = Bundle.main.bundleIdentifier else { return false }
        let own = SingleInstancePolicy.Instance(
            processID: getpid(), launchDate: NSRunningApplication.current.launchDate ?? .now
        )
        let copies = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        let running = copies.map {
            SingleInstancePolicy.Instance(
                processID: $0.processIdentifier, launchDate: $0.launchDate,
                isRegular: $0.activationPolicy == .regular, isTerminated: $0.isTerminated
            )
        }
        guard let target = SingleInstancePolicy.instanceToActivate(for: kind, current: own, running: running),
              let url = copies.first(where: { $0.processIdentifier == target.processID })?.bundleURL
        else { return false }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let opened = DispatchSemaphore(value: 0)
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in opened.signal() }
        _ = opened.wait(timeout: .now() + 5)
        // The other copy may have quit in the meantime. Then this one takes its place.
        return kill(target.processID, 0) == 0
    }
}

/// A test run ends without a trace in the Dock. macOS keeps the Dock icon of an app that quits while a helper process of it
/// still runs, and calls it "Running in Background" until everything that was started from the same terminal app has quit.
@MainActor
enum IsolatedRun {
    private static var signals: [any DispatchSourceSignal] = []

    /// A signal from the script that started the run also stops the helpers.
    static func leaveNoDockTile() {
        for number in [SIGTERM, SIGINT, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler {
                MainActor.assumeIsolated {
                    WorkerProcessBox.terminateAll()
                    hideDockTile()
                }
                _exit(128 + number)
            }
            source.resume()
            signals.append(source)
        }
    }

    static func hideDockTile() {
        guard AppLaunch.kind == .isolated else { return }
        NSApplication.shared.setActivationPolicy(.prohibited)
    }
}
