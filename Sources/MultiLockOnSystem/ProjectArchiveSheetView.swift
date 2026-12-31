import AppKit
import MultiLockOnSystemKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 12-21c-2 Project Archive Export Preview Sheet

struct ProjectArchiveExportSheetView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @Bindable var session: ProjectArchiveExportSession

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: Space.md) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Export Complete Project Archive")
                        .font(.title3.weight(.semibold))
                    Text(session.jobTitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                StatusBadge(title: ".stts", symbol: "archivebox.fill", tone: .info)
            }
            .padding(.horizontal, Space.xl)
            .padding(.vertical, Space.lg)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: Space.lg) {
                    includedCard
                    excludedCard

                    if session.hasSubCompareSession {
                        Toggle(
                            "Include active Sub Compare session",
                            isOn: $session.includeActiveSubCompare
                        )
                        .toggleStyle(.checkbox)
                        .help("Bundle the currently open Sub Compare tracks, Master edits, and alignment state inside the archive")
                    }

                    if let error = session.errorMessage {
                        InlineBanner(
                            symbol: "exclamationmark.triangle.fill",
                            title: "Archive Export Failed",
                            detail: error,
                            tone: .error,
                            actionTitle: "Dismiss",
                            actionHelp: "Dismiss archive export error"
                        ) {
                            session.errorMessage = nil
                        }
                    }
                }
                .padding(Space.xl)
            }

            Divider()

            HStack(spacing: Space.md) {
                if session.isExporting {
                    ProgressView()
                        .controlSize(.small)
                    Text("Packaging & hashing SHA-256 manifest…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.escape, modifiers: [])
                .disabled(session.isExporting)
                .help("Cancel project archive export")

                Button("Export Archive…") {
                    presentSaveAndExport()
                }
                .buttonStyle(.borderedProminent)
                .disabled(session.isExporting)
                .help("Choose where to save the portable SHA-256 verified .stts file")
                .accessibilityLabel("Export project archive")
            }
            .padding(.horizontal, Space.xl)
            .padding(.vertical, Space.md)
        }
        .frame(width: LayoutMetric.sheetRegular, height: 480) // grid: ok modal sheet proportion
        .noInitialFocus()
        .onDisappear {
            model.projectArchiveExportSession = nil
        }
    }

    private var includedCard: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        return VStack(alignment: .leading, spacing: Space.sm) {
            Label("Included in Archive (SHA-256 Verified)", systemImage: "checkmark.shield.fill")
                .font(.headline)
                .foregroundStyle(Surface.success)

            manifestRow(label: "Live Cues (incl. unsnapshotted edits & locks)", value: "\(session.cueCount)")
            manifestRow(label: "Show Preset, Character Sheet & Memories", value: session.presetName ?? "None")
            manifestRow(label: "Saved Checkpoints", value: "\(session.checkpointCount)")
            manifestRow(label: "Theater QC Notes & Frame Grabs", value: "\(session.theaterQCNoteCount)")
            manifestRow(label: "Export History Records", value: "\(session.exportRecordCount)")
            manifestRow(label: "Cue Translator Notes", value: "\(session.translatorNoteCount)")
        }
        .padding(Space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
    }

    private var excludedCard: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        return VStack(alignment: .leading, spacing: Space.xs) {
            Label("Strictly Excluded for Privacy & Portability", systemImage: "lock.shield")
                .font(.headline)
                .foregroundStyle(.secondary)
            Text("• app-private API keys and local server credentials")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("• Disposable Cache/ files, packet indexes, and Pre-Flight contact sheets")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("• Downloaded local ML models and source video/audio media files")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(Space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.cardHover, in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
    }

    private func manifestRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.callout.weight(.medium).monospacedDigit())
        }
    }

    private func presentSaveAndExport() {
        guard let job = model.fetchJob(uid: session.jobUID) else { return }
        let stem = SubtitleExporter.baseFilenameStem(forVideoPath: "", fallbackTitle: job.title)
        let panel = NSSavePanel()
        panel.title = "Export Complete Project Archive"
        panel.message = "Saves live cues, Show Preset, checkpoints, Theater QC notes, export history, and translator notes into one portable .stts file."
        panel.prompt = "Export"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.allowedContentTypes = [UTType(filenameExtension: ProjectArchiveEngine.pathExtension) ?? .data]
        panel.nameFieldStringValue = "\(stem).\(ProjectArchiveEngine.pathExtension)"
        guard panel.runModal() == .OK, var url = panel.url else { return }
        if url.pathExtension.lowercased() != ProjectArchiveEngine.pathExtension {
            url.appendPathExtension(ProjectArchiveEngine.pathExtension)
        }

        session.isExporting = true
        session.errorMessage = nil
        let includeSC = session.includeActiveSubCompare
        let run = model.activity("Export Project Archive", page: .captureQueue, jobUID: job.uid)
        _ = run.task {
            do {
                let manifest = try await model.exportProjectArchive(
                    for: job,
                    to: url,
                    includeActiveSubCompare: includeSC
                )
                model.projectArchiveNotice = ProjectArchiveNotice(
                    title: "Project Archive Exported",
                    message: "Saved \(url.lastPathComponent) (\(manifest.cueCount) cues, \(manifest.files.count) SHA-256 verified files).",
                    isError: false
                )
                dismiss()
            } catch {
                session.isExporting = false
                run.fail(error)
                session.errorMessage = error.localizedDescription
            }
        }
    }
}

