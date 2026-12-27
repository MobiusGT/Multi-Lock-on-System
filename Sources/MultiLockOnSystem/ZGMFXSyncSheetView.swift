import AppKit
import MultiLockOnSystemKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - State

/// Result of the last `.zgmfx` export or apply, shown as a banner in Capture & Queue.
struct ZGMFXNotice: Equatable {
    let message: String
    let isError: Bool
}

/// One `.zgmfx` import: the off-main inspection result the sync sheet reviews before applying.
@Observable
final class ZGMFXImportSession: Identifiable {
    enum Phase {
        case inspecting
        case ready(ZGMFXBundle, ZGMFXSyncMode)
        case unsupportedSchema(Int)
        case failed(String)
    }

    let id = UUID()
    let sourceURL: URL
    let jobUID: UUID
    let jobTitle: String
    let jobHadPreset: Bool
    let jobPresetName: String
    var phase: Phase = .inspecting
    var isApplying = false
    var applyError: String?
    @ObservationIgnored var task: Task<Void, Never>?

    init(sourceURL: URL, job: ExtractionJob) {
        self.sourceURL = sourceURL
        jobUID = job.uid
        jobTitle = job.title
        jobHadPreset = job.presetUID != nil
        jobPresetName = job.presetName
    }
}

// MARK: - Panels

/// File menu and Capture & Queue entry points for `.zgmfx` export and import.
enum ZGMFXBundlePanels {
    static func targetJob(_ model: AppModel) -> ExtractionJob? {
        model.selectedJobUID.flatMap { model.fetchJob(uid: $0) }
    }

    static func presentExport(model: AppModel) {
        guard let job = targetJob(model), !model.isExportingZGMFX else { return }
        let panel = NSSavePanel()
        panel.title = "Export .zgmfx Project Bundle"
        panel.message = "Saves this episode's cues, chapters, karaoke state, show preset, glossary, OP/ED templates and theme signatures."
        panel.prompt = "Export"
        panel.allowedContentTypes = [.zgmfxBundle]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = "\(fileStem(job.title)).\(ZGMFXBundle.pathExtension)"
        guard panel.runModal() == .OK, var url = panel.url else { return }
        if url.pathExtension.lowercased() != ZGMFXBundle.pathExtension {
            url.appendPathExtension(ZGMFXBundle.pathExtension)
        }

        model.zgmfxNotice = nil
        model.isExportingZGMFX = true
        let run = model.activity("Export Project Bundle", page: .captureQueue, jobUID: job.uid)
        _ = run.task {
            defer { model.isExportingZGMFX = false }
            do {
                try await model.exportZGMFXBundle(for: job, to: url)
                model.zgmfxNotice = ZGMFXNotice(message: "Exported \(url.lastPathComponent).", isError: false)
            } catch is CancellationError {
                return
            } catch {
                run.fail(error)
                model.zgmfxNotice = ZGMFXNotice(message: "Couldn't export the .zgmfx bundle. \(describe(error))", isError: true)
            }
        }
    }

    static func presentImport(model: AppModel) {
        guard let job = targetJob(model), model.zgmfxImportSession == nil else { return }
        let panel = NSOpenPanel()
        panel.title = "Import .zgmfx Project Bundle"
        panel.message = "Choose a .zgmfx bundle to review against \(job.title)."
        panel.prompt = "Inspect"
        panel.allowedContentTypes = [.zgmfxBundle]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let session = ZGMFXImportSession(sourceURL: url, job: job)
        model.zgmfxNotice = nil
        model.zgmfxImportSession = session
        session.task = Task { [weak session] in
            do {
                let (bundle, mode) = try await model.inspectZGMFXBundle(at: url, for: job)
                session?.phase = .ready(bundle, mode)
            } catch is CancellationError {
                return
            } catch let ZGMFXBundle.BundleError.unsupportedSchema(version) {
                session?.phase = .unsupportedSchema(version)
            } catch {
                session?.phase = .failed(describe(error))
            }
        }
    }

    static func describe(_ error: any Error) -> String {
        guard let bundleError = error as? ZGMFXBundle.BundleError else { return error.localizedDescription }
        return switch bundleError {
        case .invalidDestination: "Choose a destination ending in .zgmfx."
        case .destinationNotBundle: "Something that isn't a .zgmfx bundle already exists at that location."
        case .notABundle: "That item isn't a .zgmfx bundle."
        case .missingManifest: "The bundle is missing its manifest."
        case .unsupportedSchema(let version): "The bundle uses schema v\(version), which this version can't read."
        case .unsafePath(let path): "The bundle contains an unsafe path (\(path))."
        case .duplicateFilename(let name): "The bundle contains \(name) twice."
        case .oversized(let name): "\(name) is larger than 64 MB."
        case .tooManyEntries(let folder): "The bundle's \(folder) folder has too many files."
        }
    }

