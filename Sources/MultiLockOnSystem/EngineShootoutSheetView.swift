import AppKit
import MultiLockOnSystemKit
import SwiftUI
import UniformTypeIdentifiers

/// 12-22 Engine Shootout / Accuracy Benchmark sheet:
/// Compares 2+ OCR or STT engines sequentially on a bounded cue slice using exact WER, CER,
/// normalized CER, and latency scorecards, with optional reference ground-truth track and
/// opt-in **Apply Winning Engine to Slice (`⌘Z`)**.
struct EngineShootoutSheetView: View {
    enum SlicePreset: String, CaseIterable, Identifiable {
        case flaggedSample = "flagged_sample"
        case firstTen = "first_ten"
        case aroundSelection = "around_selection"

        var id: String { rawValue }
        var title: String {
            switch self {
            case .flaggedSample: "Up to 12 Flagged Cues"
            case .firstTen: "First 12 Cues"
            case .aroundSelection: "Around Selection (±5 Cues)"
            }
        }
    }

    enum ReferenceMode: String, CaseIterable, Identifiable {
        case currentReviewed = "current_reviewed"
        case agreementOnly = "agreement_only"
        case importedFile = "imported_file"

        var id: String { rawValue }
        var title: String {
            switch self {
            case .currentReviewed: "Current Reviewed Cues"
            case .agreementOnly: "None (Agreement Matrix)"
            case .importedFile: "Imported .srt / .ass Reference"
            }
        }
    }

    let request: EngineShootoutRequest
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undoManager

    @State private var mode: EngineShootoutMode = .ocr
    @State private var slicePreset: SlicePreset = .flaggedSample
    @State private var referenceMode: ReferenceMode = .currentReviewed
    @State private var importedReferenceName: String?
    @State private var importedReferenceCues: [SubCompareCue] = []
    @State private var availableCandidates: [EngineShootoutCandidateSpec] = []
    @State private var selectedCandidateIDs: Set<String> = []
    @State private var showDivergentOnly = false
    @State private var showAgreementMatrix = false

    @State private var isRunning = false
    @State private var progressFraction = 0.0
    @State private var progressMessage = ""
    @State private var errorMessage: String?
    @State private var executionResult: EngineShootoutExecutionResult?
    @State private var benchmarkCueInputs: [EngineShootoutCueInput] = []
    @State private var runTask: Task<Void, Never>?

    private var selectedCandidates: [EngineShootoutCandidateSpec] {
        availableCandidates.filter { selectedCandidateIDs.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar
                .padding(Space.lg)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: Space.lg) {
                    setupCard

                    if let errorMessage {
                        InlineBanner(
                            symbol: "exclamationmark.triangle.fill",
                            title: "Shootout Error",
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

                    if let result = executionResult {
                        scorecardsSection(result.report)
                        perCueDiffSection(result.report)
                    }
                }
                .padding(Space.lg)
            }

            Divider()
            footerBar
                .padding(Space.lg)
        }
        .frame(minWidth: 820, idealWidth: 920, minHeight: 600, idealHeight: 720)
        .noInitialFocus()
        .onAppear {
            rebuildCandidateCatalog(for: mode)
        }
        .onChange(of: mode) { _, next in
            executionResult = nil
            rebuildCandidateCatalog(for: next)
        }
        .onDisappear {
            cancelRun()
        }
    }