// MARK: - 12-21c-2 Project Archive Restore Preview Sheet

struct ProjectArchiveRestoreSheetView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @Bindable var session: ProjectArchiveRestoreSession
    /// The window's undo manager, cleared after Replace Existing Project succeeds.
    let undoManager: UndoManager?
    @State private var showManifestDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: Space.md) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(session.importsWorkspace ? "Import Project" : "Restore Project Archive")
                        .font(.title3.weight(.semibold))
                    Text(session.archiveURL.lastPathComponent)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                if let preview = session.preview {
                    StatusBadge(
                        title: preview.integrityStatus.isVerified ? "SHA-256 Verified" : "Integrity Failed",
                        symbol: preview.integrityStatus.isVerified ? "checkmark.shield.fill" : "xmark.shield.fill",
                        tone: preview.integrityStatus.isVerified ? .ready : .error
                    )
                }
            }
            .padding(.horizontal, Space.xl)
            .padding(.vertical, Space.lg)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: Space.lg) {
                    if session.isInspecting {
                        HStack(spacing: Space.md) {
                            ProgressView()
                            Text("Verifying SHA-256 manifest digests…")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        .padding(Space.lg)
                    } else if let error = session.errorMessage {
                        InlineBanner(
                            symbol: "xmark.shield.fill",
                            title: "Archive Verification Failed",
                            detail: error,
                            tone: .error,
                            actionTitle: "Close",
                            actionHelp: "Close restore preview without modifying your library"
                        ) {
                            dismiss()
                        }
                    } else if let preview = session.preview {
                        previewSummaryCard(preview)

                        if session.importsWorkspace {
                            Text("Import episodes as new copies. Your current episodes, comparison and Show Presets stay in place. A Show Preset is added only when yours is missing or different.")
                        } else if preview.matchingProjectExists || preview.matchingPresetExists || preview.matchingSessionExists {
                            conflictPolicyCard(preview)
                        }

                        FullRowDisclosure(
                            "Manifest Files (\(preview.manifest.files.count))",
                            collapsedTitle: "Manifest Details · \(preview.manifest.files.count) verified files, schema v\(preview.manifest.schemaVersion)",
                            help: "Inspect every SHA-256 verified file contained in this project archive",
                            isExpanded: $showManifestDetails
                        ) {
                            VStack(alignment: .leading, spacing: Space.xs) {
                                ForEach(preview.manifest.files.prefix(20), id: \.relativePath) { file in
                                    HStack(spacing: Space.sm) {
                                        Text(file.relativePath)
                                            .font(.caption.monospaced())
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Spacer()
                                        Text(String(file.sha256Hex.prefix(12)))
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                if preview.manifest.files.count > 20 {
                                    Text("… and \(preview.manifest.files.count - 20) more verified files")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                .padding(Space.xl)
            }

            Divider()

            HStack(spacing: Space.md) {
                if session.isRestoring {
                    ProgressView()
                        .controlSize(.small)
                    Text("Restoring project files and database records…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") {
                    if session.isRestoring { session.task?.cancel() } else { dismiss() }
                }
                .keyboardShortcut(.escape, modifiers: [])
                .help("Cancel archive restore")

                Button(session.importsWorkspace ? "Import Project" : "Restore Project") {
                    runRestore()
                }
                .buttonStyle(.borderedProminent)
                .disabled(session.isInspecting || session.isRestoring || session.preview == nil || session.preview?.integrityStatus.isVerified == false)
                .help("Restore all verified cues, Show Preset, checkpoints, QC notes, export history, and translator notes")
                .accessibilityLabel(session.importsWorkspace ? "Import project" : "Restore project archive")
            }
            .padding(.horizontal, Space.xl)
            .padding(.vertical, Space.md)
        }
        .frame(width: LayoutMetric.sheetRegular, height: 520) // grid: ok modal sheet proportion
        .noInitialFocus()
        .onDisappear {
            session.task?.cancel()
            model.projectArchiveRestoreSession = nil
        }
    }

    private func previewSummaryCard(_ preview: ProjectArchivePreview) -> some View {
        let m = preview.manifest
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        return VStack(alignment: .leading, spacing: Space.sm) {
            HStack {
                Text(m.projectTitle)
                    .font(.headline)
                Spacer()
                if m.hasUnsnapshottedEdits {
                    StatusBadge(title: "Includes Unsnapshotted Edits", symbol: "pencil.circle.fill", tone: .info)
                }
            }
            row("Episodes", "\(m.resolvedEpisodeCount)")
            row("Cues", "\(m.cueCount)")
            if let workspace = preview.stateSnapshot.workspace {
                row("Show Presets", "\(workspace.showPresets.count)")
                ForEach(workspace.episodes.prefix(5), id: \.job.uid) { episode in
                    row(episode.job.title, "\(episode.cues.count) cues")
                }
            } else { row("Show Preset", m.showPresetName ?? "None") }
            row("Checkpoints", "\(m.checkpointCount)")
            row("Theater QC Notes", "\(m.theaterQCNoteCount)")
            row("Export History", "\(m.exportRecordCount)")
            row("Translator Notes", "\(m.translatorNoteCount)")
            row("Sub Compare Session", m.hasSubCompareSession ? "Included" : "Not Included")
            Text("Source media is not required to restore. If the original video is stored elsewhere, the Media Relink banner will let you reconnect it cleanly.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(Space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
    }

    private func conflictPolicyCard(_ preview: ProjectArchivePreview) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        return VStack(alignment: .leading, spacing: Space.sm) {
            Label("Existing Data Detected", systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
                .foregroundStyle(Surface.warning)
            if preview.matchingPresetExists {
                let count = preview.otherProjectsUsingPreset
                let usage = count == 1 ? "one other project" : "\(count) other projects"
                Text(count > 0
                    ? "Replace Existing Project also replaces the Show Preset and its assets shared with \(usage)."
                    : "Replace Existing Project also replaces the matching Show Preset and its assets.")
                    .font(.callout)
            }
            if preview.matchingSessionExists {
                Text("Replace Existing Project will also replace the matching Sub Compare session.")
                    .font(.callout)
            }
            AdaptiveOptionPicker(
                "Restore Policy",
                options: RestoreConflictPolicy.allCases,
                selection: $session.policy,
                help: "Choose whether to restore as a separate copy or atomically replace the matching project"
            ) { $0.title }
        }
        .padding(Space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(Surface.warning.opacity(0.6), lineWidth: 1))
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.callout.weight(.medium).monospacedDigit())
        }
    }

    private func runRestore() {
        session.isRestoring = true
        session.errorMessage = nil
        let url = session.archiveURL
        let policy = session.policy
        let run = model.activity("Restore Project Archive", page: .captureQueue)
        session.task = run.task {
            do {
                if session.importsWorkspace {
                    try await model.importProject(from: url, undoManager: undoManager)
                    model.projectArchiveNotice = .init(title: "Project Imported", message: url.lastPathComponent, isError: false)
                    dismiss()
                    return
                }
                let job = try await model.restoreProjectArchive(from: url, policy: policy, undoManager: undoManager)
                model.projectArchiveNotice = ProjectArchiveNotice(
                    title: "Project Archive Restored",
                    message: "Restored \(job?.title ?? url.lastPathComponent) with full integrity verification.",
                    isError: false
                )
                dismiss()
            } catch is CancellationError {
                dismiss()
            } catch {
                session.isRestoring = false
                run.fail(error)
                session.errorMessage = error.localizedDescription
            }
        }
    }
}
