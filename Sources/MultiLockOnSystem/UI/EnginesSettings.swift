import MultiLockOnSystemKit
import SwiftUI

/// Settings > Engines & Pipeline: configure all 5 pluggable stages, Keychain API keys,
/// per-stage `Test Engine` diagnostics, and collapsed Advanced Parameters disclosures.
struct EnginesSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        let engines = model.engines

        Section {
            Picker(
                "Pipeline preset",
                selection: Binding(
                    get: { engines.activePreset },
                    set: { engines.applyPreset($0, undoManager: undoManager) }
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
        } header: {
            Text("Pipeline Preset")
        } footer: {
            Text("Switch presets here or from the main toolbar. Custom tweaks are preserved automatically.")
        }

        Stage1Card()
        Stage15Card()
        Stage2Card()
        Stage25Card()
        Stage35Card()
            .id("engines-bottom")
    }
}

// MARK: - Stage 1

private struct Stage1Card: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @State private var showAdvanced = false

    var body: some View {
        let engines = model.engines
        Section {
            StageCardHeader(stage: .stage1CueDetection)

            Picker(
                "Engine",
                selection: Binding(
                    get: { engines.configuration.stage1Engine },
                    set: { value in
                        engines.update(actionName: "Change Stage 1 Engine", undoManager: undoManager) {
                            $0.stage1Engine = value
                        }
                    }
                )
            ) {
                ForEach(Stage1Engine.allCases) { engine in
                    Text(engine.title).tag(engine)
                }
            }

            DisclosureGroup("Advanced Parameters", isExpanded: $showAdvanced) {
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
                LabeledContent("Cluster similarity") {
                    Text("\(Int(engines.configuration.stage1SimilarityThreshold * 100))%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text(PipelineStage.stage1CueDetection.title)
        }
    }
}

// MARK: - Stage 1.5

private struct Stage15Card: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @State private var showAdvanced = false

    var body: some View {
        let engines = model.engines
        let activeEngine = engines.configuration.stage15Engine

        Section {
            StageCardHeader(stage: .stage15AudioSTT)

            Picker(
                "Engine",
                selection: Binding(
                    get: { activeEngine },
                    set: { value in
                        engines.update(actionName: "Change Stage 1.5 Engine", undoManager: undoManager) {
                            $0.stage15Engine = value
                            if let first = value.recommendedModels.first {
                                $0.stage15Model = first
                            }
                        }
                    }
                )
            ) {
                ForEach(Stage15STTEngine.allCases) { engine in
                    Text(engine.title).tag(engine)
                }
            }

            if activeEngine != .disabled {
                ModelSelectorRow(
                    title: "Model",
                    recommended: activeEngine.recommendedModels,
                    selection: Binding(
                        get: { engines.configuration.stage15Model },
                        set: { value in
                            engines.update(actionName: "Change Stage 1.5 Model", undoManager: undoManager) {
                                $0.stage15Model = value
                            }
                        }
                    )
                )

                if activeEngine.requiresAPIKey {
                    KeychainKeyRow(account: .cloudSTT)
                }

                DisclosureGroup("Advanced Parameters", isExpanded: $showAdvanced) {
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
    @State private var showAdvanced = false

    var body: some View {
        let engines = model.engines
        let activeEngine = engines.configuration.stage2Engine

        Section {
            StageCardHeader(stage: .stage2VisionOCR)

            Picker(
                "Engine",
                selection: Binding(
                    get: { activeEngine },
                    set: { value in
                        engines.update(actionName: "Change Stage 2 Engine", undoManager: undoManager) {
                            $0.stage2Engine = value
                            if let first = value.recommendedModels.first {
                                $0.stage2Model = first
                            }
                        }
                    }
                )
            ) {
                ForEach(Stage2VisionEngine.allCases) { engine in
                    Text(engine.title).tag(engine)
                }
            }

            ModelSelectorRow(
                title: "Model",
                recommended: activeEngine.recommendedModels,
                selection: Binding(
                    get: { engines.configuration.stage2Model },
                    set: { value in
                        engines.update(actionName: "Change Stage 2 Model", undoManager: undoManager) {
                            $0.stage2Model = value
                        }
                    }
                )
            )

            if activeEngine == .geminiAPI {
                Picker(
                    "Media resolution",
                    selection: Binding(
                        get: { engines.configuration.stage2MediaResolution },
                        set: { value in
                            engines.update(actionName: "Change Media Resolution", undoManager: undoManager) {
                                $0.stage2MediaResolution = value
                            }
                        }
                    )
                ) {
                    ForEach(GeminiMediaResolution.allCases) { res in
                        Text(res.title).tag(res)
                    }
                }
            }

            if let account = activeEngine.apiKeyAccount {
                KeychainKeyRow(account: account)
            }

            DisclosureGroup("Advanced Parameters", isExpanded: $showAdvanced) {
                Stepper(
                    value: Binding(
                        get: { engines.configuration.stage2BatchSize },
                        set: { value in
                            engines.update(actionName: "Change Contact Sheet Batch Size", undoManager: undoManager) {
                                $0.stage2BatchSize = value
                            }
                        }
                    ),
                    in: 5...30,
                    step: 1
                ) {
                    LabeledContent("Contact sheet batch size") {
                        Text("\(engines.configuration.stage2BatchSize) cues")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }

                LabeledContent("Temperature") {
                    Text(String(format: "%.2f", engines.configuration.stage2Temperature))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text(PipelineStage.stage2VisionOCR.title)
        }
    }
}

// MARK: - Stage 2.5

private struct Stage25Card: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @State private var showAdvanced = false

    var body: some View {
        let engines = model.engines
        let translator = engines.configuration.translatorEngine

        Section {
            StageCardHeader(stage: .stage25Enrichment)

            Picker(
                "Romanizer",
                selection: Binding(
                    get: { engines.configuration.romanizerEngine },
                    set: { value in
                        engines.update(actionName: "Change Romanizer Engine", undoManager: undoManager) {
                            $0.romanizerEngine = value
                        }
                    }
                )
            ) {
                ForEach(RomanizerEngine.allCases) { engine in
                    Text(engine.title).tag(engine)
                }
            }

            Picker(
                "STT Translator",
                selection: Binding(
                    get: { translator },
                    set: { value in
                        engines.update(actionName: "Change STT Translator Engine", undoManager: undoManager) {
                            $0.translatorEngine = value
                            if let first = value.recommendedModels.first {
                                $0.translatorModel = first
                            }
                        }
                    }
                )
            ) {
                ForEach(TranslatorEngine.allCases) { engine in
                    Text(engine.title).tag(engine)
                }
            }

            if translator != .disabled {
                ModelSelectorRow(
                    title: "Translator model",
                    recommended: translator.recommendedModels,
                    selection: Binding(
                        get: { engines.configuration.translatorModel },
                        set: { value in
                            engines.update(actionName: "Change Translator Model", undoManager: undoManager) {
                                $0.translatorModel = value
                            }
                        }
                    )
                )

                if let account = translator.apiKeyAccount {
                    KeychainKeyRow(account: account)
                }
            }

            DisclosureGroup("Advanced Parameters", isExpanded: $showAdvanced) {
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

        Section {
            StageCardHeader(stage: .stage35TranslationQA)

            Picker(
                "QA Engine",
                selection: Binding(
                    get: { qaEngine },
                    set: { value in
                        engines.update(actionName: "Change Stage 3.5 QA Engine", undoManager: undoManager) {
                            $0.stage35Engine = value
                            if let first = value.recommendedModels.first {
                                $0.stage35Model = first
                            }
                        }
                    }
                )
            ) {
                ForEach(Stage35QAEngine.allCases) { engine in
                    Text(engine.title).tag(engine)
                }
            }

            if qaEngine != .disabled {
                ModelSelectorRow(
                    title: "QA model",
                    recommended: qaEngine.recommendedModels,
                    selection: Binding(
                        get: { engines.configuration.stage35Model },
                        set: { value in
                            engines.update(actionName: "Change QA Model", undoManager: undoManager) {
                                $0.stage35Model = value
                            }
                        }
                    )
                )

                if let account = qaEngine.apiKeyAccount {
                    KeychainKeyRow(account: account)
                }

                DisclosureGroup("Advanced Parameters", isExpanded: $showAdvanced) {
                    LabeledContent("Temperature") {
                        Text(String(format: "%.2f", engines.configuration.stage35Temperature))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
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

private struct StageCardHeader: View {
    @Environment(AppModel.self) private var model
    let stage: PipelineStage

    var body: some View {
        let status = model.engines.status(for: stage, modelCache: model.modelCache)
        let isTesting = model.engines.testingStages.contains(stage)
        let message = model.engines.testMessages[stage]

        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.sm) {
                StatusBadge(title: status.badgeTitle, symbol: status.symbol, tone: badgeTone(status))

                if status == .notDownloaded {
                    Button("Open Dependencies") {
                        model.settingsTab = .dependencies
                    }
                    .buttonStyle(.link)
                    .controlSize(.small)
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
                                modelCache: model.modelCache
                            )
                        }
                    }
                    .controlSize(.small)
                    .disabled(status == .disabled)
                    .accessibilityLabel("Test Engine for \(stage.title)")
                }
            }

            if let message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(isErrorTone(status) ? Surface.warning : .secondary)
            }
        }
    }

    private func badgeTone(_ status: EngineReadinessStatus) -> StatusTone {
        switch status {
        case .ready: .ready
        case .loadedInRAM: .info
        case .notDownloaded, .apiKeyMissing: .warning
        case .disabled: .neutral
        case .failed: .error
        }
    }

    private func isErrorTone(_ status: EngineReadinessStatus) -> Bool {
        switch status {
        case .notDownloaded, .apiKeyMissing, .failed: true
        default: false
        }
    }
}

private struct ModelSelectorRow: View {
    let title: String
    let recommended: [String]
    @Binding var selection: String
    @State private var isCustomMode: Bool = false

    private static let customTag = "__custom__"

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Picker(
                title,
                selection: Binding(
                    get: {
                        if isCustomMode || (!recommended.isEmpty && !recommended.contains(selection)) {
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
                )
            ) {
                ForEach(recommended, id: \.self) { modelID in
                    Text(modelID).tag(modelID)
                }
                Divider()
                Text("Custom Model ID…").tag(Self.customTag)
            }

            if isCustomMode || (!recommended.isEmpty && !recommended.contains(selection)) {
                TextField("Custom model identifier", text: $selection)
                    .textFieldStyle(.roundedBorder)
                    .font(.callout.monospaced())
            }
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
                prompt: Text(isStored ? "Saved in Keychain — enter to replace" : "Paste API key (stored in Keychain)")
            )
            .textFieldStyle(.roundedBorder)
            .accessibilityHint("Stored securely in macOS Keychain under \(AppConstants.keychainService)")
            .onSubmit { saveKey() }

            Button("Save") {
                saveKey()
            }
            .controlSize(.small)
            .disabled(draftKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            if isStored {
                Button("Remove", role: .destructive) {
                    model.engines.deleteAPIKey(for: account)
                    draftKey = ""
                }
                .controlSize(.small)
                .accessibilityLabel("Remove \(account.label)")
            }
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
