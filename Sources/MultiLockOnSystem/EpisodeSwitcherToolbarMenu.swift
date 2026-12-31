import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct EpisodeSwitcherToolbarMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Query(sort: [SortDescriptor(\ExtractionJob.queueOrder), SortDescriptor(\ExtractionJob.createdAt)])
    private var jobs: [ExtractionJob]

    var body: some View {
        let index = jobs.firstIndex { $0.uid == model.selectedJobUID }
        let title = index.map { jobs[$0].title } ?? (jobs.isEmpty ? "No Episodes" : "Select Episode")
        Menu {
            Section("Project Episodes") {
                ForEach(jobs, id: \.uid) { job in
                    Button {
                        model.selectEpisode(uid: job.uid)
                    } label: {
                        let count = job.cueCount
                        let summary = "\(job.title) — \(count) \(count == 1 ? "cue" : "cues")"
                        if job.uid == model.selectedJobUID {
                            Label(summary, systemImage: "checkmark")
                        } else {
                            Text(summary)
                        }
                    }
                }
            }
            if jobs.count > 1 {
                Button("Previous Episode") { model.switchToPreviousEpisode() }
                Button("Next Episode") { model.switchToNextEpisode() }
            }
            Divider()
            Button("Add Video to Project…") { model.addProjectMedia(folder: false, undoManager: undoManager) }
            Button("Add Folder to Project…") { model.addProjectMedia(folder: true, undoManager: undoManager) }
            Button("Import Subtitles as Episode…") {
                model.requestImportSubtitlesPanel(undoManager: undoManager, asEpisode: true)
            }
            Button("Import Project (.stts)…") { model.requestImportProject(undoManager: undoManager) }
        } label: {
            HStack(spacing: Space.xs) {
                Image(systemName: "film.stack")
                Text(title).lineLimit(1).truncationMode(.middle)
                if let index, jobs.count > 1 {
                    Text("\(index + 1)/\(jobs.count)").monospacedDigit().foregroundStyle(.secondary).fixedSize()
                }
            }
            .frame(maxWidth: Space.section * 5)
        }
        .fixedSize(horizontal: false, vertical: true)
        .help("Switch episodes or add to this project")
        .accessibilityLabel("Project Episodes")
        .accessibilityValue(title)
        .onChange(of: jobs.count, initial: true) { MenuState.shared.updateEpisodeCount(jobs.count) }
    }
}

extension AppModel {
    func addProjectMedia(folder: Bool, undoManager: UndoManager?) {
        let panel = NSOpenPanel()
        panel.title = folder ? "Add Folder to Project" : "Add Video to Project"
        panel.canChooseDirectories = folder
        panel.canChooseFiles = !folder
        panel.allowsMultipleSelection = !folder
        if !folder {
            panel.allowedContentTypes = BatchFolderScanner.videoExtensions.compactMap { UTType(filenameExtension: $0) }
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if folder {
            pendingFolderInitialScan = nil
            pendingFolderImportURL = url
        } else {
            let files = panel.urls
            smartDropTask?.cancel()
            smartDropTask = Task {
                let added = await importVideos(urls: files, undoManager: undoManager)
                if let uid = added.last { selectEpisode(uid: uid) }
            }
        }
    }
}

struct WorkspaceProjectAlerts: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    func body(content: Content) -> some View {
        let state = model.presentation
        content
            .alert("Save changes to “\(model.activeProjectName)”?", isPresented: Binding(
                get: { state.projectTransition != nil },
                set: { if !$0 { state.projectTransition = nil } }
            ), presenting: state.projectTransition) { action in
                Button("Save Project…") {
                    model.continueProjectTransition(action, save: true, undoManager: undoManager)
                }
                .keyboardShortcut(.defaultAction)
                Button(action.discardTitle, role: .destructive) {
                    model.continueProjectTransition(action, save: false, undoManager: undoManager)
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text(model.hasProjectFile
                    ? "Changes since the last save will be lost. Continuing also clears AI Drafts and Timing Fixer."
                    : "These episodes aren’t in a project file. Continuing removes them with their notes and checkpoints, and clears Sub Compare, AI Drafts and Timing Fixer.")
            }
            .alert("Keep your current Show Presets?", isPresented: Binding(
                get: { state.projectPresetConflict != nil },
                set: { if !$0 { state.projectPresetConflict = nil } }
            ), presenting: state.projectPresetConflict) { request in
                Button("Keep Current Show Presets") {
                    model.resolveProjectPresetConflict(request, presets: .keepCurrent, undoManager: undoManager)
                }
                .keyboardShortcut(.defaultAction)
                Button("Replace With Project’s Show Presets", role: .destructive) {
                    model.resolveProjectPresetConflict(request, presets: .useProject, undoManager: undoManager)
                }
                Button("Cancel", role: .cancel) {}
            } message: { request in
                Text("\(request.conflict.localizedDescription) Replacing also replaces their glossary, Translation Memory, Character Sheet and images, and can’t be undone.")
            }
            .alert("Project File", isPresented: Binding(
                get: { state.projectError != nil },
                set: { if !$0 { state.projectError = nil } }
            ), presenting: state.projectError) { _ in
                Button("OK", role: .cancel) {}
            } message: { Text($0) }
    }
}
