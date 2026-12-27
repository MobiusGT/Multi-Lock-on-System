import MultiLockOnSystemKit
import SwiftData
import SwiftUI

/// 12-22 Strictly opt-in Selective Re-Extraction sheet:
/// Lets the user target selected cue(s) or a custom `[start, end]` range for Re-OCR,
/// Frame Recapture, Temporal Median rebuild, Slice Audio Transcription (with optional
/// Vocal Isolation), or Targeted Stage 3.5 QA — previewing Before → After diffs and
/// committing accepted, unlocked changes in one atomic `⌘Z` undo step.
struct SelectiveReextractionSheetView: View {
    enum ScopeMode: String, CaseIterable, Identifiable {
        case selectedCues = "selected_cues"
        case timeRange = "time_range"

        var id: String { rawValue }
        var title: String {
            switch self {
            case .selectedCues: "Selected Cue(s)"
            case .timeRange: "Time Range"
            }
        }
    }

    let request: SelectiveReextractionRequest
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undoManager

    @State private var scopeMode: ScopeMode = .selectedCues
    @State private var rangeStartText: String = ""
    @State private var rangeEndText: String = ""
    @State private var operation: SelectiveReextractionOperation = .reOCR
    @State private var ocrEngine: Stage2VisionEngine = .geminiAPI
    @State private var ocrModel: String = ""
    @State private var sttEngine: Stage15STTEngine = .mlxWhisper
    @State private var sttModel: String = ""
    @State private var qaEngine: Stage35QAEngine = .geminiAPI
    @State private var qaModel: String = ""
    @State private var vocalIsolationMode: VocalIsolationMode = .off

    @State private var isRunning = false
    @State private var progressFraction = 0.0
    @State private var progressMessage = ""
    @State private var errorMessage: String?
    @State private var runResult: SelectiveReextractionRunResult?
    @State private var editableItems: [SelectiveReextractionDiffItem] = []
    @State private var showSliceDetails = false
    @State private var runID: UUID?
    @State private var runTask: Task<Void, Never>?

    private var selectedApplyCount: Int {
        editableItems.filter { $0.isIncluded && !$0.isLocked && $0.hasChange }.count
    }

