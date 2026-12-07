import AppKit
import MultiLockOnSystemKit
import SwiftUI

/// Settings > Engines & Pipeline -> Reusable LAN / Remote Servers section (NAS, second Mac/PC,
/// Ollama, llama.cpp, oMLX, or remote Whisper STT).
struct RemoteServersSettingsSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    @State private var showAddSheet = false
    @State private var editingServer: RemoteServerProfile? = nil
    @State private var copiedLlamaCommand = false

    var body: some View {
        let engines = model.engines

        Section {
            if engines.remoteServers.isEmpty {
                Text("No LAN or NAS servers configured yet.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(engines.remoteServers) { server in
                    RemoteServerRow(
                        server: server,
                        hasToken: engines.hasRemoteServerToken(for: server),
                        isTesting: engines.testingServerIDs.contains(server.id),
                        statusMessage: engines.serverStatusMessages[server.id] ?? server.lastCheckedSummary,
                        onDiscover: {
                            Task { await engines.discoverModels(for: server.id) }
                        },
                        onEdit: { editingServer = server },
                        onDelete: {
                            engines.removeRemoteServer(id: server.id, undoManager: undoManager)
                        }
                    )
                }
            }

            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.sm) {
                    Button("Add Local llama.cpp (Qwen 4 · 32 GB Mac)") {
                        quickConnectLocalLlamaCppQwen4()
                    }
                    .controlSize(.small)
                    .help("Add http://127.0.0.1:9931/v1 as a local llama.cpp server profile and discover models via /v1/models")

                    InfoPopoverButton(
                        title: "Local llama.cpp (Qwen 4 · 32 GB Mac)",
                        message: "Runs Unsloth's Qwen 4 35B-A3B locally via llama-server on Apple Silicon Macs with 32 GB+ unified memory as an OpenAI-compatible server.\n\n• Balanced quality (default): UD-IQ4_XS\n• Extra RAM headroom (tight memory or parallel apps): switch quantization to UD-IQ3_XXS\n\nStart llama-server in Terminal using the command below, then click Add Local llama.cpp (or Test & Discover Models) to verify /v1/models."
                    )

                    Spacer(minLength: Space.sm)

                    Button("Add Server…") {
                        showAddSheet = true
                    }
                    .controlSize(.small)
                    .help("Define a reusable LAN, NAS, Ollama, llama.cpp, oMLX, or remote Whisper server")
                }

                HStack(alignment: .center, spacing: Space.sm) {
                    Text(RemoteServerProfile.localLlamaCppQwen4LaunchCommand)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(2)

                    Spacer(minLength: Space.xs)

                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(
                            RemoteServerProfile.localLlamaCppQwen4LaunchCommand,
                            forType: .string
                        )
                        copiedLlamaCommand = true
                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            copiedLlamaCommand = false
                        }
                    } label: {
                        Label(
                            copiedLlamaCommand ? "Copied" : "Copy",
                            systemImage: copiedLlamaCommand ? "checkmark" : "doc.on.doc"
                        )
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .help("Copy the llama-server launch command to your clipboard")
                }
            }
            .padding(.vertical, Space.xs)
        } header: {
            HStack(spacing: Space.xs) {
                Text("LAN / Remote Servers")
                InfoPopoverButton(
                    title: "LAN & NAS Hosted Models",
                    message: "Define servers once here and select them in Stage 1.5, Stage 2, Stage 2.5, or Stage 3.5.\n\nTypical LAN/NAS URLs:\n• Ollama: http://192.168.1.50:11434/v1\n• llama.cpp (llama-server): http://192.168.1.50:8080/v1\n• oMLX: http://my-mac.local:8000/v1\n• Remote Whisper (speaches / faster-whisper-server): http://192.168.1.50:8000/v1\n\nBearer tokens are optional for local LAN servers and stored only in macOS Keychain."
                )
            }
        } footer: {
            Text("Shared across Stage 1.5 STT, Stage 2 Vision OCR, Stage 2.5 Translation, and Stage 3.5 QA without repeating URLs.")
        }
        .sheet(isPresented: $showAddSheet) {
            RemoteServerEditorSheet(existing: nil)
                .environment(model)
                .themed()
        }
        .sheet(item: $editingServer) { server in
            RemoteServerEditorSheet(existing: server)
                .environment(model)
                .themed()
        }
    }

    private func quickConnectLocalLlamaCppQwen4() {
        let preset = RemoteServerProfile.localLlamaCppQwen4Preset()
        let target: RemoteServerProfile
        if let existing = model.engines.remoteServers.first(where: { $0.baseURL == preset.baseURL }) {
            target = existing
        } else {
            target = model.engines.addRemoteServer(
                name: preset.name,
                baseURL: preset.baseURL,
                kind: preset.kind,
                undoManager: undoManager
            )
        }
        Task { await model.engines.discoverModels(for: target.id) }
    }
}

private struct RemoteServerRow: View {
    let server: RemoteServerProfile
    let hasToken: Bool
    let isTesting: Bool
    let statusMessage: String?
    let onDiscover: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(alignment: .center, spacing: Space.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: Space.xs) {
                        Text(server.name)
                            .font(.headline)
                            .lineLimit(1)
                        StatusBadge(
                            title: server.kind.shortBadge,
                            symbol: server.kind == .remoteWhisperSTT ? "waveform" : "server.rack",
                            tone: .info
                        )
                        if hasToken {
                            StatusBadge(
                                title: "Token Saved",
                                symbol: "key.fill",
                                tone: .ready
                            )
                        }
                    }

