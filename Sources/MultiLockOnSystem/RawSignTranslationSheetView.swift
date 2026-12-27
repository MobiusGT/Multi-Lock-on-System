import AppKit
import MultiLockOnSystemKit
import SwiftUI

// MARK: - 12-20b-2 Opt-In Raw Japanese Sign OCR & Translation UI

/// Quiet opt-in toolbar trigger mounted in `Flagged Review` (`⌘3`) and `Sub Compare` (`⌘6`).
struct RawSignTranslateToolbarButton: View {
    let isDisabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Translate Raw JP Signs…", systemImage: "character.textbox")
        }
        .disabled(isDisabled)
        .accessibilityLabel("Translate Raw Japanese Signs")
        .help("Opt-in: OCR and translate raw Japanese signs into positioned \\an5\\pos ASS cues with preview and atomic ⌘Z undo")
    }
}

/// Opt-in Raw Japanese Sign OCR & Translation review sheet (`640 pt`+ wide, 4 pt grid, `.noInitialFocus()`).
struct RawSignTranslationSheetView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Environment(\.dismiss) private var dismiss

    let request: RawSignTranslationRequest

    private struct SignEyedropperSession: Identifiable {
        let id = UUID()
        let draftID: UUID
        let isPrimary: Bool
        let pickerRequest: VideoFrameColorPickerRequest
    }

    private static let targetLanguageOptions: [String] = [
        "English",
        "Spanish",
        "French",
        "German",
        "Portuguese",
    ]

    @State private var candidateCrops: [WorkerRawSignCropInput] = []
    @State private var drafts: [RawSignDraft] = []
    @State private var targetLanguage: String = "English"
    @State private var isRunning: Bool = false
    @State private var progressFraction: Double = 0
    @State private var progressMessage: String = ""
    @State private var errorMessage: String? = nil
    @State private var statusBanner: String? = nil
    @State private var deduplicatedCount: Int = 0
    @State private var captureTask: Task<Void, Never>?
    @State private var runTask: Task<Void, Never>? = nil

    @State private var isCaptureSectionExpanded: Bool = false
    @State private var manualStartMs: Int = 0
    @State private var manualEndMs: Int = 3_000
    @State private var isCapturingCrop: Bool = false
    @State private var eyedropperSession: SignEyedropperSession? = nil

    private var selectedApplicableDrafts: [RawSignDraft] {
        drafts.filter { $0.isIncluded && $0.hasApplicableText }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            headerSection
            controlBar

            if request.videoURL != nil {
                manualCaptureDisclosure
            }

            if isRunning {
                progressSection
            }

            if let errorMessage, !errorMessage.isEmpty {
                InlineBanner(
                    symbol: "exclamationmark.triangle.fill",
                    title: "Raw Sign OCR Issue",
                    detail: errorMessage,
                    tone: .error,
                    actionTitle: "Dismiss",
                    actionHelp: "Dismiss this error message"
                ) {
                    self.errorMessage = nil
                }
            } else if let statusBanner, !statusBanner.isEmpty {
                InlineBanner(
                    symbol: "checkmark.circle.fill",
                    title: "Sign OCR Complete",
                    detail: statusBanner,
                    tone: .ready,
                    actionTitle: "Dismiss",
                    actionHelp: "Dismiss status notice"
                ) {
                    self.statusBanner = nil
                }
            }

            reviewBody
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
            footerBar
        }
        .padding(Space.margin)
        .frame(minWidth: 720, idealWidth: 800, minHeight: 540, idealHeight: 620) // grid: ok multi-column review sheet
        .noInitialFocus()
        .onAppear {
            candidateCrops = model.collectExistingRawSignCrops(for: request.scope)
            manualStartMs = max(0, request.initialPlayheadMs)
            manualEndMs = max(manualStartMs + 2_500, manualStartMs + 3_000)
            if candidateCrops.isEmpty && request.videoURL != nil {
                isCaptureSectionExpanded = true
            }
        }
        .onDisappear {
            stopRun()
        }
        .sheet(item: $eyedropperSession) { session in
            VideoFrameColorPickerSheet(request: session.pickerRequest) { sampled in
                applySampledSignColor(sampled, draftID: session.draftID, isPrimary: session.isPrimary)
            }
            .sheetCanvas()
        }
    }

    // MARK: - Header & Controls

    private var headerSection: some View {
        HStack(alignment: .top, spacing: Space.sm) {
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.xs) {
                    Text("Translate Raw Japanese Signs")
                        .font(.headline)
                    InfoPopoverButton(
                        title: "Opt-In Raw Japanese Sign Translation",
                        message: "Strictly manual opt-in: sends only validated sign crops to your configured Vision OCR engine, maps each sign's bounding box to clean \\an5\\pos(x,y) coordinates in PlayRes \(request.playResX)×\(request.playResY), and inserts approved cues as Typeset signs in one atomic ⌘Z step.\n\nNo spoken dialogue cues are modified, and Signs & Songs / Signs Only tracks include applied signs automatically."
                    )
                }
                Text("\(request.episodeTitle) · \(request.workspaceTitle) · PlayRes \(request.playResX)×\(request.playResY)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: Space.sm)
            StatusBadge(
                title: "\(candidateCrops.count) \(candidateCrops.count == 1 ? "sign crop" : "sign crops")",
                symbol: "viewfinder",
                tone: candidateCrops.isEmpty ? .neutral : .info
            )
        }
    }

    private var controlBar: some View {
        HStack(spacing: Space.sm) {
            Text("Target")
                .font(.caption)
                .foregroundStyle(.secondary)

            AdaptiveOptionPicker(
                "Target Language",
                options: Self.targetLanguageOptions,
                selection: $targetLanguage,
                help: "Target translation language for raw Japanese sign crops"
            ) { $0 }
            .labelsHidden()
            .frame(width: 120)
            .disabled(isRunning)

            StatusBadge(
                title: model.engines.configuration.stage2Engine.title,
                symbol: "cpu",
                tone: .neutral
            )
            .help("Reuses your configured Stage 2 Vision OCR engine with zero extra Python dependencies")

            Spacer(minLength: Space.sm)

            if isRunning {
                Button("Stop", systemImage: "stop.fill", role: .destructive) {
                    stopRun()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Cancel raw Japanese sign OCR immediately")
            } else {
                Button("OCR & Translate Signs", systemImage: "sparkles") {
                    startRun()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(candidateCrops.isEmpty)
                .help(
                    candidateCrops.isEmpty
                        ? "Capture a sign frame below or run Stage 1 Typeset Sweep first"
                        : "Run opt-in Japanese sign OCR & translation on \(candidateCrops.count) sign crops"
                )
            }
        }
    }

    private var manualCaptureDisclosure: some View {
        SectionCard {
            FullRowDisclosure(
                "Capture Sign Frame From Video",
                collapsedTitle: "Capture Additional Sign Frame From Video (\(SubtitleCue.formatMs(manualStartMs)) → \(SubtitleCue.formatMs(manualEndMs)))",
                help: "Capture a frame crop at a chosen time span so you can OCR & translate a sign even without a prior Typeset Sweep detection",
                isExpanded: $isCaptureSectionExpanded
            ) {
                HStack(spacing: Space.md) {
                    HStack(spacing: Space.xs) {
                        Text("Start (ms)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("Start ms", value: $manualStartMs, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 96)
                            .monospacedDigit()
                            .accessibilityLabel("Sign start time in milliseconds")
                    }

                    HStack(spacing: Space.xs) {
                        Text("End (ms)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("End ms", value: $manualEndMs, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 96)
                            .monospacedDigit()
                            .accessibilityLabel("Sign end time in milliseconds")
                    }

                    Spacer(minLength: Space.sm)

                    Button {
                        captureManualSignCrop()
                    } label: {
                        if isCapturingCrop {
                            HStack(spacing: Space.xs) {
                                ProgressView().controlSize(.small)
                                Text("Capturing…")
                            }
                        } else {
                            Label("Add Sign Crop", systemImage: "camera.viewfinder")
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isCapturingCrop || isRunning || request.videoURL == nil)
                    .help("Extract a confined PNG frame crop at the midpoint of the selected time range")
                }
            }
        }
    }

    private var progressSection: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            ProgressView(value: min(1.0, max(0.0, progressFraction)))
                .progressViewStyle(.linear)
            Text(progressMessage.isEmpty ? "Reading raw Japanese signs…" : progressMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Review List

    @ViewBuilder
    private var reviewBody: some View {
        if drafts.isEmpty {
            VStack(spacing: Space.sm) {
                Image(systemName: "character.textbox")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(
                    candidateCrops.isEmpty
                        ? "No Sign Crops Queued Yet"
                        : "Ready to OCR \(candidateCrops.count) Sign \(candidateCrops.count == 1 ? "Crop" : "Crops")"
                )
                .font(.headline)
                Text(
                    candidateCrops.isEmpty
                        ? "Use “Capture Sign Frame From Video” above or run Stage 1 with Typeset Sweep enabled to gather raw Japanese sign crops."
                        : "Click “OCR & Translate Signs” to preview Japanese text, editable translations, \\an5\\pos coordinates, and optional eyedropper colors before applying."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 480)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(Space.lg)
            .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .strokeBorder(Surface.hairline, lineWidth: 1)
            )
        } else {
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.sm) {
                    Text("\(drafts.count) detected · \(selectedApplicableDrafts.count) selected to insert")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    if deduplicatedCount > 0 {
                        StatusBadge(
                            title: "\(deduplicatedCount) duplicate merged",
                            symbol: "square.stack",
                            tone: .neutral
                        )
                    }
                    Spacer(minLength: Space.sm)
                    Button("Select All") {
                        for idx in drafts.indices where drafts[idx].hasApplicableText {
                            drafts[idx].isIncluded = true
                        }
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .help("Include all translated signs")

                    Button("Select None") {
                        for idx in drafts.indices {
                            drafts[idx].isIncluded = false
                        }
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .help("Deselect all signs")
                }

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Space.sm) {
                        ForEach($drafts) { $draft in
                            RawSignDraftRowView(
                                draft: $draft,
                                canPickColorFromVideo: request.videoURL != nil,
                                onPickPrimaryColor: {
                                    openEyedropper(for: draft, isPrimary: true)
                                },
                                onPickOutlineColor: {
                                    openEyedropper(for: draft, isPrimary: false)
                                }
                            )
                        }
                    }
                    .padding(Space.xs)
                }
            }
        }
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: Space.sm) {
            Text("Applied signs become Typeset cues in the Signs & Songs and Signs Only tracks.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: Space.sm)

            Button("Cancel") {
                stopRun()
                dismiss()
            }
            .keyboardShortcut(.cancelAction)

            Button("Apply Selected Signs (⌘Z)") {
                applySelected()
            }
            .buttonStyle(.borderedProminent)
            .disabled(isRunning || selectedApplicableDrafts.isEmpty)
            .keyboardShortcut(.defaultAction)
            .help("Insert \(selectedApplicableDrafts.count) positioned \\an5\\pos sign cues in one atomic ⌘Z undo step")
        }
    }

    // MARK: - Actions

    private func startRun() {
        guard !isRunning, !candidateCrops.isEmpty else { return }
        errorMessage = nil
        statusBanner = nil
        isRunning = true
        progressFraction = 0.05
        progressMessage = "Staging \(candidateCrops.count) sign crops…"
        let crops = candidateCrops
        let lang = targetLanguage

        runTask?.cancel()
        let uid: UUID? = switch request.scope {
        case .job(let id): id
        case .subCompare(_, let linked): linked
        }
        let run = model.activity("Sign Translation", page: model.sidebar ?? .captureQueue, jobUID: uid, step: progressMessage)
        model.rawSignProcessBox = run.workerBox()
        runTask = run.task {
            do {
                let outcome = try await model.runRawSignTranslation(
                    request: request,
                    crops: crops,
                    targetLanguage: lang
                ) { fraction, message in
                    progressFraction = fraction
                    progressMessage = message
                    run.report(message, fraction: fraction)
                }
                guard !Task.isCancelled else { return }
                drafts = outcome.drafts
                deduplicatedCount = outcome.deduplicatedCount
                let readyCount = outcome.drafts.filter { $0.isIncluded && $0.hasApplicableText }.count
                statusBanner = "Read \(outcome.drafts.count) signs via \(outcome.provider) (\(readyCount) ready to apply)."
                isRunning = false
            } catch is CancellationError {
                isRunning = false
                progressMessage = "Cancelled."
            } catch {
                run.fail(error)
                isRunning = false
                errorMessage = error.localizedDescription
            }
        }
    }

    private func stopRun() {
        runTask?.cancel()
        captureTask?.cancel()
        captureTask = nil
        isCapturingCrop = false
        runTask = nil
        model.cancelRawSignTranslation()
        isRunning = false
    }

    private func captureManualSignCrop() {
        guard let videoURL = request.videoURL, !isCapturingCrop else { return }
        isCapturingCrop = true
        errorMessage = nil
        let start = max(0, manualStartMs)
        let end = max(start + 500, manualEndMs)

        captureTask = Task {
            do {
                let captured = try await model.captureRawSignFrameCrop(
                    scope: request.scope,
                    videoURL: videoURL,
                    startMs: start,
                    endMs: end
                )
                guard !Task.isCancelled else { return }
                candidateCrops.append(captured)
                isCapturingCrop = false
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                isCapturingCrop = false
                errorMessage = "Couldn’t capture sign frame: \(error.localizedDescription)"
            }
        }
    }

    private func openEyedropper(for draft: RawSignDraft, isPrimary: Bool) {
        guard let videoURL = request.videoURL else { return }
        let midpoint = draft.startMs + max(0, draft.endMs - draft.startMs) / 2
        eyedropperSession = SignEyedropperSession(
            draftID: draft.id,
            isPrimary: isPrimary,
            pickerRequest: VideoFrameColorPickerRequest(
                title: request.episodeTitle,
                roleLabel: isPrimary ? "Sign Primary Color" : "Sign Outline Color",
                videoURL: videoURL,
                initialTimestampMs: midpoint,
                durationMs: request.videoDurationMs
            )
        )
    }

    private func applySampledSignColor(_ sampled: SampledSubtitleColor, draftID: UUID, isPrimary: Bool) {
        guard let idx = drafts.firstIndex(where: { $0.id == draftID }) else { return }
        if isPrimary {
            drafts[idx].colorStyling.primaryColorHex = sampled.srgbHex
        } else {
            drafts[idx].colorStyling.outlineColorHex = sampled.srgbHex
        }
    }

    private func applySelected() {
        let plan = RawSignTranslationEngine.buildApplyPlan(
            from: drafts,
            playResX: request.playResX,
            playResY: request.playResY
        )
        guard !plan.isEmpty else { return }
        _ = model.applyRawSignPlan(plan, scope: request.scope, undoManager: undoManager)
        dismiss()
    }
}

// MARK: - Review Row

private struct RawSignDraftRowView: View {
    @Binding var draft: RawSignDraft
    let canPickColorFromVideo: Bool
    let onPickPrimaryColor: () -> Void
    let onPickOutlineColor: () -> Void

    private var thumbnailImage: NSImage? {
        guard let path = draft.cropPath, !path.isEmpty else { return nil }
        let url = URL(fileURLWithPath: path)
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isSymbolicLink != true,
              values.isRegularFile == true,
              let size = values.fileSize,
              size > 0,
              size <= 12 * 1024 * 1024,
              let data = try? Data(contentsOf: url)
        else { return nil }
        return NSImage(data: data)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)

        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(alignment: .top, spacing: Space.sm) {
                Toggle("Include sign", isOn: $draft.isIncluded)
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .disabled(!draft.hasApplicableText)
                    .accessibilityLabel("Include sign \(draft.signID)")
                    .help("Include this translated sign in the atomic apply batch")

                if let image = thumbnailImage {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 96, height: 52)
                        .background(Surface.videoCanvas)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                                .strokeBorder(Surface.hairline, lineWidth: 1)
                        )
                        .accessibilityLabel("Sign crop thumbnail")
                }

                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack(spacing: Space.xs) {
                        Text("\(SubtitleCue.formatMs(draft.startMs)) → \(SubtitleCue.formatMs(draft.endMs))")
                            .font(.caption.monospacedDigit().weight(.medium))
                            .foregroundStyle(.secondary)

                        StatusBadge(
                            title: draft.suggestedKind.title,
                            symbol: "tag",
                            tone: .info
                        )

                        StatusBadge(
                            title: "\(Int((draft.confidence * 100).rounded()))%",
                            symbol: "checkmark.seal",
                            tone: draft.confidence >= 0.85 ? .ready : .warning
                        )

                        if let skipped = draft.skippedReason, !skipped.isEmpty {
                            StatusBadge(
                                title: skipped,
                                symbol: "exclamationmark.triangle.fill",
                                tone: .warning
                            )
                        }

                        Spacer(minLength: 0)
                    }

                    if !draft.sourceJapanese.isEmpty {
                        Text(draft.sourceJapanese)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .lineLimit(2)
                    }

                    TextField("Translated sign text…", text: $draft.translatedText)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Translated sign text for \(draft.signID)")
                        .help("Edit translated sign text (newlines convert to \\N; stray braces are escaped safely)")
                }
            }

            HStack(spacing: Space.md) {
                HStack(spacing: Space.xs) {
                    Text("\\an5\\pos")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)

                    Stepper(value: $draft.position.x, in: 0...draft.position.playResX, step: 8) {
                        Text("X \(draft.position.x)")
                            .font(.caption.monospacedDigit())
                    }
                    .controlSize(.small)
                    .help("Horizontal PlayResX coordinate (0…\(draft.position.playResX))")

                    Stepper(value: $draft.position.y, in: 0...draft.position.playResY, step: 8) {
                        Text("Y \(draft.position.y)")
                            .font(.caption.monospacedDigit())
                    }
                    .controlSize(.small)
                    .help("Vertical PlayResY coordinate (0…\(draft.position.playResY))")
                }

                Divider().frame(height: 16)

                HStack(spacing: Space.xs) {
                    Text("Fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let primary = draft.colorStyling.primaryColor {
                        RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                            .fill(Color(cgColor: primary.cgColor))
                            .frame(width: Space.lg, height: Space.lg)
                            .overlay(
                                RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                                    .strokeBorder(Surface.hairline, lineWidth: 1)
                            )
                            .help("Sign fill color \(primary.assHex)")
                    }
                    PickFromVideoFrameButton(
                        roleLabel: "Sign Primary",
                        isDisabled: !canPickColorFromVideo,
                        disabledReason: "Attach the episode video to sample sign fill colors from this frame",
                        action: onPickPrimaryColor
                    )
                    if draft.colorStyling.primaryColorHex != nil {
                        Button {
                            draft.colorStyling.primaryColorHex = nil
                        } label: {
                            Image(systemName: "xmark.circle")
                        }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                        .accessibilityLabel("Clear sign fill color")
                        .help("Reset sign fill color to Typeset style default")
                    }
                }

                HStack(spacing: Space.xs) {
                    Text("Outline")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let outline = draft.colorStyling.outlineColor {
                        RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                            .fill(Color(cgColor: outline.cgColor))
                            .frame(width: Space.lg, height: Space.lg)
                            .overlay(
                                RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                                    .strokeBorder(Surface.hairline, lineWidth: 1)
                            )
                            .help("Sign outline color \(outline.assHex)")
                    }
                    PickFromVideoFrameButton(
                        roleLabel: "Sign Outline",
                        isDisabled: !canPickColorFromVideo,
                        disabledReason: "Attach the episode video to sample sign outline colors from this frame",
                        action: onPickOutlineColor
                    )
                    if draft.colorStyling.outlineColorHex != nil {
                        Button {
                            draft.colorStyling.outlineColorHex = nil
                        } label: {
                            Image(systemName: "xmark.circle")
                        }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                        .accessibilityLabel("Clear sign outline color")
                        .help("Reset sign outline color to Typeset style default")
                    }
                }

                Spacer(minLength: 0)
            }

            if !draft.previewASSText.isEmpty {
                Text(draft.previewASSText)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(draft.previewASSText)
            }
        }
        .padding(Space.md)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
    }
}