    private var headerBar: some View {
        HStack(alignment: .center, spacing: Space.md) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Engine Shootout & Accuracy Benchmark")
                    .font(.title3.weight(.semibold))
                Text("Compare 2+ OCR or STT engines side-by-side with exact WER, CER, normalized CER, and latency before opting into a winner.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            InfoPopoverButton(
                title: "WER / CER Benchmark Metrics",
                message: "• WER: Word Error Rate (Levenshtein word edits ÷ reference words).\n• CER: Exact Unicode grapheme Character Error Rate.\n• Norm CER: Case-, whitespace-, and punctuation-normalized CER (ideal for Japanese & English comparison).\n• Agreement Mode: When no reference track is chosen, ranks engines by inter-engine consensus and highlights divergent cues."
            )
        }
    }

    private var setupCard: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.md) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Benchmark Configuration")
                        .font(.headline)
                    Text("Engines run sequentially with unified-memory cleanup between candidates")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: Space.md) {
                    AdaptiveOptionPicker(
                        "Mode",
                        options: EngineShootoutMode.allCases,
                        selection: $mode,
                        help: "Benchmark either Stage 2 Vision OCR engines or Stage 1.5 Audio STT engines"
                    ) { $0.title }

                    AdaptiveOptionPicker(
                        "Cue Slice",
                        options: SlicePreset.allCases,
                        selection: $slicePreset,
                        help: "Select a bounded cue slice for fast comparison"
                    ) { $0.title }
                }

                HStack(spacing: Space.md) {
                    AdaptiveOptionPicker(
                        "Reference Track",
                        options: ReferenceMode.allCases,
                        selection: $referenceMode,
                        help: "Score engines against current reviewed cues, an imported .srt/.ass reference, or inter-engine agreement"
                    ) { $0.title }

                    if referenceMode == .importedFile {
                        Button(importedReferenceName ?? "Choose .srt / .ass…") {
                            pickReferenceSubtitleFile()
                        }
                        .controlSize(.small)
                        .help("Import a ground-truth .srt or .ass subtitle file for WER/CER scoring")
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Candidate Engines (select 2 or more)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ForEach(availableCandidates) { candidate in
                        Toggle(isOn: Binding(
                            get: { selectedCandidateIDs.contains(candidate.id) },
                            set: { on in
                                if on { selectedCandidateIDs.insert(candidate.id) }
                                else { selectedCandidateIDs.remove(candidate.id) }
                            }
                        )) {
                            HStack(spacing: Space.sm) {
                                Text(candidate.label)
                                    .font(.callout)
                                Text(candidate.model)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                let isLocal = candidate.engineSlug != Stage2VisionEngine.geminiAPI.rawValue
                                    && candidate.engineSlug != Stage2VisionEngine.openAICustomVision.rawValue
                                    && candidate.engineSlug != Stage15STTEngine.cloudSTT.rawValue
                                ModelTierBadges(modelID: candidate.model, local: isLocal)
                            }
                        }
                        .toggleStyle(.checkbox)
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
                Text(progressMessage.isEmpty ? "Running shootout…" : progressMessage)
                    .font(.callout)
                Spacer()
                Button("Stop", role: .cancel) {
                    cancelRun()
                }
                .controlSize(.small)
                .help("Cancel the benchmark immediately")
                .accessibilityLabel("Stop engine shootout")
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
    private func scorecardsSection(_ report: EngineShootoutReport) -> some View {
        let verdict = report.verdict
        SectionCard {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text(report.hasGroundTruth ? "Ranked Accuracy Scorecards" : "Inter-Engine Agreement Scorecards")
                            .font(.headline)
                        Text("\(report.cueRows.count) cues evaluated • \(report.divergentCueCount) divergent")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    verdictBadge(verdict)
                }

                // 3-state verdict banner: Clear Winner, Tie, or Inconclusive (including partial runs).
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: verdictSymbol(verdict))
                        .foregroundStyle(verdictInk(verdict))
                    VStack(alignment: .leading, spacing: 2) { // grid: ok compact verdict caption stack
                        Text(verdict.summary)
                            .font(.callout.weight(.semibold))
                        Text(verdict.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(Space.sm)
                .background(verdictFill(verdict), in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))

                ForEach(report.scorecards) { card in
                    let isClearWinner = verdict.kind == .clearWinner && card.engineID == verdict.winnerEngineID
                    let isTiedTop = verdict.kind == .tie && verdict.tiedEngineIDs.contains(card.engineID)
                    HStack(spacing: Space.md) {
                        StatusBadge(
                            title: isTiedTop ? "Tie #\(card.rank)" : "#\(card.rank)",
                            symbol: isClearWinner ? "trophy.fill" : (isTiedTop ? "equal.circle.fill" : "number"),
                            tone: isClearWinner ? .ready : (isTiedTop ? .info : .neutral)
                        )
                        VStack(alignment: .leading, spacing: Space.xs) {
                            Text(card.engineLabel)
                                .font(.callout.weight(.semibold))
                            if let err = card.errorMessage {
                                Text(err)
                                    .font(.caption)
                                    .foregroundStyle(Surface.danger)
                            }
                        }
                        Spacer()
                        if report.hasGroundTruth {
                            metricPill(label: "WER", value: formatPercent(card.averageWER))
                            metricPill(label: "CER", value: formatPercent(card.averageCER))
                            metricPill(label: "Norm CER", value: formatPercent(card.normalizedCER))
                            metricPill(label: "Exact", value: formatPercent(card.exactMatchRate))
                        } else if let agg = card.agreementScore {
                            metricPill(label: "Agreement", value: formatPercent(agg))
                            metricPill(label: "Exact Match", value: formatPercent(card.exactMatchRate))
                        }
                        metricPill(label: "Latency", value: "\(card.elapsedMs) ms")
                        if card.failedCueCount > 0 {
                            StatusBadge(title: "\(card.failedCueCount) Failed", symbol: "exclamationmark.triangle.fill", tone: .error)
                        }
                    }
                    .padding(Space.sm)
                    .background(
                        isClearWinner ? Surface.successFill : (isTiedTop ? Surface.infoFill : Surface.card),
                        in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    )
                }

                if !report.agreementMatrix.isEmpty {
                    FullRowDisclosure(
                        "Pairwise Agreement Matrix (\(report.agreementMatrix.count) pairs)",
                        help: "Inspect pairwise normalized CER and exact agreement rates between every pair of engines",
                        isExpanded: $showAgreementMatrix
                    ) {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            ForEach(Array(report.agreementMatrix.enumerated()), id: \.offset) { _, cell in
                                let labelA = report.scorecards.first { $0.engineID == cell.engineAID }?.engineLabel ?? cell.engineAID
                                let labelB = report.scorecards.first { $0.engineID == cell.engineBID }?.engineLabel ?? cell.engineBID
                                HStack {
                                    Text("\(labelA) ↔ \(labelB)")
                                        .font(.caption.weight(.medium))
                                    Spacer()
                                    Text("Norm CER \(formatPercent(cell.meanNormalizedCER)) · Exact \(formatPercent(cell.exactAgreementRate))")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func verdictBadge(_ verdict: EngineShootoutVerdict) -> some View {
        let label = verdict.kind == .inconclusive && verdict.isPartial ? "Partial / Inconclusive" : verdict.kind.badgeTitle
        let tone: StatusTone = switch verdict.kind {
        case .clearWinner: .ready
        case .tie: .info
        case .inconclusive: .warning
        }
        return StatusBadge(title: label, symbol: verdictSymbol(verdict), tone: tone)
            .fixedSize()
    }

    private func verdictSymbol(_ verdict: EngineShootoutVerdict) -> String {
        switch verdict.kind {
        case .clearWinner: "trophy.fill"
        case .tie: "equal.circle.fill"
        case .inconclusive: verdict.isPartial ? "exclamationmark.triangle.fill" : "questionmark.circle.fill"
        }
    }

    private func verdictInk(_ verdict: EngineShootoutVerdict) -> Color {
        switch verdict.kind {
        case .clearWinner: Surface.success
        case .tie: Surface.info
        case .inconclusive: Surface.warning
        }
    }

    private func verdictFill(_ verdict: EngineShootoutVerdict) -> Color {
        switch verdict.kind {
        case .clearWinner: Surface.successFill
        case .tie: Surface.infoFill
        case .inconclusive: Surface.warningFill
        }
    }

    private func metricPill(label: String, value: String) -> some View {
        VStack(alignment: .trailing, spacing: Space.xs) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.monospacedDigit().weight(.semibold))
        }
        .frame(minWidth: 64, alignment: .trailing)
    }

    @ViewBuilder
    private func perCueDiffSection(_ report: EngineShootoutReport) -> some View {
        let rows = showDivergentOnly ? report.cueRows.filter(\.hasDivergence) : report.cueRows
        SectionCard {
            VStack(alignment: .leading, spacing: Space.sm) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Side-by-Side Per-Cue Comparison")
                        .font(.headline)
                    Text("\(rows.count) of \(report.cueRows.count) cues shown")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle("Show Divergent Cues Only", isOn: $showDivergentOnly)
                    .toggleStyle(.checkbox)

                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: Space.xs) {
                        HStack(spacing: Space.sm) {
                            Text("#\(row.cueIndex)")
                                .font(.caption.monospacedDigit().weight(.semibold))
                            Text("\(SRTExporter.formatTimestamp(row.startMs)) → \(SRTExporter.formatTimestamp(row.endMs))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            if row.isLocked {
                                StatusBadge(title: "Locked", symbol: "lock.fill", tone: .warning)
                            }
                            if row.hasDivergence {
                                StatusBadge(title: "Divergent", symbol: "arrow.triangle.branch", tone: .info)
                            }
                            Spacer()
                        }

                        if let ref = row.referenceText, !ref.isEmpty {
                            Text("Reference: \(ref)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        ForEach(row.engineResults, id: \.engineID) { metric in
                            HStack(alignment: .top, spacing: Space.sm) {
                                Text(metric.engineLabel)
                                    .font(.caption.weight(.semibold))
                                    .frame(width: 152, alignment: .leading)
                                Text(metric.failed ? "(failed)" : (metric.hypothesisText.isEmpty ? "—" : metric.hypothesisText))
                                    .font(.callout)
                                    .foregroundStyle(metric.failed ? Surface.danger : .primary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                if let ncer = metric.normalizedCER {
                                    Text("CER \(formatPercent(ncer))")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(metric.isExactMatch ? Surface.success : .secondary)
                                }
                            }
                        }
                    }
                    .padding(Space.sm)
                    .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                }
            }
        }
    }

    private var footerBar: some View {
        HStack(spacing: Space.sm) {
            Button("Close") {
                cancelRun()
                dismiss()
            }
            .keyboardShortcut(.cancelAction)

            Spacer()

            Button(executionResult == nil ? "Run Shootout" : "Re-Run Shootout") {
                startShootout()
            }
            .buttonStyle(.bordered)
            .disabled(isRunning || selectedCandidates.count < 2)
            .help("Run the selected engines sequentially across the cue slice and compute WER/CER scorecards")

            if let result = executionResult {
                if result.report.verdict.kind == .clearWinner,
                   let winnerID = result.report.winnerEngineID,
                   let winningRun = result.runsByID[winnerID]
                {
                    Button("Apply Winner (\(winningRun.spec.label))") {
                        _ = model.applyEngineShootoutWinner(
                            run: winningRun,
                            targetCueIDs: benchmarkCueInputs.map(\.id),
                            jobUID: request.jobUID,
                            undoManager: undoManager
                        )
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isRunning)
                    .help("Apply the winning engine's output to unlocked cues in this slice in one atomic ⌘Z undo step")
                } else {
                    let applicableRuns = result.report.scorecards.compactMap { card -> EngineShootoutEngineRun? in
                        guard card.failedCueCount < max(1, card.cueCount),
                              let run = result.runsByID[card.engineID]
                        else { return nil }
                        return run
                    }
                    if !applicableRuns.isEmpty {
                        Menu("Apply Candidate…") {
                            ForEach(applicableRuns, id: \.spec.id) { run in
                                Button("Apply \(run.spec.label)") {
                                    _ = model.applyEngineShootoutWinner(
                                        run: run,
                                        targetCueIDs: benchmarkCueInputs.map(\.id),
                                        jobUID: request.jobUID,
                                        undoManager: undoManager
                                    )
                                    dismiss()
                                }
                            }
                        }
                        .menuStyle(.borderedButton)
                        .disabled(isRunning)
                        .help("The shootout ended in a tie or partial/inconclusive result — choose explicitly which candidate to apply")
                    }
                }
            }
        }
    }

    private func formatPercent(_ value: Double) -> String {
        String(format: "%.1f%%", value * 100.0)
    }

    private func rebuildCandidateCatalog(for mode: EngineShootoutMode) {
        let cfg = model.engines.configuration
        var list: [EngineShootoutCandidateSpec] = []
        switch mode {
        case .ocr:
            list.append(
                EngineShootoutCandidateSpec(
                    engineSlug: cfg.stage2Engine.rawValue,
                    model: cfg.stage2Model,
                    label: "Current (\(cfg.stage2Engine.title))"
                )
            )
            let defaults: [(Stage2VisionEngine, String)] = [
                (.geminiAPI, GeminiModelCatalog.defaultVisionModelID),
                (.geminiAPI, GeminiModelCatalog.defaultQAModelID),
                (.paddleOCR, "rapidocr-v4-multilingual"),
                (.mlxVLM, model.modelCache.recommendedVisionModelID),
            ]
            for (eng, mod) in defaults {
                let spec = EngineShootoutCandidateSpec(engineSlug: eng.rawValue, model: mod, label: "\(eng.title)")
                if !list.contains(where: { $0.id == spec.id }) {
                    list.append(spec)
                }
            }
        case .stt:
            let primaryEng = cfg.stage15Engine == .disabled || cfg.stage15Engine == .appleSpeechAnalyzer
                ? Stage15STTEngine.mlxWhisper
                : cfg.stage15Engine
            let primaryMod = cfg.stage15Model.isEmpty ? ASRModelCapabilities.kotobaV22RepoID : cfg.stage15Model
            list.append(
                EngineShootoutCandidateSpec(
                    engineSlug: primaryEng.rawValue,
                    model: primaryMod,
                    label: "\(primaryEng.title) (Raw)",
                    vocalIsolationMode: .off
                )
            )
            list.append(
                EngineShootoutCandidateSpec(
                    engineSlug: primaryEng.rawValue,
                    model: primaryMod,
                    label: "\(primaryEng.title) (Spectral Vocal Focus)",
                    vocalIsolationMode: .spectralVocalFocus
                )
            )
            let alt = EngineShootoutCandidateSpec(
                engineSlug: Stage15STTEngine.cloudSTT.rawValue,
                model: GeminiModelCatalog.defaultCloudSTTModelID,
                label: "Cloud STT (Gemini)",
                vocalIsolationMode: .off
            )
            if !list.contains(where: { $0.id == alt.id }) {
                list.append(alt)
            }
        }
        availableCandidates = list
        selectedCandidateIDs = Set(list.prefix(2).map(\.id))
    }

    private func buildCueSlice() -> [EngineShootoutCueInput] {
        let allCues = model.fetchCues(for: request.jobUID).filter { !$0.isNoise }
        guard !allCues.isEmpty else { return [] }
        let chosen: [SubtitleCue]
        switch slicePreset {
        case .flaggedSample:
            let flagged = allCues.filter(\.isFlagged)
            chosen = Array((flagged.isEmpty ? allCues : flagged).prefix(12))
        case .firstTen:
            chosen = Array(allCues.prefix(12))
        case .aroundSelection:
            if let anchorID = request.initialCueIDs.first,
               let idx = allCues.firstIndex(where: { $0.uid == anchorID })
            {
                let lo = max(0, idx - 5)
                let hi = min(allCues.count - 1, idx + 5)
                chosen = Array(allCues[lo...hi])
            } else {
                chosen = Array(allCues.prefix(12))
            }
        }

        let cropsDir = model.stageCache.stage1CropsDirectory(for: request.jobUID)
        return chosen.map { cue in
            let refText: String?
            switch referenceMode {
            case .currentReviewed:
                refText = mode == .stt ? (cue.sttOriginal.isEmpty ? cue.editedText : cue.sttOriginal) : cue.editedText
            case .agreementOnly:
                refText = nil
            case .importedFile:
                refText = importedReferenceCues.first(where: {
                    $0.endMs >= cue.startMs - 300 && $0.startMs <= cue.endMs + 300
                })?.text
            }
            let cropPath = CropPathResolver.resolve(cropsDir: cropsDir, filename: cue.cropFilename)?.path
            return EngineShootoutCueInput(
                id: cue.uid,
                index: cue.index,
                startMs: cue.startMs,
                endMs: cue.endMs,
                currentText: cue.editedText,
                referenceText: refText,
                cropPath: cropPath,
                isLocked: cue.cueLocks.isTextLocked
            )
        }
    }

    private func pickReferenceSubtitleFile() {
        let panel = NSOpenPanel()
        panel.title = "Choose Ground-Truth Reference Subtitle"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        var types: [UTType] = []
        if let srt = UTType(filenameExtension: "srt") { types.append(srt) }
        if let ass = UTType(filenameExtension: "ass") { types.append(ass) }
        panel.allowedContentTypes = types.isEmpty ? [.plainText] : types
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let parsedCues = try? SubtitleFileParser.parse(url: url) {
            importedReferenceCues = parsedCues
            importedReferenceName = "\(url.lastPathComponent) (\(parsedCues.count) cues)"
        }
    }

    private func cancelRun() {
        runTask?.cancel()
        runTask = nil
        model.selectiveReextractProcessBox.terminateTreeAndClear()
        isRunning = false
    }

    private func startShootout() {
        cancelRun()
        let cues = buildCueSlice()
        guard !cues.isEmpty else {
            errorMessage = "No cues available in the selected episode to benchmark."
            return
        }
        guard selectedCandidates.count >= 2 else {
            errorMessage = "Select at least 2 candidate engines to run a shootout."
            return
        }
        benchmarkCueInputs = cues
        errorMessage = nil
        executionResult = nil
        isRunning = true
        progressFraction = 0.02
        progressMessage = "Starting shootout across \(selectedCandidates.count) engines…"

        let chosenMode = mode
        let chosenSpecs = selectedCandidates
        let run = model.activity("Engine Shootout", page: model.sidebar ?? .captureQueue, jobUID: request.jobUID, step: progressMessage)
        runTask = run.task {
            do {
                let res = try await model.runEngineShootout(
                    jobUID: request.jobUID,
                    mode: chosenMode,
                    candidates: chosenSpecs,
                    cues: cues,
                    activity: run
                ) { frac, msg in
                    DispatchQueue.main.async {
                        progressFraction = frac
                        progressMessage = msg
                        run.report(msg, fraction: frac)
                    }
                }
                guard !Task.isCancelled else { return }
                executionResult = res
                isRunning = false
            } catch is CancellationError {
                isRunning = false
            } catch {
                run.fail(error)
                errorMessage = error.localizedDescription
                isRunning = false
            }
        }
    }
}
