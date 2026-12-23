import AppKit
import MultiLockOnSystemKit
import Observation
import SwiftUI

/// 18g: the live GPU memory limit for Settings. It reads the kernel setting only while the panel is on screen.
@Observable
final class WiredLimitMonitor {
    struct Reading: Equatable {
        /// `0` is the macOS default.
        var limitMB: Int
        /// Raised by a job that runs now, not by the user.
        var isLease: Bool
    }

    static let shared = WiredLimitMonitor()

    private(set) var reading = Reading(limitMB: MetalWiredLimitPlanner.currentLimitMB() ?? 0, isLease: false)
    private(set) var isResetting = false
    private(set) var errorMessage: String?
    /// Values for snapshots and tests, which never change the real setting.
    var preview: Reading? { didSet { if let preview { reading = preview } } }

    func watch() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(1.5))
        }
    }

    func refresh() async {
        let lease = await MetalWiredLimitLeaseManager.shared.active
        let next = preview ?? Reading(limitMB: MetalWiredLimitPlanner.currentLimitMB() ?? 0, isLease: lease != nil)
        if reading != next { reading = next }
    }

    func reset() async {
        guard !isResetting, !Store.isOverridden else { return }
        isResetting = true
        errorMessage = nil
        defer { isResetting = false }
        do {
            try await MetalWiredLimitLeaseManager.shared.resetToDefault()
        } catch MetalWiredLimitError.declined {
            // The user said no.
        } catch MetalWiredLimitError.failed(let detail) {
            errorMessage = "The limit did not change: \(detail)"
        } catch {
            errorMessage = error.localizedDescription
        }
        await refresh()
    }
}

/// Settings → Dependencies → Local Model RAM Budget, while Experimental Mode is on: what the limit is now, what a job
/// raises it to, what can go wrong, and the same thing by hand.
struct WiredLimitPanel: View {
    static let id = "wired-limit"

    @Environment(AppModel.self) private var model
    private let monitor = WiredLimitMonitor.shared

    var body: some View {
        let cache = model.modelCache
        let limit = monitor.reading.limitMB
        let standard = cache.defaultWiredLimitMB, cap = cache.experimentalWiredLimitMB

        LabeledContent("Installed RAM") { value(MemoryBudgetPolicy.formatGB(cache.totalMemoryGB)) }
            .task { await monitor.watch() }
            .id(Self.id)
        LabeledContent("Current GPU Wired Cap") {
            VStack(alignment: .trailing, spacing: Space.xs) {
                value(MetalWiredLimitPlanner.label(limitMB: limit == 0 ? standard : limit))
                source
            }
        }
        LabeledContent("Experimental Cap for This Mac") { value(MetalWiredLimitPlanner.label(limitMB: cap)) }

        VStack(alignment: .leading, spacing: Space.sm) {
            Label("Save your work and close heavy apps first", systemImage: "exclamationmark.triangle.fill")
                .font(.callout.weight(.medium))
                .foregroundStyle(Surface.warning)
            Text("The cap applies to the whole Mac and to every app that uses the GPU. If memory runs out, macOS can freeze or restart. Close browsers, video apps and other heavy apps before you start such a job.")
            Text(cap > standard
                ? "It goes up only while a job runs with a local model over your safe budget of \(MemoryBudgetPolicy.formatGB(cache.safeBudgetGB)). macOS asks for an administrator once per job or queue, before the model loads. When the job ends, the cap goes back to 0 (the macOS default) by itself, and also after a restart. Turning on Experimental Mode changes nothing yet."
                : "macOS already gives the GPU as much memory as this Mac can spare, so jobs never raise the cap.")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)

        if cap > standard {
            command(title: "To raise the cap yourself, run this in Terminal:", limitMB: cap)
        }
        if limit != 0 {
            VStack(alignment: .leading, spacing: Space.sm) {
                command(title: "To set the macOS default again:", limitMB: 0)
                HStack(spacing: Space.sm) {
                    Button("Reset to Default (0)") { Task { await monitor.reset() } }
                        .controlSize(.small)
                        .disabled(monitor.reading.isLease || monitor.isResetting)
                        .help(monitor.reading.isLease
                            ? "A job is using the raised cap. It goes back by itself when the job ends."
                            : "Set iogpu.wired_limit_mb to 0. macOS asks for an administrator.")
                    if monitor.isResetting { ProgressView().controlSize(.small) }
                }
                if let error = monitor.errorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(Surface.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var source: some View {
        let reading = monitor.reading
        return if reading.limitMB == 0 {
            StatusBadge(title: "macOS Default (0)", symbol: "checkmark.shield.fill", tone: .ready)
        } else if reading.isLease {
            StatusBadge(title: "Raised for a Running Job", symbol: "bolt.fill", tone: .warning)
        } else {
            StatusBadge(title: "Set by Hand", symbol: "hand.raised.fill", tone: .info)
        }
    }

    private func value(_ text: String) -> some View {
        Text(text)
            .monospacedDigit()
            .foregroundStyle(.secondary)
    }

    private func command(title: String, limitMB: Int) -> some View {
        let command = MetalWiredLimitPlanner.command(limitMB: limitMB)
        return VStack(alignment: .leading, spacing: Space.xs) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: Space.sm) {
                Text(command)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                    .padding(.horizontal, Space.sm)
                    .padding(.vertical, Space.xs)
                    .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                Spacer(minLength: Space.xs)
                CopyCommandButton(command: command)
            }
        }
    }
}

private struct CopyCommandButton: View {
    let command: String
    @State private var isCopied = false

    var body: some View {
        Button(isCopied ? "Copied" : "Copy Command", systemImage: isCopied ? "checkmark" : "doc.on.doc") {
            NSPasteboard.general.clearContents()
            isCopied = NSPasteboard.general.setString(command, forType: .string)
        }
        .controlSize(.small)
        .fixedSize()
        .help("Copy “\(command)”")
        .accessibilityLabel("Copy Command: \(command)")
        .task(id: isCopied) {
            guard isCopied else { return }
            try? await Task.sleep(for: .seconds(2))
            isCopied = false
        }
    }
}