                    Text(server.baseURL)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(server.baseURL)
                }

                Spacer(minLength: Space.sm)

                if isTesting {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Button("Test & Discover Models", action: onDiscover)
                        .controlSize(.small)
                        .help("Connect to \(server.name) and discover available models via /v1/models or /api/tags")
                }

                Button("Edit", action: onEdit)
                    .controlSize(.small)
                    .help("Edit \(server.name) URL, server kind, or optional Bearer token")

                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                }
                .controlSize(.small)
                .help("Remove \(server.name)")
                .accessibilityLabel("Remove \(server.name)")
            }

            if let statusMessage, !statusMessage.isEmpty {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, Space.xs)
    }
}

/// Shared inline picker shown inside Stage 1.5, 2, 2.5, and 3.5 cards when `.remoteLAN` is active.
struct RemoteServerSelectionRow: View {
    let compatibleServers: [RemoteServerProfile]
    @Binding var selectedServerID: UUID?
    let onSelectedServer: (RemoteServerProfile) -> Void

    var body: some View {
        if compatibleServers.isEmpty {
            HStack(spacing: Space.xs) {
                Image(systemName: "info.circle")
                    .foregroundStyle(Surface.warning)
                Text("Add a compatible server under LAN / Remote Servers above to use this provider.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else {
            let effectiveID = selectedServerID ?? compatibleServers.first?.id
            AdaptiveOptionPicker(
                "LAN Server",
                options: compatibleServers.map(\.id),
                selection: Binding(
                    get: { effectiveID ?? compatibleServers[0].id },
                    set: { newID in
                        selectedServerID = newID
                        if let match = compatibleServers.first(where: { $0.id == newID }) {
                            onSelectedServer(match)
                        }
                    }
                ),
                help: "Choose one of your saved LAN / NAS servers for this stage"
            ) { id in
                if let match = compatibleServers.first(where: { $0.id == id }) {
                    "\(match.name) (\(match.kind.shortBadge))"
                } else {
                    "Unknown Server"
                }
            }
        }
    }
}

private struct RemoteServerEditorSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undoManager

    let existing: RemoteServerProfile?

    @State private var name: String = ""
    @State private var baseURL: String = ""
    @State private var kind: RemoteServerKind = .openAICompatible
    @State private var bearerToken: String = ""
    @State private var clearExistingToken: Bool = false
    @State private var validationError: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text(existing == nil ? "Add LAN / Remote Server" : "Edit LAN / Remote Server")
                .font(.headline)

            Form {
                TextField("Name", text: $name, prompt: Text("Home NAS"))
                    .help("Friendly name shown in stage provider menus (e.g., Home NAS, Studio Mac)")

                AdaptiveOptionPicker(
                    "Server kind",
                    options: RemoteServerKind.allCases,
                    selection: $kind,
                    help: "Select the protocol exposed by your LAN or NAS server"
                ) { $0.title }

                TextField("Base URL", text: $baseURL, prompt: Text(kind.placeholderURL))
                    .font(.callout.monospaced())
                    .help("Base endpoint URL, for example \(kind.placeholderURL)")

                SecureField(
                    "Bearer Token (Optional)",
                    text: $bearerToken,
                    prompt: Text("Leave blank for unauthenticated LAN servers")
                )
                .help("Optional API or Bearer token stored securely in macOS Keychain")

                if let existing, model.engines.hasRemoteServerToken(for: existing) {
                    Toggle("Remove stored Bearer Token", isOn: $clearExistingToken)
                        .help("Delete the saved Bearer token for this server from macOS Keychain")
                }

                if let validationError {
                    Text(validationError)
                        .font(.caption)
                        .foregroundStyle(Surface.danger)
                }
            }
            .formStyle(.grouped)
            .fitsContent()

            HStack {
                Button("Cancel", role: .cancel) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .help("Close without saving server changes")

                Spacer()

                Button(existing == nil ? "Add Server" : "Save Changes") {
                    save()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help("Save this LAN / Remote Server profile")
            }
        }
        .padding(Space.margin)
        .frame(width: LayoutMetric.sheetRegular)
        .noInitialFocus()
        .onAppear {
            if let existing {
                name = existing.name
                baseURL = existing.baseURL
                kind = existing.kind
            }
        }
    }

    private func save() {
        let cleanedURL = RemoteServerDiscovery.normalizedBaseURL(baseURL)
        guard let parsed = URL(string: cleanedURL),
              let scheme = parsed.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              parsed.host != nil
        else {
            validationError = "Enter a valid http:// or https:// URL (for example \(kind.placeholderURL))."
            return
        }

        if var updated = existing {
            updated.name = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? kind.shortBadge
                : name.trimmingCharacters(in: .whitespacesAndNewlines)
            updated.baseURL = cleanedURL
            updated.kind = kind
            model.engines.updateRemoteServer(
                updated,
                bearerToken: bearerToken,
                clearToken: clearExistingToken,
                undoManager: undoManager
            )
        } else {
            model.engines.addRemoteServer(
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                baseURL: cleanedURL,
                kind: kind,
                bearerToken: bearerToken,
                undoManager: undoManager
            )
        }
        dismiss()
    }
}
