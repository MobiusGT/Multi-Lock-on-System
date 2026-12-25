import MultiLockOnSystemKit
import SwiftUI

/// Settings > Engines & Pipeline: configure all 5 pluggable stages, live Gemini 3.x/4.x model refresh,
/// RAM-budget-aware local MLX selections, macOS Keychain API keys, `Test Engine` checks,
/// full-row clickable Advanced Parameters disclosures, and contextual info popovers.
struct EnginesSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        let engines = model.engines
        let modelCache = model.modelCache

        Section {
            if let notice = engines.lastModelMigrationNotice {
                HStack(spacing: Space.sm) {
                    Label("Updated retiring models\n\(notice)", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption)
                    Button("Dismiss") { engines.dismissModelMigrationNotice() }
                        .buttonStyle(.link)
                        .help("Dismiss this model migration notice")
                }
            }
            Picker(
                "Pipeline preset",
                selection: Binding(
                    get: { engines.activePreset },
                    set: {
                        engines.applyPreset(
                            $0,
                            visionBudgetGB: modelCache.effectiveBudgetGB,
                            undoManager: undoManager
                        )
                    }
                )
            ) {
                ForEach(PipelinePreset.selectableCases) { preset in
                    Text(preset.detailedTitle).tag(preset)
                }
                if engines.activePreset == .custom {
                    Divider()
                    Text(PipelinePreset.custom.title).tag(PipelinePreset.custom)
                }
            }
            .help("Choose a coordinated bundle of engines for all pipeline stages")

            HStack(spacing: Space.sm) {
                Label(
                    "Local RAM Budget: \(MemoryBudgetPolicy.formatGB(modelCache.effectiveBudgetGB)) (\(modelCache.budgetMode.shortTitle))",
                    systemImage: "memorychip"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                InfoPopoverButton(
                    title: "Local Model RAM Budget",
                    message: "100% Local Offline defaults to the flagship Vision OCR model recommended for your active RAM budget (\(modelCache.recommendedVisionModelID)). Adjust Safe Auto, Experimental Mode, or Custom Allocation in Settings > Dependencies."
                )
                Spacer()
                Button("Adjust…") {
                    model.settingsTab = .dependencies
                }
                .buttonStyle(.link)
                .controlSize(.small)
                .help("Open Settings > Dependencies to adjust the local model RAM budget")
            }
        } header: {
            Text("Pipeline Preset")
        } footer: {
            Text("Switch presets here or from the main toolbar. Custom per-stage tweaks are preserved automatically.")
        }

        RemoteServersSettingsSection()

        Stage1Card()
        Stage15Card()
            .id("engines-stage15")
        Stage2Card()
            .id("engines-stage2")
        Stage25Card()
            .id("engines-stage25")
        Stage35Card()
            .id("engines-bottom")
        KaraokePipelineCard()
    }
}

// MARK: - Stage 1

