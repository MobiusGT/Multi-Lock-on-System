import AppKit
import MultiLockOnSystemKit
import SwiftUI

/// 19f-1: the app's side of `DiagnosticLogger` and `DiagnosticReport`.
enum AppDiagnostics {
    static var report: DiagnosticReport {
        func info(_ key: String) -> String? { Bundle.main.object(forInfoDictionaryKey: key) as? String }
        return DiagnosticReport(version: info("CFBundleShortVersionString") ?? "development", build: info("CFBundleVersion") ?? "none")
    }

    static func logLaunch() {
        let report = report
        DiagnosticLogger.shared.log(.info, "app_launched", fields: [
            "version": report.version, "build": report.build, "macos": report.system, "arch": report.architecture,
        ])
    }

    /// Logs a message that a page starts to show. A worker error is in the log already.
    static func logIssue(_ event: String, _ message: String?, after previous: String?) {
        guard let message, message != previous, WorkerFailure.matching(message) == nil else { return }
        DiagnosticLogger.shared.log(.error, event, message)
    }

    static func openLogsFolder() {
        let folder = DiagnosticLogLocation.current
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    static func openLog(for detail: String) {
        let log = DiagnosticLogLocation.logToOpen(named: WorkerFailure.matching(detail)?.details.logPath)
        if log == DiagnosticLogLocation.current { openLogsFolder() } else { NSWorkspace.shared.open(log) }
    }

    /// Reads the logs away from the main actor.
    @concurrent
    nonisolated static func details(title: String, detail: String, report: DiagnosticReport) async -> String {
        DiagnosticLogger.shared.flush()
        return report.text(title: title, detail: detail, failure: WorkerFailure.matching(detail))
    }

    @concurrent
    nonisolated static func fullReport(_ report: DiagnosticReport, engines: EngineConfiguration) async -> String {
        DiagnosticLogger.shared.flush()
        return report.text(engines: engines)
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

extension AppModel {
    func copyDiagnosticReport() async {
        AppDiagnostics.copy(await AppDiagnostics.fullReport(AppDiagnostics.report, engines: engines.configuration))
    }
}

/// Says **Copied** for a moment after it copied something.
struct CopyButton: View {
    let title: String
    let help: String
    let copy: @MainActor () async -> Void
    @State private var copies = 0
    @State private var isCopied = false

    var body: some View {
        Button {
            Task {
                await copy()
                copies += 1
            }
        } label: {
            // The width stays the same while the title changes.
            Text(title)
                .opacity(isCopied ? 0 : 1)
                .overlay { if isCopied { Text("Copied") } }
        }
        .accessibilityLabel(isCopied ? "Copied" : title)
        .help(help)
        .task(id: copies) {
            guard copies > 0 else { return }
            isCopied = true
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { isCopied = false }
        }
    }
}

/// The two small buttons under the text of an error banner.
struct DiagnosticActions: View {
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: Space.md) {
            CopyButton(title: "Copy Details", help: "Copy this error with its stage, model and the last log lines, without API keys") {
                AppDiagnostics.copy(await AppDiagnostics.details(title: title, detail: detail, report: AppDiagnostics.report))
            }
            Button("Open Log") { AppDiagnostics.openLog(for: detail) }
                .help("Open the log of this error, or the logs folder when there is none")
        }
        .buttonStyle(.link)
        .font(.caption)
        .fixedSize()
        .padding(.top, 2)
    }
}