    private static func fileStem(_ title: String) -> String {
        let stem = (title as NSString).deletingPathExtension
            .components(separatedBy: CharacterSet(charactersIn: "/:"))
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stem.isEmpty ? "Episode" : stem
    }
}

// MARK: - Sync Sheet

/// Reviews an inspected `.zgmfx` bundle: detected sync mode, plain-English effect and bundle contents.
struct ZGMFXSyncSheetView: View {
    @Environment(AppModel.self) private var model
    let session: ZGMFXImportSession
    let undoManager: UndoManager?

    private var applicable: (ZGMFXBundle, ZGMFXSyncMode)? {
        guard case .ready(let bundle, let mode) = session.phase, mode != .incompatible else { return nil }
        return (bundle, mode)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            header
            content
            if let error = session.applyError {
                messageRow(error, symbol: "exclamationmark.triangle.fill", tone: .error)
            }
            footer
        }
        .padding(Space.xl)
        .frame(width: LayoutMetric.sheetRegular)
        .gridArea("zgmfx-sheet")
        .noInitialFocus()
        .interactiveDismissDisabled(session.isApplying)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Image(systemName: "shippingbox")
                .font(.headline)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Import .zgmfx Project Bundle")
                    .font(.headline)
                Text(session.sourceURL.lastPathComponent)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(session.sourceURL.path)
            }
            Spacer(minLength: Space.sm)
            modeBadge
        }
        .gridProbe("zgmfx-header", area: "zgmfx-sheet")
    }

    @ViewBuilder
    private var modeBadge: some View {
        switch session.phase {
        case .ready(_, let mode):
            StatusBadge(title: mode.title, symbol: mode.symbol, tone: mode.tone)
                .help("Detected sync mode for \(session.jobTitle)")
        case .unsupportedSchema:
            StatusBadge(title: ZGMFXSyncMode.incompatible.title, symbol: ZGMFXSyncMode.incompatible.symbol, tone: .error)
                .help("This bundle can't be applied")
        case .inspecting, .failed:
            EmptyView()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch session.phase {
        case .inspecting:
            HStack(spacing: Space.sm) {
                ProgressView()
                    .controlSize(.small)
                Text("Inspecting the bundle and fingerprinting this episode's media…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        case .failed(let message):
            messageRow("Couldn't read the bundle. \(message)", symbol: "exclamationmark.triangle.fill", tone: .error)
        case .unsupportedSchema(let version):
            summary("This bundle uses schema v\(version), but this version of \(AppConstants.displayName) reads up to v\(ZGMFXManifest.currentSchemaVersion). Update the app to import it.")
        case .ready(let bundle, let mode):
            summary(summaryText(bundle: bundle, mode: mode))
            metadata(bundle)
        }
    }

    private func summary(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func summaryText(bundle: ZGMFXBundle, mode: ZGMFXSyncMode) -> String {
        switch mode {
        case .sameEpisodeFullImport:
            return "Same episode. Replaces this job's cues, chapters, karaoke state, show preset, glossary, OP/ED templates and theme signatures with the bundle's copy. ⌘Z restores the previous cues."
        case .seasonCarryover:
            let assign = session.jobHadPreset
                ? ""
                : " This job has no show preset yet, so it gets \(bundle.preset?.name ?? "the bundle's show preset")."
            let typography = bundle.preset?.assStyleProfile == nil ? "" : " Adopts the show's ASS typography (⌘Z to undo)."
            return "Another episode of the same show. Merges missing glossary terms, custom honorifics, OP/ED templates and theme signatures into the show preset.\(typography) This episode's cues stay as they are.\(assign)"
        case .incompatible:
            if bundle.manifest.showID == nil {
                return "This bundle has no show ID and doesn't match this episode's media, so it can't be applied to \(session.jobTitle)."
            }
            let incoming = bundle.preset?.name ?? "another show"
            let local = session.jobPresetName.isEmpty ? "this job's show" : session.jobPresetName
            return "This bundle belongs to \(incoming), a different show from \(local). Assign the matching show preset to import its glossary and templates."
        }
    }

    private func metadata(_ bundle: ZGMFXBundle) -> some View {
        let manifest = bundle.manifest
        let glossary = bundle.preset?.glossaryEntries.count ?? 0
        let honorifics = bundle.preset?.customHonorifics.count ?? 0
        let showName = bundle.preset?.name ?? "No show preset"
        let showID = manifest.showID.map { " · \(shortID($0))" } ?? ""
        let chapters = bundle.cueSheet.chapters.count

        return SectionCard {
            Grid(alignment: .leading, horizontalSpacing: Space.lg, verticalSpacing: Space.xs) {
                metadataRow("Show", "\(showName)\(showID)")
                metadataRow("Episode", shortID(manifest.episodeID))
                metadataRow("Applies To", session.jobTitle)
                metadataRow("Cues", "\(count(bundle.cueSheet.cues.count, "cue")) · \(count(chapters, "chapter"))")
                metadataRow("Karaoke", bundle.karaoke == nil ? "None" : "Included")
                metadataRow("Glossary", "\(count(glossary, "term")) · \(count(honorifics, "custom honorific"))")
                metadataRow("Characters", characterSheetSummary(bundle.preset?.effectiveCharacterSheet))
                metadataRow("OP/ED", "\(count(bundle.templates.count, "template")) · \(count(bundle.signatures.count, "theme signature"))")
                metadataRow("Typography", typographySummary(bundle.preset?.assStyleProfile))
                metadataRow("Saved By", "v\(manifest.appVersion) · \(manifest.updatedAt.formatted(date: .abbreviated, time: .shortened))")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .gridProbe("zgmfx-metadata", area: "zgmfx-sheet")
    }

    private func typographySummary(_ profile: ShowPresetASSStyleProfile?) -> String {
        guard let profile else { return "Built-in styles" }
        let base = profile.starterPreset.map { profile.matchesStarterPreset ? $0.title : "\($0.title) (edited)" } ?? "Custom"
        return "\(base) · \(profile.defaultStyle.sanitizedFontName)"
    }

    private func characterSheetSummary(_ sheet: ShowCharacterSheet?) -> String {
        guard let sheet, !sheet.isEmpty else { return "None" }
        let voices = sheet.confirmedVoiceProfileCount
        let rels = sheet.relationships.count
        var parts = [count(sheet.characters.count, "character")]
        if voices > 0 { parts.append(count(voices, "voice profile")) }
        if rels > 0 { parts.append(count(rels, "relationship")) }
        return parts.joined(separator: " · ")
    }

    private func metadataRow(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.trailing)
            Text(value)
                .lineLimit(1)
                .truncationMode(.middle)
                .monospacedDigit()
                .textSelection(.enabled)
        }
        .font(.callout)
    }

    private func messageRow(_ text: String, symbol: String, tone: StatusTone) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Image(systemName: symbol)
                .foregroundStyle(tone.foreground)
                .accessibilityHidden(true)
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .background(tone.fill, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        HStack(spacing: Space.sm) {
            if session.isApplying {
                ProgressView()
                    .controlSize(.small)
                Text("Applying…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel", action: cancel)
                .keyboardShortcut(.cancelAction)
                .disabled(session.isApplying)
                .help("Close without changing this job (Esc)")
            Button("Apply", action: apply)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(applicable == nil || session.isApplying)
                .help(applicable == nil
                    ? "This bundle can't be applied to \(session.jobTitle)"
                    : "Apply the bundle to \(session.jobTitle) (Return)")
        }
        .gridProbe("zgmfx-footer", area: "zgmfx-sheet")
    }

    private func cancel() {
        session.task?.cancel()
        model.zgmfxImportSession = nil
    }

    private func apply() {
        guard let (bundle, mode) = applicable, let job = model.fetchJob(uid: session.jobUID) else { return }
        let session = session
        session.isApplying = true
        session.applyError = nil
        let run = model.activity("Import Project Bundle", page: .captureQueue, jobUID: job.uid)
        session.task = run.task {
            do {
                try await model.applyZGMFXBundle(bundle, mode: mode, to: job, undoManager: undoManager)
                model.invalidateExportContext()
                model.zgmfxNotice = ZGMFXNotice(
                    message: mode == .sameEpisodeFullImport
                        ? "Imported \(session.sourceURL.lastPathComponent) into \(session.jobTitle). ⌘Z restores the previous cues."
                        : "Carried over \(session.sourceURL.lastPathComponent) into the show preset.",
                    isError: false
                )
                model.zgmfxImportSession = nil
            } catch is CancellationError {
                session.isApplying = false
            } catch {
                session.isApplying = false
                run.fail(error)
                session.applyError = "Couldn't apply the bundle. \(ZGMFXBundlePanels.describe(error))"
            }
        }
    }

    private func shortID(_ uuid: UUID) -> String {
        String(uuid.uuidString.prefix(8))
    }

    private func count(_ value: Int, _ noun: String) -> String {
        "\(value) \(noun)\(value == 1 ? "" : "s")"
    }
}

// MARK: - Sync Mode Presentation

extension ZGMFXSyncMode {
    var title: String {
        switch self {
        case .sameEpisodeFullImport: "Same Episode (Full Import)"
        case .seasonCarryover: "Season Carryover"
        case .incompatible: "Incompatible"
        }
    }

    var symbol: String {
        switch self {
        case .sameEpisodeFullImport: "arrow.triangle.2.circlepath"
        case .seasonCarryover: "rectangle.stack.badge.plus"
        case .incompatible: "xmark.octagon"
        }
    }

    var tone: StatusTone {
        switch self {
        case .sameEpisodeFullImport: .info
        case .seasonCarryover: .ready
        case .incompatible: .error
        }
    }
}
