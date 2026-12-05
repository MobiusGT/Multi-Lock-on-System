import AppKit
import MultiLockOnSystemKit
import SwiftUI

/// Settings > Dependencies: manage uv, ffmpeg/ffprobe, custom binary overrides,
/// and live streaming command log.
struct DependenciesSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @State private var showResetWorkerConfirmation = false
    @State private var modelPendingDeletion: LocalModelSpec?

    var body: some View {
        @Bindable var deps = model.dependencies
        let worker = model.workerSync
        let modelCache = model.modelCache

        Section {
            HStack(spacing: Space.sm) {
                if let label = deps.activeTaskLabel {
                    ProgressView()
                        .controlSize(.small)
                    Text(label)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Button("Stop") {
                        deps.stopActiveCommand()
                    }
                    .controlSize(.small)
                } else {
                    Text(deps.homebrewPath != nil ? "Homebrew detected for automatic installs and updates." : "No Homebrew detected; tools install into Application Support.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Install / Update All") {
                        deps.installOrUpdateAll()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }

            ForEach(DependencyTool.allCases) { tool in
                DependencyToolRow(
                    tool: tool,
                    probe: deps.probes[tool] ?? DependencyProbeResult(tool: tool, executablePath: nil, source: .missing),
                    errorMessage: deps.toolErrors[tool],
                    isRunningThisTool: deps.activeTool == tool,
                    isAnyCommandRunning: deps.isBusy,
                    onAction: { action in deps.runAction(action, for: tool) },
                    onLocate: { locateBinary(for: tool) },
                    onClearOverride: deps.customPaths[tool] != nil
                        ? { deps.setCustomPath(nil, for: tool, undoManager: undoManager) }
                        : nil
                )
            }
        } header: {
            Text("External Tools")
        } footer: {
            Text("Multi Lock-on System checks Homebrew, ~/.local/bin, PATH, and Application Support automatically.")
        }

        Section {
            HStack(spacing: Space.sm) {
                StatusBadge(
                    title: worker.state.badgeTitle,
                    symbol: worker.state.badgeSymbol,
                    tone: worker.state.badgeTone
                )
                Text(worker.activeExtrasSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                if case .syncing = worker.state {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            VStack(alignment: .leading, spacing: Space.sm) {
                ForEach(WorkerExtra.allCases) { extra in
                    Toggle(
                        extra.title,
                        isOn: Binding(
                            get: { worker.selectedExtras.contains(extra) },
                            set: { worker.toggleExtra(extra, isEnabled: $0, undoManager: undoManager) }
                        )
                    )
                    .toggleStyle(.checkbox)
                    .disabled(deps.isBusy)
                }
            }
            .padding(.vertical, Space.xs)

            if let errorMessage = worker.errorMessage {
                HStack(spacing: Space.xs) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(Surface.danger)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(Surface.danger)
                    Spacer()
                    Button("Show Command Log") {
                        deps.isCommandLogExpanded = true
                    }
                    .controlSize(.mini)
                }
            }

            HStack(spacing: Space.sm) {
                Button("Install / Update Selected Extras") {
                    Task { await worker.installOrUpdateSelectedExtras(dependencies: deps) }
                }
                .controlSize(.small)
                .disabled(deps.isBusy || deps.probes[.uv]?.isInstalled != true)

                Spacer()

                Button("Reset Environment…", role: .destructive) {
                    showResetWorkerConfirmation = true
                }
                .controlSize(.small)
                .disabled(deps.isBusy)
            }
        } header: {
            Text("Python Worker Environment")
        } footer: {
            Text("Python source updates sync automatically on launch. uv sync runs only when dependencies or selected extras change.")
        }
        .confirmationDialog(
            "Reset Python Environment?",
            isPresented: $showResetWorkerConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reset", role: .destructive) {
                Task { await worker.resetEnvironment(dependencies: deps) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes the local .venv folder and rebuilds the worker environment using uv sync.")
        }

        Section {
            ForEach(modelCache.statuses) { item in
                LocalModelCacheRow(
                    status: item,
                    message: modelCache.modelMessages[item.spec.id],
                    isDownloadingThis: modelCache.downloadingModelID == item.spec.id,
                    downloadProgress: modelCache.downloadProgress,
                    isAnyCommandRunning: deps.isBusy,
                    onDownload: {
                        Task {
                            await modelCache.download(
                                spec: item.spec,
                                dependencies: deps,
                                workerSync: worker
                            )
                        }
                    },
                    onStop: { deps.stopActiveCommand() },
                    onVerify: { modelCache.verify(spec: item.spec) },
                    onRequestDelete: { modelPendingDeletion = item.spec }
                )
            }
        } header: {
            HStack {
                Text("Local Model Cache")
                Spacer()
                if modelCache.totalCachedBytes > 0 {
                    Text(ModelCacheScanner.formatByteCount(modelCache.totalCachedBytes))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        } footer: {
            Text("Models are stored under Application Support and reused across jobs.")
        }
        .confirmationDialog(
            modelPendingDeletion.map { "Delete \($0.displayName)?" } ?? "Delete Model Cache?",
            isPresented: Binding(
                get: { modelPendingDeletion != nil },
                set: { if !$0 { modelPendingDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let spec = modelPendingDeletion {
                    modelCache.delete(spec: spec)
                }
                modelPendingDeletion = nil
            }
            Button("Cancel", role: .cancel) {
                modelPendingDeletion = nil
            }
        } message: {
            Text("You can download it again later.")
        }

        Section {
            DisclosureGroup(
                deps.isCommandLogExpanded ? "Hide Command Log" : "Show Command Log",
                isExpanded: $deps.isCommandLogExpanded
            ) {
                VStack(alignment: .leading, spacing: Space.sm) {
                    ScrollView {
                        Text(deps.commandLog.isEmpty ? "No commands run yet." : deps.commandLog.joined(separator: "\n"))
                            .font(.caption.monospaced())
                            .foregroundStyle(deps.commandLog.isEmpty ? .secondary : .primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Space.sm)
                    }
                    .frame(height: LayoutMetric.logViewerHeight)
                    .background(Surface.logBackground, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                            .strokeBorder(Surface.hairline, lineWidth: 1)
                    )

                    HStack {
                        Button("Re-check Tools") {
                            Task { await deps.probeAll() }
                        }
                        .controlSize(.small)
                        .disabled(deps.isBusy)

                        Spacer()

                        Button("Clear Log") {
                            deps.clearLog()
                        }
                        .controlSize(.small)
                        .disabled(deps.commandLog.isEmpty)
                    }
                }
                .padding(.top, Space.sm)
            }
        } header: {
            Text("Command Log")
        }
        .id("dependencies-bottom")
    }

    private func locateBinary(for tool: DependencyTool) {
        let panel = NSOpenPanel()
        panel.title = "Locate \(tool.displayName)"
        panel.message = "Choose the \(tool.binaryName) executable to use."
        panel.prompt = "Locate"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        if panel.runModal() == .OK, let url = panel.url {
            model.dependencies.setCustomPath(url.path, for: tool, undoManager: undoManager)
        }
    }
}

private struct DependencyToolRow: View {
    let tool: DependencyTool
    let probe: DependencyProbeResult
    let errorMessage: String?
    let isRunningThisTool: Bool
    let isAnyCommandRunning: Bool
    let onAction: (DependencyAction) -> Void
    let onLocate: () -> Void
    let onClearOverride: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(alignment: .center, spacing: Space.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: Space.sm) {
                        Text(tool.displayName)
                            .font(.headline)
                        if probe.isInstalled {
                            StatusBadge(
                                title: probe.version.map { "Ready · \($0)" } ?? "Ready",
                                symbol: "checkmark.circle.fill",
                                tone: .ready
                            )
                            Text(probe.source.rawValue)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            StatusBadge(
                                title: "Not Installed",
                                symbol: "exclamationmark.triangle.fill",
                                tone: .warning
                            )
                        }
                    }

                    if let path = probe.executablePath {
                        Text(path)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(path)
                    } else {
                        Text("Not found on PATH or in Application Support")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: Space.sm)

                if isRunningThisTool {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    if probe.isInstalled {
                        Menu {
                            Button("Update") { onAction(.update) }
                            Button("Reinstall") { onAction(.reinstall) }
                            if let onClearOverride {
                                Divider()
                                Button("Clear Custom Path", action: onClearOverride)
                            }
                        } label: {
                            Text("Update")
                        } primaryAction: {
                            onAction(.update)
                        }
                        .controlSize(.small)
                        .disabled(isAnyCommandRunning)
                        .accessibilityLabel("Update \(tool.displayName)")
                    } else {
                        Button("Install") {
                            onAction(.install)
                        }
                        .controlSize(.small)
                        .disabled(isAnyCommandRunning)
                        .accessibilityLabel("Install \(tool.displayName)")
                    }

                    Button("Locate…", action: onLocate)
                        .controlSize(.small)
                        .disabled(isAnyCommandRunning)
                        .accessibilityLabel("Locate \(tool.displayName)")
                }
            }

            if let errorMessage {
                HStack(spacing: Space.xs) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(Surface.danger)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(Surface.danger)
                    Spacer()
                    Button("Retry") {
                        onAction(probe.isInstalled ? .update : .install)
                    }
                    .controlSize(.mini)
                }
            }
        }
        .padding(.vertical, Space.xs)
    }
}

private struct LocalModelCacheRow: View {
    let status: LocalModelStatus
    let message: String?
    let isDownloadingThis: Bool
    let downloadProgress: Double
    let isAnyCommandRunning: Bool
    let onDownload: () -> Void
    let onStop: () -> Void
    let onVerify: () -> Void
    let onRequestDelete: () -> Void

    private var badgeTone: StatusTone {
        switch status.presence {
        case .verified: .ready
        case .incomplete: .warning
        case .notDownloaded: .neutral
        }
    }

    private var badgeSymbol: String {
        switch status.presence {
        case .verified: "checkmark.circle.fill"
        case .incomplete: "exclamationmark.triangle.fill"
        case .notDownloaded: "arrow.down.circle"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(alignment: .center, spacing: Space.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: Space.sm) {
                        Text(status.spec.displayName)
                            .font(.headline)
                            .lineLimit(1)
                        StatusBadge(
                            title: status.presence == .verified ? status.formattedSize : status.presence.rawValue,
                            symbol: badgeSymbol,
                            tone: badgeTone
                        )
                    }
                    HStack(spacing: Space.sm) {
                        Text(status.spec.repoID)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(status.spec.repoID)
                        if status.presence == .notDownloaded {
                            Text("· \(status.spec.approximateDownloadSize)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Spacer(minLength: Space.sm)

                if isDownloadingThis {
                    ProgressView(value: downloadProgress)
                        .frame(width: Space.section * 2)
                    Text("\(Int(downloadProgress * 100))%")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Button("Stop", action: onStop)
                        .controlSize(.small)
                } else {
                    switch status.presence {
                    case .notDownloaded:
                        Button("Download", action: onDownload)
                            .controlSize(.small)
                            .disabled(isAnyCommandRunning)
                            .accessibilityLabel("Download \(status.spec.displayName)")
                    case .incomplete:
                        Button("Redownload", action: onDownload)
                            .controlSize(.small)
                            .disabled(isAnyCommandRunning)
                        Button("Delete", role: .destructive, action: onRequestDelete)
                            .controlSize(.small)
                            .disabled(isAnyCommandRunning)
                            .accessibilityLabel("Delete \(status.spec.displayName)")
                    case .verified:
                        Button("Verify", action: onVerify)
                            .controlSize(.small)
                            .disabled(isAnyCommandRunning)
                            .accessibilityLabel("Verify \(status.spec.displayName)")
                        Button("Delete", role: .destructive, action: onRequestDelete)
                            .controlSize(.small)
                            .disabled(isAnyCommandRunning)
                            .accessibilityLabel("Delete \(status.spec.displayName)")
                    }
                }
            }

            if let message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(status.presence == .incomplete ? Surface.warning : .secondary)
            }
        }
        .padding(.vertical, Space.xs)
    }
}