    private var skippedLockedCount: Int {
        editableItems.filter { $0.isLocked && $0.hasChange }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar
                .padding(Space.lg)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: Space.lg) {
                    configurationCard

                    if let errorMessage {
                        InlineBanner(
                            symbol: "exclamationmark.triangle.fill",
                            title: "Re-Extraction Issue",
                            detail: errorMessage,
                            tone: .error,
                            actionTitle: "Dismiss",
                            actionHelp: "Dismiss this error message"
                        ) {
                            self.errorMessage = nil
                        }
                    }

                    if isRunning {
                        progressCard
                    }

                    if let result = runResult {
                        resultsSection(result)
                    }
                }
                .padding(Space.lg)
            }

            Divider()
            footerBar
                .padding(Space.lg)
        }
        .frame(minWidth: 740, idealWidth: 820, minHeight: 560, idealHeight: 660)
        .noInitialFocus()
        .onAppear {
            rangeStartText = SRTExporter.formatTimestamp(request.initialStartMs).replacingOccurrences(of: ",", with: ".")
            rangeEndText = SRTExporter.formatTimestamp(request.initialEndMs).replacingOccurrences(of: ",", with: ".")
            if request.initialCueIDs.isEmpty {
                scopeMode = .timeRange
            }
            let cfg = model.engines.configuration
            ocrEngine = cfg.stage2Engine
            ocrModel = cfg.stage2Model
            sttEngine = cfg.stage15Engine == .disabled || cfg.stage15Engine == .appleSpeechAnalyzer
                ? .mlxWhisper
                : cfg.stage15Engine
            sttModel = cfg.stage15Model
            qaEngine = cfg.stage35Engine == .disabled || cfg.stage35Engine == .appleFoundationModels
                ? .geminiAPI
                : cfg.stage35Engine
            qaModel = cfg.stage35Model
            vocalIsolationMode = model.fetchJob(uid: request.jobUID)?.vocalIsolationModeOverride ?? cfg.stage15VocalIsolationMode
        }
        .onDisappear {
            cancelRun()
        }
    }

    private var headerBar: some View {
        HStack(alignment: .center, spacing: Space.md) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Selective Re-Extraction")
                    .font(.title3.weight(.semibold))
                Text("Re-run targeted OCR, frame recapture, temporal median, audio slice STT, or QA without touching unrelated cues or wiping full caches.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            InfoPopoverButton(
                title: "Safe Targeted Re-Extraction",
                message: "Nothing is auto-applied. Every run previews Before → After diffs first, skips text-locked cues, keeps full Stage 1–3.5 caches intact, and commits accepted edits in one atomic ⌘Z undo step."
            )
        }
    }

    private var configurationCard: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.md) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Target & Operation")
                        .font(.headline)
                    Text("Runs strictly inside backup-excluded Cache storage")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                AdaptiveOptionPicker(
                    "Operation",
                    options: SelectiveReextractionOperation.allCases,
                    selection: $operation,
                    help: "Choose which targeted re-extraction pass to preview"
                ) { $0.title }

                AdaptiveOptionPicker(
                    "Scope",
                    options: ScopeMode.allCases,
                    selection: $scopeMode,
                    help: "Target either the currently selected cue(s) or an explicit time window"
                ) { mode in
                    mode == .selectedCues
                        ? "Selected Cue(s) (\(request.initialCueIDs.count))"
                        : mode.title
                }

                if scopeMode == .timeRange {
                    HStack(spacing: Space.md) {
                        LabeledContent("Start") {
                            TextField("00:00:00.000", text: $rangeStartText)
                                .textFieldStyle(.roundedBorder)
                                .font(.callout.monospacedDigit())
                                .frame(width: 132)
                        }
                        LabeledContent("End") {
                            TextField("00:00:10.000", text: $rangeEndText)
                                .textFieldStyle(.roundedBorder)
                                .font(.callout.monospacedDigit())
                                .frame(width: 132)
                        }
                    }
                }

                Divider()

                switch operation {
                case .reOCR, .recaptureFrames, .rebuildTemporalMedian:
                    HStack(spacing: Space.md) {
                        AdaptiveOptionPicker(
                            "OCR Engine",
                            options: Stage2VisionEngine.allCases,
                            selection: $ocrEngine,
                            help: "Choose the same or an alternate Stage 2 Vision OCR engine"
                        ) { $0.title }
                        .onChange(of: ocrEngine) { _, next in
                            if let first = next.recommendedModels.first { ocrModel = first }
                        }

                        LabeledContent("Model") {
                            TextField("Model ID", text: $ocrModel)
                                .textFieldStyle(.roundedBorder)
                                .frame(minWidth: 200)
                        }
                    }

                case .reTranscribeSlice:
                    VStack(alignment: .leading, spacing: Space.sm) {
                        HStack(spacing: Space.md) {
                            AdaptiveOptionPicker(
                                "STT Engine",
                                options: Stage15STTEngine.allCases.filter { $0 != .disabled && $0 != .appleSpeechAnalyzer },
                                selection: $sttEngine,
                                help: "Choose the Speech-to-Text engine for this audio slice"
                            ) { $0.title }
                            .onChange(of: sttEngine) { _, next in
                                if let first = next.recommendedModels.first { sttModel = first }
                            }

                            LabeledContent("Model") {
                                TextField("ASR Model", text: $sttModel)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(minWidth: 200)
                            }
                        }

                        AdaptiveOptionPicker(
                            "Vocal Isolation",
                            options: VocalIsolationMode.allCases,
                            selection: $vocalIsolationMode,
                            help: "Optionally attenuate stereo BGM locally before transcribing this slice (zero silent downloads)"
                        ) { $0.title }
                    }

                case .reRunQASlice:
                    HStack(spacing: Space.md) {
                        AdaptiveOptionPicker(
                            "QA Engine",
                            options: Stage35QAEngine.allCases.filter { $0 != .disabled && $0 != .appleFoundationModels },
                            selection: $qaEngine,
                            help: "Choose the Stage 3.5 Translation QA engine for this cue slice"
                        ) { $0.title }
                        .onChange(of: qaEngine) { _, next in
                            if let first = next.recommendedModels.first { qaModel = first }
                        }

                        LabeledContent("Model") {
                            TextField("QA Model", text: $qaModel)
                                .textFieldStyle(.roundedBorder)
                                .frame(minWidth: 200)
                        }
                    }
                }
            }
        }
    }

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                ProgressView()
                    .controlSize(.small)
                Text(progressMessage.isEmpty ? "Running \(operation.shortTitle)…" : progressMessage)
                    .font(.callout)
                Spacer()
                Button("Stop", role: .cancel) {
                    cancelRun()
                }
                .controlSize(.small)
                .help("Cancel the active worker task immediately")
                .accessibilityLabel("Stop selective re-extraction")
            }
            ProgressView(value: progressFraction, total: 1.0)
        }
        .padding(Space.md)
        .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder(Surface.hairline, lineWidth: 1)
        )
    }

    @ViewBuilder
    private func resultsSection(_ result: SelectiveReextractionRunResult) -> some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.sm) {
                StatusBadge(
                    title: "\(editableItems.filter(\.hasChange).count) Proposed",
                    symbol: "arrow.left.arrow.right",
                    tone: editableItems.contains(where: \.hasChange) ? .info : .ready
                )
                if skippedLockedCount > 0 {
                    StatusBadge(
                        title: "\(skippedLockedCount) Locked Skipped",
                        symbol: "lock.fill",
                        tone: .warning
                    )
                }
                StatusBadge(
                    title: "\(result.elapsedMs) ms",
                    symbol: "clock",
                    tone: .neutral
                )
                if result.vocalIsolationApplied {
                    StatusBadge(
                        title: "Vocal Focus: \(result.vocalIsolationBackend)",
                        symbol: "waveform.badge.magnifyingglass",
                        tone: .ready
                    )
                }
                Spacer()
                if editableItems.contains(where: { !$0.isLocked && $0.hasChange }) {
                    Button("Select All") { setAllIncluded(true) }
                        .buttonStyle(.link)
                        .controlSize(.small)
                    Button("Select None") { setAllIncluded(false) }
                        .buttonStyle(.link)
                        .controlSize(.small)
                }
            }

            if let warn = result.vocalIsolationWarning {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(Surface.warning)
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text("Vocal Isolation Fallback")
                            .font(.callout.weight(.semibold))
                        Text(warn)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(Space.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Surface.warningFill, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            }

            if editableItems.isEmpty {
                HStack(spacing: Space.sm) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Surface.success)
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text("No Text Differences")
                            .font(.callout.weight(.semibold))
                        Text("The targeted pass returned no cue revisions for this selection.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(Space.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Surface.successFill, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            } else {
                VStack(spacing: Space.sm) {
                    ForEach($editableItems) { $item in
                        diffRow($item)
                    }
                }
            }

            if !result.sttSliceSegments.isEmpty {
                FullRowDisclosure(
                    "Raw Slice Transcript (\(result.sttSliceSegments.count) segments)",
                    help: "Inspect the raw timestamped STT segments returned for this audio slice",
                    isExpanded: $showSliceDetails
                ) {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        ForEach(result.sttSliceSegments, id: \.id) { seg in
                            HStack(alignment: .top, spacing: Space.sm) {
                                Text("\(SRTExporter.formatTimestamp(seg.startMs)) → \(SRTExporter.formatTimestamp(seg.endMs))")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Text(seg.text)
                                    .font(.callout)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
            }
        }
    }

    private func diffRow(_ item: Binding<SelectiveReextractionDiffItem>) -> some View {
        let value = item.wrappedValue
        return VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.sm) {
                Toggle(isOn: item.isIncluded) {
                    Text("#\(value.cueIndex)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                }
                .toggleStyle(.checkbox)
                .disabled(value.isLocked || !value.hasChange)
                .accessibilityLabel("Include cue \(value.cueIndex) revision")

                Text("\(SRTExporter.formatTimestamp(value.startMs)) → \(SRTExporter.formatTimestamp(value.endMs))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                if value.isLocked {
                    StatusBadge(title: "Text Locked", symbol: "lock.fill", tone: .warning)
                } else if !value.hasChange {
                    StatusBadge(title: "Unchanged", symbol: "equal", tone: .neutral)
                }

                Spacer()

                if let before = value.beforeConfidence, let after = value.afterConfidence {
                    Text("\(Int((before * 100).rounded()))% → \(Int((after * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(after >= before ? Surface.success : Surface.warning)
                }
            }

            HStack(alignment: .top, spacing: Space.md) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Before")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(value.beforeText.isEmpty ? "—" : value.beforeText)
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(Space.sm)
                .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))

                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("After (\(value.engineLabel))")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(value.hasChange ? Surface.info : .secondary)
                    Text(value.afterText.isEmpty ? "—" : value.afterText)
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(Space.sm)
                .background(
                    value.hasChange ? Surface.infoFill : Surface.card,
                    in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                )
            }

            if let rationale = value.rationale, !rationale.isEmpty {
                Text(rationale)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(Space.md)
        .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder(Surface.hairline, lineWidth: 1)
        )
    }

    private var footerBar: some View {
        HStack(spacing: Space.sm) {
            Button("Close") {
                cancelRun()
                dismiss()
            }
            .keyboardShortcut(.cancelAction)

            Spacer()

            Button(runResult == nil ? "Run Preview" : "Re-Run Preview") {
                startRun()
            }
            .buttonStyle(.bordered)
            .disabled(isRunning)
            .help("Run the selected targeted re-extraction pass and preview Before → After diffs without modifying cues")

            Button("Apply Selected (\(selectedApplyCount))") {
                let outcome = model.applySelectiveReextraction(
                    items: editableItems,
                    jobUID: request.jobUID,
                    actionName: "Selective Re-Extraction (\(operation.shortTitle))",
                    undoManager: undoManager
                )
                if let outcome, outcome.skippedStaleCount > 0 {
                    errorMessage = "Skipped \(outcome.skippedStaleCount) cues edited after preview. Run Preview again."
                } else if outcome != nil {
                    dismiss()
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(isRunning || selectedApplyCount == 0)
            .help("Commit all checked unlocked cue changes in one single atomic ⌘Z undo step")
        }
    }

    private func setAllIncluded(_ included: Bool) {
        for idx in editableItems.indices where !editableItems[idx].isLocked && editableItems[idx].hasChange {
            editableItems[idx].isIncluded = included
        }
    }

    private func cancelRun() {
        runID = nil
        runTask?.cancel()
        runTask = nil
        model.selectiveReextractProcessBox.terminateTreeAndClear()
        isRunning = false
    }

    private func startRun() {
        cancelRun()
        errorMessage = nil
        runResult = nil
        editableItems = []
        isRunning = true
        progressFraction = 0.05
        progressMessage = "Starting \(operation.shortTitle)…"

        let target: SelectiveReextractionTarget
        if scopeMode == .selectedCues && !request.initialCueIDs.isEmpty {
            target = .cueIDs(request.initialCueIDs)
        } else {
            let startMs = SubtitleFileParser.parseTimestampMs(rangeStartText) ?? request.initialStartMs
            let endMs = max(startMs + 250, SubtitleFileParser.parseTimestampMs(rangeEndText) ?? request.initialEndMs)
            target = .timeRange(startMs: startMs, endMs: endMs)
        }

        let op = operation
        let curOCREngine = ocrEngine
        let curOCRModel = ocrModel
        let curSTTEngine = sttEngine
        let curSTTModel = sttModel
        let curQAEngine = qaEngine
        let curQAModel = qaModel
        let curVocal = vocalIsolationMode

        let id = UUID()
        runID = id
        let run = model.activity(operation.shortTitle, page: model.sidebar ?? .captureQueue, jobUID: request.jobUID, step: progressMessage)
        runTask = run.task {
            defer {
                if runID == id {
                    runID = nil
                    runTask = nil
                    isRunning = false
                }
            }
            do {
                let result = try await model.runSelectiveReextraction(
                    jobUID: request.jobUID,
                    operation: op,
                    target: target,
                    ocrEngine: curOCREngine,
                    ocrModel: curOCRModel,
                    sttEngine: curSTTEngine,
                    sttModel: curSTTModel,
                    qaEngine: curQAEngine,
                    qaModel: curQAModel,
                    vocalIsolationMode: curVocal,
                    activity: run
                ) { frac, msg in
                    DispatchQueue.main.async {
                        guard runID == id else { return }
                        progressFraction = frac
                        progressMessage = msg
                        run.report(msg, fraction: frac)
                    }
                }
                guard runID == id, !Task.isCancelled else { return }
                runResult = result
                editableItems = result.plan.diffItems
            } catch {
                run.fail(error)
                guard runID == id, !Task.isCancelled, !(error is CancellationError) else { return }
                errorMessage = error.localizedDescription
            }
        }
    }
}