struct Stage1Card: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @State private var showAdvanced = false
    /// Opens the parameters in the snapshots of the sign scan rate hint.
    static var opensInSnapshots = false

    var body: some View {
        let engines = model.engines
        Section {
            StageCardHeader(stage: .stage1CueDetection)
                .onAppear { if Self.opensInSnapshots { showAdvanced = true } }

            AdaptiveOptionPicker(
                "Engine",
                options: Stage1Engine.allCases,
                selection: Binding(
                    get: { engines.configuration.stage1Engine },
                    set: { value in
                        engines.update(actionName: "Change Stage 1 Engine", undoManager: undoManager) {
                            $0.stage1Engine = value
                        }
                    }
                ),
                help: "Choose how Stage 1 detects burned-in subtitle timing cues"
            ) { $0.title }

            FullRowDisclosure(
                "Advanced Parameters",
                help: "Click anywhere on this row to show or hide Stage 1 detection tuning parameters",
                isExpanded: $showAdvanced
            ) {
                LabeledContent("Scan frame rate") {
                    Text("\(String(format: "%.1f", engines.configuration.stage1ScanFPS)) fps")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: Binding(
                        get: { engines.configuration.stage1ScanFPS },
                        set: { value in
                            engines.update(actionName: "Change Scan FPS", undoManager: undoManager) {
                                $0.stage1ScanFPS = value
                            }
                        }
                    ),
                    in: 1.0...8.0,
                    step: 0.5
                )
                .help("Frames per second scanned during Stage 1 cue detection (default 4.0 fps)")

                LabeledContent("Cluster similarity") {
                    Text("\(Int(engines.configuration.stage1SimilarityThreshold * 100))%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .help("Minimum normalized text and perceptual hash similarity to merge consecutive frames into one cue")

                Divider()

                HStack(spacing: Space.xs) {
                    Toggle(
                        "Auto-expand crop on clipped text",
                        isOn: Binding(
                            get: { engines.configuration.stage1AutoExpandEnabled },
                            set: { value in
                                engines.update(actionName: "Toggle Auto-Expand Crop", undoManager: undoManager) {
                                    $0.stage1AutoExpandEnabled = value
                                }
                            }
                        )
                    )
                    .help("Automatically pad touched crop edges when Stage 1 detects text near a zone border")

                    InfoPopoverButton(
                        title: "Auto-Expand Crop on Clipped Text",
                        message: "During Stage 1, Apple Vision inspects each text bounding box inside your Include Zone. If a 3-line or extra-wide subtitle touches or comes within the edge margin (and isn't merely abutting a red Exclusion Mask), Multi Lock-on System automatically pads only the touched edge(s) (+15% vertically / +10% horizontally, clamped to video bounds while preserving all Exclusion Masks), re-extracts the clean temporal-median crop, and re-runs OCR."
                    )
                }

                if engines.configuration.stage1AutoExpandEnabled {
                    Stepper(
                        value: Binding(
                            get: { (engines.configuration.stage1EdgeClipMargin * 1000.0).rounded() / 10.0 },
                            set: { percent in
                                engines.update(actionName: "Change Edge Margin", undoManager: undoManager) {
                                    $0.stage1EdgeClipMargin = min(max(0.01, percent / 100.0), 0.08)
                                }
                            }
                        ),
                        in: 1.0...5.0,
                        step: 0.5
                    ) {
                        LabeledContent("Edge margin") {
                            Text(String(format: "%.1f%%", engines.configuration.stage1EdgeClipMargin * 100.0))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    .help("Proximity threshold from any Include Zone edge before triggering automatic crop expansion (default 2.5%)")

                    AdaptiveOptionPicker(
                        "Max expansion steps",
                        options: [1, 2, 3],
                        selection: Binding(
                            get: { min(max(1, engines.configuration.stage1MaxAutoExpandSteps), 3) },
                            set: { steps in
                                engines.update(actionName: "Change Max Expansion Steps", undoManager: undoManager) {
                                    $0.stage1MaxAutoExpandSteps = steps
                                }
                            }
                        ),
                        help: "Maximum directional padding passes performed per clipped cue before saving its final crop"
                    ) { steps in
                        "\(steps) \(steps == 1 ? "step" : "steps")"
                    }
                }

                Divider()

                HStack(spacing: Space.xs) {
                    Toggle(
                        "Find signs outside the dialogue zones",
                        isOn: Binding(
                            get: { engines.configuration.stage1TypesetSweepEnabled },
                            set: { value in
                                engines.update(actionName: "Toggle Typeset Sweep", undoManager: undoManager) {
                                    $0.stage1TypesetSweepEnabled = value
                                }
                            }
                        )
                    )
                    .help("Detect on-screen signs and titles outside the Bottom and Top zones, and place each one as a positioned cue")

                    InfoPopoverButton(
                        title: "Automatic Signs",
                        message: "After the dialogue zones, Stage 1 looks for text that stays in one place anywhere else on screen. Each sign gets its own tight crop and its exact start and end, then exports as a positioned Typeset cue.\n\nDialogue zones and red Exclusion Masks are skipped. Single-frame flashes, moving text, staff credits and channel logos are ignored. Latin / English Only also ignores Japanese signs."
                    )
                }

                if engines.configuration.stage1TypesetSweepEnabled {
                    LabeledContent("Sign scan rate") {
                        Text("\(String(format: "%.1f", engines.configuration.stage1TypesetSweepFPS)) fps")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { engines.configuration.stage1TypesetSweepFPS },
                            set: { value in
                                engines.update(actionName: "Change Typeset Sweep FPS", undoManager: undoManager) {
                                    $0.stage1TypesetSweepFPS = value
                                }
                            }
                        ),
                        in: 0.5...4.0,
                        step: 0.5
                    )
                    .help("Frames checked for signs per second (default 2.0). A higher rate finds shorter signs and takes longer.")

                    if engines.showsSignScanRateHint {
                        WrappingRow(spacing: Space.sm) {
                            Label("New installs default to 2 fps to catch brief signs", systemImage: "info.circle")
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Use 2 fps") {
                                engines.update(actionName: "Change Typeset Sweep FPS", undoManager: undoManager) {
                                    $0.stage1TypesetSweepFPS = EngineConfiguration.defaultTypesetSweepFPS
                                }
                            }
                            .buttonStyle(.link)
                            .help("Look for signs twice per second (undo with ⌘Z)")
                            Button("Dismiss") { engines.dismissSignScanRateHint() }
                                .buttonStyle(.link)
                                .help("Keep this rate and hide the hint")
                                .accessibilityLabel("Dismiss sign scan rate hint")
                        }
                        .font(.caption)
                        .id("engines-sign-scan")
                    }

                    AdaptiveOptionPicker(
                        "Script filter",
                        options: TypesetScriptFilter.allCases,
                        selection: Binding(
                            get: { engines.configuration.stage1TypesetScriptFilter },
                            set: { value in
                                engines.update(actionName: "Change Typeset Script Filter", undoManager: undoManager) {
                                    $0.stage1TypesetScriptFilter = value
                                }
                            }
                        ),
                        help: "Filter detected full-frame text by script (Latin / English Only ignores raw Japanese in-world signs)"
                    ) { $0.title }
                }
            }
        } header: {
            Text(PipelineStage.stage1CueDetection.title)
        }
    }
}

// MARK: - Stage 1.5

private struct Stage15Card: View {
    @AppStorage("allowCustomRemoteCode") private var allowCustomRemoteCode = false
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @State private var showAdvanced = false
    @State private var showMossSecondPass = false

    var body: some View {
        let engines = model.engines
        let activeEngine = engines.configuration.stage15Engine
        let availableModels = engines.modelsForStage15(modelCache: model.modelCache)

        Section {
            StageCardHeader(stage: .stage15AudioSTT)

            AdaptiveOptionPicker(
                "Engine",
                options: Stage15STTEngine.allCases,
                selection: Binding(
                    get: { activeEngine },
                    set: { value in
                        engines.update(actionName: "Change Stage 1.5 Engine", undoManager: undoManager) {
                            $0.stage15Engine = value
                            if value == .remoteLAN {
                                let server = engines.remoteServer(id: $0.stage15RemoteServerID)
                                $0.stage15RemoteServerID = server?.id
                                if let firstModel = server?.discoveredModels.first ?? value.recommendedModels.first {
                                    $0.stage15Model = firstModel
                                }
                            } else if let first = value.recommendedModels.first {
                                $0.stage15Model = [.mlxWhisper, .fasterWhisper].contains(value)
                                    ? model.modelCache.startingModel(
                                        for: .speechToText, recommended: first, needsCTranslate: value == .fasterWhisper
                                    ) : first
                            }
                        }
                    }
                ),
                help: "Choose the speech-to-text engine used to cross-check audio and catch missed lines"
            ) { $0.title }

            if activeEngine == .appleSpeechAnalyzer {
                AppleSpeechSettings()
                    .task { await engines.refreshSpeechInventory() }
            } else if activeEngine != .disabled {
                if activeEngine == .remoteLAN {
                    RemoteServerSelectionRow(
                        compatibleServers: engines.remoteServersForAudioSTT,
                        selectedServerID: Binding(
                            get: { engines.configuration.stage15RemoteServerID },
                            set: { newID in
                                engines.update(actionName: "Select Stage 1.5 LAN Server", undoManager: undoManager) {
                                    $0.stage15RemoteServerID = newID
                                }
                            }
                        )
                    ) { server in
                        if let first = server.discoveredModels.first {
                            engines.update(actionName: "Select Stage 1.5 Model", undoManager: undoManager) {
                                $0.stage15Model = first
                            }
                        }
                    }
                }

                ModelSelectorRow(
                    title: "Model",
                    local: !activeEngine.requiresAPIKey,
                    recommended: availableModels,
                    allowCustomInput: true,
                    helpText: "Select an Audio STT model",
                    choices: engines.stage15Choices(modelCache: model.modelCache),
                    selection: Binding(
                        get: { engines.configuration.stage15Model },
                        set: { value in
                            engines.update(actionName: "Change Stage 1.5 Model", undoManager: undoManager) {
                                $0.stage15Model = value
                            }
                        }
                    )
                )

                let caps = ASRModelCapabilities.resolve(
                    forModelID: engines.configuration.stage15Model,
                    engine: activeEngine
                )
                if !caps.uiWarningSummary.isEmpty {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        HStack(alignment: .top, spacing: Space.xs) {
                            Image(systemName: caps.isWarningTone ? "exclamationmark.triangle.fill" : "info.circle")
                                .font(.caption)
                                .foregroundStyle(caps.isWarningTone ? Surface.warning : .secondary)
                                .padding(.top, 1)
                            Text(caps.uiWarningSummary)
                                .font(.caption)
                                .foregroundStyle(caps.isWarningTone ? Surface.warning : .secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: Space.xs)
                            InfoPopoverButton(
                                title: caps.uiWarningTitle,
                                message: caps.uiGuardrailDetails
                            )
                        }

                        if caps.isLinuxCUDAOnly, let alt = caps.appleSiliconAlternativeRepoID {
                            Button("Switch to \(alt)") {
                                engines.update(actionName: "Switch to Apple Silicon Haas MLX", undoManager: undoManager) {
                                    $0.stage15Model = alt
                                }
                            }
                            .controlSize(.small)
                            .help("Use the native Apple Silicon haas-mlx port instead of the Linux/CUDA-only checkpoint")
                        }
                    }
                }

                if activeEngine.requiresAPIKey {
                    KeychainKeyRow(account: engines.configuration.stage15KeyAccount)
                        .id(engines.configuration.stage15KeyAccount)
                }

                STTHintSettings(capabilities: caps)

                HStack(spacing: Space.xs) {
                    AdaptiveOptionPicker(
                        "Vocal Isolation Before STT",
                        options: VocalIsolationMode.allCases,
                        selection: Binding(
                            get: { engines.configuration.stage15VocalIsolationMode },
                            set: { mode in
                                engines.update(actionName: "Change Vocal Isolation Before STT", undoManager: undoManager) {
                                    $0.stage15VocalIsolationMode = mode
                                }
                            }
                        ),
                        help: "Attenuate stereo background music locally before running Stage 1.5 STT. Uses built-in Spectral Vocal Focus with zero downloads, or an already-installed local neural separator offline."
                    ) { $0.title }

                    InfoPopoverButton(
                        title: "Optional Vocal Isolation Before STT",
                        message: "Attenuates heavy BGM and sound effects locally before Stage 1.5 speech recognition without touching raw source media.\n\n• Off (Default): Raw extracted audio track.\n• Spectral Vocal Focus (Local): Fast built-in center-channel + speech-band (85 Hz–8 kHz) isolator. Zero extra dependencies or downloads.\n• Neural (If Installed): Uses a locally installed audio-separator or demucs binary offline, falling back cleanly to Spectral Vocal Focus if unavailable.\n\nIsolated WAVs are stored strictly inside backup-excluded Cache/<id>/stage15/vocal_isolated/ and separated in the Stage 1.5 cache key."
                    )
                }

                if !engines.configuration.usesNativeDiarization {
                    FullRowDisclosure(
                        "2nd-Pass MOSS Diarization & Reconciliation",
                        collapsedTitle: engines.configuration.stage15EnableMossSecondPass
                            ? "2nd-Pass MOSS Diarizer (Enabled · \(engines.configuration.stage15MossExecutionMode.title))"
                            : "2nd-Pass MOSS Diarization & Reconciliation (Optional)",
                        help: "Click anywhere on this row to configure optional 2nd-pass MOSS-Transcribe-Diarize-JA-Anime speaker diarization, crisp timing, and dual-dialogue reconciliation",
                        isExpanded: $showMossSecondPass
                    ) {
                        HStack(spacing: Space.xs) {
                            Toggle(
                                "Enable 2nd-Pass MOSS Diarizer (MOSS-Transcribe-Diarize-JA-Anime)",
                                isOn: Binding(
                                    get: { engines.configuration.stage15EnableMossSecondPass },
                                    set: { value in
                                        engines.update(actionName: "Toggle 2nd-Pass MOSS Diarizer", undoManager: undoManager) {
                                            $0.stage15EnableMossSecondPass = value
                                        }
                                    }
                                )
                            )
                            .help("Run MOSS-Transcribe-Diarize-JA-Anime sequentially after Primary ASR (explicitly unloading Pass 1 first) for speaker labels (S01/S02), crisp anime timestamps, and dual-dialogue reconciliation")

                            InfoPopoverButton(
                                title: "2nd-Pass MOSS Diarization & Reconciliation",
                                message: "Runs Pass 1 Primary ASR first, explicitly releases unified memory, then runs 0.9B MOSS-Transcribe-Diarize-JA-Anime (60–180 s chunks, greedy decoding, repetition_penalty=1.10) to attach speaker labels (S01, S02…) and crisp segment bounds.\n\nReconciliation compares Primary vs. MOSS Japanese text turn-by-turn so MOSS can rescue hallucinated loops or out-of-domain anime terms while keeping the highest-accuracy dialogue."
                            )
                        }

                        if engines.configuration.stage15EnableMossSecondPass {
                            AdaptiveOptionPicker(
                                "Execution",
                                options: MossSecondPassExecutionMode.allCases,
                                selection: Binding(
                                    get: { engines.configuration.stage15MossExecutionMode },
                                    set: { mode in
                                        engines.update(actionName: "Change MOSS 2nd-Pass Execution", undoManager: undoManager) {
                                            $0.stage15MossExecutionMode = mode
                                        }
                                    }
                                ),
                                help: "Run MOSS locally after unloading Pass 1 memory, or offload MOSS to a configured LAN / Remote Server (including GGUF endpoints)"
                            ) { $0.title }

                            if engines.configuration.stage15MossExecutionMode == .remoteLAN {
                                RemoteServerSelectionRow(
                                    compatibleServers: engines.remoteServersForAudioSTT,
                                    selectedServerID: Binding(
                                        get: { engines.configuration.stage15MossRemoteServerID },
                                        set: { newID in
                                            engines.update(actionName: "Select MOSS LAN Server", undoManager: undoManager) {
                                                $0.stage15MossRemoteServerID = newID
                                            }
                                        }
                                    )
                                ) { _ in }
                            }

                            HStack(spacing: Space.xs) {
                                AdaptiveOptionPicker(
                                    "Dialogue reconciliation",
                                    options: MossDialogueReconciliationMode.allCases,
                                    selection: Binding(
                                        get: { engines.configuration.stage15MossReconciliationMode },
                                        set: { mode in
                                            engines.update(actionName: "Change MOSS Reconciliation Mode", undoManager: undoManager) {
                                                $0.stage15MossReconciliationMode = mode
                                            }
                                        }
                                    ),
                                    help: "Choose how Primary ASR dialogue and 2nd-pass MOSS dialogue are reconciled for each speaker turn"
                                ) { $0.title }

                                InfoPopoverButton(
                                    title: "Dual-Dialogue Reconciliation Modes",
                                    message: "• Auto (Glossary & Quality Heuristics): Zero extra API cost. Keeps Primary when both agree; picks MOSS when Primary hits a repetition loop, drops text, or misses a Show Glossary proper noun.\n\n• Auto + LLM Tie-Breaker: Batches only genuinely ambiguous divergent lines into one single-shot LLM call.\n\n• Always Keep Primary Dialogue: Uses MOSS strictly for speaker labels and timestamps."
                                )
                            }
                        }
                    }
                }

                FullRowDisclosure(
                    "Advanced Parameters",
                    help: "Click anywhere on this row to show or hide Stage 1.5 speech gap detection and model guardrail parameters",
                    isExpanded: $showAdvanced
                ) {
                    Stepper(
                        value: Binding(
                            get: { engines.configuration.stage15MissingLineThresholdMs },
                            set: { value in
                                engines.update(actionName: "Change Missing-Line Threshold", undoManager: undoManager) {
                                    $0.stage15MissingLineThresholdMs = value
                                }
                            }
                        ),
                        in: 400...3000,
                        step: 100
                    ) {
                        LabeledContent("Missed-line gap threshold") {
                            Text("\(engines.configuration.stage15MissingLineThresholdMs) ms")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    .help("Minimum spoken segment duration without an overlapping OCR cue before triggering a Missing-Line Probe")

                    Toggle("Allow custom ASR repository code", isOn: $allowCustomRemoteCode)
                        .help("Allow Qwen3-ASR repositories you choose to run Python code on this Mac. Enable only for repositories you trust.")

                    if caps.modelFamilyID == "kotoba-whisper-v2.2" {
                        HStack(spacing: Space.xs) {
                            Toggle(
                                "0.5 s silence padding (Kotoba v2.2)",
                                isOn: Binding(
                                    get: { engines.configuration.stage15KotobaSilencePadding },
                                    set: { value in
                                        engines.update(actionName: "Toggle Kotoba Silence Padding", undoManager: undoManager) {
                                            $0.stage15KotobaSilencePadding = value
                                        }
                                    }
                                )
                            )
                            .help("Pad each VAD speech segment with 0.5 s of leading and trailing silence per the Kotoba Whisper v2.2 model card")
                            InfoPopoverButton(
                                title: "Kotoba v2.2 Silence Padding",
                                message: "Per the Kotoba Whisper v2.2 model card, padding VAD utterances with 0.5 s of silence at start and end prevents clipped first/last syllables on fast Japanese anime lines."
                            )
                        }
                    }
                }
            }
        } header: {
            Text(PipelineStage.stage15AudioSTT.title)
        }
    }
}

// MARK: - Stage 2

private struct Stage2Card: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @State private var showEscalation = false
    @State private var showAdvanced = false

    var body: some View {
        let engines = model.engines
        let activeEngine = engines.configuration.stage2Engine
        let availableModels = engines.modelsForStage2(modelCache: model.modelCache)

        Section {
            StageCardHeader(stage: .stage2VisionOCR)

            AdaptiveOptionPicker(
                "Engine",
                options: Stage2VisionEngine.allCases,
                selection: Binding(
                    get: { activeEngine },
                    set: { value in
                        engines.update(actionName: "Change Stage 2 Engine", undoManager: undoManager) {
                            $0.stage2Engine = value
                            if value == .mlxVLM {
                                $0.stage2Model = model.modelCache.startingModel(for: .visionOCR, recommended: model.modelCache.recommendedVisionModelID)
                            } else if value == .geminiAPI {
                                $0.stage2Model = engines.preferredGeminiModel
                            } else if value == .remoteLAN {
                                let server = engines.remoteServer(id: $0.stage2RemoteServerID)
                                $0.stage2RemoteServerID = server?.id
                                if let firstModel = server?.discoveredModels.first ?? value.recommendedModels.first {
                                    $0.stage2Model = firstModel
                                }
                            } else if let first = value.recommendedModels.first {
                                $0.stage2Model = first
                            }
                        }
                    }
                ),
                help: "Choose the primary Vision OCR engine that transcribes numbered cue contact sheets"
            ) { $0.title }

            if activeEngine == .remoteLAN {
                RemoteServerSelectionRow(
                    compatibleServers: engines.remoteServersForVisionLLM,
                    selectedServerID: Binding(
                        get: { engines.configuration.stage2RemoteServerID },
                        set: { newID in
                            engines.update(actionName: "Select Stage 2 LAN Server", undoManager: undoManager) {
                                $0.stage2RemoteServerID = newID
                            }
                        }
                    )
                ) { server in
                    if let first = server.discoveredModels.first {
                        engines.update(actionName: "Select Stage 2 Model", undoManager: undoManager) {
                            $0.stage2Model = first
                        }
                    }
                }
            }

            HStack(alignment: .top, spacing: Space.sm) {
                ModelSelectorRow(
                    title: "Model",
                    local: activeEngine.apiKeyAccount == nil,
                    recommended: availableModels,
                    allowCustomInput: activeEngine != .paddleOCR,
                    helpText: "Select the Vision OCR model or choose Custom Model ID for brand-new preview slugs",
                    choices: engines.stage2Choices(modelCache: model.modelCache),
                    selection: Binding(
                        get: { engines.configuration.stage2Model },
                        set: { value in
                            engines.update(
                                actionName: "Change Stage 2 Model",
                                marksManualStage2Model: true,
                                undoManager: undoManager
                            ) {
                                $0.stage2Model = value
                                $0.stage2GeminiThinkingLevel = GeminiModelCatalog.clampedThinkingLevel(
                                    $0.stage2GeminiThinkingLevel,
                                    for: value
                                )
                            }
                        }
                    )
                )

                if activeEngine == .geminiAPI {
                    GeminiRefreshButton()
                }
            }

            if activeEngine == .geminiAPI, let note = engines.geminiRefreshNote {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if activeEngine == .mlxVLM {
                Text("Translate Raw JP Signs uses this model too.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if engines.stage2Choices(modelCache: model.modelCache)?.state == .ready,
               let budgetWarning = engines.stage2BudgetWarning(modelCache: model.modelCache) {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Surface.warning)
                    Text(budgetWarning)
                        .font(.caption)
                        .foregroundStyle(Surface.warning)
                }
            }

            if activeEngine == .geminiAPI {
                HStack(spacing: Space.xs) {
                    AdaptiveOptionPicker(
                        "Media resolution",
                        options: GeminiMediaResolution.allCases,
                        selection: Binding(
                            get: { engines.configuration.stage2MediaResolution },
                            set: { value in
                                engines.update(actionName: "Change Media Resolution", undoManager: undoManager) {
                                    $0.stage2MediaResolution = value
                                }
                            }
                        ),
                        help: "Control how finely Gemini inspects contact-sheet pixels versus token cost"
                    ) { $0.title }

                    InfoPopoverButton(
                        title: "Gemini Media Resolution",
                        message: "Controls visual token density per contact sheet:\n\n• MEDIUM: Fastest and lowest token usage for crisp 1080p subtitles\n• HIGH (Recommended): Best accuracy for thin outlines, punctuation, and small fonts\n• ULTRA_HIGH: Maximum detail for tiny, low-bitrate, or heavily stylized fansubs (higher token cost)"
                    )
                }
            }

            if let account = activeEngine.apiKeyAccount {
                KeychainKeyRow(account: account)
            }

            FullRowDisclosure(
                "Smart Low-Confidence Escalation",
                help: "Click anywhere on this row to configure optional fallback re-verification for weak Stage 2 OCR cues",
                isExpanded: $showEscalation
            ) {
                HStack(spacing: Space.xs) {
                    Toggle(
                        "Escalate low-confidence cues automatically",
                        isOn: Binding(
                            get: { engines.configuration.enableStage2Escalation },
                            set: { value in
                                engines.update(actionName: "Toggle Stage 2 Escalation", undoManager: undoManager) {
                                    $0.enableStage2Escalation = value
                                }
                            }
                        )
                    )
                    .help("Re-verify only low-confidence (< 72%), post-retry clipped, or severely disagreeing cues using a stronger fallback model")

                    InfoPopoverButton(
                        title: "Smart Stage 2 Low-Confidence Escalation",
                        message: "Runs your fast primary Vision OCR model (such as local MLX or Gemini Flash) on the full episode, then automatically re-checks only low-confidence (< 72%), post-retry clipped, or severely disagreeing cues with a stronger fallback model.\n\nClean high- and medium-confidence cues are never sent twice, and the Max Cues cap prevents runaway API spend."
                    )
                }

                if engines.configuration.enableStage2Escalation {
                    let escProvider = engines.configuration.stage2EscalationProvider
                    let escModels = engines.modelsForStage2Engine(
                        escProvider,
                        remoteServerID: engines.configuration.stage2EscalationRemoteServerID,
                        modelCache: model.modelCache
                    )

                    AdaptiveOptionPicker(
                        "Escalation provider",
                        options: Stage2VisionEngine.allCases,
                        selection: Binding(
                            get: { escProvider },
                            set: { value in
                                engines.update(actionName: "Change Escalation Provider", undoManager: undoManager) {
                                    $0.stage2EscalationProvider = value
                                    if value == .mlxVLM {
                                        $0.stage2EscalationModel = model.modelCache.startingModel(for: .visionOCR, recommended: model.modelCache.recommendedVisionModelID)
                                    } else if value == .geminiAPI {
                                        $0.stage2EscalationModel = engines.preferredGeminiModel
                                    } else if value == .remoteLAN {
                                        let server = engines.remoteServer(id: $0.stage2EscalationRemoteServerID)
                                        $0.stage2EscalationRemoteServerID = server?.id
                                        if let firstModel = server?.discoveredModels.first ?? value.recommendedModels.first {
                                            $0.stage2EscalationModel = firstModel
                                        }
                                    } else if let first = value.recommendedModels.first {
                                        $0.stage2EscalationModel = first
                                    }
                                }
                            }
                        ),
                        help: "Choose the stronger fallback Vision OCR provider for escalated low-confidence cues"
                    ) { $0.title }

                    if escProvider == .remoteLAN {
                        RemoteServerSelectionRow(
                            compatibleServers: engines.remoteServersForVisionLLM,
                            selectedServerID: Binding(
                                get: { engines.configuration.stage2EscalationRemoteServerID },
                                set: { newID in
                                    engines.update(actionName: "Select Escalation LAN Server", undoManager: undoManager) {
                                        $0.stage2EscalationRemoteServerID = newID
                                    }
                                }
                            )
                        ) { server in
                            if let first = server.discoveredModels.first {
                                engines.update(actionName: "Select Escalation Model", undoManager: undoManager) {
                                    $0.stage2EscalationModel = first
                                }
                            }
                        }
                    }

                    ModelSelectorRow(
                        title: "Escalation model",
                        local: escProvider.apiKeyAccount == nil,
                        recommended: escModels,
                        allowCustomInput: escProvider != .paddleOCR,
                        helpText: "Select the stronger fallback model used to re-verify weak cues",
                        choices: engines.escalationChoices(modelCache: model.modelCache),
                        selection: Binding(
                            get: { engines.configuration.stage2EscalationModel },
                            set: { value in
                                engines.update(actionName: "Change Escalation Model", undoManager: undoManager) {
                                    $0.stage2EscalationModel = value
                                }
                            }
                        )
                    )

                    if let escAccount = escProvider.apiKeyAccount, escAccount != activeEngine.apiKeyAccount {
                        KeychainKeyRow(account: escAccount)
                    }

                    Stepper(
                        value: Binding(
                            get: { engines.configuration.stage2EscalationMaxCues },
                            set: { value in
                                engines.update(actionName: "Change Max Escalated Cues", undoManager: undoManager) {
                                    $0.stage2EscalationMaxCues = value
                                }
                            }
                        ),
                        in: 10...100,
                        step: 5
                    ) {
                        LabeledContent("Max cues per episode") {
                            Text("\(engines.configuration.stage2EscalationMaxCues) cues")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    .help("Maximum number of weak cues escalated per episode to cap API spend (default 40)")

                    if escProvider == activeEngine,
                       engines.configuration.stage2EscalationModel.caseInsensitiveCompare(engines.configuration.stage2Model) == .orderedSame
                    {
                        HStack(spacing: Space.xs) {
                            Image(systemName: "info.circle")
                                .foregroundStyle(Surface.warning)
                            Text("Escalation is skipped while provider and model match primary Stage 2.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            FullRowDisclosure(
                "Advanced Parameters",
                help: "Click anywhere on this row to show or hide Stage 2 batching, thinking level, and endpoint parameters",
                isExpanded: $showAdvanced
            ) {
                if activeEngine == .geminiAPI {
                    let supportedThinking = GeminiModelCatalog.supportedThinkingLevels(for: engines.configuration.stage2Model)
                    HStack(spacing: Space.xs) {
                        AdaptiveOptionPicker(
                            "Thinking level",
                            options: supportedThinking,
                            selection: Binding(
                                get: {
                                    GeminiModelCatalog.clampedThinkingLevel(
                                        engines.configuration.stage2GeminiThinkingLevel,
                                        for: engines.configuration.stage2Model
                                    )
                                },
                                set: { value in
                                    engines.update(actionName: "Change Stage 2 Thinking Level", undoManager: undoManager) {
                                        $0.stage2GeminiThinkingLevel = value
                                    }
                                }
                            ),
                            help: "Gemini thinking_level sent with Stage 2 OCR requests (Low is fastest and lowest cost for verbatim OCR)"
                        ) { $0.title }

                        InfoPopoverButton(
                            title: "Gemini Thinking Level",
                            message: "Controls Gemini reasoning depth (thinking_level):\n\n• Minimal: Fastest, with the fewest thinking tokens (gemini-helium only)\n• Low (Default for OCR): Fast, low-cost verbatim transcription\n• Medium / High: Deeper disambiguation for ambiguous fonts or dual speakers\n• XHigh: Maximum reasoning depth (supported on gemini-helium and gemini-4-neon; gemini-4-carbon supports Low–High)\n\nThinking tokens are billed as output."
                        )
                    }

                    HStack(spacing: Space.xs) {
                        AdaptiveOptionPicker(
                            "On daily quota limit",
                            options: GeminiDailyQuotaAction.allCases,
                            selection: Binding(
                                get: { engines.configuration.geminiDailyQuotaAction },
                                set: { value in
                                    engines.update(actionName: "Change Daily Quota Action", undoManager: undoManager) {
                                        $0.geminiDailyQuotaAction = value
                                    }
                                }
                            ),
                            help: "Choose what happens if Gemini Free-Tier hits its daily request quota (RPD)"
                        ) { $0.title }

                        InfoPopoverButton(
                            title: "Gemini Rate-Limit Checkpointing & Daily Quota",
                            message: "Every completed contact-sheet batch is checkpointed immediately to disk so no API calls are wasted.\n\n• Short per-minute limits (429 RPM/TPM): automatically pauses with a live countdown and resumes.\n• Daily quota exhaustion (RPD): either pauses cleanly in 'Paused (Rate Limited)' with a one-click Resume Now button, or falls back to your configured Local MLX / LAN model."
                        )
                    }
                }

                if engines.configuration.geminiDailyQuotaAction == .fallbackLocalOrLAN {
                    Picker("Gemini fallback", selection: Binding(
                        get: { engines.configuration.geminiFallbackRemoteServerID },
                        set: { id in
                            engines.update(actionName: "Select Gemini Fallback", undoManager: undoManager) {
                                $0.geminiFallbackRemoteServerID = id
                            }
                        }
                    )) {
                        Text("Local model").tag(UUID?.none)
                        ForEach(engines.remoteServers) { server in
                            Text(server.name).tag(Optional(server.id))
                        }
                    }
                    .help("Use this server for compatible stages. Other stages use the local model.")
                }

                Stepper(
                    value: Binding(
                        get: { engines.configuration.stage2BatchSize },
                        set: { value in
                            engines.update(actionName: "Change Contact Sheet Batch Size", undoManager: undoManager) {
                                $0.stage2BatchSize = value
                            }
                        }
                    ),
                    in: 5...24,
                    step: 1
                ) {
                    LabeledContent("Contact sheet batch size") {
                        Text("\(engines.configuration.stage2BatchSize) cues")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                .help("Number of cropped cues packed into each Stage 2 contact sheet (up to 24 with automatic dark-margin trimming and 2-column packing). Local vision models read one cue at a time instead")

                HStack(spacing: Space.xs) {
                    Toggle(
                        "Skip VLM on high-confidence clean bitmap lines",
                        isOn: Binding(
                            get: { engines.configuration.stage2SkipVLMOnHighConfidenceBitmap },
                            set: { value in
                                engines.update(actionName: "Toggle Bitmap Fast-Path", undoManager: undoManager) {
                                    $0.stage2SkipVLMOnHighConfidenceBitmap = value
                                }
                            }
                        )
                    )
                    .help("Skip sending clean VobSub/VOB bitmap lines with >= 94% Apple Vision confidence to the Stage 2 VLM to save API credits")

                    InfoPopoverButton(
                        title: "Bitmap Fast-Path vs. Max Accuracy",
                        message: "When enabled for VobSub (.idx/.sub) or DVD VOB+IFO inputs, crisp bitmap lines where Apple Vision already scores >= 94% with zero ambiguous glyphs bypass Stage 2 Vision LLM to cut API credit usage.\n\nKeep OFF for Max Accuracy (every line still goes through Vision LLM for italics, dual-speaker separation, and typesetting classification)."
                    )
                }

                LabeledContent("Temperature") {
                    Text(String(format: "%.2f", engines.configuration.stage2Temperature))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .help("Sampling temperature (0.00 keeps OCR deterministic)")

                if activeEngine == .openAICustomVision || activeEngine == .ollamaLlamaCpp ||
                    (engines.configuration.enableStage2Escalation &&
                     [.openAICustomVision, .ollamaLlamaCpp].contains(engines.configuration.stage2EscalationProvider)) {
                    TextField(
                        "Custom endpoint URL",
                        text: Binding(
                            get: { engines.configuration.stage2CustomBaseURL },
                            set: { value in
                                engines.update(actionName: "Change Custom Endpoint URL", undoManager: undoManager) {
                                    $0.stage2CustomBaseURL = value
                                }
                            }
                        ),
                        prompt: Text("http://localhost:11434/v1")
                    )
                    .textFieldStyle(.roundedBorder)
                    .font(.callout.monospaced())
                    .help("Use /v1 for OpenAI-compatible servers, including LM Studio and llama.cpp. Leave it off for native Ollama.")
                }
            }
        } header: {
            Text(PipelineStage.stage2VisionOCR.title)
        }
    }
}

/// Shown wherever a Local LLM is chosen.
private struct LocalThinkingCaption: View {
    var body: some View {
        Text("Gemma 4 and Qwen think before they answer. This is more accurate and takes longer.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Stage 2.5

private struct Stage25Card: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @State private var showAdvanced = false
    @FocusState private var configureTranslator: Bool

    var body: some View {
        let engines = model.engines
        let translator = engines.configuration.translatorEngine
        let translatorModels = engines.modelsForStage25Translator(modelCache: model.modelCache)

        Section {
            StageCardHeader(stage: .stage25Enrichment)

            let romanizer = engines.configuration.romanizerEngine
            AdaptiveOptionPicker(
                "Romanizer",
                options: RomanizerEngine.allCases,
                selection: Binding(
                    get: { engines.configuration.romanizerEngine },
                    set: { value in
                        engines.update(actionName: "Change Romanizer Engine", undoManager: undoManager) {
                            $0.romanizerEngine = value
                        }
                    }
                ),
                help: romanizer.explanation
            ) { $0.title }
            Text(romanizer.explanation)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .id("engines-romanizer")

            if romanizer == .llm {
                let check = engines.readinessContext(model.modelCache).llmCheck(config: engines.configuration)
                if !check.status.isReady {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Label(check.detail, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(Surface.warning)
                        HStack(spacing: Space.sm) {
                            Button("Configure LLM…") { configureTranslator = true }
                                .help("Choose an LLM under STT Translator below")
                            if check.status.needsDependencies {
                                Button("Open Dependencies…") { model.settingsTab = .dependencies }
                            } else if translator == .remoteLAN {
                                Button("Test Server") {
                                    Task { await engines.refreshReadiness(for: [.stage25Enrichment], modelCache: model.modelCache) }
                                }
                            }
                        }
                        .buttonStyle(.link)
                        .controlSize(.small)
                    }
                }
            }

            AdaptiveOptionPicker(
                "STT Translator",
                options: TranslatorEngine.allCases,
                selection: Binding(
                    get: { translator },
                    set: { value in
                        engines.update(actionName: "Change STT Translator Engine", undoManager: undoManager) {
                            $0.translatorEngine = value
                            if value == .cloudLLM {
                                $0.translatorModel = engines.preferredGeminiModel
                            } else if value == .localLLM {
                                $0.translatorModel = model.modelCache.startingModel(
                                    for: .textAndTranslation, recommended: model.modelCache.recommendedLocalLLMModelID
                                )
                            } else if value == .remoteLAN {
                                let server = engines.remoteServer(id: $0.stage25RemoteServerID)
                                $0.stage25RemoteServerID = server?.id
                                if let firstModel = server?.discoveredModels.first ?? value.recommendedModels.first {
                                    $0.translatorModel = firstModel
                                }
                            } else if let first = value.recommendedModels.first {
                                $0.translatorModel = first
                            }
                        }
                    }
                ),
                help: "Choose the engine that translates spoken audio transcripts into English for Sub Review"
            ) { $0.title }
            .focused($configureTranslator)

            if translator == .appleFoundationModels {
                Text("Translation runs on this Mac in batches of up to six lines. Deterministic Local uses the macOS dictionary.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if translator != .disabled {
                if translator == .remoteLAN {
                    RemoteServerSelectionRow(
                        compatibleServers: engines.remoteServersForVisionLLM,
                        selectedServerID: Binding(
                            get: { engines.configuration.stage25RemoteServerID },
                            set: { newID in
                                engines.update(actionName: "Select Stage 2.5 LAN Server", undoManager: undoManager) {
                                    $0.stage25RemoteServerID = newID
                                }
                            }
                        )
                    ) { server in
                        if let first = server.discoveredModels.first {
                            engines.update(actionName: "Select Translator Model", undoManager: undoManager) {
                                $0.translatorModel = first
                            }
                        }
                    }
                }

                HStack(alignment: .top, spacing: Space.sm) {
                    ModelSelectorRow(
                        title: "Translator model",
                        local: translator.apiKeyAccount == nil,
                        recommended: translatorModels,
                        allowCustomInput: true,
                        helpText: "Select the translator model or enter a custom model slug",
                        choices: engines.translatorChoices(modelCache: model.modelCache),
                        selection: Binding(
                            get: { engines.configuration.translatorModel },
                            set: { value in
                                engines.update(actionName: "Change Translator Model", undoManager: undoManager) {
                                    $0.translatorModel = value
                                }
                            }
                        )
                    )
                    if translator == .cloudLLM {
                        GeminiRefreshButton()
                    }
                }

                if translator == .localLLM {
                    if let spec = model.modelCache.spec(forRepoID: engines.configuration.translatorModel), spec.isJapaneseTranslator {
                        Label(spec.note, systemImage: "star.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    LocalThinkingCaption()
                }

                if let account = translator.apiKeyAccount {
                    KeychainKeyRow(account: translator == .cloudLLM ? engines.configuration.translatorKeyAccount : account)
                }
            }

            FullRowDisclosure(
                "Advanced Parameters",
                help: "Click anywhere on this row to show or hide Stage 2.5 enrichment batch parameters",
                isExpanded: $showAdvanced
            ) {
                Stepper(
                    value: Binding(
                        get: { engines.configuration.stage25BatchSize },
                        set: { value in
                            engines.update(actionName: "Change Enrichment Batch Size", undoManager: undoManager) {
                                $0.stage25BatchSize = value
                            }
                        }
                    ),
                    in: 5...60,
                    step: 5
                ) {
                    LabeledContent("Context batch size") {
                        Text("\(engines.configuration.stage25BatchSize) segments")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                .help("Number of consecutive STT segments translated together with Show Glossary context")
            }
        } header: {
            Text(PipelineStage.stage25Enrichment.title)
        }
    }
}

// MARK: - Stage 3.5

private struct Stage35Card: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @State private var showAdvanced = false

    var body: some View {
        let engines = model.engines
        let qaEngine = engines.configuration.stage35Engine
        let qaModels = engines.modelsForStage35QA(modelCache: model.modelCache)

        Section {
            StageCardHeader(stage: .stage35TranslationQA)

            AdaptiveOptionPicker(
                "QA Engine",
                options: Stage35QAEngine.allCases,
                selection: Binding(
                    get: { qaEngine },
                    set: { value in
                        engines.update(actionName: "Change Stage 3.5 QA Engine", undoManager: undoManager) {
                            $0.stage35Engine = value
                            if value == .geminiAPI {
                                $0.stage35Model = engines.preferredGeminiModel
                                $0.stage35GeminiThinkingLevel = GeminiModelCatalog.clampedThinkingLevel(
                                    $0.stage35GeminiThinkingLevel,
                                    for: $0.stage35Model
                                )
                            } else if value == .localLLM {
                                $0.stage35Model = model.modelCache.startingModel(
                                    for: .textAndTranslation, recommended: model.modelCache.recommendedLocalLLMModelID
                                )
                            } else if value == .remoteLAN {
                                let server = engines.remoteServer(id: $0.stage35RemoteServerID)
                                $0.stage35RemoteServerID = server?.id
                                if let firstModel = server?.discoveredModels.first ?? value.recommendedModels.first {
                                    $0.stage35Model = firstModel
                                }
                            } else if let first = value.recommendedModels.first {
                                $0.stage35Model = first
                            }
                        }
                    }
                ),
                help: "Choose an optional independent LLM to audit verified subtitles against spoken audio"
            ) { $0.title }

            if qaEngine == .appleFoundationModels {
                Text("Apple Intelligence checks translations and powers Dialogue Polisher, Glossary, AI Drafts and AI Chapters on this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if qaEngine != .disabled {
                if qaEngine == .remoteLAN {
                    RemoteServerSelectionRow(
                        compatibleServers: engines.remoteServersForVisionLLM,
                        selectedServerID: Binding(
                            get: { engines.configuration.stage35RemoteServerID },
                            set: { newID in
                                engines.update(actionName: "Select Stage 3.5 LAN Server", undoManager: undoManager) {
                                    $0.stage35RemoteServerID = newID
                                }
                            }
                        )
                    ) { server in
                        if let first = server.discoveredModels.first {
                            engines.update(actionName: "Select QA Model", undoManager: undoManager) {
                                $0.stage35Model = first
                            }
                        }
                    }
                }

                HStack(alignment: .top, spacing: Space.sm) {
                    ModelSelectorRow(
                        title: "QA model",
                        local: qaEngine.apiKeyAccount == nil,
                        recommended: qaModels,
                        allowCustomInput: true,
                        helpText: "Select the QA review model or enter a custom model slug",
                        choices: engines.qaChoices(modelCache: model.modelCache),
                        selection: Binding(
                            get: { engines.configuration.stage35Model },
                            set: { value in
                                engines.update(actionName: "Change QA Model", undoManager: undoManager) {
                                    $0.stage35Model = value
                                    $0.stage35GeminiThinkingLevel = GeminiModelCatalog.clampedThinkingLevel(
                                        $0.stage35GeminiThinkingLevel,
                                        for: value
                                    )
                                }
                            }
                        )
                    )
                    if qaEngine == .geminiAPI {
                        GeminiRefreshButton()
                    }
                }

                if qaEngine == .localLLM { LocalThinkingCaption() }

                if let account = qaEngine.apiKeyAccount {
                    KeychainKeyRow(account: account)
                }

                FullRowDisclosure(
                    "Advanced Parameters",
                    help: "Click anywhere on this row to show or hide Stage 3.5 QA thinking level and sampling parameters",
                    isExpanded: $showAdvanced
                ) {
                    if qaEngine == .geminiAPI {
                        let supportedThinking = GeminiModelCatalog.supportedThinkingLevels(for: engines.configuration.stage35Model)
                        HStack(spacing: Space.xs) {
                            AdaptiveOptionPicker(
                                "Thinking level",
                                options: supportedThinking,
                                selection: Binding(
                                    get: {
                                        GeminiModelCatalog.clampedThinkingLevel(
                                            engines.configuration.stage35GeminiThinkingLevel,
                                            for: engines.configuration.stage35Model
                                        )
                                    },
                                    set: { value in
                                        engines.update(actionName: "Change QA Thinking Level", undoManager: undoManager) {
                                            $0.stage35GeminiThinkingLevel = value
                                        }
                                    }
                                ),
                                help: "Gemini thinking_level for Stage 3.5 Translation QA (Medium or High recommended for idiom review)"
                            ) { $0.title }

                            InfoPopoverButton(
                                title: "QA Thinking Level",
                                message: "Medium or High gives Gemini room to compare idioms and cultural nuance between the source audio transcript and OCR subtitles without rewriting lines automatically. gemini-4-carbon supports Low–High, gemini-4-neon also supports XHigh, and gemini-helium supports Minimal–XHigh."
                            )
                        }
                    }

                    let temperature = String(format: "%.2f", engines.configuration.stage35Temperature)
                    LabeledContent("Temperature") {
                        Text(qaEngine == .localLLM ? "Set by the model" : temperature)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .help(
                        qaEngine == .localLLM
                            ? "Gemma 4 and Qwen use the settings their makers recommend. Other local models use \(temperature)."
                            : "Sampling temperature used for advisory translation QA notes"
                    )
                }
            }
        } header: {
            Text(PipelineStage.stage35TranslationQA.title)
        } footer: {
            Text("Translation QA flags suspected mistranslations for review and never alters your subtitle text automatically.")
        }
    }
}

// MARK: - Shared Stage Helpers

private struct GeminiRefreshButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button {
            Task { await model.engines.refreshGeminiModels() }
        } label: {
            if model.engines.isRefreshingGeminiModels {
                ProgressView()
                    .controlSize(.small)
            } else {
                Label("Refresh Models", systemImage: "arrow.clockwise")
                    .labelStyle(.iconOnly)
            }
        }
        .controlSize(.small)
        .disabled(model.engines.isRefreshingGeminiModels || !model.engines.hasAPIKey(for: .gemini))
        .help("Query Google's live Gemini API (/v1beta/models) to refresh available Gemini 3.x and 4.x models")
        .accessibilityLabel("Refresh Models")
    }
}

private struct AppleSpeechSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        let engines = model.engines
        let config = engines.configuration
        let locale = model.settingsSpeechLocale
        let check = engines.check(for: .stage15AudioSTT, modelCache: model.modelCache, speechLocale: locale)
        AdaptiveOptionPicker(
            "Language Hint", options: [STTLanguageHintMode.autoFromMKV, .autoDetect, .explicit],
            selection: Binding(get: { config.sttLanguageHintMode }, set: { mode in
                engines.update(actionName: "Change Speech Language", undoManager: undoManager) {
                    $0.sttLanguageHintMode = mode
                }
            }), help: "Episode overrides take priority. SpeechAnalyzer uses one language per run."
        ) { $0 == .autoDetect ? "Show Preset" : $0.title }
        if config.sttLanguageHintMode == .explicit {
            TextField("Language code", text: Binding(get: { config.sttExplicitLanguageCodes.joined(separator: ",") },
                set: { value in
                    engines.update(actionName: "Change Speech Language", undoManager: undoManager) {
                        $0.sttExplicitLanguageCodes = value.components(separatedBy: ",")
                    }
                }), prompt: Text("ja-JP"))
                .help("Enter a BCP-47 language code. SpeechAnalyzer uses the first code.")
        }
        LabeledContent("Speech Model", value: locale)
            .help("Uses the episode override, selected audio track or Show Preset. Includes word timing when available.")
        if let downloading = engines.downloadingSpeechLocale {
            HStack(spacing: Space.sm) {
                if let progress = engines.speechProgress {
                    ProgressView(progress).progressViewStyle(.linear)
                } else {
                    ProgressView().controlSize(.small)
                }
                Text("Downloading \(downloading)")
                Button("Cancel") { engines.cancelSpeechDownload() }
                    .help("Cancel the speech model download")
            }
        } else if let missing = check.speechDownloadLocale {
            Button("Download Speech Model") { engines.downloadSpeechModel(missing) }
                .help("Ask macOS to download and install the speech model for \(missing)")
        }
        if let message = engines.speechMessage {
            Text(message).font(.caption).foregroundStyle(Surface.warning)
        }
    }
}

private struct StageCardHeader: View {
    @Environment(AppModel.self) private var model
    let stage: PipelineStage

    var body: some View {
        let locale = stage == .stage15AudioSTT && model.engines.configuration.stage15Engine == .appleSpeechAnalyzer
            ? model.settingsSpeechLocale : nil
        let check = model.engines.check(for: stage, modelCache: model.modelCache, speechLocale: locale)
        let status = check.status
        let isTesting = model.engines.testingStages.contains(stage)

        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.sm) {
                StatusBadge(title: status.badgeTitle, symbol: status.symbol, tone: status.tone)

                if status == .appleIntelligenceOff {
                    Button("Open System Settings…") { model.engines.openAppleIntelligenceSettings() }
                        .buttonStyle(.link)
                        .help("Enable Apple Intelligence in Apple Intelligence & Siri")
                } else if check.needsDependencies {
                    Button("Open Dependencies") {
                        model.settingsTab = .dependencies
                    }
                    .buttonStyle(.link)
                    .controlSize(.small)
                    .help("Install missing packages or download local weights")
                }

                Spacer()

                if isTesting {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Button("Test Engine") {
                        Task {
                            await model.engines.testEngine(
                                for: stage,
                                dependencies: model.dependencies,
                                modelCache: model.modelCache,
                                workerSync: model.workerSync, speechLocale: locale
                            )
                        }
                    }
                    .controlSize(.small)
                    .disabled(status == .disabled)
                    .help("Check prerequisites for \(stage.title)")
                    .accessibilityLabel("Test Engine for \(stage.title)")
                }
            }

            if !check.detail.isEmpty {
                Text(check.detail)
                    .font(.caption)
                    .foregroundStyle(status.tone.foreground)
            }
        }
    }
}

extension EngineReadinessStatus {
    var tone: StatusTone {
        switch self {
        case .ready: .ready
        case .packageNotInstalled, .weightsNotDownloaded, .notVerified, .notTested, .modelNotPulled: .warning
        case .modelDownloading, .appleIntelligenceOff, .unavailable: .warning
        case .deviceUnsupported, .unsupportedLocale: .error
        case .notConfigured, .disabled: .neutral
        case .serverOffline, .unreachable, .authFailed, .apiKeyMissing: .error
        }
    }
}

private struct ModelSelectorRow: View {
    let title: String
    let local: Bool
    let recommended: [String]
    let allowCustomInput: Bool
    let helpText: String
    /// 18g: only the models on this Mac, for an engine that loads them itself. Nil for a server or a cloud provider.
    var choices: LocalModelChoices? = nil
    @Binding var selection: String
    @State private var isCustomMode: Bool = false

    private static let customTag = "__custom__"
    private static let customTitle = "Custom Model ID…"

    private func label(for modelID: String) -> String {
        local ? modelID : "\(modelID) · \(HostedModelDescriptor(id: modelID).pricingTier.badgeTitle)"
    }

    var body: some View {
        let descriptor = HostedModelDescriptor(id: selection, local: local)
        let tier = descriptor.pricingTier
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.xs) {
                StatusBadge(
                    title: tier.badgeTitle,
                    symbol: local ? "desktopcomputer" : (tier == .optionalFreeAPI ? "gift" : "creditcard"),
                    tone: local ? .neutral : .info
                )
                .help(descriptor.freeTierSummary ?? (local ? "Local or LAN inference" : "Requires paid API access"))
                if !local {
                    InfoPopoverButton(
                        title: "API Access & Privacy",
                        message: (descriptor.freeTierSummary ?? "Plan for paid API access.") +
                            "\n\nFree API indicates an available plan. Your key determines billing. Google AI Studio’s Free Tier is rate-limited. Google says Free Tier data may be used to improve Google products. Standard Paid Tier data is excluded from product improvement."
                    )
                }
            }
            if let choices {
                InstalledModelPicker(title: title, choices: choices, helpText: helpText, selection: $selection)
            } else if !allowCustomInput {
                AdaptiveOptionPicker(title, options: recommended, selection: $selection, help: helpText) { label(for: $0) }
            } else {
                AdaptiveOptionPicker(
                    title,
                    options: recommended + [Self.customTag],
                    selection: Binding(
                        get: {
                            if isCustomMode || !recommended.contains(selection) {
                                return Self.customTag
                            }
                            return selection
                        },
                        set: { newValue in
                            if newValue == Self.customTag {
                                isCustomMode = true
                            } else {
                                isCustomMode = false
                                selection = newValue
                            }
                        }
                    ),
                    help: helpText
                ) { id in
                    id == Self.customTag ? Self.customTitle : label(for: id)
                }

                if isCustomMode || !recommended.contains(selection) {
                    TextField("Custom model identifier", text: $selection)
                        .textFieldStyle(.roundedBorder)
                        .font(.callout.monospaced())
                        .help("Enter any custom preview model ID or Hugging Face repo slug")
                }
            }
        }
    }
}

/// 18g: the installed models for one job. Without any it says so and leads to Dependencies. A saved model whose files are
/// gone keeps its place, with a warning beside the models that are there.
private struct InstalledModelPicker: View {
    let title: String
    let choices: LocalModelChoices
    let helpText: String
    @Binding var selection: String
    @Environment(AppModel.self) private var model

    private func label(_ id: String) -> String { model.modelCache.pickerLabel(forRepoID: id) }

    var body: some View {
        switch choices.state {
        case .checking:
            LabeledContent(title) {
                HStack(spacing: Space.xs) {
                    ProgressView().controlSize(.small)
                    Text("Checking installed models…").foregroundStyle(.secondary)
                }
            }
        case .noneInstalled:
            LabeledContent(title) {
                Button("Install Models…", action: openDependencies)
                    .controlSize(.small)
                    .help("Open Settings > Dependencies at the models for this stage")
                    .accessibilityLabel("Install Models. \(choices.emptyTitle)")
            }
            Label(choices.emptyTitle, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(Surface.warning)
                .fixedSize(horizontal: false, vertical: true)
            Text("Your choice stays: \(choices.savedName)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .savedIsMissing:
            LabeledContent(title) {
                Menu("Choose Installed Model") {
                    ForEach(choices.installedIDs, id: \.self) { id in
                        Button(label(id)) { selection = id }
                    }
                }
                .fixedSize()
                .help(helpText)
            }
            WrappingRow(spacing: Space.sm) {
                StatusBadge(title: choices.missingTitle, symbol: "exclamationmark.triangle.fill", tone: .warning)
                    .help("This model is still your choice, but its files are not on this Mac. Install it again or choose an installed one.")
                Button("Open Dependencies…", action: openDependencies)
                    .buttonStyle(.link)
                    .controlSize(.small)
                    .help("Open Settings > Dependencies to install \(choices.savedName)")
            }
        case .ready:
            AdaptiveOptionPicker(
                title, options: choices.installedIDs, selection: Binding(get: { choices.savedID }, set: { selection = $0 }), help: helpText,
                currentValueLabel: { model.modelCache.spec(forRepoID: $0)?.pickerTitle ?? $0 }
            ) { choices.installed.count == 1 ? model.modelCache.spec(forRepoID: $0)?.pickerTitle ?? $0 : label($0) }
            // The closed picker shows a short name, so the sizes and the full repository ID stay readable below it.
            if let status = choices.installed.first(where: { $0.spec.repoID == choices.savedID }) {
                Text(status.spec.pickerSizing(actualDiskBytes: status.sizeBytes))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(choices.savedID)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .help("Hugging Face repository: \(choices.savedID)")
        }
    }

    private func openDependencies() {
        let cache = model.modelCache
        let sections = LocalModelSections(cache.statuses, budgetGB: cache.effectiveBudgetGB)
        if let target = choices.dependenciesTarget(in: sections) {
            model.showDependencies(at: target)
        } else {
            model.settingsTab = .dependencies
        }
    }
}

private struct KeychainKeyRow: View {
    @Environment(AppModel.self) private var model
    let account: APIKeyAccount
    @State private var draftKey: String = ""

    var body: some View {
        let isStored = model.engines.hasAPIKey(for: account)
        HStack(spacing: Space.sm) {
            SecureField(
                account.label,
                text: $draftKey,
                prompt: Text(isStored ? "Saved in Keychain" : "Paste API key")
            )
            .textFieldStyle(.roundedBorder)
            .help("\(isStored ? "Enter a new key to replace the saved one. " : "")Stored securely in macOS Keychain under \(AppConstants.keychainService), never in UserDefaults")
            .accessibilityHint("Stored securely in macOS Keychain under \(AppConstants.keychainService)")
            .onSubmit { saveKey() }

            keyInfoPopover

            Button("Save") {
                saveKey()
            }
            .controlSize(.small)
            .disabled(draftKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .help("Save this API key into macOS Keychain")

            if isStored {
                Button("Remove", role: .destructive) {
                    model.engines.deleteAPIKey(for: account)
                    draftKey = ""
                }
                .controlSize(.small)
                .help("Delete the stored \(account.label) from macOS Keychain")
                .accessibilityLabel("Remove \(account.label)")
            }
        }
    }

    @ViewBuilder
    private var keyInfoPopover: some View {
        switch account {
        case .gemini:
            InfoPopoverButton(
                title: "Gemini API Key",
                message: "1. Sign in to Google AI Studio.\n2. Click Create API key and copy the key.\n3. Paste it here and click Save.\n\nSaving automatically queries live Gemini 3.x and 4.x models enabled for your key.",
                linkTitle: "Open Google AI Studio",
                linkURL: URL(string: "https://aistudio.google.com/apikey")!
            )
        case .openAICustom, .translationQA:
            InfoPopoverButton(
                title: "OpenAI / Claude / Custom Vision API",
                message: "Create an API key in your OpenAI or Anthropic dashboard, or connect a local OpenAI-compatible server under Advanced Parameters:\n\n• Ollama: http://localhost:11434/v1\n• LM Studio: http://localhost:1234/v1\n• oMLX: http://localhost:8000/v1"
            )
        case .cloudSTT:
            InfoPopoverButton(
                title: "Cloud STT API Key",
                message: "Paste your OpenAI or compatible speech-to-text API key. Stored only in macOS Keychain."
            )
        case .deepl:
            InfoPopoverButton(
                title: "DeepL / Translator API Key",
                message: "Create an authentication key in your DeepL API account settings and paste it here."
            )
        }
    }

    private func saveKey() {
        let trimmed = draftKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if model.engines.saveAPIKey(trimmed, for: account) {
            draftKey = ""
        }
    }
}

private struct STTHintSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @State private var expanded = false
    let capabilities: ASRModelCapabilities

    private func setting<Value: Sendable>(_ path: WritableKeyPath<EngineConfiguration, Value> & Sendable) -> Binding<Value> {
        Binding(
            get: { model.engines.configuration[keyPath: path] },
            set: { value in
                model.engines.update(actionName: "Change STT Settings", undoManager: undoManager) {
                    $0[keyPath: path] = value
                }
            }
        )
    }

    private func csv(_ path: WritableKeyPath<EngineConfiguration, [String]> & Sendable) -> Binding<String> {
        let values = setting(path)
        return Binding(
            get: { values.wrappedValue.joined(separator: ",") },
            set: { values.wrappedValue = $0.components(separatedBy: ",") }
        )
    }

    var body: some View {
        let config = model.engines.configuration
        FullRowDisclosure(
            "Language Hints & Custom Vocabulary",
            help: "Configure audio language, names, speaker labels and word timing",
            isExpanded: $expanded
        ) {
            HStack(spacing: Space.xs) {
                AdaptiveOptionPicker(
                    "Language Hint", options: STTLanguageHintMode.allCases,
                    selection: setting(\.sttLanguageHintMode),
                    help: "Use the selected track’s language tag, detect speech automatically, or supply language codes"
                ) { $0.title }
                InfoPopoverButton(
                    title: "Language Hints",
                    message: "A missing or unknown MKV tag enables automatic detection. Explicit language hints can improve custom vocabulary recognition on gemini-transcribe-1. Single-language engines use the first code."
                )
            }
            if config.sttLanguageHintMode == .explicit {
                TextField("Language codes", text: csv(\.sttExplicitLanguageCodes), prompt: Text("ja-JP, en-US"))
                    .help("Enter one or more comma-separated BCP-47 language codes")
                if config.sttHints(audioLanguageTag: nil).isEmpty {
                    Text("Enter a valid language code or speech will be detected automatically.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: Space.xs) {
                Toggle("Custom Vocabulary", isOn: setting(\.sttEnableCustomVocabulary))
                    .disabled(!capabilities.supportsCustomVocabulary)
                    .help("Bias recognition toward glossary names and extra terms")
                InfoPopoverButton(
                    title: "Custom Vocabulary",
                    message: capabilities.supportsCustomVocabulary
                        ? "Glossary and extra terms may be sent to the selected provider. Gemini accepts 1,000 terms. For best results use up to 100. Whisper prompts are limited to 900 characters. If Gemini rejects vocabulary with timing or speakers, the retry keeps timing and speakers."
                        : "Anime Whisper always bypasses initial prompts to prevent hallucinations. Haas MLX does not support vocabulary biasing."
                )
            }
            if capabilities.supportsCustomVocabulary && config.sttEnableCustomVocabulary {
                Toggle("Include Show Preset Glossary", isOn: setting(\.sttIncludeGlossaryInVocabulary))
                    .help("Include Show Preset terms before additional vocabulary")
                TextField("Extra terms", text: csv(\.sttExtraVocabularyTerms), prompt: Text("Names, places, phrases"))
                    .help("Separate additional terms with commas")
            }
            if capabilities.supportsFilesAPI {
                AdaptiveOptionPicker(
                    "Transcription", options: ["verbatim", "smart"], selection: setting(\.geminiTranscribeMode),
                    help: "Smart cleans up speech and turns off speaker and word timing features"
                ) { $0.capitalized }
                if config.geminiTranscribeMode.lowercased() == "smart" {
                    Text("Smart mode omits speaker labels and word timestamps.").font(.caption)
                } else {
                    Toggle("Speaker Diarization", isOn: setting(\.geminiTranscribeEnableDiarization))
                        .help("Label speakers and split long audio into chunks of at most 14 minutes to stay under the 15-minute limit")
                    Toggle("Word-Level Timestamps", isOn: setting(\.geminiTranscribeEnableWordTimestamps))
                        .help("Use word timing to group verbatim text into subtitle cues")
                }
            }
        }
    }
}

struct EpisodeLanguageHintPicker: View {
    @Environment(AppModel.self) private var model
    let tag: String?
    @Binding var selection: String?

    var body: some View {
        let automatic = model.engines.configuration.stage15Engine == .appleSpeechAnalyzer ? "Show Preset" : "Auto-Detect"
        let mapped = STTLanguageHintHelper.bcp47(tag) ?? automatic
        let track = "MKV Track: \(tag ?? "und") → \(mapped)"
        let detect = STTLanguageHintMode.autoDetect.rawValue
        HStack(spacing: Space.xs) {
            Text(track).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(track)
            AdaptiveOptionPicker(
                "Language Hint", options: ["", detect] + STTLanguageHintHelper.commonCodes,
                selection: Binding(get: { selection ?? "" }, set: { selection = $0.isEmpty ? nil : $0 }),
                help: "Override speech recognition for this episode only. Settings restores your global preference."
            ) { value in
                value.isEmpty ? "Settings" : (value == detect ? automatic : value)
            }
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
        }
    }
}
